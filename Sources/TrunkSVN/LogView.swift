import AppKit
import SVNKit
import SwiftUI

/// 提交日志视图：可嵌入工作副本的「日志」标签，也可在独立窗口打开（文件日志 / 仓库日志）
struct LogView: View {
    let target: LogTarget
    /// 当工作副本已持有 info 缓存时直接传入，切换「日志」标签可跳过一次冗余的 svn info 子进程
    var initialInfo: InfoEntry? = nil
    @Environment(AppModel.self) private var model
    @Environment(OperationController.self) private var ops
    @Environment(\.openWindow) private var openWindow

    @State private var info: InfoEntry?
    @State private var entries: [LogEntry] = []
    @State private var filteredEntries: [LogEntry] = []
    @State private var entryByRev: [Int: LogEntry] = [:]
    @State private var selectedRevs: Set<Int> = []
    @State private var selectedPathID: String?
    @State private var filter = ""
    @State private var stopOnCopy = false
    @State private var loading = false
    @State private var hasMore = true
    @State private var error: String?
    @State private var exportRequest: IncrementalExportRequest?

    private func rebuildFiltered() {
        if filter.isEmpty {
            filteredEntries = entries
            return
        }
        let q = filter
        filteredEntries = entries.filter { e in
            String(e.revision).contains(q)
                || "r\(e.revision)".localizedCaseInsensitiveContains(q)
                || e.author.localizedCaseInsensitiveContains(q)
                || e.message.localizedCaseInsensitiveContains(q)
                || e.paths.contains { $0.path.localizedCaseInsensitiveContains(q) }
        }
    }

    private var selectedEntries: [LogEntry] {
        selectedRevs.sorted(by: >).compactMap { entryByRev[$0] }
    }

    private var selectedEntry: LogEntry? {
        guard let maxRev = selectedRevs.max() else { return nil }
        return entryByRev[maxRev]
    }

    private var selectedPath: ChangedPath? {
        guard let e = selectedEntry, let pid = selectedPathID else { return nil }
        return e.paths.first { $0.id == pid }
    }

    private var diffRequest: DiffRequest? {
        guard let root = info?.rootURL, !root.isEmpty,
              let e = selectedEntry, let p = selectedPath else { return nil }
        return .revision(rootURL: root, path: p, revision: e.revision)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            if let error, entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                    Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
                    Button(L("重试", "Retry")) { Task { await reload() } }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VSplitView {
                    revisionList
                        .frame(minHeight: 160, idealHeight: 250)
                    HSplitView {
                        detailPane
                            .frame(minWidth: 300, idealWidth: 400)
                        DiffView(request: diffRequest)
                            .frame(minWidth: 400)
                    }
                    .frame(minHeight: 200)
                }
            }
        }
        .task(id: target) { await reload() }
        .onChange(of: filter) { _, _ in rebuildFiltered() }
        .sheet(item: $exportRequest) { req in
            IncrementalExportSheet(request: req)
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("搜索版本号、作者、提交说明、路径…", "Search revision, author, message, path…"), text: $filter)
                    .textFieldStyle(.plain)
                if !filter.isEmpty {
                    Button { filter = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
            .frame(maxWidth: 340)

            Toggle(L("遇复制/分支停止", "Stop on copy/branch"), isOn: $stopOnCopy)
                .toggleStyle(.checkbox)
                .font(.callout)
                .onChange(of: stopOnCopy) { _, _ in Task { await reload() } }

            Spacer()

            if loading { ProgressView().controlSize(.small) }

            Text(selectedRevs.count > 1
                 ? L("已选 \(selectedRevs.count) 条 · 共 \(entries.count) 条", "\(selectedRevs.count) selected · \(entries.count) loaded")
                 : L("已加载 \(entries.count) 条", "\(entries.count) loaded"))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()

            if !model.isLiteMode {
                if selectedRevs.count == 2, let url = info?.url {
                    let sorted = selectedRevs.sorted()
                    Button(L("对比 r\(sorted[0]) → r\(sorted[1])", "Compare r\(sorted[0]) → r\(sorted[1])")) {
                        openWindow(value: RemoteCompareTarget(oldURL: url, oldRev: String(sorted[0]), newURL: url, newRev: String(sorted[1])))
                    }
                    .controlSize(.small)
                }

                Button {
                    openIncrementalExport()
                } label: {
                    Label(L("导出增量包…", "Export Patch Package…"), systemImage: "shippingbox")
                }
                .controlSize(.small)
                .disabled(selectedEntries.isEmpty || info == nil)
                .help(L("按原目录结构导出选中版本的新增/修改文件，并生成变更清单和 zip 压缩包",
                        "Export added/modified files from selected revisions preserving directory structure, with CHANGELOG.txt and zip"))
            }

            Button(L("加载更多", "Load More")) { Task { await loadMore() } }
                .disabled(loading || !hasMore || entries.isEmpty)
                .controlSize(.small)

            Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                .help(L("刷新日志", "Refresh Log"))
                .disabled(loading)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }

    private var revisionList: some View {
        List(filteredEntries, selection: $selectedRevs) { entry in
            HStack(spacing: 10) {
                Text("r\(entry.revision)")
                    .font(.system(.callout, design: .monospaced)).bold()
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 66, alignment: .trailing)

                Text(entry.author.isEmpty ? "—" : entry.author)
                    .font(.callout)
                    .frame(width: 100, alignment: .leading)
                    .lineLimit(1)

                Text(Fmt.date(entry.date))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .frame(width: 120, alignment: .leading)

                Text(Fmt.firstLine(entry.message))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(L("\(entry.paths.count) 文件", "\(entry.paths.count) file(s)"))
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.vertical, 1)
            .tag(entry.revision)
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .contextMenu(forSelectionType: Int.self) { revs in
            revisionsMenu(revs)
        }
        .onChange(of: selectedRevs) { _, _ in
            selectedPathID = selectedEntry?.paths.first?.id
        }
    }

    private var detailPane: some View {
        VSplitView {
            VStack(alignment: .leading, spacing: 4) {
                if let e = selectedEntry {
                    HStack {
                        Text("r\(e.revision) · \(e.author)").font(.callout).bold()
                        Spacer()
                        Text(Fmt.date(e.date)).font(.caption).foregroundStyle(.secondary)
                    }
                    ScrollView {
                        Text(e.message.isEmpty ? L("（无提交说明）", "(No commit message)") : e.message)
                            .font(.callout)
                            .foregroundStyle(e.message.isEmpty ? .secondary : .primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text(L("选择一条提交记录查看详情", "Select a revision to inspect"))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(10)
            .frame(minHeight: 80, idealHeight: 110)

            VStack(alignment: .leading, spacing: 0) {
                Text(L("变更文件 (\(selectedEntry?.paths.count ?? 0))", "Changed Files (\(selectedEntry?.paths.count ?? 0))"))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                Divider()
                if let e = selectedEntry {
                    List(e.paths, selection: $selectedPathID) { p in
                        HStack(spacing: 6) {
                            Text(p.action)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(actionColor(p.action))
                                .frame(width: 16)
                            Image(systemName: p.kind == .dir ? "folder" : "doc")
                                .font(.caption).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.path).lineLimit(1).truncationMode(.middle)
                                if let from = p.copyFromPath {
                                    Text("← \(from)@r\(p.copyFromRevision ?? 0)")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .tag(p.id)
                        .contextMenu { changedPathMenu(p, rev: e.revision) }
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: true))
                }
            }
            .frame(minHeight: 120)
        }
    }

    @ViewBuilder
    private func revisionsMenu(_ revs: Set<Int>) -> some View {
        let picked = entries.filter { revs.contains($0.revision) }
        if !model.isLiteMode && picked.count > 1 {
            Button(L("导出这 \(picked.count) 个版本的增量变更包…", "Export Patch Package for \(picked.count) Revisions…")) {
                if let info {
                    exportRequest = IncrementalExportRequest(
                        title: target.title, rootURL: info.rootURL, baseURL: info.url,
                        selectedEntries: picked, allLoadedEntries: entries)
                }
            }
            if picked.count == 2, let url = info?.url {
                let s = revs.sorted()
                Button(L("对比 r\(s[0]) 与 r\(s[1]) 的全部差异…", "Compare All Differences r\(s[0]) → r\(s[1])…")) {
                    openWindow(value: RemoteCompareTarget(oldURL: url, oldRev: String(s[0]), newURL: url, newRev: String(s[1])))
                }
            }
            Divider()
        }
        if let entry = picked.sorted(by: { $0.revision > $1.revision }).first {
            if !model.isLiteMode && picked.count == 1 {
                Button(L("导出 r\(entry.revision) 增量变更包…", "Export Patch Package for r\(entry.revision)…")) {
                    if let info {
                        exportRequest = IncrementalExportRequest(
                            title: target.title, rootURL: info.rootURL, baseURL: info.url,
                            selectedEntries: [entry], allLoadedEntries: entries)
                    }
                }
                Divider()
            }
            revisionMenu(entry)
        }
    }

    private func openIncrementalExport() {
        guard let info, !selectedEntries.isEmpty else { return }
        exportRequest = IncrementalExportRequest(
            title: target.title, rootURL: info.rootURL, baseURL: info.url,
            selectedEntries: selectedEntries, allLoadedEntries: entries)
    }

    @ViewBuilder
    private func revisionMenu(_ entry: LogEntry) -> some View {
        Button(L("复制版本号 (r\(entry.revision))", "Copy Revision (r\(entry.revision))")) { Shell.copy(String(entry.revision)) }
        Button(L("复制提交说明", "Copy Commit Message")) { Shell.copy(entry.message) }
        if let wcPath = target.wcPath {
            Divider()
            Button(L("更新工作副本到 r\(entry.revision)", "Update Working Copy to r\(entry.revision)")) {
                let auth = info?.url
                Task {
                    await ops.perform(L("更新到 r\(entry.revision)", "Update to r\(entry.revision)")) { c, h, out in
                        let r = try await c.update([wcPath], revision: .number(entry.revision), authURL: auth, handle: h, onLine: out)
                        return r.map { L10n.t("已更新到 r\($0)", "Updated to r\($0)") }
                    }
                }
            }
            Button(L("撤销此版本的改动 (反向合并 -c -\(entry.revision))…", "Revert Changes from This Revision (-c -\(entry.revision))…")) {
                guard let url = info?.url,
                      AuthPrompter.confirm(
                        L("撤销 r\(entry.revision) 的改动？", "Revert changes from r\(entry.revision)?"),
                        L("将在工作副本中执行反向合并（merge -c -\(entry.revision)），修改不会自动提交。",
                          "This runs a reverse merge (merge -c -\(entry.revision)) in your working copy without committing."),
                        ok: L("执行反向合并", "Reverse Merge"))
                else { return }
                Task {
                    await ops.perform(L("撤销 r\(entry.revision)", "Revert r\(entry.revision)")) { c, h, out in
                        try await c.merge(source: url, into: wcPath, range: .changes([-entry.revision]), handle: h, onLine: out)
                        return L10n.t("已完成反向合并，请在变更列表检查后提交", "Reverse merge finished. Review changes before committing.")
                    }
                }
            }
        }
        if let url = info?.url {
            Divider()
            Button(L("导出 r\(entry.revision) 到本地…", "Export r\(entry.revision)…")) {
                guard let dir = Shell.chooseFolder(title: L("选择导出目录", "Choose Export Destination")) else { return }
                let dest = (dir as NSString).appendingPathComponent("\(target.title)-r\(entry.revision)")
                Task {
                    await ops.perform(L("导出 r\(entry.revision)", "Export r\(entry.revision)")) { c, h, out in
                        try await c.export(url, to: dest, revision: .number(entry.revision), handle: h, onLine: out)
                        return L10n.t("已导出到 \(dest)", "Exported to \(dest)")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func changedPathMenu(_ p: ChangedPath, rev: Int) -> some View {
        if let root = info?.rootURL, !root.isEmpty {
            let fileURL = root.appendingURLPath(p.path)
            if p.kind != .dir && p.action != "D" {
                Button(L("打开 r\(rev) 时的文件", "Open File at r\(rev)")) {
                    Task {
                        if let data = await ops.fetch({ try await $0.cat(fileURL, pegRevision: rev, authURL: root) }) {
                            Shell.openTemp(data: data, name: "r\(rev)-\(fileURL.lastURLComponent)")
                        }
                    }
                }
                if !model.isLiteMode {
                    Button(L("追溯 r\(rev) 作者 (Blame)", "Annotate / Blame at r\(rev)")) {
                        openWindow(value: BlameTarget(
                            target: fileURL,
                            title: fileURL.lastURLComponent,
                            revision: rev,
                            pegRevision: rev,
                            authURL: root,
                            wcPath: target.wcPath
                        ))
                    }
                }
            }
            Button(L("显示此路径的日志", "Show Log for Path")) {
                openWindow(value: LogTarget(target: fileURL, title: fileURL.lastURLComponent, wcPath: target.wcPath))
            }
            Button(L("复制仓库 URL", "Copy Repository URL")) { Shell.copy(fileURL) }
        }
        Button(L("复制路径", "Copy Path")) { Shell.copy(p.path) }
    }

    private func actionColor(_ a: String) -> Color {
        switch a {
        case "A": return .blue
        case "D": return .red
        case "R": return .purple
        default: return .orange
        }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        let c = model.client
        do {
            let resolvedInfo: InfoEntry
            if let existing = info ?? initialInfo {
                resolvedInfo = existing
                info = existing
            } else {
                let fetched = try await c.info(target.target)
                resolvedInfo = fetched
                info = fetched
            }
            let list = try await c.log(target.target, limit: model.logPageSize, stopOnCopy: stopOnCopy, authURL: resolvedInfo.url)
            entries = list
            entryByRev = Dictionary(list.map { ($0.revision, $0) }, uniquingKeysWith: { a, _ in a })
            rebuildFiltered()
            hasMore = list.count >= model.logPageSize && (list.last?.revision ?? 1) > 1
            if selectedRevs.isEmpty || selectedRevs.intersection(entries.map(\.revision)).isEmpty {
                if let first = entries.first {
                    selectedRevs = [first.revision]
                    selectedPathID = first.paths.first?.id
                }
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard let lastRev = entries.last?.revision, lastRev > 1 else { hasMore = false; return }
        loading = true
        defer { loading = false }
        let c = model.client
        do {
            let more = try await c.log(target.target, limit: model.logPageSize, startRevision: lastRev - 1,
                                       stopOnCopy: stopOnCopy, authURL: info?.url)
            let added = more.filter { entryByRev[$0.revision] == nil }
            entries.append(contentsOf: added)
            for e in added { entryByRev[e.revision] = e }
            rebuildFiltered()
            hasMore = more.count >= model.logPageSize && (more.last?.revision ?? 1) > 1
        } catch {
            ops.errorMessage = error.localizedDescription
        }
    }
}

/// 独立日志窗口容器
struct LogWindowView: View {
    let target: LogTarget
    @State private var ops = OperationController()

    var body: some View {
        LogView(target: target)
            .navigationTitle(L("日志 — \(target.title)", "Log — \(target.title)"))
            .navigationSubtitle(target.target)
            .operationChrome(ops)
            .frame(minWidth: 880, minHeight: 580)
    }
}
