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

    private var activeEntry: StatusEntry? {
        guard wc.selection.count == 1, let path = wc.selection.first else { return nil }
        return wc.entries.first { $0.path == path }
    }

    var body: some View {
        HSplitView {
            leftPane
                .frame(minWidth: 360, idealWidth: 440)
            DiffView(request: activeEntry.map { .working($0) })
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

            commitBox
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

                Menu {
                    Button(L("全选可见项", "Check All Visible")) {
                        for e in wc.visibleEntries where e.effective != .normal { wc.checked.insert(e.path) }
                    }
                    Button(L("仅勾选已版本化改动", "Check Versioned Changes Only")) {
                        wc.checked = Set(wc.entries.filter { $0.effective.isCommittable }.map(\.path))
                    }
                    Button(L("全部取消勾选", "Uncheck All")) { wc.checked.removeAll() }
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
                Text(L("\(wc.visibleEntries.count) 项", "\(wc.visibleEntries.count) item(s)"))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .toggleStyle(.checkbox)
            .font(.caption)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }

    @ViewBuilder
    private var fileList: some View {
        if let err = wc.loadError {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                Text(err).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
                Button(L("重试", "Retry")) { Task { await wc.reload(ops) } }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if wc.visibleEntries.isEmpty {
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
                ForEach(wc.visibleEntries) { entry in
                    StatusRow(entry: entry, isChecked: Binding(
                        get: { wc.checked.contains(entry.path) },
                        set: { on in
                            if on { wc.checked.insert(entry.path) } else { wc.checked.remove(entry.path) }
                        }
                    ))
                    .tag(entry.path)
                    .onTapGesture(count: 2) {
                        if entry.isConflicted {
                            conflictEntry = entry
                        } else {
                            wc.selection = [entry.path]
                        }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: String.self) { paths in
                contextMenu(for: paths)
            } primaryAction: { paths in
                if paths.count == 1, let p = paths.first,
                   let e = wc.entries.first(where: { $0.path == p }), e.isConflicted {
                    conflictEntry = e
                }
            }
        }
    }

    private var commitBox: some View {
        let checkedCount = wc.entries.filter { wc.checked.contains($0.path) && $0.effective != .normal }.count
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("提交说明", "Commit Message")).font(.caption).foregroundStyle(.secondary)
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
                Text(L("已勾选 \(checkedCount) 项", "\(checkedCount) checked")).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Button(L("提交", "Commit")) {
                    Task { await wc.commit(ops) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(checkedCount == 0 || ops.isBusy)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(10)
    }

    @ViewBuilder
    private func contextMenu(for paths: Set<String>) -> some View {
        let targets = wc.entries.filter { paths.contains($0.path) }
        if !targets.isEmpty {
            let first = targets[0]
            if targets.count == 1 {
                if first.isConflicted {
                    Button(L("解决冲突…", "Resolve Conflict…")) { conflictEntry = first }
                    Divider()
                }
                if first.item != .unversioned && first.item != .ignored {
                    Button(L("显示日志", "Show Log")) {
                        openWindow(value: LogTarget(target: first.path, title: first.relativePath, wcPath: wc.path))
                    }
                }
            }

            let hasUnversioned = targets.contains { $0.item == .unversioned || $0.item == .ignored }
            let hasVersioned = targets.contains { $0.item != .unversioned && $0.item != .ignored }
            let hasConflicted = targets.contains(where: \.isConflicted)
            let hasLocked = targets.contains(where: \.lockToken)

            if hasUnversioned {
                Button(L("添加到 SVN (Add)", "Add to SVN")) {
                    let ps = targets.filter { $0.item == .unversioned || $0.item == .ignored }.map(\.path)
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

            if hasVersioned {
                Button(L("还原 (Revert)…", "Revert…")) {
                    let ps = targets.filter { $0.item != .unversioned }.map(\.path)
                    let names = targets.prefix(5).map(\.relativePath).joined(separator: "\n")
                    guard AuthPrompter.confirm(L("还原 \(ps.count) 项？", "Revert \(ps.count) item(s)?"),
                                               L("本地未提交的修改将被丢弃：\n\(names)", "Local uncommitted changes will be discarded:\n\(names)"),
                                               ok: L("还原", "Revert"), destructive: true) else { return }
                    let hasDir = targets.contains(where: \.isDirectory)
                    Task {
                        if await ops.quick({ try await $0.revert(ps, recursive: hasDir) }) { await wc.reload(ops) }
                    }
                }
                Button(L("更新选中项", "Update Selected")) {
                    let ps = targets.filter { $0.item != .unversioned }.map(\.path)
                    Task { await WCActions.update(wc, paths: ps, ops: ops) }
                }
            }

            if hasConflicted {
                Menu(L("快速解决冲突", "Quick Resolve")) {
                    Button(L("使用我的版本 (mine-full)", "Use Mine (mine-full)")) { resolveQuick(targets, .mineFull) }
                    Button(L("使用他人版本 (theirs-full)", "Use Theirs (theirs-full)")) { resolveQuick(targets, .theirsFull) }
                    Button(L("标记为已解决 (working)", "Mark Resolved (working)")) { resolveQuick(targets, .working) }
                }
            }

            Divider()

            if hasVersioned {
                Menu(L("锁管理 (Lock)", "Locks")) {
                    Button(L("获取锁…", "Get Lock…")) { lockTargets(targets, steal: false) }
                    Button(L("强制抢锁 (--force)…", "Steal Lock (--force)…")) { lockTargets(targets, steal: true) }
                    if hasLocked {
                        Divider()
                        Button(L("释放锁", "Release Lock")) { unlockTargets(targets, force: false) }
                    }
                    Button(L("强制解锁 (--force)", "Break Lock (--force)")) { unlockTargets(targets, force: true) }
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

            Menu(L("删除", "Delete")) {
                if hasVersioned {
                    Button(L("从 SVN 和本地删除", "Delete from SVN and Disk")) {
                        let ps = targets.filter { $0.item != .unversioned }.map(\.path)
                        guard AuthPrompter.confirm(L("删除 \(ps.count) 项？", "Delete \(ps.count) item(s)?"),
                                                   L("将从 SVN 标记删除并移除本地文件。", "Items will be scheduled for deletion and removed from disk."),
                                                   ok: L("删除", "Delete"), destructive: true) else { return }
                        Task {
                            if await ops.quick({ try await $0.delete(ps, keepLocal: false) }) { await wc.reload(ops) }
                        }
                    }
                    Button(L("仅从 SVN 删除（保留本地文件）", "Delete from SVN Only (Keep Local)")) {
                        let ps = targets.filter { $0.item != .unversioned }.map(\.path)
                        Task {
                            if await ops.quick({ try await $0.delete(ps, keepLocal: true) }) { await wc.reload(ops) }
                        }
                    }
                }
                if hasUnversioned {
                    Button(L("将未版本化文件移到废纸篓", "Move Unversioned to Trash")) {
                        let urls = targets.filter { $0.item == .unversioned || $0.item == .ignored }.map { URL(fileURLWithPath: $0.path) }
                        guard AuthPrompter.confirm(L("将 \(urls.count) 个未版本化文件移到废纸篓？", "Move \(urls.count) unversioned item(s) to Trash?"),
                                                   ok: L("移到废纸篓", "Move to Trash"), destructive: true) else { return }
                        for u in urls { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }
                        Task { await wc.reload(ops) }
                    }
                }
            }

            if targets.count == 1 {
                Divider()
                Button(L("打开文件", "Open File")) { Shell.open(first.path) }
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

private struct StatusRow: View {
    let entry: StatusEntry
    @Binding var isChecked: Bool

    var body: some View {
        HStack(spacing: 6) {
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

            Text(entry.relativePath)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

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
    }
}
