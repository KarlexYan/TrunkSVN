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
    @State private var showDefaultGroup = true
    @State private var collapsedChangelists: Set<String> = []
    @State private var showIgnoreOnCommit = false
    @AppStorage("changesTreeMode") private var treeMode = false
    @State private var collapsedDirs: Set<String> = []

    private static let defaultGroupKey = "__default__"
    private static let ignoredGroupKey = "__ignored__"

    private struct ScopedTreeItem: Identifiable {
        let groupKey: String
        let item: ChangeTreeItem
        var id: String {
            switch item {
            case .folder(let f): return "dir:\(groupKey)::\(f.id)"
            case .file(let e, _, _): return e.path
            }
        }
    }

    private var regularEntries: [StatusEntry] { wc.regularEntries }
    private var defaultEntries: [StatusEntry] { wc.defaultEntries }
    private var customChangelistGroups: [WCChangelistGroup] { wc.customChangelistGroups }
    private var allCustomChangelistNames: [String] { wc.allCustomChangelistNames }
    private var ignoredOnCommitEntries: [StatusEntry] { wc.ignoredOnCommitEntries }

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
                    let customGroups = customChangelistGroups
                    if !model.isLiteMode && !customGroups.isEmpty {
                        Divider()
                        if !defaultEntries.isEmpty {
                            Button(L("仅勾选：默认变更列表", "Check Only: Default")) {
                                checkOnlyGroup(defaultEntries)
                            }
                        }
                        ForEach(customGroups) { g in
                            Button(L("仅勾选分组「\(g.name)」", "Check Only: \(g.name)")) {
                                checkOnlyGroup(g.entries)
                            }
                        }
                    }
                    if treeMode {
                        Divider()
                        Button(L("展开所有目录", "Expand All Folders")) { collapsedDirs.removeAll() }
                        Button(L("折叠所有目录", "Collapse All Folders")) {
                            var allDirKeys: Set<String> = []
                            let groups: [(String, [StatusEntry])] = model.isLiteMode
                                ? [(Self.defaultGroupKey, regularEntries), (Self.ignoredGroupKey, ignoredOnCommitEntries)]
                                : [(Self.defaultGroupKey, defaultEntries)]
                                    + customChangelistGroups.map { ($0.groupKey, $0.entries) }
                                    + [(Self.ignoredGroupKey, ignoredOnCommitEntries)]
                            for (gk, list) in groups where !list.isEmpty {
                                for item in ChangeTreeBuilder.build(from: list, collapsedDirs: []) {
                                    if case .folder(let f) = item {
                                        allDirKeys.insert("\(gk)::\(f.id)")
                                    }
                                }
                            }
                            collapsedDirs = allDirKeys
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
                let clCount = model.isLiteMode ? 0 : customChangelistGroups.count
                let summaryText: String = {
                    var parts = [L("\(regularEntries.count) 项", "\(regularEntries.count) item(s)")]
                    if clCount > 0 {
                        parts.append(L("\(clCount) 分组", "\(clCount) group(s)"))
                    }
                    if ignCount > 0 {
                        parts.append(L("+\(ignCount) 忽略", "+\(ignCount) ignored"))
                    }
                    return parts.joined(separator: " · ")
                }()
                Text(summaryText)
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
        let defaults = defaultEntries
        let customGroups = customChangelistGroups
        let regular = regularEntries
        let ignored = ignoredOnCommitEntries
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

                if model.isLiteMode || customGroups.isEmpty {
                    // 精简模式或无自定义分组时保持极简视图，不额外多出一层自定义分组标题
                    groupContent(regular, groupKey: Self.defaultGroupKey)
                } else {
                    if !defaults.isEmpty {
                        Section {
                            if showDefaultGroup {
                                groupContent(defaults, groupKey: Self.defaultGroupKey)
                            }
                        } header: {
                            let state = groupCheckState(defaults)
                            ChangelistSectionHeader(
                                title: L("默认变更列表", "Default Changelist"),
                                icon: "tray.full",
                                tint: .secondary,
                                totalCount: defaults.count,
                                checkedCount: groupCheckedCount(defaults),
                                isExpanded: showDefaultGroup,
                                checkState: state,
                                isCustomGroup: false,
                                onToggleExpand: {
                                    withAnimation(.easeInOut(duration: 0.16)) { showDefaultGroup.toggle() }
                                },
                                onToggleCheck: { toggleGroupCheck(defaults, current: state) },
                                onCheckOnly: { checkOnlyGroup(defaults) },
                                onUncheckGroup: { uncheckGroup(defaults) },
                                onRename: nil,
                                onUngroup: nil
                            )
                        }
                    }

                    ForEach(customGroups) { group in
                        let expanded = !collapsedChangelists.contains(group.name)
                        let state = groupCheckState(group.entries)
                        Section {
                            if expanded {
                                groupContent(group.entries, groupKey: group.groupKey)
                            }
                        } header: {
                            ChangelistSectionHeader(
                                title: group.name,
                                icon: "tag.fill",
                                tint: Color.accentColor,
                                totalCount: group.entries.count,
                                checkedCount: groupCheckedCount(group.entries),
                                isExpanded: expanded,
                                checkState: state,
                                isCustomGroup: true,
                                onToggleExpand: {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        if collapsedChangelists.contains(group.name) {
                                            collapsedChangelists.remove(group.name)
                                        } else {
                                            collapsedChangelists.insert(group.name)
                                        }
                                    }
                                },
                                onToggleCheck: { toggleGroupCheck(group.entries, current: state) },
                                onCheckOnly: { checkOnlyGroup(group.entries) },
                                onUncheckGroup: { uncheckGroup(group.entries) },
                                onRename: { renameChangelist(group.name) },
                                onUngroup: { ungroupChangelist(group.name) }
                            )
                        }
                    }
                }

                if !ignored.isEmpty {
                    Section {
                        if showIgnoreOnCommit {
                            groupContent(ignored, groupKey: Self.ignoredGroupKey)
                        }
                    } header: {
                        HStack(spacing: 5) {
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
                                }
                                .foregroundStyle(.secondary)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            Menu {
                                Button(L("全部移回默认变更列表", "Move All Back to Default")) {
                                    ungroupChangelist(StatusEntry.ignoreOnCommitChangelist)
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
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
                   let e = wc.entry(for: p), e.isConflicted {
                    conflictEntry = e
                }
            }
        }
    }

    @ViewBuilder
    private func groupContent(_ entries: [StatusEntry], groupKey: String) -> some View {
        if treeMode {
            ForEach(scopedTreeItems(for: entries, groupKey: groupKey)) { scoped in
                treeItemRow(scoped)
            }
        } else {
            ForEach(entries) { entry in
                entryRow(entry)
            }
        }
    }

    private func scopedTreeItems(for entries: [StatusEntry], groupKey: String) -> [ScopedTreeItem] {
        let prefix = "\(groupKey)::"
        let localCollapsed = Set(collapsedDirs.compactMap { key -> String? in
            guard key.hasPrefix(prefix) else { return nil }
            return String(key.dropFirst(prefix.count))
        })
        return wc.cachedTreeItems(for: entries, groupKey: groupKey, collapsedDirs: localCollapsed)
            .map { ScopedTreeItem(groupKey: groupKey, item: $0) }
    }

    private func committablePaths(in entries: [StatusEntry]) -> [String] {
        let committable = entries.filter { $0.effective != .normal }.map(\.path)
        return committable.isEmpty ? entries.map(\.path) : committable
    }

    private func groupCheckedCount(_ entries: [StatusEntry]) -> Int {
        committablePaths(in: entries).filter { wc.checked.contains($0) }.count
    }

    private func groupCheckState(_ entries: [StatusEntry]) -> FolderCheckState {
        let targets = committablePaths(in: entries)
        guard !targets.isEmpty else { return .unchecked }
        let count = targets.filter { wc.checked.contains($0) }.count
        if count == 0 { return .unchecked }
        return count == targets.count ? .checked : .mixed
    }

    private func toggleGroupCheck(_ entries: [StatusEntry], current: FolderCheckState) {
        let targets = committablePaths(in: entries)
        if current == .checked {
            for p in targets { wc.checked.remove(p) }
        } else {
            for p in targets { wc.checked.insert(p) }
        }
    }

    private func checkOnlyGroup(_ entries: [StatusEntry]) {
        wc.checked = Set(committablePaths(in: entries))
    }

    private func uncheckGroup(_ entries: [StatusEntry]) {
        for p in entries.map(\.path) { wc.checked.remove(p) }
    }

    @ViewBuilder
    private func entryRow(_ entry: StatusEntry, displayName: String? = nil, indentLevel: Int = 0) -> some View {
        let isChecked = wc.checked.contains(entry.path)
        StatusRow(
            entry: entry,
            displayName: displayName,
            indentLevel: indentLevel,
            showChangelistBadge: false,
            isChecked: isChecked,
            language: model.language,
            onToggleCheck: {
                if isChecked { wc.checked.remove(entry.path) } else { wc.checked.insert(entry.path) }
            }
        )
        .tag(entry.path)
    }

    @ViewBuilder
    private func treeItemRow(_ scoped: ScopedTreeItem) -> some View {
        switch scoped.item {
        case .folder(let folder):
            let dirKey = "\(scoped.groupKey)::\(folder.id)"
            let checkTargets = folder.committablePaths.isEmpty ? folder.filePaths : folder.committablePaths
            let checkedCount = checkTargets.filter { wc.checked.contains($0) }.count
            let checkState: FolderCheckState = checkedCount == 0
                ? .unchecked
                : (checkedCount == checkTargets.count ? .checked : .mixed)
            FolderTreeRow(
                folder: folder,
                checkState: checkState,
                language: model.language,
                onToggleExpand: {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        if collapsedDirs.contains(dirKey) {
                            collapsedDirs.remove(dirKey)
                        } else {
                            collapsedDirs.insert(dirKey)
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
            .tag("dir:\(dirKey)")
        case .file(let entry, let fileName, let depth):
            entryRow(entry, displayName: fileName, indentLevel: depth)
        }
    }

    private func entryMatchesGroup(_ entry: StatusEntry, groupKey: String) -> Bool {
        if groupKey == Self.defaultGroupKey {
            return model.isLiteMode ? !entry.isIgnoredOnCommit : (entry.changelist == nil)
        }
        if groupKey == Self.ignoredGroupKey { return entry.isIgnoredOnCommit }
        if groupKey.hasPrefix("cl:") {
            return entry.changelist == String(groupKey.dropFirst(3))
        }
        return true
    }

    /// 解析右键菜单的操作目标（同时兼容平铺行、分组内目录树文件夹行、以及多选勾选批量操作）
    private func resolvedContextTargets(for paths: Set<String>) -> [StatusEntry] {
        // 先把目录节点 tag ("dir:<groupKey>::<dirRel>") 展开为该分组下所有可见子文件
        var expandedFilePaths: Set<String> = []
        var hasFolderTag = false
        for p in paths {
            if p.hasPrefix("dir:") {
                hasFolderTag = true
                let rest = String(p.dropFirst(4))
                let groupKey: String?
                let dirRel: String
                if let sep = rest.range(of: "::") {
                    groupKey = String(rest[..<sep.lowerBound])
                    dirRel = String(rest[sep.upperBound...])
                } else {
                    groupKey = nil
                    dirRel = rest
                }
                let prefix = dirRel.hasSuffix("/") ? dirRel : dirRel + "/"
                for e in wc.visibleEntries where e.relativePath.hasPrefix(prefix) {
                    if let gk = groupKey, !entryMatchesGroup(e, groupKey: gk) { continue }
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
        let clickedEntry = paths.count == 1 ? paths.first.flatMap { wc.entry(for: $0) } : nil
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
                if !model.isLiteMode && !first.isDirectory && first.item != .added {
                    Button(L("追溯作者 (Blame / Annotate)", "Annotate / Blame")) {
                        openWindow(value: BlameTarget(
                            target: first.path,
                            title: first.relativePath,
                            authURL: wc.authURL,
                            wcPath: wc.path
                        ))
                    }
                }
            }

            let unversionedTargets = targets.filter { $0.item == .unversioned || $0.item == .ignored }
            let versionedTargets = targets.filter { $0.item != .unversioned && $0.item != .ignored }
            let versionedFiles = versionedTargets.filter { !$0.isDirectory }
            let addToIgnoreOnCommitTargets = versionedFiles.filter { !$0.isIgnoredOnCommit }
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

                if !versionedFiles.isEmpty {
                    if model.isLiteMode {
                        // 精简模式保留 B4（ignore-on-commit）直达项，隐藏 C4 多任务自定义分组子菜单
                        let removeFromIgnoreTargets = versionedFiles.filter(\.isIgnoredOnCommit)
                        if !addToIgnoreOnCommitTargets.isEmpty {
                            let title = addToIgnoreOnCommitTargets.count > 1
                                ? L("提交时忽略 (ignore-on-commit) (\(addToIgnoreOnCommitTargets.count) 项)",
                                    "Ignore on Commit (\(addToIgnoreOnCommitTargets.count) items)")
                                : L("提交时忽略 (ignore-on-commit)", "Ignore on Commit (ignore-on-commit)")
                            Button(title) {
                                moveToChangelist(StatusEntry.ignoreOnCommitChangelist, files: addToIgnoreOnCommitTargets)
                            }
                        }
                        if !removeFromIgnoreTargets.isEmpty {
                            let title = removeFromIgnoreTargets.count > 1
                                ? L("移出「提交时忽略」列表 (\(removeFromIgnoreTargets.count) 项)",
                                    "Remove from Ignore on Commit (\(removeFromIgnoreTargets.count) items)")
                                : L("移出「提交时忽略」列表", "Remove from Ignore on Commit")
                            Button(title) {
                                let ps = removeFromIgnoreTargets.map(\.path)
                                Task {
                                    if await ops.quick({ try await $0.changelistRemove(ps) }) {
                                        await wc.reload(ops)
                                    }
                                }
                            }
                        }
                    } else {
                        let clMenuTitle = versionedFiles.count > 1
                            ? L("变更列表 (\(versionedFiles.count) 项)", "Changelist (\(versionedFiles.count) items)")
                            : L("变更列表 (Changelist)", "Changelist")
                        Menu(clMenuTitle) {
                            Button(L("新建分组并移入…", "New Changelist…")) {
                                promptNewChangelist(for: versionedFiles)
                            }
                            if !allCustomChangelistNames.isEmpty {
                                Divider()
                                ForEach(allCustomChangelistNames, id: \.self) { clName in
                                    let allInGroup = versionedFiles.allSatisfy { $0.changelist == clName }
                                    Button {
                                        moveToChangelist(clName, files: versionedFiles)
                                    } label: {
                                        if allInGroup {
                                            Label(clName, systemImage: "checkmark")
                                        } else {
                                            Text(clName)
                                        }
                                    }
                                    .disabled(allInGroup)
                                }
                            }
                            Divider()
                            if !addToIgnoreOnCommitTargets.isEmpty {
                                Button(L("提交时忽略 (ignore-on-commit)", "Ignore on Commit (ignore-on-commit)")) {
                                    moveToChangelist(StatusEntry.ignoreOnCommitChangelist, files: addToIgnoreOnCommitTargets)
                                }
                            }
                            let inAnyChangelist = versionedFiles.filter { $0.changelist != nil }
                            if !inAnyChangelist.isEmpty {
                                Button(L("移回默认变更列表", "Move to Default Changelist")) {
                                    let ps = inAnyChangelist.map(\.path)
                                    Task {
                                        if await ops.quick({ try await $0.changelistRemove(ps) }) {
                                            await wc.reload(ops)
                                        }
                                    }
                                }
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
                if !model.isLiteMode {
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

    private func promptNewChangelist(for files: [StatusEntry]) {
        guard !files.isEmpty else { return }
        guard let raw = AuthPrompter.input(
            L("新建变更列表分组", "New Changelist Group"),
            detail: L("输入分组名称（例如「紧急修复-登录」「报表重构」），将把选中的 \(files.count) 个文件归入该分组。底层采用原生 svn changelist，与 IDEA / 命令行完全互通：",
                      "Enter a group name (e.g. \"hotfix-login\", \"report-refactor\") to group \(files.count) file(s). Backed by native svn changelist (interoperable with IDEA & CLI):"),
            defaultValue: "",
            ok: L("创建并移入", "Create & Move")
        ) else { return }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        moveToChangelist(name, files: files)
    }

    private func moveToChangelist(_ name: String, files: [StatusEntry]) {
        let ps = files.map(\.path)
        guard !ps.isEmpty else { return }
        let isIgnore = (name == StatusEntry.ignoreOnCommitChangelist)
        let movedOutOfIgnore = files.filter { $0.isIgnoredOnCommit && $0.effective.isCommittable }.map(\.path)
        Task {
            if await ops.quick({ try await $0.changelistAdd(name, paths: ps) }) {
                if isIgnore {
                    for p in ps { wc.checked.remove(p) }
                } else {
                    collapsedChangelists.remove(name)
                    for p in movedOutOfIgnore { wc.checked.insert(p) }
                }
                await wc.reload(ops)
            }
        }
    }

    private func renameChangelist(_ oldName: String) {
        let members = wc.entries.filter { $0.changelist == oldName && !$0.isDirectory }
        guard !members.isEmpty else { return }
        guard let raw = AuthPrompter.input(
            L("重命名变更列表分组", "Rename Changelist Group"),
            detail: L("将该分组下全部 \(members.count) 个文件移至新的分组名：", "Move all \(members.count) file(s) in this group to a new changelist name:"),
            defaultValue: oldName,
            ok: L("重命名", "Rename")
        ) else { return }
        let newName = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != oldName else { return }
        let ps = members.map(\.path)
        let wasCollapsed = collapsedChangelists.contains(oldName)
        Task {
            if await ops.quick({ try await $0.changelistAdd(newName, paths: ps) }) {
                collapsedChangelists.remove(oldName)
                if newName == StatusEntry.ignoreOnCommitChangelist {
                    for p in ps { wc.checked.remove(p) }
                } else if wasCollapsed {
                    collapsedChangelists.insert(newName)
                }
                await wc.reload(ops)
            }
        }
    }

    private func ungroupChangelist(_ name: String) {
        let members = wc.entries.filter { $0.changelist == name && !$0.isDirectory }
        guard !members.isEmpty else { return }
        let ps = members.map(\.path)
        Task {
            if await ops.quick({ try await $0.changelistRemove(ps) }) {
                collapsedChangelists.remove(name)
                await wc.reload(ops)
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

/// 独立拆出以隔离 wc.selection 观察范围：切换右侧 Diff 时不触发左侧提交框等无关区域重绘
private struct WorkingCopyDiffPane: View {
    let wc: WorkingCopyModel
    @Environment(AppModel.self) private var model

    private var activeEntry: StatusEntry? {
        guard wc.selection.count == 1, let path = wc.selection.first, !path.hasPrefix("dir:") else { return nil }
        return wc.entry(for: path)
    }

    var body: some View {
        let current = activeEntry
        DiffView(request: current.map { .working($0) })
            .onChange(of: current?.path) { _, selectedPath in
                guard let selectedPath,
                      let idx = wc.regularEntries.firstIndex(where: { $0.path == selectedPath }) else { return }
                let lo = max(0, idx - 1)
                let hi = min(wc.regularEntries.count - 1, idx + 2)
                if lo <= hi {
                    let neighbors = Array(wc.regularEntries[lo...hi]).filter { $0.path != selectedPath }
                    let ignoreWS = UserDefaults.standard.bool(forKey: "diffIgnoreWhitespace")
                    DiffCache.shared.prewarm(
                        entries: neighbors,
                        client: model.client,
                        language: model.language,
                        ignoreWhitespace: ignoreWS,
                        token: model.refreshToken,
                        limit: 3
                    )
                }
            }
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(L("提交说明", "Commit Message")).font(.caption).foregroundStyle(.secondary)
                if !model.isLiteMode {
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

            // 独立子视图隔离 wc.message 观察范围：打字时绝不重扫 wc.entries / checked 列表
            CommitMessageTextArea(wc: wc)

            CommitActionFooter(
                wc: wc,
                scanningGuard: scanningGuard,
                isBusy: ops.isBusy,
                onCommit: { picked in
                    Task { await triggerCommitWithGuard(picked: picked) }
                }
            )
        }
        .padding(10)
        .sheet(isPresented: $showGuardSheet) {
            PreCommitGuardSheet(
                issues: guardIssues,
                totalCheckedCount: wc.checkedCommittableCount,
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
        // 精简模式跳过提交前防呆安检（C2），直接提交
        guard !model.isLiteMode && cfg.enabled else {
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

private struct CommitMessageTextArea: View {
    @Bindable var wc: WorkingCopyModel

    var body: some View {
        TextEditor(text: $wc.message)
            .font(.system(size: 12.5))
            .scrollContentBackground(.hidden)
            .padding(4)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
    }
}

/// 独立拆出以隔离 wc.checkedCommittableCount / keepLocks 观察范围，避免与提交说明输入区互相触发重绘
private struct CommitActionFooter: View {
    @Bindable var wc: WorkingCopyModel
    @Environment(AppModel.self) private var model
    let scanningGuard: Bool
    let isBusy: Bool
    let onCommit: ([StatusEntry]) -> Void

    var body: some View {
        let checkedCount = wc.checkedCommittableCount
        HStack {
            if !model.isLiteMode {
                Toggle(L("保持锁", "Keep Locks"), isOn: $wc.keepLocks)
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }
            Spacer()
            if scanningGuard {
                ProgressView().controlSize(.mini)
            }
            Text(L("已勾选 \(checkedCount) 项", "\(checkedCount) checked")).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            Button(L("提交", "Commit")) {
                let picked = wc.entries.filter { wc.checked.contains($0.path) && $0.effective != .normal }
                onCommit(picked)
            }
            .buttonStyle(.borderedProminent)
            .disabled(checkedCount == 0 || isBusy || scanningGuard)
            .keyboardShortcut(.return, modifiers: .command)
        }
    }
}

private enum FolderCheckState { case unchecked, mixed, checked }

private struct ChangelistSectionHeader: View {
    let title: String
    let icon: String
    let tint: Color
    let totalCount: Int
    let checkedCount: Int
    let isExpanded: Bool
    let checkState: FolderCheckState
    let isCustomGroup: Bool
    let onToggleExpand: () -> Void
    let onToggleCheck: () -> Void
    let onCheckOnly: () -> Void
    let onUncheckGroup: () -> Void
    let onRename: (() -> Void)?
    let onUngroup: (() -> Void)?

    var body: some View {
        HStack(spacing: 5) {
            Button(action: onToggleExpand) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12, height: 16)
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
            .help(checkState == .checked ? L("取消勾选本组", "Uncheck group") : L("勾选本组全部", "Check all in group"))

            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(tint)

            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .contentShape(Rectangle())
                .onTapGesture { onToggleExpand() }

            Text(checkedCount > 0 && checkedCount < totalCount ? "\(checkedCount)/\(totalCount)" : "\(totalCount)")
                .font(.caption2).monospacedDigit()
                .padding(.horizontal, 5).padding(.vertical, 0.5)
                .background(isCustomGroup ? tint.opacity(0.16) : Color.secondary.opacity(0.16), in: Capsule())
                .foregroundStyle(isCustomGroup ? tint : .secondary)

            Spacer(minLength: 4)

            Button(L("仅勾本组", "Only")) {
                onCheckOnly()
            }
            .buttonStyle(.plain)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .background(Color.accentColor.opacity(0.12), in: Capsule())
            .foregroundStyle(Color.accentColor)
            .help(L("取消勾选其他分组，只勾选「\(title)」准备单独提交", "Uncheck other groups and check only \"\(title)\""))

            if isCustomGroup {
                Menu {
                    Button(L("仅勾选本组", "Check Only This Group")) { onCheckOnly() }
                    Button(L("取消勾选本组", "Uncheck This Group")) { onUncheckGroup() }
                    Divider()
                    if let onRename {
                        Button(L("重命名分组…", "Rename Group…")) { onRename() }
                    }
                    if let onUngroup {
                        Button(L("解散分组（移回默认）", "Ungroup (Move to Default)"), role: .destructive) { onUngroup() }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 1)
    }
}

private struct FolderTreeRow: View {
    let folder: ChangeTreeItem.Folder
    let checkState: FolderCheckState
    let language: AppLanguage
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

            FolderTreeRowLabel(
                displayPath: folder.displayPath,
                hasConflict: folder.hasConflict,
                fileCount: folder.fileCount,
                language: language
            )
            .equatable()
            .contentShape(Rectangle())
            .onTapGesture { onToggleExpand() }
        }
        .padding(.vertical, 1)
        .help(folder.id)
    }
}

private struct FolderTreeRowLabel: View, Equatable {
    let displayPath: String
    let hasConflict: Bool
    let fileCount: Int
    /// 刻意参与 Equatable 比较以穿透 `.equatable()`：body 内通过 L() 读取语言，删掉此字段会导致切语言时冲突 tooltip 不刷新
    let language: AppLanguage

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "folder.fill")
                .foregroundStyle(Color.accentColor.opacity(0.85))
                .font(.caption)

            Text(displayPath)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            if hasConflict {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .help(L("该目录下存在冲突文件", "Folder contains conflicted file(s)"))
            }

            Text("\(fileCount)")
                .font(.caption2).monospacedDigit()
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(Color.secondary.opacity(0.16), in: Capsule())
                .foregroundStyle(.secondary)
        }
    }
}

private struct StatusRow: View {
    let entry: StatusEntry
    var displayName: String? = nil
    var indentLevel: Int = 0
    var showChangelistBadge: Bool = true
    let isChecked: Bool
    let language: AppLanguage
    let onToggleCheck: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if indentLevel > 0 {
                Spacer().frame(width: CGFloat(indentLevel) * 14 + 14)
            }

            if entry.effective != .normal {
                Button(action: onToggleCheck) {
                    Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 13.5))
                        .foregroundStyle(isChecked ? Color.accentColor : Color.secondary.opacity(0.75))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Spacer().frame(width: 16)
            }

            StatusRowDetails(
                entry: entry,
                displayName: displayName,
                showChangelistBadge: showChangelistBadge,
                language: language
            )
            .equatable()
        }
        .padding(.vertical, 1)
        .opacity(entry.isIgnoredOnCommit ? 0.72 : 1.0)
    }
}

private struct StatusRowDetails: View, Equatable {
    let entry: StatusEntry
    let displayName: String?
    let showChangelistBadge: Bool
    /// 刻意参与 Equatable 比较以穿透 `.equatable()`：body 内通过 L() 与 StatusKind.label 读取当前语言，勿作为“未使用属性”误删
    let language: AppLanguage

    var body: some View {
        HStack(spacing: 6) {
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

            if showChangelistBadge, let cl = entry.changelist, !cl.isEmpty {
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
    }
}
