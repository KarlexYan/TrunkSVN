import AppKit
import SVNKit
import SwiftUI

/// 远程仓库浏览器（对应 TortoiseSVN Repo-Browser）
struct RepoBrowserView: View {
    let initialURL: String?
    @Environment(AppModel.self) private var model
    @Environment(OperationController.self) private var ops
    @Environment(\.openWindow) private var openWindow

    @State private var urlInput = ""
    @State private var currentURL = ""
    @State private var rootURL = ""
    @State private var revisionInput = "HEAD"
    @State private var entries: [ListEntry] = []
    @State private var selection: String?
    @State private var history: [String] = []
    @State private var loading = false
    @State private var error: String?
    @State private var isCertError = false
    @State private var checkoutURL: CheckoutRequest?
    @State private var previewFile: PreviewPayload?

    private var selectedEntry: ListEntry? {
        guard let name = selection else { return nil }
        return entries.first { $0.name == name }
    }

    private var parsedRevision: Revision {
        let s = revisionInput.trimmingCharacters(in: .whitespaces).uppercased()
        if s.isEmpty || s == "HEAD" { return .head }
        if let n = Int(s.trimmingCharacters(in: CharacterSet(charactersIn: "R"))) { return .number(n) }
        return .head
    }

    private var isBookmarked: Bool { !currentURL.isEmpty && model.repoURLs.contains(currentURL) }

    var body: some View {
        VStack(spacing: 0) {
            addressBar
            Divider()
            if !currentURL.isEmpty {
                breadcrumbBar
                Divider()
            }
            contentArea
        }
        .navigationTitle(L("仓库浏览器", "Repo Browser"))
        .navigationSubtitle(currentURL.removingPercentEncoding ?? currentURL)
        .onAppear {
            let start = initialURL ?? model.repoURLs.first ?? model.recentURLs.first ?? ""
            if !start.isEmpty && currentURL.isEmpty {
                urlInput = start.removingPercentEncoding ?? start
                Task { await navigate(to: start, recordHistory: false) }
            }
        }
        .onChange(of: initialURL) { _, u in
            if let u, !u.isEmpty, u != currentURL {
                urlInput = u.removingPercentEncoding ?? u
                Task { await navigate(to: u, recordHistory: true) }
            }
        }
        .sheet(item: $checkoutURL) { req in
            CheckoutSheet(initialURL: req.url)
        }
        .sheet(item: $previewFile) { p in
            FilePreviewSheet(payload: p)
        }
    }

    private var addressBar: some View {
        HStack(spacing: 6) {
            Button {
                if let prev = history.popLast() {
                    Task { await navigate(to: prev, recordHistory: false) }
                }
            } label: { Image(systemName: "chevron.left") }
                .disabled(history.isEmpty)
                .help(L("后退", "Back"))

            Button {
                let parent = currentURL.urlParent
                if parent != currentURL && parent.count >= rootURL.count {
                    Task { await navigate(to: parent, recordHistory: true) }
                }
            } label: { Image(systemName: "arrow.up") }
                .disabled(currentURL.isEmpty || currentURL == rootURL || currentURL.urlParent == currentURL)
                .help(L("上级目录", "Up"))

            HStack(spacing: 6) {
                TextField(L("输入仓库 URL（https://、svn://、file://）", "Enter repository URL (https://, svn://, file://)"), text: $urlInput)
                    .textFieldStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .onSubmit { Task { await navigate(to: urlInput.trimmingCharacters(in: .whitespaces), recordHistory: true) } }
                if !model.recentURLs.isEmpty {
                    Menu {
                        ForEach(model.recentURLs.prefix(15), id: \.self) { u in
                            Button(u.removingPercentEncoding ?? u) {
                                urlInput = u.removingPercentEncoding ?? u
                                Task { await navigate(to: u, recordHistory: true) }
                            }
                        }
                    } label: {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))

            Text(L("版本:", "Rev:")).font(.caption).foregroundStyle(.secondary)
            TextField("HEAD", text: $revisionInput)
                .textFieldStyle(.roundedBorder)
                .frame(width: 68)
                .onSubmit { Task { await reload() } }

            Button(L("前往", "Go")) {
                Task { await navigate(to: urlInput.trimmingCharacters(in: .whitespaces), recordHistory: true) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(urlInput.trimmingCharacters(in: .whitespaces).isEmpty)

            Button {
                toggleBookmark()
            } label: {
                Image(systemName: isBookmarked ? "star.fill" : "star")
                    .foregroundStyle(isBookmarked ? .yellow : .secondary)
            }
            .disabled(currentURL.isEmpty)
            .help(isBookmarked ? L("取消收藏", "Remove Bookmark") : L("收藏此仓库地址", "Bookmark URL"))

            Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                .disabled(currentURL.isEmpty || loading)
                .help(L("刷新", "Refresh"))

            if loading { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    private var breadcrumbBar: some View {
        HStack(spacing: 4) {
            let parts = breadcrumbs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { idx, item in
                        if idx > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                        Button(item.label) {
                            if item.url != currentURL {
                                Task { await navigate(to: item.url, recordHistory: true) }
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(idx == parts.count - 1 ? .primary : .secondary)
                    }
                }
            }
            Spacer()
            Button(L("检出当前目录…", "Checkout Here…")) { checkoutURL = CheckoutRequest(url: currentURL) }
                .controlSize(.small)
            if !model.isLiteMode {
                Button(L("对比分支/版本…", "Compare…")) {
                    openWindow(value: RemoteCompareTarget(oldURL: currentURL, oldRev: revisionInput, newURL: currentURL, newRev: "HEAD"))
                }
                .controlSize(.small)
            }
            Button(L("新建文件夹…", "New Folder…")) { createFolder() }
                .controlSize(.small)
            Button(L("日志", "Log")) {
                openWindow(value: LogTarget(target: currentURL, title: currentURL.lastURLComponent, wcPath: nil))
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
    }

    private var breadcrumbs: [(label: String, url: String)] {
        guard !currentURL.isEmpty else { return [] }
        let base = !rootURL.isEmpty && currentURL.hasPrefix(rootURL) ? rootURL : currentURL
        var items: [(String, String)] = [(base.removingPercentEncoding ?? base, base)]
        if currentURL.count > base.count {
            let rest = String(currentURL.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            var acc = base
            for seg in rest.split(separator: "/") {
                acc = acc.appendingURLPath(String(seg))
                items.append((String(seg).removingPercentEncoding ?? String(seg), acc))
            }
        }
        return items
    }

    @ViewBuilder
    private var contentArea: some View {
        if let error {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
                HStack(spacing: 10) {
                    if isCertError && !model.trustServerCert {
                        Button(L("信任服务器证书并重试", "Trust Certificate & Retry")) {
                            model.trustServerCert = true
                            Task { await reload() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button(L("重试", "Retry")) { Task { await reload() } }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if currentURL.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "globe").font(.system(size: 38)).foregroundStyle(.tertiary)
                Text(L("在上方输入 SVN 仓库 URL 开始浏览", "Enter an SVN repository URL above to browse")).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if entries.isEmpty && !loading {
            VStack(spacing: 8) {
                Image(systemName: "folder").font(.system(size: 32)).foregroundStyle(.tertiary)
                Text(L("空目录", "Empty folder")).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(entries, id: \.name, selection: $selection) { entry in
                HStack(spacing: 8) {
                    Image(systemName: entry.kind == .dir ? "folder.fill" : "doc.text")
                        .foregroundStyle(entry.kind == .dir ? Color.accentColor : .secondary)
                    Text(entry.name)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let owner = entry.lockOwner {
                        Label(owner, systemImage: "lock.fill")
                            .font(.caption2).foregroundStyle(.orange)
                    }
                    Text(entry.revision.map { "r\($0)" } ?? "")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 60, alignment: .trailing)
                    Text(entry.author ?? "")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(width: 90, alignment: .leading)
                        .lineLimit(1)
                    Text(Fmt.size(entry.size))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .frame(width: 70, alignment: .trailing)
                    Text(Fmt.date(entry.date))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .frame(width: 118, alignment: .trailing)
                }
                .padding(.vertical, 1)
                .tag(entry.name)
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: String.self) { names in
                if let name = names.first, let entry = entries.first(where: { $0.name == name }) {
                    entryMenu(entry)
                }
            } primaryAction: { names in
                if let name = names.first, let entry = entries.first(where: { $0.name == name }) {
                    openEntry(entry)
                }
            }
        }
    }

    private var parsedRevisionNumber: Int? {
        if case .number(let n) = parsedRevision { return n }
        return nil
    }

    @ViewBuilder
    private func entryMenu(_ entry: ListEntry) -> some View {
        let itemURL = currentURL.appendingURLPath(entry.name)
        if entry.kind == .dir {
            Button(L("进入目录", "Open Folder")) { Task { await navigate(to: itemURL, recordHistory: true) } }
            Button(L("检出 (Checkout)…", "Checkout…")) { checkoutURL = CheckoutRequest(url: itemURL) }
        } else {
            Button(L("预览内容", "Preview")) { preview(entry, url: itemURL) }
            if !model.isLiteMode {
                Button(L("追溯作者 (Blame / Annotate)", "Annotate / Blame")) {
                    let revNum = parsedRevisionNumber
                    openWindow(value: BlameTarget(
                        target: itemURL,
                        title: entry.name,
                        revision: revNum,
                        pegRevision: revNum,
                        authURL: itemURL,
                        wcPath: nil
                    ))
                }
            }
            Button(L("用默认应用打开", "Open with Default App")) {
                Task {
                    if let data = await ops.fetch({ try await $0.cat(itemURL, revision: parsedRevision, authURL: itemURL) }) {
                        Shell.openTemp(data: data, name: entry.name)
                    }
                }
            }
        }
        Button(L("显示日志", "Show Log")) {
            openWindow(value: LogTarget(target: itemURL, title: entry.name, wcPath: nil))
        }
        if !model.isLiteMode && entry.kind == .dir {
            Button(L("与其他分支/版本对比…", "Compare with Another Branch/Revision…")) {
                openWindow(value: RemoteCompareTarget(oldURL: itemURL, oldRev: revisionInput, newURL: itemURL, newRev: "HEAD"))
            }
        }
        Divider()
        if !model.isLiteMode {
            Button(L("复制到 (Branch/Tag)…", "Copy to (Branch/Tag)…")) { copyEntry(itemURL) }
        }
        Button(L("重命名 / 移动…", "Rename / Move…")) { renameEntry(entry, url: itemURL) }
        Button(L("导出到本地…", "Export…")) { exportEntry(entry, url: itemURL) }
        Divider()
        Button(L("删除…", "Delete…"), role: .destructive) { deleteEntry(entry, url: itemURL) }
        Divider()
        Button(L("复制 URL", "Copy URL")) { Shell.copy(itemURL) }
    }

    private func openEntry(_ entry: ListEntry) {
        let itemURL = currentURL.appendingURLPath(entry.name)
        if entry.kind == .dir {
            Task { await navigate(to: itemURL, recordHistory: true) }
        } else {
            preview(entry, url: itemURL)
        }
    }

    private func preview(_ entry: ListEntry, url: String) {
        Task {
            if let data = await ops.fetch({ try await $0.cat(url, revision: parsedRevision, authURL: url) }) {
                let d = TextDecoding.decode(data)
                if d.isBinary {
                    Shell.openTemp(data: data, name: entry.name)
                } else {
                    previewFile = PreviewPayload(title: entry.name, subtitle: url, text: d.text, encoding: d.encoding)
                }
            }
        }
    }

    private func navigate(to url: String, recordHistory: Bool) async {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if recordHistory && !currentURL.isEmpty && currentURL != trimmed {
            history.append(currentURL)
        }
        currentURL = trimmed
        urlInput = trimmed.removingPercentEncoding ?? trimmed
        await reload()
    }

    private func reload() async {
        guard !currentURL.isEmpty else { return }
        loading = true
        defer { loading = false }
        let c = model.client
        do {
            let info = try await c.info(currentURL, revision: parsedRevision, authURL: currentURL)
            rootURL = info.rootURL
            if !info.url.isEmpty {
                currentURL = info.url
                urlInput = info.url.removingPercentEncoding ?? info.url
            }
            entries = try await c.list(currentURL, revision: parsedRevision, authURL: currentURL)
            model.noteURL(currentURL)
            error = nil
            isCertError = false
        } catch SVNError.certificateFailed(let h, let m) {
            isCertError = true
            self.error = SVNError.certificateFailed(host: h, message: m).localizedDescription
        } catch {
            isCertError = false
            self.error = error.localizedDescription
        }
    }

    private func toggleBookmark() {
        if isBookmarked {
            model.removeRepoBookmark(currentURL)
        } else {
            let decoded = currentURL.removingPercentEncoding ?? currentURL
            let defaultName = currentURL.lastURLComponent
            guard let alias = AuthPrompter.input(
                L("收藏仓库地址", "Bookmark Repository URL"),
                detail: L("将在左侧边栏添加快捷入口（\(decoded)），可自定义显示别名，或直接回车使用默认名称：",
                          "Add a sidebar shortcut for \(decoded). Enter a custom alias or press Return for the default name:"),
                defaultValue: defaultName,
                ok: L("收藏", "Bookmark")
            ) else { return }
            model.addRepoBookmark(currentURL, alias: alias)
        }
    }

    private func createFolder() {
        guard let name = AuthPrompter.input(L("新建远程文件夹", "New Remote Folder"), detail: L("输入文件夹名（支持多层路径如 branches/v1）：", "Folder name (nested paths like branches/v1 supported):")),
              !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        guard let msg = AuthPrompter.input(L("提交说明", "Commit Message"), defaultValue: "Create folder \(name)") else { return }
        let target = currentURL.appendingURLPath(name.trimmingCharacters(in: .whitespaces))
        Task {
            if await ops.quick({ try await $0.mkdir(url: target, message: msg) }) {
                await reload()
            }
        }
    }

    private func copyEntry(_ itemURL: String) {
        guard let dest = AuthPrompter.input(L("复制到 (Branch/Tag)", "Copy to (Branch/Tag)"), detail: L("目标仓库 URL：", "Destination URL:"), defaultValue: itemURL),
              !dest.isEmpty, dest != itemURL else { return }
        guard let msg = AuthPrompter.input(L("提交说明", "Commit Message"), defaultValue: "Copy \(itemURL.lastURLComponent)") else { return }
        Task {
            await ops.perform(L("复制到 \(dest.lastURLComponent)", "Copy to \(dest.lastURLComponent)")) { c, _, out in
                let r = try await c.copy(from: itemURL, revision: parsedRevision, to: dest, message: msg, authURL: dest, onLine: out)
                return r.map { L10n.t("已提交为 r\($0)", "Committed revision r\($0)") }
            }
            await reload()
        }
    }

    private func renameEntry(_ entry: ListEntry, url: String) {
        guard let newURL = AuthPrompter.input(L("重命名 / 移动", "Rename / Move"), detail: L("新的仓库 URL：", "New URL:"), defaultValue: url),
              !newURL.isEmpty, newURL != url else { return }
        guard let msg = AuthPrompter.input(L("提交说明", "Commit Message"), defaultValue: "Move \(entry.name)") else { return }
        Task {
            if await ops.quick({ try await $0.moveURL(url, to: newURL, message: msg) }) {
                await reload()
            }
        }
    }

    private func deleteEntry(_ entry: ListEntry, url: String) {
        guard AuthPrompter.confirm(L("从远程仓库删除「\(entry.name)」？", "Delete \"\(entry.name)\" from repository?"),
                                   url, ok: L("删除", "Delete"), destructive: true) else { return }
        guard let msg = AuthPrompter.input(L("提交说明", "Commit Message"), defaultValue: "Delete \(entry.name)") else { return }
        Task {
            if await ops.quick({ try await $0.removeURL(url, message: msg) }) {
                await reload()
            }
        }
    }

    private func exportEntry(_ entry: ListEntry, url: String) {
        guard let dir = Shell.chooseFolder(title: L("选择导出目录", "Choose Export Destination")) else { return }
        let dest = (dir as NSString).appendingPathComponent(entry.name)
        Task {
            await ops.perform(L("导出 \(entry.name)", "Export \(entry.name)")) { c, h, out in
                try await c.export(url, to: dest, revision: parsedRevision, handle: h, onLine: out)
                return L10n.t("已导出到 \(dest)", "Exported to \(dest)")
            }
        }
    }
}

struct CheckoutRequest: Identifiable {
    let id = UUID()
    let url: String
}

private struct PreviewPayload: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let text: String
    let encoding: String
}

private struct FilePreviewSheet: View {
    let payload: PreviewPayload
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading) {
                    Text(payload.title).font(.headline)
                    Text(payload.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Text(payload.encoding).font(.caption).padding(.horizontal, 6).padding(.vertical, 2).background(.quaternary, in: Capsule())
                Button(L("复制全部", "Copy All")) { Shell.copy(payload.text) }
                Button(L("关闭", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollView([.vertical, .horizontal]) {
                Text(payload.text)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
        }
        .padding(16)
        .frame(minWidth: 720, minHeight: 520)
    }
}
