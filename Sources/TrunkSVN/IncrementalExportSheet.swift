import AppKit
import SVNKit
import SwiftUI

struct IncrementalExportRequest: Identifiable {
    let id = UUID()
    let title: String
    let rootURL: String
    let baseURL: String
    let selectedEntries: [LogEntry]
    let allLoadedEntries: [LogEntry]
    /// 直接由 RemoteCompare 传入的导出项（可选）
    var precomputedItems: [IncrementalItem]? = nil
}

/// 一键导出「增量变更包」对话框：支持按选中版本或按版本号区间导出，保留目录结构 + CHANGELOG.txt + zip
struct IncrementalExportSheet: View {
    let request: IncrementalExportRequest
    @Environment(AppModel.self) private var model
    @Environment(OperationController.self) private var ops
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable {
        case selected, range
        @MainActor var title: String {
            switch self {
            case .selected: return L("仅选中版本", "Selected Revisions")
            case .range: return L("版本区间 (r起 → r止)", "Revision Range (rStart → rEnd)")
            }
        }
    }

    @State private var mode: Mode = .selected
    @State private var fromRev: String = ""
    @State private var toRev: String = ""
    @State private var folderName: String = ""
    @State private var outputParent: String = ""
    @State private var writeManifest = true
    @State private var createZip = true
    @State private var items: [IncrementalItem] = []
    @State private var usedEntries: [LogEntry] = []
    @State private var loadingPlan = false
    @State private var planError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "shippingbox.fill").font(.title2).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading) {
                    Text(L("导出增量变更包", "Export Incremental Patch Package")).font(.headline)
                    Text(request.baseURL).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
            }

            if request.precomputedItems == nil {
                HStack(spacing: 12) {
                    Picker(L("范围模式", "Mode"), selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.title) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 300)
                    .onChange(of: mode) { _, _ in Task { await refreshPlan() } }

                    if mode == .range {
                        Text("r").foregroundStyle(.secondary)
                        TextField(L("起始", "Start"), text: $fromRev).frame(width: 70)
                        Text("→ r").foregroundStyle(.secondary)
                        TextField(L("结束", "End"), text: $toRev).frame(width: 70)
                        Button(L("计算文件", "Calculate")) { Task { await refreshPlan() } }
                            .controlSize(.small)
                    } else {
                        let revs = request.selectedEntries.map(\.revision).sorted()
                        let preview = revs.prefix(6).map { "r\($0)" }.joined(separator: ", ") + (revs.count > 6 ? "…" : "")
                        Text(L("包含 \(revs.count) 个提交：\(preview)", "\(revs.count) revision(s): \(preview)"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }

            // 预览将导出的文件列表
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    let addC = items.filter { $0.action == "A" && $0.kind != .dir }.count
                    let modC = items.filter { ($0.action == "M" || $0.action == "R") && $0.kind != .dir }.count
                    let delC = items.filter { $0.action == "D" }.count
                    Text(L("文件清单预览", "Files Preview")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if loadingPlan { ProgressView().controlSize(.small) }
                    Text(L("新增 \(addC)", "Added \(addC)")).font(.caption).foregroundStyle(.blue)
                    Text(L("修改 \(modC)", "Modified \(modC)")).font(.caption).foregroundStyle(.orange)
                    Text(L("删除 \(delC)", "Deleted \(delC)")).font(.caption).foregroundStyle(.red)
                }

                if let planError {
                    Text(planError).font(.callout).foregroundStyle(.red).padding(8)
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    List(items) { item in
                        HStack(spacing: 8) {
                            Text(item.action)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(color(item.action))
                                .frame(width: 16)
                            Image(systemName: item.kind == .dir ? "folder" : "doc")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(item.relativePath)
                                .lineLimit(1).truncationMode(.middle)
                                .strikethrough(item.action == "D")
                                .foregroundStyle(item.action == "D" ? .secondary : .primary)
                            Spacer()
                            Text("r\(item.revision)")
                                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                        }
                    }
                    .listStyle(.bordered(alternatesRowBackgrounds: true))
                    .frame(minHeight: 180, maxHeight: 260)
                }
            }

            // 输出路径与选项
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text(L("保存到：", "Save to:")).foregroundStyle(.secondary)
                    HStack {
                        TextField(L("选择输出目录", "Output folder"), text: $outputParent)
                        Button(L("浏览…", "Browse…")) {
                            if let d = Shell.chooseFolder(title: L("选择增量包保存目录", "Choose Output Folder"), start: outputParent.isEmpty ? nil : outputParent) {
                                outputParent = d
                            }
                        }
                    }
                }
                GridRow {
                    Text(L("包名称：", "Package Name:")).foregroundStyle(.secondary)
                    TextField(L("目录 / 压缩包名称", "Folder / archive name"), text: $folderName)
                }
            }

            HStack(spacing: 16) {
                Toggle(L("生成变更清单 (CHANGELOG.txt)", "Generate manifest (CHANGELOG.txt)"), isOn: $writeManifest)
                Toggle(L("同时打包为 .zip 压缩包", "Also create .zip archive"), isOn: $createZip)
                Spacer()
            }
            .toggleStyle(.checkbox)

            HStack {
                Text(L("删除项不会生成文件，但会列在 CHANGELOG.txt 中提醒清理。",
                       "Deleted items are not exported as files, but listed in CHANGELOG.txt for cleanup."))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("开始导出", "Export")) { runExport() }
                    .buttonStyle(.borderedProminent)
                    .disabled(items.isEmpty || outputParent.isEmpty || folderName.trimmingCharacters(in: .whitespaces).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(minWidth: 660, minHeight: 500)
        .onAppear {
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory()
            outputParent = desktop
            let revs = request.selectedEntries.map(\.revision).sorted()
            if let first = revs.first, let last = revs.last {
                fromRev = String(first)
                toRev = String(last)
                folderName = first == last
                    ? "\(request.title)-r\(first)-patch"
                    : "\(request.title)-r\(first)-r\(last)-patch"
            } else {
                folderName = "\(request.title)-diff-patch"
            }
            Task { await refreshPlan() }
        }
    }

    private func color(_ a: String) -> Color {
        switch a {
        case "A": return .blue
        case "D": return .red
        case "R": return .purple
        default: return .orange
        }
    }

    private func refreshPlan() async {
        planError = nil
        if let pre = request.precomputedItems {
            items = pre
            return
        }
        if mode == .selected {
            usedEntries = request.selectedEntries
            items = IncrementalExporter.plan(from: usedEntries, rootURL: request.rootURL, baseURL: request.baseURL)
            return
        }
        guard let a = Int(fromRev.trimmingCharacters(in: .whitespaces)),
              let b = Int(toRev.trimmingCharacters(in: .whitespaces)) else {
            planError = L("请输入有效的起止版本号（纯数字）", "Please enter valid numeric start and end revisions")
            items = []
            return
        }
        let lo = min(a, b), hi = max(a, b)
        loadingPlan = true
        defer { loadingPlan = false }
        do {
            let fetched = try await model.client.log(request.baseURL, limit: 1000, startRevision: hi, endRevision: lo,
                                                     verbose: true, authURL: request.baseURL)
            usedEntries = fetched
            items = IncrementalExporter.plan(from: fetched, rootURL: request.rootURL, baseURL: request.baseURL)
            folderName = "\(request.title)-r\(lo)-r\(hi)-patch"
        } catch {
            planError = error.localizedDescription
            items = []
        }
    }

    private func runExport() {
        let dest = (outputParent as NSString).appendingPathComponent(folderName.trimmingCharacters(in: .whitespaces))
        let exportItems = items
        let entries = usedEntries
        let title = request.title
        let auth = request.baseURL
        let manifest = writeManifest
        let zip = createZip
        dismiss()
        Task {
            var outTarget = dest
            let ok = await ops.perform(L("导出增量变更包 \(URL(fileURLWithPath: dest).lastPathComponent)", "Export Patch \(URL(fileURLWithPath: dest).lastPathComponent)")) { c, h, out in
                let res = try await IncrementalExporter.export(
                    items: exportItems, logEntries: entries, title: title, toDirectory: dest,
                    writeManifest: manifest, createZip: zip, client: c, authURL: auth, handle: h, onLine: out)
                outTarget = res.zipPath ?? res.outputDir
                return L10n.t("已导出 \(res.exportedFiles) 个文件（删除 \(res.deletedFiles) 项）",
                              "Exported \(res.exportedFiles) file(s) (\(res.deletedFiles) deleted)")
            }
            if ok { Shell.revealInFinder(outTarget) }
        }
    }
}

/// 跨分支 / 跨版本远程差异对比窗口（基于 svn diff --summarize --xml）
struct RemoteCompareWindowView: View {
    let target: RemoteCompareTarget
    @Environment(AppModel.self) private var model
    @State private var ops = OperationController()

    @State private var oldURL: String
    @State private var oldRev: String
    @State private var newURL: String
    @State private var newRev: String
    @State private var summary: [DiffSummaryEntry] = []
    @State private var selectedPath: String?
    @State private var filter = ""
    @State private var loading = false
    @State private var error: String?
    @State private var exportReq: IncrementalExportRequest?

    init(target: RemoteCompareTarget) {
        self.target = target
        _oldURL = State(initialValue: target.oldURL)
        _oldRev = State(initialValue: target.oldRev)
        _newURL = State(initialValue: target.newURL)
        _newRev = State(initialValue: target.newRev)
    }

    private var filtered: [DiffSummaryEntry] {
        guard !filter.isEmpty else { return summary }
        return summary.filter { $0.path.localizedCaseInsensitiveContains(filter) }
    }

    private var selectedItem: DiffSummaryEntry? {
        guard let p = selectedPath else { return nil }
        return summary.first { $0.path == p }
    }

    private func parseRev(_ s: String) -> Revision {
        let t = s.trimmingCharacters(in: .whitespaces).uppercased()
        if t.isEmpty || t == "HEAD" { return .head }
        if let n = Int(t.trimmingCharacters(in: CharacterSet(charactersIn: "R"))) { return .number(n) }
        return .head
    }

    private var diffRequest: DiffRequest? {
        guard let item = selectedItem else { return nil }
        let baseOld = oldURL.hasSuffix("/") ? oldURL : oldURL + "/"
        let baseNew = newURL.hasSuffix("/") ? newURL : newURL + "/"
        let rel: String
        if item.path.hasPrefix(baseOld) {
            rel = String(item.path.dropFirst(baseOld.count))
        } else if item.path.hasPrefix(baseNew) {
            rel = String(item.path.dropFirst(baseNew.count))
        } else {
            rel = ""
        }
        let u1 = rel.isEmpty ? oldURL : oldURL.appendingURLPath(rel)
        let u2 = rel.isEmpty ? newURL : newURL.appendingURLPath(rel)
        return .remotePair(oldURL: u1, oldRev: parseRev(oldRev), newURL: u2, newRev: parseRev(newRev),
                           action: item.actionCode, kind: item.kind)
    }

    var body: some View {
        VStack(spacing: 0) {
            compareHeader
            Divider()
            if let error {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                    Text(error).foregroundStyle(.secondary).textSelection(.enabled)
                    Button(L("重试", "Retry")) { Task { await compare() } }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    VStack(spacing: 0) {
                        HStack(spacing: 6) {
                            TextField(L("过滤路径…", "Filter path…"), text: $filter).textFieldStyle(.roundedBorder)
                            Text(L("\(filtered.count) 项", "\(filtered.count) item(s)")).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .padding(8)
                        Divider()
                        List(filtered, selection: $selectedPath) { item in
                            HStack(spacing: 6) {
                                Text(item.actionCode)
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(actionColor(item.actionCode))
                                    .frame(width: 16)
                                Image(systemName: item.kind == .dir ? "folder" : "doc")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(relativeDisplay(item.path))
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            .tag(item.path)
                        }
                        .listStyle(.inset(alternatesRowBackgrounds: true))
                    }
                    .frame(minWidth: 320, idealWidth: 380)

                    DiffView(request: diffRequest)
                        .frame(minWidth: 460)
                }
            }
        }
        .navigationTitle(L("分支 / 版本差异对比", "Compare Branches / Revisions"))
        .operationChrome(ops)
        .frame(minWidth: 920, minHeight: 600)
        .task { await compare() }
        .sheet(item: $exportReq) { req in
            IncrementalExportSheet(request: req).environment(ops)
        }
    }

    private var compareHeader: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(L("基准 (旧):", "Base (Old):")).font(.caption).foregroundStyle(.secondary).frame(width: 72, alignment: .trailing)
                TextField(L("旧分支 / URL", "Old branch / URL"), text: $oldURL).textFieldStyle(.roundedBorder)
                Text("@").foregroundStyle(.secondary)
                TextField("HEAD", text: $oldRev).textFieldStyle(.roundedBorder).frame(width: 72)
                Button { swapSides() } label: { Image(systemName: "arrow.up.arrow.down") }.help(L("互换基准与目标", "Swap Base and Target"))
            }
            HStack(spacing: 8) {
                Text(L("目标 (新):", "Target (New):")).font(.caption).foregroundStyle(.secondary).frame(width: 72, alignment: .trailing)
                TextField(L("新分支 / URL", "New branch / URL"), text: $newURL).textFieldStyle(.roundedBorder)
                Text("@").foregroundStyle(.secondary)
                TextField("HEAD", text: $newRev).textFieldStyle(.roundedBorder).frame(width: 72)
                Button(L("开始对比", "Compare")) { Task { await compare() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(loading || oldURL.isEmpty || newURL.isEmpty)
                Button {
                    Task { await exportDiffAsPackage() }
                } label: {
                    Label(L("导出差异包…", "Export Diff Package…"), systemImage: "shippingbox")
                }
                .disabled(summary.isEmpty)
                if loading { ProgressView().controlSize(.small) }
            }
        }
        .padding(10)
    }

    private func swapSides() {
        swap(&oldURL, &newURL)
        swap(&oldRev, &newRev)
    }

    private func relativeDisplay(_ p: String) -> String {
        for base in [oldURL, newURL] {
            let b = base.hasSuffix("/") ? base : base + "/"
            if p.hasPrefix(b) { return String(p.dropFirst(b.count)) }
        }
        return p
    }

    private func actionColor(_ a: String) -> Color {
        switch a {
        case "A": return .blue
        case "D": return .red
        default: return .orange
        }
    }

    private func compare() async {
        guard !oldURL.isEmpty, !newURL.isEmpty else { return }
        loading = true
        defer { loading = false }
        do {
            let res = try await model.client.diffSummarize(
                from: oldURL.trimmingCharacters(in: .whitespaces), oldRev: parseRev(oldRev),
                to: newURL.trimmingCharacters(in: .whitespaces), newRev: parseRev(newRev),
                authURL: newURL)
            summary = res.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            selectedPath = summary.first?.path
            error = nil
        } catch {
            self.error = error.localizedDescription
            summary = []
        }
    }

    private func exportDiffAsPackage() async {
        let rev: Int
        if case .number(let n) = parseRev(newRev) {
            rev = n
        } else if let info = await ops.fetch({ try await $0.info(newURL, revision: .head, authURL: newURL) }), let r = info.revision {
            rev = r
        } else {
            return
        }
        // diff --summarize 返回的路径基于 oldURL；映射到 newURL 上导出目标文件内容
        let oldPrefix = oldURL.hasSuffix("/") ? oldURL : oldURL + "/"
        let mapped = summary.map { s -> DiffSummaryEntry in
            var copy = s
            if s.path.hasPrefix(oldPrefix) {
                let rel = String(s.path.dropFirst(oldPrefix.count))
                copy.path = newURL.appendingURLPath(rel)
            }
            return copy
        }
        let items = IncrementalExporter.plan(from: mapped, baseURL: newURL, targetRevision: rev)
        exportReq = IncrementalExportRequest(
            title: newURL.lastURLComponent,
            rootURL: newURL,
            baseURL: newURL,
            selectedEntries: [],
            allLoadedEntries: [],
            precomputedItems: items)
    }
}
