import AppKit
import Observation
import SVNKit
import SwiftUI
import UserNotifications

struct RepoSummary: Sendable, Hashable {
    var localChanges: Int = 0
    var conflicts: Int = 0
    var incoming: Int = 0
    var lastChecked: Date?
    var error: String?
}

/// 多仓库聚合监控：定期静默执行 svn status -u，发现新远程提交时发 macOS 通知，并驱动侧边栏与菜单栏状态
@MainActor @Observable
final class WorkspaceMonitor {
    static let shared = WorkspaceMonitor()

    var summaries: [UUID: RepoSummary] = [:]
    var checking = false
    private var timerTask: Task<Void, Never>?
    private var lastNotifiedIncoming: [UUID: Int] = [:]
    private var notificationAuthorized = false

    private init() {}

    var totalIncoming: Int { summaries.values.reduce(0) { $0 + $1.incoming } }
    var totalLocal: Int { summaries.values.reduce(0) { $0 + $1.localChanges } }
    var totalConflicts: Int { summaries.values.reduce(0) { $0 + $1.conflicts } }

    func start() {
        requestNotificationPermissionIfBundled()
        restartTimer()
        Task { await checkAll(remote: false) }
    }

    func restartTimer() {
        timerTask?.cancel()
        let mins = AppModel.shared.monitorIntervalMinutes
        guard mins > 0 else { return }
        timerTask = Task { [weak self] in
            // 启动 20 秒后做首次静默远程检查，之后按间隔轮询
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                await self?.checkAll(remote: true)
                let interval = max(1, AppModel.shared.monitorIntervalMinutes)
                try? await Task.sleep(for: .seconds(interval * 60))
            }
        }
    }

    /// 静默检查所有工作副本（不弹登录弹窗，用钥匙串已有凭据）
    func checkAll(remote: Bool) async {
        guard !checking else { return }
        let copies = AppModel.shared.workingCopies
        guard !copies.isEmpty else { return }
        checking = true
        defer { checking = false }

        // 后台监控使用静默客户端，不主动打断用户弹登录框
        let cfg = SVNConfig(svnPath: AppModel.shared.svnPath, trustServerCert: AppModel.shared.trustServerCert, allowLegacyTLS: AppModel.shared.allowLegacyTLS)
        let silentClient = SVNClient(config: cfg, auth: .keychainOnly)

        for ref in copies {
            if Task.isCancelled { break }
            do {
                let info = try await silentClient.info(ref.path)
                let entries = try await silentClient.status(ref.path, showUpdates: remote, noIgnore: false, authURL: info.url)
                let local = entries.filter {
                    $0.effective != .normal && $0.effective != .none && $0.effective != .unversioned && $0.effective != .ignored
                }.count
                let conflicts = entries.filter(\.isConflicted).count
                let incoming = entries.filter(\.hasIncoming).count

                let prev = summaries[ref.id]
                let finalIncoming = remote ? incoming : (prev?.incoming ?? 0)
                summaries[ref.id] = RepoSummary(
                    localChanges: local, conflicts: conflicts, incoming: finalIncoming,
                    lastChecked: Date(), error: nil)

                if remote && incoming > 0 && AppModel.shared.notifyOnRemoteChanges {
                    let prevNotified = lastNotifiedIncoming[ref.id] ?? 0
                    if incoming > prevNotified {
                        sendNotification(
                            title: L("SVN 远程更新 — \(ref.name)", "SVN Remote Updates — \(ref.name)"),
                            body: L("发现 \(incoming) 项远程仓库变更，点击查看或更新。", "\(incoming) incoming remote change(s) detected.")
                        )
                        lastNotifiedIncoming[ref.id] = incoming
                    }
                } else if remote && incoming == 0 {
                    lastNotifiedIncoming[ref.id] = 0
                }
            } catch {
                var s = summaries[ref.id] ?? RepoSummary()
                s.error = error.localizedDescription
                s.lastChecked = Date()
                summaries[ref.id] = s
            }
        }
    }

    private func requestNotificationPermissionIfBundled() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Task { @MainActor in self.notificationAuthorized = granted }
        }
    }

    private func sendNotification(title: String, body: String) {
        if Bundle.main.bundleIdentifier != nil && notificationAuthorized {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req)
        }
    }
}

/// 顶部菜单栏常驻助手视图
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(WorkspaceMonitor.self) private var monitor
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var updatingID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("TrunkSVN 仓库监控", "TrunkSVN Monitor")).font(.headline)
                Spacer()
                if monitor.checking {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        Task { await monitor.checkAll(remote: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .help(L("立即检查所有仓库远程更新", "Check all repositories for remote updates"))
                }
            }

            Divider()

            if model.workingCopies.isEmpty {
                Text(L("尚未添加本地工作副本", "No working copies added yet"))
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(model.workingCopies) { ref in
                    let sum = monitor.summaries[ref.id]
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ref.name).font(.callout).bold().lineLimit(1)
                            HStack(spacing: 6) {
                                if let sum {
                                    if sum.conflicts > 0 {
                                        Text(L("⚠ \(sum.conflicts) 冲突", "⚠ \(sum.conflicts) conflict(s)")).foregroundStyle(.orange)
                                    }
                                    if sum.incoming > 0 {
                                        Text(L("↓ \(sum.incoming) 远程更新", "↓ \(sum.incoming) incoming")).foregroundStyle(.blue)
                                    }
                                    if sum.localChanges > 0 {
                                        Text(L("↑ \(sum.localChanges) 本地改动", "↑ \(sum.localChanges) local")).foregroundStyle(.red)
                                    }
                                    if sum.conflicts == 0 && sum.incoming == 0 && sum.localChanges == 0 {
                                        Text(sum.error == nil ? L("✓ 已同步", "✓ Up to date") : L("检查失败", "Check failed"))
                                            .foregroundStyle(sum.error == nil ? .green : .secondary)
                                    }
                                } else {
                                    Text(L("待检查", "Pending")).foregroundStyle(.secondary)
                                }
                            }
                            .font(.caption2)
                        }
                        Spacer()
                        if updatingID == ref.id {
                            ProgressView().controlSize(.small)
                        } else {
                            Button(L("更新", "Update")) { quickUpdate(ref) }
                                .controlSize(.small)
                        }
                        Button(L("打开", "Open")) {
                            model.selection = .workingCopy(ref.id)
                            activateMainWindow()
                        }
                        .controlSize(.small)
                    }
                    .padding(.vertical, 2)
                }
            }

            Divider()

            HStack {
                Button(L("打开主窗口", "Open Main Window")) { activateMainWindow() }
                Button(L("设置…", "Settings…")) { openSettingsWindow() }
                Spacer()
                Button(L("退出", "Quit")) { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 320)
        .onAppear {
            WindowRouter.shared.openMain = { openWindow(id: "main") }
        }
    }

    private func activateMainWindow() {
        WindowRouter.shared.openMain = { openWindow(id: "main") }
        WindowRouter.shared.showMainWindow()
    }

    private func openSettingsWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            NSApp.activate(ignoringOtherApps: true)
            for w in NSApp.windows where w.identifier?.rawValue.contains("Settings") == true {
                w.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func quickUpdate(_ ref: WorkingCopyRef) {
        updatingID = ref.id
        Task {
            defer { updatingID = nil }
            let c = model.client
            if let info = try? await c.info(ref.path) {
                _ = try? await c.update([ref.path], authURL: info.url)
                model.bumpRefresh()
                await monitor.checkAll(remote: true)
            }
        }
    }
}
