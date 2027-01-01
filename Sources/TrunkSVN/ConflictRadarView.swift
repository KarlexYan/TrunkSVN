import AppKit
import SVNKit
import SwiftUI

/// 更新前「冲突雷达」预览面板：提前识别会与本地改动撞车的高危文件，支持更新前先看「本地 vs 远程 HEAD」词级 Diff 及「仅拉取安全项」
struct ConflictRadarSheet: View {
    @Bindable var wc: WorkingCopyModel
    @Environment(AppModel.self) private var model
    @Environment(OperationController.self) private var ops
    @Environment(\.dismiss) private var dismiss

    @State private var scanning = false
    @State private var error: String?
    @State private var summary = IncomingRadarSummary(likelyConflicts: [], safeUpdates: [])
    @State private var selectedPath: String?
    @State private var compareWithLocal = true
    @State private var filterText = ""
    @State private var remoteRootURL: String = ""

    private var filteredConflicts: [StatusEntry] {
        filter(summary.likelyConflicts)
    }

    private var filteredSafe: [StatusEntry] {
        filter(summary.safeUpdates)
    }

    private var selectedEntry: StatusEntry? {
        guard let selectedPath else { return nil }
        return summary.likelyConflicts.first { $0.path == selectedPath }
            ?? summary.safeUpdates.first { $0.path == selectedPath }
    }

    private var selectedIsConflict: Bool {
        guard let selectedPath else { return false }
        return summary.likelyConflicts.contains { $0.path == selectedPath }
    }

    private var diffRequest: DiffRequest? {
        guard let entry = selectedEntry, !remoteRootURL.isEmpty else { return nil }
        let remoteURL = entry.relativePath == "."
            ? remoteRootURL
            : remoteRootURL.appendingURLPath(entry.relativePath)
        return .incomingPreview(
            entry: entry,
            remoteURL: remoteURL,
            compareWithLocal: selectedIsConflict && compareWithLocal
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if scanning && summary.totalIncoming == 0 {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(L("正在扫描远程仓库更新并检测潜在冲突…", "Scanning remote updates and detecting potential conflicts…"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                    Text(error).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
                    Button(L("重试扫描", "Retry Scan")) { Task { await scan() } }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if summary.totalIncoming == 0 {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.shield.fill").font(.system(size: 38)).foregroundStyle(.green)
                    Text(L("工作副本已是最新，远程没有待拉取更新", "Working copy is up to date — no incoming remote updates"))
                        .font(.headline)
                    Text(L("随时可以放心继续开发或提交。", "You are clear to keep coding or commit."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    leftListPane
                        .frame(minWidth: 340, idealWidth: 400, maxWidth: 500)
                    rightPreviewPane
                        .frame(minWidth: 480)
                }
            }

            Divider()
            footerBar
        }
        .frame(width: 1060, height: 680)
        .task { await scan() }
    }

    // MARK: - 顶部汇总条

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill((summary.likelyConflicts.isEmpty ? Color.blue : Color.orange).opacity(0.16))
                    .frame(width: 36, height: 36)
                Image(systemName: summary.likelyConflicts.isEmpty ? "antenna.radiowaves.left.and.right" : "exclamationmark.shield.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(summary.likelyConflicts.isEmpty ? .blue : .orange)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(L("远程更新预览 · 冲突雷达", "Pre-Update Preview · Conflict Radar"))
                        .font(.headline)
                    Text(wc.ref.name)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.14), in: Capsule())
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    if !summary.likelyConflicts.isEmpty {
                        Label(L("预计冲突 \(summary.likelyConflicts.count) 项", "\(summary.likelyConflicts.count) likely conflict(s)"),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                    if !summary.safeUpdates.isEmpty {
                        Label(L("安全更新 \(summary.safeUpdates.count) 项", "\(summary.safeUpdates.count) safe update(s)"),
                              systemImage: "arrow.down.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.blue)
                    }
                    if summary.totalIncoming == 0 && !scanning {
                        Text(L("远程无待拉取改动", "No pending remote changes"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            if scanning {
                ProgressView().controlSize(.small)
            }
            Button {
                Task { await scan() }
            } label: {
                Label(L("重新扫描", "Rescan"), systemImage: "arrow.clockwise")
            }
            .disabled(scanning)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - 左侧风险清单

    private var leftListPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("过滤远程更新路径…", "Filter incoming paths…"), text: $filterText)
                    .textFieldStyle(.plain)
                if !filterText.isEmpty {
                    Button { filterText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
            .padding(8)

            Divider()

            List(selection: $selectedPath) {
                if !filteredConflicts.isEmpty {
                    Section {
                        ForEach(filteredConflicts) { entry in
                            radarRow(entry, isConflict: true)
                                .tag(entry.path)
                        }
                    } header: {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(L("预计冲突（本地与远程同时修改）· \(filteredConflicts.count)",
                                   "Likely Conflicts (Local & Remote Changed) · \(filteredConflicts.count)"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                }

                if !filteredSafe.isEmpty {
                    Section {
                        ForEach(filteredSafe) { entry in
                            radarRow(entry, isConflict: false)
                                .tag(entry.path)
                        }
                    } header: {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue)
                            Text(L("安全更新（本地干净，可直接拉取）· \(filteredSafe.count)",
                                   "Safe Updates (Clean Locally) · \(filteredSafe.count)"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.blue)
                        }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }

    private func radarRow(_ entry: StatusEntry, isConflict: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: isConflict ? "exclamationmark.triangle.fill" : remoteIcon(entry.reposItem))
                .foregroundStyle(isConflict ? .orange : remoteColor(entry.reposItem))
                .font(.caption)
                .frame(width: 14)

            VStack(alignment: .leading, spacing: 2) {
                Text((entry.relativePath as NSString).lastPathComponent)
                    .font(.callout.weight(isConflict ? .semibold : .regular))
                    .lineLimit(1)
                Text(entry.relativePath)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isConflict {
                Text("\(entry.effective.label) ⇄ \(remoteLabel(entry.reposItem))")
                    .font(.caption2)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.orange.opacity(0.16), in: Capsule())
                    .foregroundStyle(.orange)
            } else {
                Text(remoteLabel(entry.reposItem))
                    .font(.caption2)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(remoteColor(entry.reposItem).opacity(0.15), in: Capsule())
                    .foregroundStyle(remoteColor(entry.reposItem))
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - 右侧更新前对比预览

    private var rightPreviewPane: some View {
        VStack(spacing: 0) {
            if selectedIsConflict {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(L("该文件在本地与远程均有修改，更新可能产生冲突", "Both local and remote modified this file — update may conflict"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Picker("", selection: $compareWithLocal) {
                        Text(L("我的本地 vs 远程 HEAD", "My Local vs Remote HEAD")).tag(true)
                        Text(L("旧 BASE vs 远程 HEAD", "BASE vs Remote HEAD")).tag(false)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 310)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.orange.opacity(0.09))
                Divider()
            }

            DiffView(request: diffRequest)
        }
    }

    // MARK: - 底部操作栏

    private var footerBar: some View {
        let safePaths = summary.safeFileUpdatePaths
        return HStack(spacing: 10) {
            if !summary.likelyConflicts.isEmpty && !safePaths.isEmpty {
                Button {
                    Task { await updateSafeOnly(safePaths) }
                } label: {
                    Label(L("仅拉取安全的 \(safePaths.count) 项（跳过冲突）", "Pull \(safePaths.count) Safe Item(s) Only"),
                          systemImage: "shield.checkered")
                }
                .buttonStyle(.bordered)
                .disabled(ops.isBusy || scanning)
                .help(L("仅更新不会冲突的文件，暂跳过预计冲突的文件", "Update only non-conflicting files and skip likely conflicts for now"))
            }

            Spacer()

            Button(L("关闭", "Close")) { dismiss() }
                .keyboardShortcut(.cancelAction)

            if summary.totalIncoming > 0 {
                Button {
                    Task { await updateAll() }
                } label: {
                    Label(L("全部更新 (\(summary.totalIncoming) 项)", "Update All (\(summary.totalIncoming))"),
                          systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(ops.isBusy || scanning)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - 动作

    private func filter(_ items: [StatusEntry]) -> [StatusEntry] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return items }
        return items.filter { $0.relativePath.localizedCaseInsensitiveContains(q) }
    }

    private func scan() async {
        scanning = true
        error = nil
        defer { scanning = false }
        let c = model.client
        let wcPath = wc.path
        do {
            let info = try await c.info(wcPath)
            remoteRootURL = info.url
            let entries = try await c.status(wcPath, showUpdates: true, noIgnore: false, authURL: info.url)
            let classified = IncomingRadarClassifier.classify(entries)
            summary = classified
            WorkspaceMonitor.shared.syncFromEntries(entries, for: wc.ref.id, includeIncoming: true)
            if selectedPath == nil || !(classified.likelyConflicts + classified.safeUpdates).contains(where: { $0.path == selectedPath }) {
                selectedPath = classified.likelyConflicts.first?.path ?? classified.safeUpdates.first?.path
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func updateSafeOnly(_ paths: [String]) async {
        guard !paths.isEmpty else { return }
        let auth = remoteRootURL.isEmpty ? wc.authURL : remoteRootURL
        let ok = await ops.perform(L("仅更新安全的 \(paths.count) 项", "Update \(paths.count) Safe Item(s)")) { c, h, out in
            let rev = try await c.update(paths, parents: true, authURL: auth, handle: h, onLine: out)
            return rev.map { L10n.t("已安全拉取至 r\($0)", "Safely updated to r\($0)") }
        }
        if ok {
            await wc.reload(ops)
            await scan()
        }
    }

    private func updateAll() async {
        if !summary.likelyConflicts.isEmpty {
            let names = summary.likelyConflicts.prefix(6).map { $0.relativePath }.joined(separator: "\n")
            let more = summary.likelyConflicts.count > 6 ? L("\n…等共 \(summary.likelyConflicts.count) 项", "\n…and more") : ""
            guard AuthPrompter.confirm(
                L("确认全部更新（含 \(summary.likelyConflicts.count) 项预计冲突）？",
                  "Update All (including \(summary.likelyConflicts.count) likely conflict(s))?"),
                L("以下文件本地与远程均有改动，更新后可能需要合并冲突：\n\(names)\(more)",
                  "These files changed both locally and remotely and may conflict:\n\(names)\(more)"),
                ok: L("仍然全部更新", "Update All Anyway")
            ) else { return }
        }
        await WCActions.update(wc, ops: ops)
        await wc.reload(ops)
        await scan()
        if summary.totalIncoming == 0 {
            dismiss()
        }
    }

    private func remoteLabel(_ k: StatusKind?) -> String {
        switch k {
        case .added: return L("远程新增", "Remote Added")
        case .deleted: return L("远程删除", "Remote Deleted")
        case .modified: return L("远程修改", "Remote Modified")
        case .replaced: return L("远程替换", "Remote Replaced")
        default: return L("远程更新", "Remote Update")
        }
    }

    private func remoteIcon(_ k: StatusKind?) -> String {
        switch k {
        case .added: return "plus.circle.fill"
        case .deleted: return "minus.circle.fill"
        default: return "arrow.down.circle.fill"
        }
    }

    private func remoteColor(_ k: StatusKind?) -> Color {
        switch k {
        case .added: return .green
        case .deleted: return .red
        default: return .blue
        }
    }
}
