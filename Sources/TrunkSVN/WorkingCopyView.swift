import AppKit
import Observation
import SVNKit
import SwiftUI

/// 工作副本中按自定义变更列表名称划分的分组快照
struct WCChangelistGroup: Identifiable, Hashable {
    let name: String
    let entries: [StatusEntry]
    var id: String { name }
    var groupKey: String { "cl:\(name)" }
}

/// 单个工作副本的状态
@MainActor @Observable
final class WorkingCopyModel {
    let ref: WorkingCopyRef
    var info: InfoEntry?
    var entries: [StatusEntry] = []
    var checked: Set<String> = [] {
        didSet { recomputeCheckedCount() }
    }
    var selection: Set<String> = []
    var checkedCommittableCount: Int = 0
    var loading = false
    var loadError: String?
    var checkRemote = false {
        didSet { if oldValue != checkRemote { rebuildDerived() } }
    }
    var showIgnored = false
    var filter = "" {
        didSet { if oldValue != filter { rebuildDerived() } }
    }
    var message = ""
    var keepLocks = false
    var lastLoaded: Date?

    // MARK: - 派生状态缓存契约
    // 以下派生字段仅由 `rebuildDerived()` 统一维护，确保点击选中（selection）、勾选（checked）与输入提交说明（message）
    // 绝不触发列表重滤、分组重组或目录树重建。
    // 依赖输入源（任一变化时必须调用 `rebuildDerived()`，否则 UI 会显示过期快照）：
    //   1. `entries`（由 `reload()` 更新）
    //   2. `filter` / `checkRemote`（本类 `didSet` 自动触发）
    //   3. `AppModel.shared.showUnversioned`（由 `AppModel.showUnversioned.didSet` 广播通知所有缓存实例）
    // `rebuildDerived()` 同时递增 `derivedVersion` 使 `treeCache` 失效，并重新计算 `checkedCommittableCount`。
    var visibleEntries: [StatusEntry] = []
    var regularEntries: [StatusEntry] = []
    var defaultEntries: [StatusEntry] = []
    var customChangelistGroups: [WCChangelistGroup] = []
    var allCustomChangelistNames: [String] = []
    var ignoredOnCommitEntries: [StatusEntry] = []
    var conflictedCount: Int = 0

    @ObservationIgnored private var entryByPath: [String: StatusEntry] = [:]
    @ObservationIgnored private var derivedVersion: Int = 0
    @ObservationIgnored private var treeCache: [String: (version: Int, collapsed: Set<String>, items: [ChangeTreeItem])] = [:]
    @ObservationIgnored var lastRefreshToken: Int = -1

    init(ref: WorkingCopyRef) { self.ref = ref }

    var path: String { ref.path }
    var authURL: String? { info?.url }

    func entry(for path: String) -> StatusEntry? { entryByPath[path] }

    private func recomputeCheckedCount() {
        var count = 0
        for p in checked {
            if let e = entryByPath[p], e.effective != .normal {
                count += 1
            }
        }
        if checkedCommittableCount != count {
            checkedCommittableCount = count
        }
    }

    /// 缓存压缩目录树构建结果：点击选中行、勾选复选框或输入提交说明时 O(1) 命中缓存，零重复构树与排序
    func cachedTreeItems(for entries: [StatusEntry], groupKey: String, collapsedDirs: Set<String>) -> [ChangeTreeItem] {
        if let hit = treeCache[groupKey], hit.version == derivedVersion, hit.collapsed == collapsedDirs {
            return hit.items
        }
        let built = ChangeTreeBuilder.build(from: entries, collapsedDirs: collapsedDirs)
        treeCache[groupKey] = (derivedVersion, collapsedDirs, built)
        return built
    }

    var selectedEntries: [StatusEntry] {
        selection.compactMap { entryByPath[$0] }
    }

    func rebuildDerived() {
        let showUnv = AppModel.shared.showUnversioned
        let q = filter
        let includeRemote = checkRemote

        var visible: [StatusEntry] = []
        var regular: [StatusEntry] = []
        var defaults: [StatusEntry] = []
        var ignored: [StatusEntry] = []
        var customMap: [String: [StatusEntry]] = [:]
        var allCustomNames = Set<String>()
        var conflicts = 0

        visible.reserveCapacity(entries.count)
        for e in entries {
            if e.isConflicted { conflicts += 1 }
            if let cl = e.changelist, !cl.isEmpty, !e.isIgnoredOnCommit {
                allCustomNames.insert(cl)
            }
            if e.relativePath == "." && e.effective == .normal && !e.hasIncoming && !e.lockToken { continue }
            if !showUnv && e.item == .unversioned { continue }
            if !includeRemote && (e.effective == .normal || e.effective == .none) && !e.lockToken { continue }
            if !q.isEmpty && !e.relativePath.localizedCaseInsensitiveContains(q) { continue }

            visible.append(e)
            if e.isIgnoredOnCommit {
                ignored.append(e)
            } else {
                regular.append(e)
                if let cl = e.changelist, !cl.isEmpty {
                    customMap[cl, default: []].append(e)
                } else {
                    defaults.append(e)
                }
            }
        }

        visibleEntries = visible
        regularEntries = regular
        defaultEntries = defaults
        ignoredOnCommitEntries = ignored
        customChangelistGroups = customMap.keys
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { WCChangelistGroup(name: $0, entries: customMap[$0] ?? []) }
        allCustomChangelistNames = allCustomNames
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        conflictedCount = conflicts
        derivedVersion &+= 1
        treeCache.removeAll(keepingCapacity: true)
        recomputeCheckedCount()
    }

    func reload(_ ops: OperationController, forceInfo: Bool = true) async {
        loading = true
        defer { loading = false }
        let c = AppModel.shared.client
        let wcPath = path
        let wantRemote = checkRemote
        let wantIgnored = showIgnored
        let existingInfo = info
        let needInfo = forceInfo || existingInfo == nil || wantRemote

        do {
            // 在后台线程并发执行 info + status 及排序，彻底避免阻塞主线程
            let (fetchedInfo, sortedEntries): (InfoEntry?, [StatusEntry]) = try await Task.detached(priority: .userInitiated) {
                let resolvedInfo: InfoEntry?
                let st: [StatusEntry]
                if wantRemote {
                    let i = try await c.info(wcPath)
                    resolvedInfo = i
                    st = try await c.status(wcPath, showUpdates: true, noIgnore: wantIgnored, authURL: i.url)
                } else if needInfo {
                    async let iTask = c.info(wcPath)
                    async let sTask = c.status(wcPath, showUpdates: false, noIgnore: wantIgnored, authURL: nil)
                    resolvedInfo = try await iTask
                    st = try await sTask
                } else {
                    resolvedInfo = existingInfo
                    st = try await c.status(wcPath, showUpdates: false, noIgnore: wantIgnored, authURL: nil)
                }
                let sorted = st.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
                return (resolvedInfo, sorted)
            }.value

            if let fetchedInfo { self.info = fetchedInfo }
            let previous = Set(entries.map(\.path))
            let prevIgnoredOnCommit = Set(entries.filter(\.isIgnoredOnCommit).map(\.path))
            entries = sortedEntries
            entryByPath = Dictionary(sortedEntries.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })

            // 新出现的条目按默认规则勾选（未版本化与 ignore-on-commit 默认不勾）；本地汇总后一次性写回，避免循环内重复触发 didSet
            let current = Set(sortedEntries.map(\.path))
            var nextChecked = checked.intersection(current)
            for e in sortedEntries where !previous.contains(e.path) && e.effective.isCommittable && !e.isIgnoredOnCommit {
                nextChecked.insert(e.path)
            }
            // 刚移入 ignore-on-commit 的条目自动取消勾选，避免误提交
            for e in sortedEntries where e.isIgnoredOnCommit && !prevIgnoredOnCommit.contains(e.path) {
                nextChecked.remove(e.path)
            }
            checked = nextChecked
            selection = selection.intersection(current)
            rebuildDerived()
            loadError = nil
            lastLoaded = Date()

            WorkspaceMonitor.shared.syncFromEntries(sortedEntries, for: ref.id, includeIncoming: wantRemote)
            if wantIgnored {
                // 已带 --no-ignore 获取完整条目时直接喂给 FinderBridge，省去一次重复的 svn status --no-ignore 子进程
                FinderBridge.shared.ingestEntries(sortedEntries, for: wcPath)
            } else {
                FinderBridge.shared.scheduleRefresh(for: wcPath, delayMs: 350)
            }

            // 后台低优先级预热前 5 个改动文件的 Diff 缓存，点击切换文件时 0ms 秒开
            let app = AppModel.shared
            let ignoreWS = UserDefaults.standard.bool(forKey: "diffIgnoreWhitespace")
            DiffCache.shared.prewarm(
                entries: regularEntries,
                client: c,
                language: app.language,
                ignoreWhitespace: ignoreWS,
                token: app.refreshToken,
                limit: 5
            )
        } catch SVNError.certificateFailed(let h, let m) {
            loadError = SVNError.certificateFailed(host: h, message: m).localizedDescription
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// 提交勾选的项：未版本化的先 add，丢失的先 delete，新加的目录带上子项
    func commit(_ ops: OperationController) async -> Bool {
        let msg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let picked = entries.filter { checked.contains($0.path) && $0.effective != .normal }
        guard !picked.isEmpty else { ops.errorMessage = L("没有勾选要提交的文件", "No files checked for commit"); return false }
        if msg.isEmpty && !AuthPrompter.confirm(L("提交说明为空", "Empty Commit Message"), L("确定不写提交说明直接提交吗？", "Commit without a log message?"), ok: L("仍然提交", "Commit Anyway")) { return false }
        let wcPath = path, auth = authURL
        let all = entries
        let keepLocks = self.keepLocks
        let ok = await ops.perform(L("提交到 \(info?.relativeURL ?? info?.url ?? "")", "Commit to \(info?.relativeURL ?? info?.url ?? "")")) { c, handle, out in
            let unversioned = picked.filter { $0.item == .unversioned }.map(\.path)
            if !unversioned.isEmpty {
                out(L10n.t("添加 \(unversioned.count) 个未版本化项…", "Adding \(unversioned.count) unversioned item(s)..."), false)
                try await c.add(unversioned, depth: .infinity)
            }
            let missing = picked.filter { $0.item == .missing }.map(\.path)
            if !missing.isEmpty {
                out(L10n.t("删除 \(missing.count) 个丢失项…", "Deleting \(missing.count) missing item(s)..."), false)
                try await c.delete(missing)
            }
            var targets = Set(picked.map(\.path))
            // 新增目录：把其下所有变更也纳入（因为用 --depth empty 提交）
            for e in picked where e.isDirectory && (e.item == .unversioned || e.item == .added || e.item == .replaced) {
                let sub = try await c.status(e.path)
                for s in sub where s.item != .unversioned && s.item != .ignored { targets.insert(s.path) }
            }
            // 勾了子项却没勾新增的父目录：自动补上父目录
            let byPath = Dictionary(all.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            for t in Array(targets) {
                var parent = (t as NSString).deletingLastPathComponent
                while parent.count > wcPath.count, let pe = byPath[parent] {
                    if pe.item == .added || pe.item == .unversioned { targets.insert(parent) }
                    parent = (parent as NSString).deletingLastPathComponent
                }
            }
            // 已删除目录下的子项无需单独列出
            let deletedDirs = picked.filter { $0.item == .deleted }.map { $0.path + "/" }
            let final = targets.filter { t in !deletedDirs.contains { t.hasPrefix($0) } }.sorted()
            let rev = try await c.commit(final, message: msg, keepLocks: keepLocks, authURL: auth, handle: handle, onLine: out)
            return rev.map { L10n.t("已提交为版本 r\($0)", "Committed revision r\($0)") }
        }
        if ok {
            AppModel.shared.noteMessage(msg)
            message = ""
        }
        await reload(ops)
        return ok
    }
}

struct WorkingCopyView: View {
    let ref: WorkingCopyRef
    @State private var tab: Tab = .changes
    @State private var sheet: WCSheet?
    @Environment(AppModel.self) private var model
    @Environment(OperationController.self) private var ops
    @Environment(\.openWindow) private var openWindow

    private var wc: WorkingCopyModel { model.workingCopyModel(for: ref) }

    enum Tab: String, CaseIterable {
        case changes, log
        @MainActor var title: String {
            switch self {
            case .changes: return L("变更", "Changes")
            case .log: return L("日志", "Log")
            }
        }
    }

    var body: some View {
        let wc = self.wc
        VStack(spacing: 0) {
            WCHeader(wc: wc, onOpenRadar: { sheet = .conflictRadar })
            Divider()
            switch tab {
            case .changes:
                ChangesView(wc: wc, sheet: $sheet)
            case .log:
                LogView(target: LogTarget(target: wc.path, title: ref.name, wcPath: wc.path), initialInfo: wc.info)
                    .id(model.refreshToken)
            }
        }
        .navigationTitle(ref.name)
        .navigationSubtitle((wc.info?.relativeURL ?? ref.path).removingPercentEncoding ?? (wc.info?.relativeURL ?? ref.path))
        .toolbar { toolbar }
        .task(id: "\(ref.id)-\(model.refreshToken)") {
            let modelToken = model.refreshToken
            let needsFull = wc.lastLoaded == nil || wc.lastRefreshToken != modelToken
            if needsFull {
                wc.lastRefreshToken = modelToken
                await wc.reload(ops, forceInfo: true)
            } else if Date().timeIntervalSince(wc.lastLoaded ?? .distantPast) > 4.0 {
                // 已命中持久化模型缓存：0ms 立即展示，超过 4 秒时后台静默增量刷新（跳过 info）
                await wc.reload(ops, forceInfo: false)
            }
            consumeFinderIntent()
            consumePendingRadar()
        }
        .onAppear { consumePendingRadar() }
        .onChange(of: model.pendingConflictRadarWCID) { _, _ in consumePendingRadar() }
        .onChange(of: FinderBridge.shared.pendingSheet) { _, _ in consumeFinderIntent() }
        .onChange(of: FinderBridge.shared.pendingSelect) { _, _ in consumeFinderIntent() }
        .sheet(item: $sheet) { s in
            WCSheetView(sheet: s, wc: wc)
        }
    }

    private func consumePendingRadar() {
        if model.pendingConflictRadarWCID == ref.id {
            sheet = .conflictRadar
            model.pendingConflictRadarWCID = nil
        }
    }

    private func consumeFinderIntent() {
        let bridge = FinderBridge.shared
        if let pending = bridge.pendingSheet, pending.wcID == ref.id {
            sheet = pending.sheet
            bridge.pendingSheet = nil
        }
        if let sel = bridge.pendingSelect, sel.wcID == ref.id {
            tab = .changes
            let matching = Set(wc.entries.filter { e in
                sel.paths.contains { p in e.path == p || e.path.hasPrefix(p + "/") }
            }.map(\.path))
            if !matching.isEmpty {
                wc.selection = matching.count == 1 ? matching : Set([matching.sorted().first!])
                if sel.openCommit {
                    wc.checked = matching
                }
            }
            bridge.pendingSelect = nil
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker(L("视图", "View"), selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.title) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if !model.isLiteMode {
                Button { sheet = .conflictRadar } label: {
                    Label(L("冲突雷达", "Conflict Radar"), systemImage: "antenna.radiowaves.left.and.right")
                }
                .help(L("更新前预览远程改动与预计冲突（冲突雷达）", "Pre-update preview & conflict radar"))
            }

            Button { Task { await WCActions.update(wc, ops: ops) } } label: {
                Label(L("更新", "Update"), systemImage: "arrow.down.circle")
            }
            .help(L("SVN 更新 (⌘U)", "SVN Update (⌘U)"))
            .keyboardShortcut("u", modifiers: .command)

            Button { tab = .changes } label: { Label(L("提交", "Commit"), systemImage: "arrow.up.circle") }
                .help(L("切换到提交视图", "Switch to Commit View"))

            Button { Task { await wc.reload(ops) } } label: { Label(L("刷新", "Refresh"), systemImage: "arrow.clockwise") }
                .keyboardShortcut("r", modifiers: .command)
                .help(L("刷新状态 (⌘R)", "Refresh Status (⌘R)"))

            Menu {
                if !model.isLiteMode {
                    Button(L("更新前预览（冲突雷达）…", "Pre-Update Preview (Conflict Radar)…")) { sheet = .conflictRadar }
                }
                Button(L("更新到版本…", "Update to Revision…")) { sheet = .updateTo }
                Button(L("显示日志（新窗口）", "Show Log (New Window)")) {
                    openWindow(value: LogTarget(target: wc.path, title: ref.name, wcPath: wc.path))
                }
                Button(L("仓库浏览器", "Repo Browser")) {
                    model.selection = .repoBrowser(wc.info?.url)
                }
                if !model.isLiteMode {
                    Divider()
                    Button(L("切换（Switch）…", "Switch…")) { sheet = .switchTo }
                    Button(L("合并（Merge）…", "Merge…")) { sheet = .merge }
                    Button(L("创建分支/标签…", "Branch / Tag…")) { sheet = .branchTag }
                }
                Divider()
                Button(L("清理（Cleanup）…", "Cleanup…")) { sheet = .cleanup }
                Button(L("属性（svn:ignore / externals）…", "Properties (svn:ignore / externals)…")) { sheet = .properties }
                Button(L("重定位仓库地址（Relocate）…", "Relocate…")) { sheet = .relocate }
                Button(L("导出…", "Export…")) { Task { await WCActions.export(wc, ops: ops) } }
                Divider()
                Button(L("在 Finder 中显示", "Reveal in Finder")) { Shell.revealInFinder(wc.path) }
                Button(L("在终端中打开", "Open in Terminal")) { Shell.openInTerminal(wc.path) }
                Button(L("复制仓库 URL", "Copy Repository URL")) { Shell.copy(wc.info?.url ?? "") }
            } label: {
                Label(L("更多", "More"), systemImage: "ellipsis.circle")
            }
        }
    }
}

struct WCHeader: View {
    let wc: WorkingCopyModel
    var onOpenRadar: (() -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(WorkspaceMonitor.self) private var monitor

    var body: some View {
        let incoming = monitor.summaries[wc.ref.id]?.incoming ?? 0
        HStack(spacing: 14) {
            Image(systemName: "folder.badge.gearshape").font(.title2).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text((wc.info?.url ?? "…").removingPercentEncoding ?? (wc.info?.url ?? "…"))
                    .font(.callout).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                Text(wc.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if !model.isLiteMode, incoming > 0, let onOpenRadar {
                Button(action: onOpenRadar) {
                    Label(L("↓\(incoming) 待更新 · 冲突雷达", "↓\(incoming) Incoming · Radar"),
                          systemImage: "antenna.radiowaves.left.and.right")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(.blue.opacity(0.16), in: Capsule())
                        .foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
                .help(L("点击在更新前预览远程改动并检测冲突", "Preview incoming remote updates and potential conflicts before updating"))
            }
            if let info = wc.info {
                stat(L("版本", "Revision"), "r\(info.revision.map(String.init) ?? "-")")
                stat(L("最后修改", "Last Changed"), "r\(info.lastChangedRevision.map(String.init) ?? "-") · \(info.lastChangedAuthor ?? "")")
            }
            if wc.conflictedCount > 0 {
                Label(L("\(wc.conflictedCount) 个冲突", "\(wc.conflictedCount) Conflict(s)"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).font(.callout)
            }
            if wc.loading { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout).monospacedDigit()
        }
    }
}

/// 状态图标（对应 TortoiseSVN 的图标覆盖层）
struct StatusBadge: View {
    let kind: StatusKind
    var compact = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: Self.icon(kind)).foregroundStyle(Self.color(kind))
            if !compact { Text(kind.label).foregroundStyle(Self.color(kind)) }
        }
    }

    static func icon(_ k: StatusKind) -> String {
        switch k {
        case .modified: return "pencil.circle.fill"
        case .added: return "plus.circle.fill"
        case .deleted: return "minus.circle.fill"
        case .replaced: return "arrow.triangle.2.circlepath.circle.fill"
        case .conflicted: return "exclamationmark.triangle.fill"
        case .unversioned: return "questionmark.circle"
        case .missing: return "exclamationmark.circle"
        case .ignored: return "eye.slash"
        case .obstructed, .incomplete: return "xmark.octagon"
        case .external: return "link.circle"
        case .merged: return "arrow.triangle.merge"
        case .normal, .none: return "checkmark.circle.fill"
        }
    }

    static func color(_ k: StatusKind) -> Color {
        switch k {
        case .modified: return .red
        case .added: return .blue
        case .deleted, .missing: return .red
        case .replaced: return .purple
        case .conflicted: return .orange
        case .unversioned, .ignored: return .secondary
        case .obstructed, .incomplete: return .red
        case .external: return .teal
        case .merged: return .green
        case .normal, .none: return .green
        }
    }
}

enum WCSheet: String, Identifiable {
    case updateTo, switchTo, merge, branchTag, cleanup, relocate, properties, conflictRadar
    var id: String { rawValue }
}

/// 工作副本级操作
@MainActor
enum WCActions {
    static func update(_ wc: WorkingCopyModel, paths: [String]? = nil, revision: Revision = .head, ops: OperationController) async {
        let targets = paths ?? [wc.path]
        let auth = wc.authURL
        let ok = await ops.perform(L("更新 \(wc.ref.name)", "Update \(wc.ref.name)")) { c, h, out in
            let rev = try await c.update(targets, revision: revision, authURL: auth, handle: h, onLine: out)
            return rev.map { L10n.t("已更新到 r\($0)", "Updated to r\($0)") }
        }
        if ok && paths == nil && revision == .head {
            WorkspaceMonitor.shared.clearIncoming(for: wc.ref.id)
        }
    }

    static func export(_ wc: WorkingCopyModel, ops: OperationController) async {
        guard let dir = Shell.chooseFolder(title: L("选择导出到的文件夹", "Choose Export Destination")) else { return }
        let dest = (dir as NSString).appendingPathComponent(wc.ref.name)
        let src = wc.path
        await ops.perform(L("导出到 \(dest)", "Export to \(dest)")) { c, h, out in
            try await c.export(src, to: dest, revision: nil, handle: h, onLine: out)
            return L10n.t("已导出", "Exported")
        }
    }
}
