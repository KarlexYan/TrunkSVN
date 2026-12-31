import AppKit
import SVNKit
import SwiftUI

/// 工作副本弹窗路由
struct WCSheetView: View {
    let sheet: WCSheet
    let wc: WorkingCopyModel

    var body: some View {
        switch sheet {
        case .updateTo: UpdateToSheet(wc: wc)
        case .switchTo: SwitchSheet(wc: wc)
        case .merge: MergeSheet(wc: wc)
        case .branchTag: BranchTagSheet(wc: wc)
        case .cleanup: CleanupSheet(wc: wc)
        case .relocate: RelocateSheet(wc: wc)
        case .properties: PropertiesSheet(wc: wc)
        }
    }
}

// MARK: - 检出 (Checkout)

struct CheckoutSheet: View {
    var initialURL: String = ""
    @Environment(AppModel.self) private var model
    @Environment(OperationController.self) private var ops
    @Environment(\.dismiss) private var dismiss

    @State private var url: String
    @State private var parentDir: String = ""
    @State private var folderName: String = ""
    @State private var useHead = true
    @State private var revisionStr = ""
    @State private var depth: Depth = .infinity
    @State private var ignoreExternals = false
    @State private var addToSidebar = true

    init(initialURL: String = "") {
        self.initialURL = initialURL
        _url = State(initialValue: initialURL)
    }

    private var fullDest: String {
        let p = parentDir.trimmingCharacters(in: .whitespaces)
        let f = folderName.trimmingCharacters(in: .whitespaces)
        if f.isEmpty { return p }
        return (p as NSString).appendingPathComponent(f)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("检出 (SVN Checkout)", "SVN Checkout")).font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text(L("仓库 URL：", "Repository URL:")).foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        TextField("https://host/svn/repo/trunk", text: $url)
                            .onChange(of: url) { _, newVal in
                                let suggested = suggestFolderName(from: newVal)
                                if !suggested.isEmpty { folderName = suggested }
                            }
                        if !model.recentURLs.isEmpty {
                            Menu {
                                ForEach(model.recentURLs.prefix(15), id: \.self) { u in
                                    Button(u) { url = u }
                                }
                            } label: { Image(systemName: "clock") }
                            .menuStyle(.borderlessButton).frame(width: 24)
                        }
                    }
                }
                GridRow {
                    Text(L("检出到目录：", "Parent Folder:")).foregroundStyle(.secondary)
                    HStack {
                        TextField(L("选择本地父目录", "Select parent folder"), text: $parentDir)
                        Button(L("浏览…", "Browse…")) {
                            if let d = Shell.chooseFolder(title: L("选择检出保存的父目录", "Choose Parent Folder"), start: parentDir.isEmpty ? nil : parentDir) {
                                parentDir = d
                            }
                        }
                    }
                }
                GridRow {
                    Text(L("文件夹名：", "Folder Name:")).foregroundStyle(.secondary)
                    TextField(L("自动根据 URL 填充", "Auto-filled from URL"), text: $folderName)
                }
                GridRow {
                    Text(L("完整路径：", "Full Path:")).foregroundStyle(.secondary)
                    Text(fullDest.isEmpty ? "—" : fullDest)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                GridRow {
                    Text(L("检出版本：", "Revision:")).foregroundStyle(.secondary)
                    HStack {
                        Picker("", selection: $useHead) {
                            Text(L("最新版本 (HEAD)", "HEAD")).tag(true)
                            Text(L("指定版本", "Specific")).tag(false)
                        }
                        .pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
                        if !useHead {
                            TextField(L("版本号", "Rev"), text: $revisionStr).frame(width: 80)
                        }
                    }
                }
                GridRow {
                    Text(L("检出深度：", "Checkout Depth:")).foregroundStyle(.secondary)
                    Picker("", selection: $depth) {
                        ForEach(Depth.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().frame(width: 240)
                }
            }

            HStack(spacing: 16) {
                Toggle(L("忽略外部引用 (--ignore-externals)", "Omit externals (--ignore-externals)"), isOn: $ignoreExternals)
                Toggle(L("检出后添加到工作副本列表", "Add to sidebar after checkout"), isOn: $addToSidebar)
            }
            .toggleStyle(.checkbox)

            HStack {
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("开始检出", "Checkout")) { startCheckout() }
                    .buttonStyle(.borderedProminent)
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty || fullDest.isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 580)
        .onAppear {
            if parentDir.isEmpty { parentDir = NSHomeDirectory() }
            if !url.isEmpty { folderName = suggestFolderName(from: url) }
        }
    }

    private func suggestFolderName(from u: String) -> String {
        let trimmed = u.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("://") else { return "" }
        let last = trimmed.lastURLComponent
        if ["trunk", "branches", "tags"].contains(last.lowercased()) {
            let parent = trimmed.urlParent.lastURLComponent
            if !parent.isEmpty && !parent.contains("://") { return "\(parent)-\(last)" }
        }
        return last
    }

    private func startCheckout() {
        let targetURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let dest = fullDest
        let rev: Revision = useHead ? .head : (Int(revisionStr.trimmingCharacters(in: .whitespaces)).map { .number($0) } ?? .head)
        let d = depth, ign = ignoreExternals, add = addToSidebar
        dismiss()
        Task {
            let ok = await ops.perform(L("检出 \(targetURL.lastURLComponent)", "Checkout \(targetURL.lastURLComponent)")) { c, h, out in
                try await c.checkout(url: targetURL, to: dest, revision: rev, depth: d, ignoreExternals: ign, handle: h, onLine: out)
                return L10n.t("已检出到 \(dest)", "Checked out to \(dest)")
            }
            if ok {
                model.noteURL(targetURL)
                if add { _ = try? await model.addWorkingCopy(path: dest) }
            }
        }
    }
}

// MARK: - 更新到指定版本 (Update to Revision)

private struct UpdateToSheet: View {
    let wc: WorkingCopyModel
    @Environment(OperationController.self) private var ops
    @Environment(\.dismiss) private var dismiss

    @State private var useHead = true
    @State private var revText = ""
    @State private var changeDepth = false
    @State private var depth: Depth = .infinity
    @State private var setDepthSticky = false
    @State private var ignoreExternals = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("更新到版本 — \(wc.ref.name)", "Update to Revision — \(wc.ref.name)")).font(.headline)
            HStack {
                Picker("", selection: $useHead) {
                    Text(L("HEAD (最新)", "HEAD")).tag(true)
                    Text(L("指定版本号", "Revision")).tag(false)
                }.pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
                if !useHead {
                    TextField(L("如 125", "e.g. 125"), text: $revText).frame(width: 90)
                }
            }
            Toggle(L("指定更新深度", "Specify update depth"), isOn: $changeDepth)
            if changeDepth {
                HStack {
                    Picker(L("深度", "Depth"), selection: $depth) {
                        ForEach(Depth.allCases) { Text($0.label).tag($0) }
                    }.frame(width: 240)
                    Toggle(L("永久保持该深度 (--set-depth)", "Make depth sticky (--set-depth)"), isOn: $setDepthSticky)
                }
            }
            Toggle(L("忽略外部引用 (--ignore-externals)", "Omit externals (--ignore-externals)"), isOn: $ignoreExternals)
            HStack {
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("更新", "Update")) {
                    let rev: Revision = useHead ? .head : (Int(revText.trimmingCharacters(in: .whitespaces)).map { .number($0) } ?? .head)
                    let path = wc.path, auth = wc.authURL
                    let d = changeDepth ? depth : nil
                    let sticky = setDepthSticky, ign = ignoreExternals
                    dismiss()
                    Task {
                        await ops.perform(L("更新到 \(rev.arg)", "Update to \(rev.arg)")) { c, h, out in
                            let r = try await c.update([path], revision: rev, depth: d, setDepth: sticky, ignoreExternals: ign, authURL: auth, handle: h, onLine: out)
                            return r.map { L10n.t("已更新到 r\($0)", "Updated to r\($0)") }
                        }
                    }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(!useHead && Int(revText.trimmingCharacters(in: .whitespaces)) == nil)
            }
        }
        .padding(18).frame(width: 490)
    }
}

// MARK: - 创建分支 / 标签 (Branch / Tag)

private struct BranchTagSheet: View {
    let wc: WorkingCopyModel
    @Environment(AppModel.self) private var model
    @Environment(OperationController.self) private var ops
    @Environment(\.dismiss) private var dismiss

    enum SourceMode: String, CaseIterable {
        case head, rev, working
        @MainActor var title: String {
            switch self {
            case .head: return L("仓库最新 (HEAD)", "HEAD in repository")
            case .rev: return L("指定版本", "Specific revision")
            case .working: return L("当前工作副本（含本地改动）", "Working copy (with local changes)")
            }
        }
    }

    @State private var sourceMode: SourceMode = .head
    @State private var revText = ""
    @State private var destURL = ""
    @State private var message = ""
    @State private var switchAfter = false

    private var rootURL: String { wc.info?.rootURL ?? "" }
    private var currentURL: String { wc.info?.url ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("创建分支 / 标签 (Copy)", "Create Branch / Tag (Copy)")).font(.headline)
            Text(L("来源：\(currentURL)", "From: \(currentURL)")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)

            Picker(L("复制来源", "Copy From"), selection: $sourceMode) {
                ForEach(SourceMode.allCases, id: \.self) { Text($0.title) }
            }
            if sourceMode == .rev {
                HStack {
                    Text(L("版本号：", "Revision:"))
                    TextField(L("如 100", "e.g. 100"), text: $revText).frame(width: 90)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L("目标 URL：", "Destination URL:")).font(.callout)
                    Spacer()
                    if !rootURL.isEmpty {
                        Button(L("填入 /branches/", "Use /branches/")) { destURL = rootURL.appendingURLPath("branches/") }.controlSize(.mini)
                        Button(L("填入 /tags/", "Use /tags/")) { destURL = rootURL.appendingURLPath("tags/") }.controlSize(.mini)
                    }
                }
                TextField(L("目标仓库 URL", "Destination repository URL"), text: $destURL)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L("提交说明：", "Log Message:")).font(.callout)
                TextField(L("例如：创建 v1.2 分支", "e.g. Create v1.2 branch"), text: $message)
            }

            Toggle(L("创建成功后将当前工作副本切换到新分支", "Switch working copy to new branch/tag after creation"), isOn: $switchAfter).toggleStyle(.checkbox)

            HStack {
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("创建", "Create")) { run() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(destURL.trimmingCharacters(in: .whitespaces).isEmpty || destURL == currentURL)
            }
        }
        .padding(18).frame(width: 560)
        .onAppear {
            if let r = wc.info?.revision { revText = String(r) }
            destURL = rootURL.isEmpty ? currentURL : rootURL.appendingURLPath("branches/")
        }
    }

    private func run() {
        let dest = destURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let msg = message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Create branch/tag \(dest.lastURLComponent)" : message
        let src: String = sourceMode == .working ? wc.path : currentURL
        let rev: Revision? = {
            switch sourceMode {
            case .head: return .head
            case .rev: return Int(revText.trimmingCharacters(in: .whitespaces)).map { .number($0) }
            case .working: return nil
            }
        }()
        let path = wc.path, doSwitch = switchAfter
        dismiss()
        Task {
            let ok = await ops.perform(L("创建 \(dest.lastURLComponent)", "Create \(dest.lastURLComponent)")) { c, h, out in
                let r = try await c.copy(from: src, revision: rev, to: dest, message: msg, authURL: dest, onLine: out)
                if doSwitch {
                    out(L10n.t("正在切换工作副本到 \(dest)…", "Switching working copy to \(dest)..."), false)
                    try await c.switchTo(dest, path: path, revision: .head, handle: h, onLine: out)
                }
                return r.map { L10n.t("已提交为 r\($0)", "Committed revision r\($0)") }
            }
            if ok { model.noteURL(dest) }
        }
    }
}

// MARK: - 切换分支 (Switch)

private struct SwitchSheet: View {
    let wc: WorkingCopyModel
    @Environment(AppModel.self) private var model
    @Environment(OperationController.self) private var ops
    @Environment(\.dismiss) private var dismiss

    @State private var toURL = ""
    @State private var useHead = true
    @State private var revText = ""
    @State private var ignoreAncestry = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("切换分支 (SVN Switch)", "SVN Switch")).font(.headline)
            Text(L("当前 URL：\(wc.info?.url ?? "")", "Current URL: \(wc.info?.url ?? "")"))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)

            HStack(spacing: 4) {
                TextField(L("目标分支 URL", "Target branch URL"), text: $toURL)
                if !model.recentURLs.isEmpty {
                    Menu {
                        ForEach(model.recentURLs.prefix(15), id: \.self) { u in
                            Button(u) { toURL = u }
                        }
                    } label: { Image(systemName: "clock") }
                    .menuStyle(.borderlessButton).frame(width: 24)
                }
            }

            HStack {
                Picker("", selection: $useHead) {
                    Text("HEAD").tag(true)
                    Text(L("指定版本", "Revision")).tag(false)
                }.pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
                if !useHead { TextField(L("版本号", "Rev"), text: $revText).frame(width: 80) }
            }

            Toggle(L("忽略祖先关系 (--ignore-ancestry)", "Ignore ancestry (--ignore-ancestry)"), isOn: $ignoreAncestry).toggleStyle(.checkbox)

            HStack {
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("切换", "Switch")) {
                    let target = toURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    let rev: Revision = useHead ? .head : (Int(revText.trimmingCharacters(in: .whitespaces)).map { .number($0) } ?? .head)
                    let path = wc.path, ign = ignoreAncestry
                    dismiss()
                    Task {
                        let ok = await ops.perform(L("切换到 \(target.lastURLComponent)", "Switch to \(target.lastURLComponent)")) { c, h, out in
                            try await c.switchTo(target, path: path, revision: rev, ignoreAncestry: ign, handle: h, onLine: out)
                            return L10n.t("已切换", "Switched")
                        }
                        if ok { model.noteURL(target) }
                    }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(toURL.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18).frame(width: 560)
        .onAppear { toURL = wc.info?.url ?? "" }
    }
}

// MARK: - 合并 (Merge，含可合并版本查询 + Dry-Run 预演)

private struct MergeSheet: View {
    let wc: WorkingCopyModel
    @Environment(AppModel.self) private var model
    @Environment(OperationController.self) private var ops
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable {
        case all, cherry, range
        @MainActor var title: String {
            switch self {
            case .all: return L("同步全部可合并版本", "Sync All Eligible")
            case .cherry: return L("挑选指定版本 (-c)", "Cherry-pick (-c)")
            case .range: return L("版本区间 (-r)", "Range (-r)")
            }
        }
    }

    @State private var sourceURL = ""
    @State private var mode: Mode = .all
    @State private var revsInput = ""
    @State private var fromRev = ""
    @State private var toRev = ""
    @State private var recordOnly = false
    @State private var ignoreAncestry = false
    @State private var eligible: [Int] = []
    @State private var pickedEligible: Set<Int> = []
    @State private var loadingEligible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("合并 (SVN Merge) — 到 \(wc.ref.name)", "SVN Merge — into \(wc.ref.name)")).font(.headline)
            Text(L("当前工作副本：\(wc.info?.url ?? wc.path)", "Target working copy: \(wc.info?.url ?? wc.path)"))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)

            HStack(spacing: 4) {
                Text(L("来源 URL：", "Source URL:"))
                TextField(L("要合入的源分支 URL（如 /trunk）", "Source branch URL (e.g. /trunk)"), text: $sourceURL)
                if !model.recentURLs.isEmpty {
                    Menu {
                        ForEach(model.recentURLs.prefix(15), id: \.self) { u in
                            Button(u) { sourceURL = u }
                        }
                    } label: { Image(systemName: "clock") }
                    .menuStyle(.borderlessButton).frame(width: 24)
                }
            }

            Picker(L("合并方式", "Merge Mode"), selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.segmented)

            switch mode {
            case .all:
                Text(L("将自动合并源分支上尚未合入当前工作副本的所有版本（等同 svn merge <URL>）。",
                       "Automatically merges all eligible revisions from the source branch (equivalent to `svn merge <URL>`)."))
                    .font(.caption).foregroundStyle(.secondary)
            case .cherry:
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField(L("版本号列表，如 102,105 或 -102 表示反向撤销", "Revisions, e.g. 102,105 or -102 to reverse-merge"), text: $revsInput)
                        Button(L("查询可合并版本", "Find Eligible")) { Task { await loadEligible() } }
                            .disabled(sourceURL.trimmingCharacters(in: .whitespaces).isEmpty || loadingEligible)
                        if loadingEligible { ProgressView().controlSize(.small) }
                    }
                    if !eligible.isEmpty {
                        Text(L("可合并版本（点击勾选自动填入）：", "Eligible revisions (click to select):")).font(.caption).foregroundStyle(.secondary)
                        ScrollView(.horizontal) {
                            HStack(spacing: 6) {
                                ForEach(eligible, id: \.self) { r in
                                    let on = pickedEligible.contains(r)
                                    Button("r\(r)") {
                                        if on { pickedEligible.remove(r) } else { pickedEligible.insert(r) }
                                        revsInput = pickedEligible.sorted().map(String.init).joined(separator: ",")
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(on ? .accentColor : .secondary)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            case .range:
                HStack {
                    Text(L("从 r", "From r"))
                    TextField(L("起始", "Start"), text: $fromRev).frame(width: 80)
                    Text(L("到 r", "to r"))
                    TextField(L("结束", "End"), text: $toRev).frame(width: 80)
                }
            }

            HStack(spacing: 16) {
                Toggle(L("仅记录合并信息 (--record-only)", "Record only (--record-only)"), isOn: $recordOnly)
                Toggle(L("忽略祖先关系 (--ignore-ancestry)", "Ignore ancestry (--ignore-ancestry)"), isOn: $ignoreAncestry)
            }
            .toggleStyle(.checkbox)

            HStack {
                Button(L("预演 (Dry-Run)", "Test Merge (Dry-Run)")) { run(dryRun: true) }
                    .disabled(!canRun)
                    .help(L("只模拟合并并显示将会修改/冲突哪些文件，不真正改动本地文件",
                            "Simulate the merge and preview changes/conflicts without modifying local files"))
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("执行合并", "Merge")) { run(dryRun: false) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!canRun)
            }
        }
        .padding(18).frame(width: 600)
        .onAppear {
            if let root = wc.info?.rootURL, !root.isEmpty {
                let trunk = root.appendingURLPath("trunk")
                sourceURL = (wc.info?.url == trunk) ? root.appendingURLPath("branches/") : trunk
            }
        }
    }

    private var parsedRange: SVNClient.MergeRange? {
        switch mode {
        case .all: return .all
        case .cherry:
            let nums = revsInput.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "rR"))) }
            return nums.isEmpty ? nil : .changes(nums)
        case .range:
            guard let a = Int(fromRev.trimmingCharacters(in: .whitespaces)),
                  let b = Int(toRev.trimmingCharacters(in: .whitespaces)) else { return nil }
            return .range(from: a, to: b)
        }
    }

    private var canRun: Bool {
        !sourceURL.trimmingCharacters(in: .whitespaces).isEmpty && parsedRange != nil
    }

    private func loadEligible() async {
        loadingEligible = true
        defer { loadingEligible = false }
        if let revs = await ops.fetch({ try await $0.mergeinfoEligible(source: sourceURL.trimmingCharacters(in: .whitespaces), target: wc.path) }) {
            eligible = revs
        }
    }

    private func run(dryRun: Bool) {
        guard let range = parsedRange else { return }
        let src = sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = wc.path, rec = recordOnly, ign = ignoreAncestry
        if !dryRun { dismiss() }
        Task {
            await ops.perform(dryRun ? L("合并预演 (Dry-Run)", "Test Merge (Dry-Run)") : L("合并自 \(src.lastURLComponent)", "Merge from \(src.lastURLComponent)")) { c, h, out in
                try await c.merge(source: src, into: path, range: range, dryRun: dryRun, recordOnly: rec, ignoreAncestry: ign, handle: h, onLine: out)
                return dryRun
                    ? L10n.t("预演结束（未改动工作副本）", "Dry-run finished (working copy unchanged)")
                    : L10n.t("合并完成，请检查改动并解决冲突后提交", "Merge completed. Review changes and resolve any conflicts before committing.")
            }
        }
    }
}

// MARK: - 清理 (Cleanup)

private struct CleanupSheet: View {
    let wc: WorkingCopyModel
    @Environment(OperationController.self) private var ops
    @Environment(\.dismiss) private var dismiss

    @State private var removeUnversioned = false
    @State private var removeIgnored = false
    @State private var includeExternals = false
    @State private var vacuumPristines = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("清理工作副本 (SVN Cleanup)", "SVN Cleanup")).font(.headline)
            Text(wc.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)

            VStack(alignment: .leading, spacing: 8) {
                Label(L("修复中断操作残留的工作副本锁（默认执行）", "Clean up working copy status and release locks (always enabled)"),
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green).font(.callout)
                Toggle(L("压缩清理 .svn/pristine 缓存（释放磁盘空间）", "Vacuum .svn/pristine cache (reclaim disk space)"), isOn: $vacuumPristines)
                Toggle(L("同时清理外部引用目录 (--include-externals)", "Include externals (--include-externals)"), isOn: $includeExternals)
                Divider()
                Toggle(L("删除所有未版本化文件 (--remove-unversioned)", "Delete all unversioned files (--remove-unversioned)"), isOn: $removeUnversioned)
                    .foregroundStyle(removeUnversioned ? .red : .primary)
                Toggle(L("删除所有已忽略文件 (--remove-ignored)", "Delete all ignored files (--remove-ignored)"), isOn: $removeIgnored)
                    .foregroundStyle(removeIgnored ? .red : .primary)
            }
            .toggleStyle(.checkbox)

            if removeUnversioned || removeIgnored {
                Text(L("警告：勾选删除选项将直接永久删除对应本地文件（不进废纸篓），请确认无重要文件。",
                       "Warning: Selected delete options permanently erase matching local files (bypassing Trash)."))
                    .font(.caption).foregroundStyle(.orange)
            }

            HStack {
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("开始清理", "Run Cleanup")) {
                    let path = wc.path
                    let ru = removeUnversioned, ri = removeIgnored, ie = includeExternals, vp = vacuumPristines
                    dismiss()
                    Task {
                        await ops.perform(L("清理 \(wc.ref.name)", "Cleanup \(wc.ref.name)")) { c, _, out in
                            out(L10n.t("正在执行 svn cleanup…", "Running svn cleanup..."), false)
                            try await c.cleanup(path, removeUnversioned: ru, removeIgnored: ri, includeExternals: ie, vacuumPristines: vp)
                            return L10n.t("清理完成", "Cleanup finished")
                        }
                    }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18).frame(width: 520)
    }
}

// MARK: - 重定位仓库地址 (Relocate)

private struct RelocateSheet: View {
    let wc: WorkingCopyModel
    @Environment(OperationController.self) private var ops
    @Environment(\.dismiss) private var dismiss

    @State private var fromPrefix = ""
    @State private var toPrefix = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("重定位仓库地址 (SVN Relocate)", "SVN Relocate")).font(.headline)
            Text(L("仅用于 SVN 服务器更换 IP、域名或协议（如 http → https），且指向同一个仓库 UUID。切换分支请用「Switch」。",
                   "Use only when the SVN server changed IP, hostname, or scheme (e.g. http → https) for the same repository UUID. Use Switch to change branches."))
                .font(.caption).foregroundStyle(.secondary)

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text(L("原地址前缀：", "From URL:")).foregroundStyle(.secondary)
                    TextField(L("旧仓库根 URL", "Old repository root URL"), text: $fromPrefix)
                }
                GridRow {
                    Text(L("新地址前缀：", "To URL:")).foregroundStyle(.secondary)
                    TextField(L("新仓库根 URL", "New repository root URL"), text: $toPrefix)
                }
            }

            HStack {
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("执行重定位", "Relocate")) {
                    let oldP = fromPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
                    let newP = toPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
                    let path = wc.path
                    dismiss()
                    Task {
                        await ops.perform(L("重定位 \(wc.ref.name)", "Relocate \(wc.ref.name)")) { c, h, out in
                            try await c.relocate(from: oldP, to: newP, path: path, handle: h, onLine: out)
                            return L10n.t("仓库地址已重定位", "Repository relocated")
                        }
                    }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(fromPrefix.isEmpty || toPrefix.isEmpty || fromPrefix == toPrefix)
            }
        }
        .padding(18).frame(width: 560)
        .onAppear {
            fromPrefix = wc.info?.rootURL ?? wc.info?.url ?? ""
            toPrefix = fromPrefix
        }
    }
}

// MARK: - 属性编辑 (svn:ignore / svn:externals)

private struct PropertiesSheet: View {
    let wc: WorkingCopyModel
    @Environment(OperationController.self) private var ops
    @Environment(\.dismiss) private var dismiss

    @State private var propName = "svn:ignore"
    @State private var value = ""
    @State private var loading = false

    private let presets = ["svn:ignore", "svn:externals", "svn:global-ignores"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("工作副本根目录属性 — \(wc.ref.name)", "Working Copy Root Properties — \(wc.ref.name)")).font(.headline)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
            }
            Picker(L("属性名", "Property"), selection: $propName) {
                ForEach(presets, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: propName) { _, _ in Task { await load() } }

            TextEditor(text: $value)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                .frame(minHeight: 200)

            HStack {
                Text(L("修改属性后需提交才会同步到远程仓库。", "Property edits must be committed to take effect remotely.")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("保存属性", "Save Property")) {
                    let name = propName, val = value, path = wc.path
                    Task {
                        if await ops.quick({ try await $0.propset(name, value: val, path: path) }) {
                            AppModel.shared.bumpRefresh()
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18).frame(width: 560, height: 360)
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        if let v = await ops.fetch({ try await $0.propget(propName, path: wc.path) }) {
            value = v
        }
    }
}

// MARK: - 冲突可视化解决对话框

struct ConflictSheet: View {
    let wc: WorkingCopyModel
    let entry: StatusEntry
    @Environment(AppModel.self) private var model
    @Environment(OperationController.self) private var ops
    @Environment(\.dismiss) private var dismiss

    enum CompareMode: String, CaseIterable {
        case mineVsTheirs, baseVsMine, baseVsTheirs, working
        @MainActor var title: String {
            switch self {
            case .mineVsTheirs: return L("我的 vs 他人", "Mine vs Theirs")
            case .baseVsMine: return L("基础 vs 我的", "Base vs Mine")
            case .baseVsTheirs: return L("基础 vs 他人", "Base vs Theirs")
            case .working: return L("当前冲突文件（含标记）", "Working File (with markers)")
            }
        }
    }

    @State private var files: ConflictFiles?
    @State private var compareMode: CompareMode = .mineVsTheirs
    @State private var workingText = ""

    private var diffReq: DiffRequest? {
        guard let f = files else { return nil }
        switch compareMode {
        case .mineVsTheirs:
            guard let m = f.mine, let t = f.theirs else { return nil }
            return .files(left: m, leftTitle: L("我的版本 (.mine)", "Mine (.mine)"), right: t, rightTitle: L("他人版本 (theirs)", "Theirs"))
        case .baseVsMine:
            guard let b = f.base, let m = f.mine else { return nil }
            return .files(left: b, leftTitle: L("共同基础 (base)", "Base"), right: m, rightTitle: L("我的版本 (.mine)", "Mine (.mine)"))
        case .baseVsTheirs:
            guard let b = f.base, let t = f.theirs else { return nil }
            return .files(left: b, leftTitle: L("共同基础 (base)", "Base"), right: t, rightTitle: L("他人版本 (theirs)", "Theirs"))
        case .working:
            return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.title2)
                VStack(alignment: .leading) {
                    Text(L("解决冲突 — \(entry.relativePath)", "Resolve Conflict — \(entry.relativePath)")).font(.headline)
                    Text(entry.treeConflicted
                         ? L("树冲突（目录结构或删除/移动冲突）", "Tree conflict (directory structure or delete/move conflict)")
                         : L("文本内容冲突", "Text content conflict"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("用外部编辑器打开手动编辑", "Open in External Editor")) { Shell.open(entry.path) }
            }

            if !entry.treeConflicted {
                Picker("", selection: $compareMode) {
                    ForEach(CompareMode.allCases, id: \.self) { Text($0.title) }
                }
                .pickerStyle(.segmented)

                if compareMode == .working {
                    ScrollView {
                        Text(workingText)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                } else {
                    DiffView(request: diffReq)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                }
            } else {
                Text(L("树冲突通常由一方修改、另一方删除/移动同一路径引起。检查本地文件是否符合预期后，点击「标记为已解决」即可。",
                       "Tree conflicts occur when one side modifies while the other deletes or moves a path. Inspect the local files and click \"Mark Resolved\" when ready."))
                    .padding()
                    .frame(maxWidth: .infinity, minHeight: 160)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            }

            HStack(spacing: 8) {
                Button(L("使用我的版本", "Use Mine")) { resolve(.mineFull) }
                    .disabled(entry.treeConflicted)
                Button(L("使用他人版本", "Use Theirs")) { resolve(.theirsFull) }
                    .disabled(entry.treeConflicted)
                Button(L("还原到基础版本", "Use Base")) { resolve(.base) }
                    .disabled(entry.treeConflicted)
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("标记为已解决 (使用当前文件)", "Mark Resolved (Working)")) { resolve(.working) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(minWidth: 840, minHeight: 560)
        .task {
            if let info = await ops.fetch({ try await $0.info(entry.path) }) {
                files = info.conflictFiles
            }
            if let data = try? Data(contentsOf: URL(fileURLWithPath: entry.path)) {
                workingText = TextDecoding.decode(data).text
            }
        }
    }

    private func resolve(_ choice: ConflictChoice) {
        Task {
            if await ops.quick({ try await $0.resolve([entry.path], accept: choice) }) {
                await wc.reload(ops)
                dismiss()
            }
        }
    }
}
