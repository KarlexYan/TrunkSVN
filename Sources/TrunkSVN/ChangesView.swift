import AppKit
import SVNKit
import SwiftUI

/// 工作副本的「变更与提交」视图：左侧文件列表 + 提交说明，右侧左右 Diff
struct ChangesView: View {
    @Bindable var wc: WorkingCopyModel
    @Binding var sheet: WCSheet?
    @Environment(AppModel.self) private var model
    @Environment(OperationController.self) private var ops
    @Environment(\.openWindow) private var openWindow
    @State private var conflictEntry: StatusEntry?
    @State private var showIgnoreOnCommit = false
    @AppStorage("changesTreeMode") private var treeMode = false
    @State private var collapsedDirs: Set<String> = []

    private var regularEntries: [StatusEntry] {
        wc.visibleEntries.filter { !$0.isIgnoredOnCommit }
    }

    private var ignoredOnCommitEntries: [StatusEntry] {
        wc.visibleEntries.filter(\.isIgnoredOnCommit)
    }

    var body: some View {
        HSplitView {
            leftPane
                .frame(minWidth: 360, idealWidth: 440)
            WorkingCopyDiffPane(wc: wc)
                .frame(minWidth: 420)
        }
        .sheet(item: $conflictEntry) { entry in
            ConflictSheet(wc: wc, entry: entry)
        }
    }

    private var leftPane: some View {
        VSplitView {
            VStack(spacing: 0) {
                filterBar
                Divider()
                fileList
            }
            .frame(minHeight: 200)

            WorkingCopyCommitBox(wc: wc)
                .frame(minHeight: 150, idealHeight: 185, maxHeight: 320)
        }
    }

    private var filterBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L("过滤路径…", "Filter path…"), text: $wc.filter)
                        .textFieldStyle(.plain)
                    if !wc.filter.isEmpty {
                        Button { wc.filter = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))

                // 平铺列表 / 压缩目录树 视图切换
                HStack(spacing: 1) {
                    Button { treeMode = false } label: {
                        Image(systemName: "list.bullet")
                            .font(.caption)
                            .frame(width: 22, height: 20)
                            .background(!treeMode ? Color.accentColor.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 4))
                            .foregroundStyle(!treeMode ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L("平铺文件列表", "Flat File List"))

                    Button { treeMode = true } label: {
                        Image(systemName: "list.bullet.indent")
                            .font(.caption)
                            .frame(width: 22, height: 20)
                            .background(treeMode ? Color.accentColor.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 4))
                            .foregroundStyle(treeMode ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L("树形目录视图（自动压缩单链空目录，支持按文件夹批量勾选）", "Compact Directory Tree View (with folder checkboxes)"))
                }
                .padding(2)
                .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))

                Menu {
                    Button(L("全选可见项", "Check All Visible")) {
                        for e in regularEntries where e.effective != .normal { wc.checked.insert(e.path) }
                    }
                    Button(L("仅勾选已版本化改动", "Check Versioned Changes Only")) {
                        wc.checked = Set(wc.entries.filter { $0.effective.isCommittable && !$0.isIgnoredOnCommit }.map(\.path))
                    }
                    Button(L("全部取消勾选", "Uncheck All")) { wc.checked.removeAll() }
                    if treeMode {
                        Divider()
                        Button(L("展开所有目录", "Expand All Folders")) { collapsedDirs.removeAll() }
                        Button(L("折叠所有目录", "Collapse All Folders")) {
                            let items = ChangeTreeBuilder.build(from: regularEntries + ignoredOnCommitEntries, collapsedDirs: [])
                            collapsedDirs = Set(items.compactMap {
                                if case .folder(let f) = $0 { return f.id }
                                return nil
                            })
                        }
                    }
                    let checkedVersioned = wc.visibleEntries.filter {
                        wc.checked.contains($0.path) && $0.item != .unversioned && $0.item != .ignored
                    }
                    if !checkedVersioned.isEmpty {
                        Divider()
                        Button(L("还原已勾选的 \(checkedVersioned.count) 项…", "Revert \(checkedVersioned.count) Checked Item(s)…"), role: .destructive) {
                            confirmAndRevert(checkedVersioned)
                        }
                    }
                } label: {
                    Image(systemName: "checklist")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 28)
                .help(L("批量勾选", "Batch Check"))
            }

            HStack(spacing: 10) {
                Toggle(L("未版本化", "Unversioned"), isOn: Bindable(model).showUnversioned)
                Toggle(L("已忽略", "Ignored"), isOn: $wc.showIgnored)
                    .onChange(of: wc.showIgnored) { _, _ in Task { await wc.reload(ops) } }
                Toggle(L("检查远程(-u)", "Remote (-u)"), isOn: $wc.checkRemote)
                    .onChange(of: wc.checkRemote) { _, _ in Task { await wc.reload(ops) } }
                Spacer()
                let ignCount = ignoredOnCommitEntries.count
                Text(ignCount > 0
                     ? L("\(regularEntries.count) 项 (+\(ignCount) 忽略)", "\(regularEntries.count) (+\(ignCount) ignored)")
                     : L("\(regularEntries.count) 项", "\(regularEntries.count) item(s)"))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .toggleStyle(.checkbox)
            .font(.caption)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }

    @ViewBuilder
    private var fileList: some View {
        let visible = wc.visibleEntries
        let regular = visible.filter { !$0.isIgnoredOnCommit }
        let ignored = visible.filter(\.isIgnoredOnCommit)
        if let err = wc.loadError {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                Text(err).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
                Button(L("重试", "Retry")) { Task { await wc.reload(ops) } }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visible.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.seal").font(.system(size: 32)).foregroundStyle(.green)
                Text(L("工作副本很干净，没有本地改动", "Working copy is clean")).foregroundStyle(.secondary)
                if !wc.checkRemote {
                    Button(L("检查远程仓库更新", "Check Remote Updates")) {
                        wc.checkRemote = true
                    }
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: $wc.selection) {
                if regular.isEmpty && !ignored.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal").foregroundStyle(.green)
                        Text(L("没有待提交的本地改动", "No pending local changes to commit"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }

                if treeMode {
                    ForEach(ChangeTreeBuilder.build(from: regular, collapsedDirs: collapsedDirs)) { item in
                        treeItemRow(item)
                    }
                } else {
                    ForEach(regular) { entry in
                        entryRow(entry)
                    }
                }

                if !ignored.isEmpty {
                    Section {
                        if showIgnoreOnCommit {
                            if treeMode {
                                ForEach(ChangeTreeBuilder.build(from: ignored, collapsedDirs: collapsedDirs)) { item in
                                    treeItemRow(item)
                                }
                            } else {
                                ForEach(ignored) { entry in
                                    entryRow(entry)
                                }
                            }
                        }
                    } header: {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showIgnoreOnCommit.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: showIgnoreOnCommit ? "chevron.down" : "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .frame(width: 10)
                                Image(systemName: "eye.slash")
                                    .font(.caption2)
                                Text(L("提交时忽略 (ignore-on-commit) · \(ignored.count) 项",
                                       "Ignore on Commit (ignore-on-commit) · \(ignored.count)"))
                                    .font(.caption.weight(.medium))
                                Spacer()
                            }
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: String.self) { paths in
                contextMenu(for: paths)
            } primaryAction: { paths in
                // 使用 macOS List 原生双击 primaryAction，避免行内 .onTapGesture(count: 2) 造成单击 300–500ms 延迟
                if paths.count == 1, let p = paths.first,
                   let e = wc.entries.first(where: { $0.path == p }), e.isConflicted {
                    conflictEntry = e
                }
            }
        }
    }

    @ViewBuilder
    private func entryRow(_ entry: StatusEntry, displayName: String? = nil, indentLevel: Int = 0) -> some View {
        StatusRow(
            entry: entry,
            displayName: displayName,
            indentLevel: indentLevel,
            isChecked: Binding(
                get: { wc.checked.contains(entry.path) },
                set: { on in
                    if on { wc.checked.insert(entry.path) } else { wc.checked.remove(entry.path) }
                }
            )
        )
        .tag(entry.path)
    }

    @ViewBuilder
    private func treeItemRow(_ item: ChangeTreeItem) -> some View {
        switch item {
        case .folder(let folder):
            let checkTargets = folder.committablePaths.isEmpty ? folder.filePaths : folder.committablePaths
            let checkedCount = checkTargets.filter { wc.checked.contains($0) }.count
            let checkState: FolderCheckState = checkedCount == 0
                ? .unchecked
                : (checkedCount == checkTargets.count ? .checked : .mixed)
            FolderTreeRow(
                folder: folder,
                checkState: checkState,
                onToggleExpand: {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        if collapsedDirs.contains(folder.id) {
                            collapsedDirs.remove(folder.id)
                        } else {
                            collapsedDirs.insert(folder.id)
                        }
                    }
                },
                onToggleCheck: {
                    if checkState == .checked {
                        for p in checkTargets { wc.checked.remove(p) }
                    } else {
                        for p in checkTargets { wc.checked.insert(p) }
                    }
                }
            )
            .tag("dir:\(folder.id)")
        case .file(let entry, let fileName, let depth):
            entryRow(entry, displayName: fileName, indentLevel: depth)
        }
    }

    /// 解析右键菜单的操作目标（同时兼容平铺行、目录树文件夹行、以及多选勾选批量操作）
    private func resolvedContextTargets(for paths: Set<String>) -> [StatusEntry] {
        // 先把目录节点 tag ("dir:...") 展开为其下所有可见子文件
        var expandedFilePaths: Set<String> = []
        var hasFolderTag = false
        for p in paths {
            if p.hasPrefix("dir:") {
                hasFolderTag = true
                let dirRel = String(p.dropFirst(4))
                let prefix = dirRel.hasSuffix("/") ? dirRel : dirRel + "/"
                for e in wc.visibleEntries where e.relativePath.hasPrefix(prefix) {
                    expandedFilePaths.insert(e.path)
                }
            } else {
                expandedFilePaths.insert(p)
            }
        }
        if hasFolderTag {
            return wc.visibleEntries.filter { expandedFilePaths.contains($0.path) }
        }
        if expandedFilePaths.count > 1 {
            return wc.entries.filter { expandedFilePaths.contains($0.path) }
        }
        let checkedVisible = wc.visibleEntries.filter { wc.checked.contains($0.path) }
        if let single = expandedFilePaths.first, wc.checked.contains(single), checkedVisible.count > 1 {
            return checkedVisible
        }
        if expandedFilePaths.isEmpty, !checkedVisible.isEmpty {
            return checkedVisible
        }
        return wc.entries.filter { expandedFilePaths.contains($0.path) }
    }

    private func previewList(_ items: [StatusEntry], maxCount: Int = 8) -> String {
        var lines = items.prefix(maxCount).map(\.relativePath)
        if items.count > maxCount {
            lines.append(L("…等共 \(items.count) 项", "…and \(items.count - maxCount) more (\(items.count) total)"))
        }
        return lines.joined(separator: "\n")
    }

    private func confirmAndRevert(_ versionedTargets: [StatusEntry]) {
        guard !versionedTargets.isEmpty else { return }
        let ps = versionedTargets.map(\.path)
        let names = previewList(versionedTargets)
        guard AuthPrompter.confirm(L("还原 \(ps.count) 项？", "Revert \(ps.count) item(s)?"),
                                   L("本地未提交的修改将被丢弃：\n\(names)", "Local uncommitted changes will be discarded:\n\(names)"),
                                   ok: L("还原", "Revert"), destructive: true) else { return }
        let hasDir = versionedTargets.contains(where: \.isDirectory)
        Task {
            if await ops.quick({ try await $0.revert(ps, recursive: hasDir) }) { await wc.reload(ops) }
        }
    }

    @ViewBuilder
    private func contextMenu(for paths: Set<String>) -> some View {
        let targets = resolvedContextTargets(for: paths)
        let clickedEntry = paths.count == 1 ? wc.entries.first(where: { $0.path == paths.first }) : nil
        if !targets.isEmpty {
            let first = clickedEntry ?? targets[0]
            if first.isConflicted {
                Button(targets.count == 1 ? L("解决冲突…", "Resolve Conflict…") : L("解决当前文件冲突…", "Resolve Clicked Conflict…")) {
                    conflictEntry = first
                }
                Divider()
            }
            if targets.count == 1 && first.item != .unversioned && first.item != .ignored {
                Button(L("显示日志", "Show Log")) {
                    openWindow(value: LogTarget(target: first.path, title: first.relativePath, wcPath: wc.path))
                }
            }

            let unversionedTargets = targets.filter { $0.item == .unversioned || $0.item == .ignored }
            let versionedTargets = targets.filter { $0.item != .unversioned && $0.item != .ignored }
            let versionedFiles = versionedTargets.filter { !$0.isDirectory }
            let addToIgnoreOnCommitTargets = versionedFiles.filter { !$0.isIgnoredOnCommit }
            let removeFromIgnoreOnCommitTargets = versionedFiles.filter(\.isIgnoredOnCommit)
            let conflictedTargets = targets.filter(\.isConflicted)
            let hasLocked = targets.contains(where: \.lockToken)

            if !unversionedTargets.isEmpty {
                let addTitle = unversionedTargets.count > 1
                    ? L("添加到 SVN (\(unversionedTargets.count) 项)", "Add to SVN (\(unversionedTargets.count) items)")
                    : L("添加到 SVN (Add)", "Add to SVN")
                Button(addTitle) {
                    let ps = unversionedTargets.map(\.path)
                    Task {
                        if await ops.quick({ try await $0.add(ps) }) { await wc.reload(ops) }
                    }
                }
                if targets.count == 1 {
                    Button(L("添加到忽略列表 (svn:ignore)", "Add to Ignore List (svn:ignore)")) {
                        Task {
                            if await ops.quick({ try await $0.addToIgnore(first.path) }) { await wc.reload(ops) }
                        }
                    }
                }
            }

            if !versionedTargets.isEmpty {
                let revertTitle = versionedTargets.count > 1
                    ? L("还原 (\(versionedTargets.count) 项)…", "Revert (\(versionedTargets.count) items)…")
                    : L("还原 (Revert)…", "Revert…")
                Button(revertTitle) {
                    confirmAndRevert(versionedTargets)
                }
                let updateTitle = versionedTargets.count > 1
                    ? L("更新选中项 (\(versionedTargets.count) 项)", "Update Selected (\(versionedTargets.count) items)")
                    : L("更新选中项", "Update Selected")
                Button(updateTitle) {
                    let ps = versionedTargets.map(\.path)
                    Task { await WCActions.update(wc, paths: ps, ops: ops) }
                }

                if !addToIgnoreOnCommitTargets.isEmpty {
                    let title = addToIgnoreOnCommitTargets.count > 1
                        ? L("提交时忽略 (ignore-on-commit) (\(addToIgnoreOnCommitTargets.count) 项)",
                            "Ignore on Commit (\(addToIgnoreOnCommitTargets.count) items)")
                        : L("提交时忽略 (ignore-on-commit)", "Ignore on Commit (ignore-on-commit)")
                    Button(title) {
                        let ps = addToIgnoreOnCommitTargets.map(\.path)
                        Task {
                            if await ops.quick({ try await $0.changelistAdd(StatusEntry.ignoreOnCommitChangelist, paths: ps) }) {
                                for p in ps { wc.checked.remove(p) }
                                await wc.reload(ops)
                            }
                        }
                    }
                }
                if !removeFromIgnoreOnCommitTargets.isEmpty {
                    let title = removeFromIgnoreOnCommitTargets.count > 1
                        ? L("移出「提交时忽略」列表 (\(removeFromIgnoreOnCommitTargets.count) 项)",
                            "Remove from Ignore on Commit (\(removeFromIgnoreOnCommitTargets.count) items)")
                        : L("移出「提交时忽略」列表", "Remove from Ignore on Commit")
                    Button(title) {
                        let ps = removeFromIgnoreOnCommitTargets.map(\.path)
                        Task {
                            if await ops.quick({ try await $0.changelistRemove(ps) }) {
                                await wc.reload(ops)
                            }
                        }
                    }
                }
            }

            if !conflictedTargets.isEmpty {
                let quickTitle = conflictedTargets.count > 1
                    ? L("快速解决冲突 (\(conflictedTargets.count) 项)", "Quick Resolve (\(conflictedTargets.count) items)")
                    : L("快速解决冲突", "Quick Resolve")
                Menu(quickTitle) {
                    Button(L("使用我的版本 (mine-full)", "Use Mine (mine-full)")) { resolveQuick(conflictedTargets, .mineFull) }
                    Button(L("使用他人版本 (theirs-full)", "Use Theirs (theirs-full)")) { resolveQuick(conflictedTargets, .theirsFull) }
                    Button(L("标记为已解决 (working)", "Mark Resolved (working)")) { resolveQuick(conflictedTargets, .working) }
                }
            }

            Divider()

            if !versionedTargets.isEmpty {
                let lockTitle = versionedTargets.count > 1
                    ? L("锁管理 (\(versionedTargets.count) 项)", "Locks (\(versionedTargets.count) items)")
                    : L("锁管理 (Lock)", "Locks")
                Menu(lockTitle) {
                    Button(L("获取锁…", "Get Lock…")) { lockTargets(versionedTargets, steal: false) }
                    Button(L("强制抢锁 (--force)…", "Steal Lock (--force)…")) { lockTargets(versionedTargets, steal: true) }
                    if hasLocked {
                        Divider()
                        Button(L("释放锁", "Release Lock")) { unlockTargets(versionedTargets, force: false) }
                    }
                    Button(L("强制解锁 (--force)", "Break Lock (--force)")) { unlockTargets(versionedTargets, force: true) }
                }
                if targets.count == 1 {
                    Button(L("重命名 (SVN Move)…", "Rename (SVN Move)…")) {
                        let oldName = (first.path as NSString).lastPathComponent
                        guard let newName = AuthPrompter.input(L("重命名", "Rename"), detail: L("输入新文件名：", "New name:"), defaultValue: oldName),
                              !newName.isEmpty, newName != oldName else { return }
                        let dir = (first.path as NSString).deletingLastPathComponent
                        let dest = (dir as NSString).appendingPathComponent(newName)
                        Task {
                            if await ops.quick({ try await $0.rename(first.path, to: dest) }) { await wc.reload(ops) }
                        }
                    }
                }
            }

            let delMenuTitle = targets.count > 1
                ? L("删除 (\(targets.count) 项)", "Delete (\(targets.count) items)")
                : L("删除", "Delete")
            Menu(delMenuTitle) {
                if !versionedTargets.isEmpty {
                    Button(L("从 SVN 和本地删除", "Delete from SVN and Disk")) {
                        let ps = versionedTargets.map(\.path)
                        let names = previewList(versionedTargets)
                        guard AuthPrompter.confirm(L("删除 \(ps.count) 项？", "Delete \(ps.count) item(s)?"),
                                                   L("将从 SVN 标记删除并移除本地文件：\n\(names)", "Items will be scheduled for deletion and removed from disk:\n\(names)"),
                                                   ok: L("删除", "Delete"), destructive: true) else { return }
                        Task {
                            if await ops.quick({ try await $0.delete(ps, keepLocal: false) }) { await wc.reload(ops) }
                        }
                    }
                    Button(L("仅从 SVN 删除（保留本地文件）", "Delete from SVN Only (Keep Local)")) {
                        let ps = versionedTargets.map(\.path)
                        Task {
                            if await ops.quick({ try await $0.delete(ps, keepLocal: true) }) { await wc.reload(ops) }
                        }
                    }
                }
                if !unversionedTargets.isEmpty {
                    Button(L("将未版本化文件移到废纸篓", "Move Unversioned to Trash")) {
                        let urls = unversionedTargets.map { URL(fileURLWithPath: $0.path) }
                        let names = previewList(unversionedTargets)
                        guard AuthPrompter.confirm(L("将 \(urls.count) 个未版本化文件移到废纸篓？", "Move \(urls.count) unversioned item(s) to Trash?"),
                                                   names,
                                                   ok: L("移到废纸篓", "Move to Trash"), destructive: true) else { return }
                        for u in urls { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }
                        Task { await wc.reload(ops) }
                    }
                }
            }

            if targets.count == 1 {
                Divider()
                Button(L("打开文件", "Open File")) { Shell.open(first.path, withApplication: model.preferredEditorPath) }
                Button(L("在 Finder 中显示", "Reveal in Finder")) { Shell.revealInFinder(first.path) }
                Button(L("复制相对路径", "Copy Relative Path")) { Shell.copy(first.relativePath) }
                Button(L("复制完整路径", "Copy Full Path")) { Shell.copy(first.path) }
            }
        }
    }

    private func resolveQuick(_ targets: [StatusEntry], _ choice: ConflictChoice) {
        let ps = targets.filter(\.isConflicted).map(\.path)
        Task {
            if await ops.quick({ try await $0.resolve(ps, accept: choice) }) { await wc.reload(ops) }
        }
    }

    private func lockTargets(_ targets: [StatusEntry], steal: Bool) {
        let ps = targets.filter { !$0.isDirectory && $0.item != .unversioned }.map(\.path)
        guard !ps.isEmpty else { ops.errorMessage = L("SVN 只能锁定文件，不能锁定文件夹", "SVN can only lock files, not folders"); return }
        let title = steal ? L("强制抢锁 (\(ps.count) 个文件)", "Steal Lock (\(ps.count) file(s))") : L("获取锁 (\(ps.count) 个文件)", "Get Lock (\(ps.count) file(s))")
        let detail = steal
            ? L("将强行夺取他人持有的锁，输入锁定说明（可留空）：", "Force-steal lock(s) held by others. Lock comment (optional):")
            : L("输入锁定说明（可留空）：", "Lock comment (optional):")
        guard let msg = AuthPrompter.input(title, detail: detail) else { return }
        let auth = wc.authURL
        Task {
            if await ops.quick({ try await $0.lock(ps, message: msg, steal: steal, authURL: auth) }) {
                await wc.reload(ops)
            }
        }
    }

    private func unlockTargets(_ targets: [StatusEntry], force: Bool) {
        let ps = targets.filter { !$0.isDirectory && $0.item != .unversioned }.map(\.path)
        guard !ps.isEmpty else { return }
        if force && !AuthPrompter.confirm(L("强制解锁 \(ps.count) 个文件？", "Force unlock \(ps.count) file(s)?"),
                                          L("即使锁由他人持有也会强制解除。", "Locks held by other users will be broken."),
                                          ok: L("强制解锁", "Break Lock"), destructive: true) {
            return
        }
        let auth = wc.authURL
        Task {
            if await ops.quick({ try await $0.unlock(ps, force: force, authURL: auth) }) {
                await wc.reload(ops)
            }
        }
    }
}

private struct WorkingCopyDiffPane: View {
    let wc: WorkingCopyModel

    private var activeEntry: StatusEntry? {
        guard wc.selection.count == 1, let path = wc.selection.first, !path.hasPrefix("dir:") else { return nil }
        return wc.entries.first { $0.path == path }
    }

    var body: some View {
        DiffView(request: activeEntry.map { .working($0) })
    }
}

private struct WorkingCopyCommitBox: View {
    @Bindable var wc: WorkingCopyModel
    @Environment(AppModel.self) private var model
    @Environment(OperationController.self) private var ops
    @State private var scanningGuard = false
    @State private var guardIssues: [PreCommitIssue] = []
    @State private var showGuardSheet = false

    private let quickPrefixes = ["feat:", "fix:", "refactor:", "docs:", "chore:"]

    var body: some View {
        let picked = wc.entries.filter { wc.checked.contains($0.path) && $0.effective != .normal }
        let checkedCount = picked.count
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(L("提交说明", "Commit Message")).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    ForEach(quickPrefixes, id: \.self) { prefix in
                        Button(prefix) { applyPrefix(prefix) }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, design: .monospaced))
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Color.secondary.opacity(0.13), in: Capsule())
                            .foregroundStyle(.secondary)
                            .help(L("快速插入前缀 \(prefix)", "Insert prefix \(prefix)"))
                    }
                }
                Spacer()
                if !model.messageHistory.isEmpty {
                    Menu(L("历史说明", "Recent Messages")) {
                        ForEach(model.messageHistory.prefix(15), id: \.self) { m in
                            Button(Fmt.firstLine(m)) { wc.message = m }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .font(.caption)
                }
            }

            TextEditor(text: $wc.message)
                .font(.system(size: 12.5))
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))

            HStack {
                Toggle(L("保持锁", "Keep Locks"), isOn: $wc.keepLocks)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                if scanningGuard {
                    ProgressView().controlSize(.mini)
                }
                Text(L("已勾选 \(checkedCount) 项", "\(checkedCount) checked")).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Button(L("提交", "Commit")) {
                    Task { await triggerCommitWithGuard(picked: picked) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(checkedCount == 0 || ops.isBusy || scanningGuard)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(10)
        .sheet(isPresented: $showGuardSheet) {
            PreCommitGuardSheet(
                issues: guardIssues,
                totalCheckedCount: checkedCount,
                onUncheckRiskyAndReturn: { riskyPaths in
                    for p in riskyPaths { wc.checked.remove(p) }
                },
                onSkipRiskyAndCommit: { riskyPaths in
                    for p in riskyPaths { wc.checked.remove(p) }
                    Task { await wc.commit(ops) }
                },
                onForceCommit: {
                    Task { await wc.commit(ops) }
                },
                onMoveToIgnoreOnCommit: { path in
                    Task {
                        if await ops.quick({ try await $0.changelistAdd(StatusEntry.ignoreOnCommitChangelist, paths: [path]) }) {
                            wc.checked.remove(path)
                            await wc.reload(ops)
                        }
                    }
                }
            )
        }
    }

    private func applyPrefix(_ prefix: String) {
        let trimmed = wc.message.trimmingCharacters(in: .whitespaces)
        for p in quickPrefixes {
            if trimmed.hasPrefix(p) {
                let rest = String(trimmed.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                wc.message = rest.isEmpty ? "\(prefix) " : "\(prefix) \(rest)"
                return
            }
        }
        wc.message = trimmed.isEmpty ? "\(prefix) " : "\(prefix) \(wc.message)"
    }

    private func triggerCommitWithGuard(picked: [StatusEntry]) async {
        guard !picked.isEmpty else { return }
        let cfg = model.preCommitGuardConfig
        guard cfg.enabled else {
            _ = await wc.commit(ops)
            return
        }
        scanningGuard = true
        let found = await Task.detached(priority: .userInitiated) {
            PreCommitGuard.scan(entries: picked, config: cfg)
        }.value
        scanningGuard = false
        if found.isEmpty {
            _ = await wc.commit(ops)
        } else {
            guardIssues = found
            showGuardSheet = true
        }
    }
}

private enum FolderCheckState { case unchecked, mixed, checked }

private struct FolderTreeRow: View {
    let folder: ChangeTreeItem.Folder
    let checkState: FolderCheckState
    let onToggleExpand: () -> Void
    let onToggleCheck: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            if folder.depth > 0 {
                Spacer().frame(width: CGFloat(folder.depth) * 14)
            }

            Button(action: onToggleExpand) {
                Image(systemName: folder.isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onToggleCheck) {
                Image(systemName: checkState == .checked ? "checkmark.square.fill" : (checkState == .mixed ? "minus.square.fill" : "square"))
                    .font(.system(size: 13))
                    .foregroundStyle(checkState == .unchecked ? Color.secondary : Color.accentColor)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(checkState == .checked ? L("取消勾选此目录下所有文件", "Uncheck all files in folder") : L("勾选此目录下所有文件", "Check all files in folder"))

            Image(systemName: folder.isCollapsed ? "folder.fill" : "folder.fill")
                .foregroundStyle(Color.accentColor.opacity(0.85))
                .font(.caption)

            Text(folder.displayPath)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { onToggleExpand() }

            if folder.hasConflict {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .help(L("该目录下存在冲突文件", "Folder contains conflicted file(s)"))
            }

            Text("\(folder.fileCount)")
                .font(.caption2).monospacedDigit()
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(Color.secondary.opacity(0.16), in: Capsule())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 1)
        .help(folder.id)
    }
}

private struct StatusRow: View {
    let entry: StatusEntry
    var displayName: String? = nil
    var indentLevel: Int = 0
    @Binding var isChecked: Bool

    var body: some View {
        HStack(spacing: 6) {
            if indentLevel > 0 {
                Spacer().frame(width: CGFloat(indentLevel) * 14 + 14)
            }

            if entry.effective != .normal {
                Toggle("", isOn: $isChecked).labelsHidden().toggleStyle(.checkbox)
            } else {
                Spacer().frame(width: 16)
            }

            StatusBadge(kind: entry.effective, compact: true)
                .help(entry.effective.label + (entry.props == .modified ? L("（含属性修改）", " (properties modified)") : ""))

            Image(systemName: entry.isDirectory ? "folder" : "doc")
                .foregroundStyle(.secondary)
                .font(.caption)

            Text(displayName ?? entry.relativePath)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(entry.relativePath)

            if entry.lockToken {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
                    .help(L("本工作副本持有锁（\(entry.lockOwner ?? "")）", "Locked by this working copy (\(entry.lockOwner ?? ""))"))
            } else if let ro = entry.reposLockOwner {
                Image(systemName: "lock")
                    .foregroundStyle(.red)
                    .font(.caption)
                    .help(L("远程已被 \(ro) 锁定", "Locked remotely by \(ro)"))
            }

            if let cl = entry.changelist, !cl.isEmpty {
                Text(cl)
                    .font(.caption2)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.secondary.opacity(0.16), in: Capsule())
                    .foregroundStyle(.secondary)
            }

            if entry.hasIncoming {
                Text(L("远程有更新", "Incoming"))
                    .font(.caption2)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.blue.opacity(0.16), in: Capsule())
                    .foregroundStyle(.blue)
            }

            Text(entry.effective.label)
                .font(.caption)
                .foregroundStyle(StatusBadge.color(entry.effective))
                .frame(width: 72, alignment: .trailing)
        }
        .padding(.vertical, 1)
        .opacity(entry.isIgnoredOnCommit ? 0.72 : 1.0)
    }
}
