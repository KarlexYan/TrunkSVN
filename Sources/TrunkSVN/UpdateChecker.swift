import AppKit
import Observation
import SVNKit
import SwiftUI

/// 应用内 GitHub 新版本检查管理器
@MainActor @Observable
final class UpdateManager {
    static let shared = UpdateManager()

    private let defaults = UserDefaults.standard
    private let lastCheckKey = "updateLastCheckTimestamp"
    private let skippedVersionKey = "updateSkippedVersion"

    var checking = false
    var availableRelease: GitHubReleaseInfo?
    var bannerDismissed = false
    var showUpdateSheet = false
    var statusMessage: String?

    var skippedVersion: String {
        didSet { defaults.set(skippedVersion, forKey: skippedVersionKey) }
    }

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.5.0-alpha"
    }

    /// 首页是否显示新版本更新横幅
    var shouldShowBanner: Bool {
        guard let rel = availableRelease, !bannerDismissed else { return false }
        return rel.version != skippedVersion
    }

    private init() {
        skippedVersion = defaults.string(forKey: skippedVersionKey) ?? ""
    }

    /// 启动后自动静默检查（开启自动检查且距上次检查超过 12 小时）
    func checkInBackgroundIfDue() {
        guard AppModel.shared.autoCheckUpdates else { return }
        let last = defaults.double(forKey: lastCheckKey)
        let now = Date().timeIntervalSince1970
        if last > 0 && (now - last) < 12 * 3600 { return }
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            await checkNow(interactive: false)
        }
    }

    /// 检查 GitHub Latest Release；interactive = true 时无论结果如何都会给用户明确反馈
    func checkNow(interactive: Bool) async {
        guard !checking else { return }
        checking = true
        if interactive { statusMessage = L("正在检查新版本…", "Checking for updates…") }
        defer { checking = false }

        do {
            let latest = try await GitHubUpdateClient.fetchLatest()
            checking = false
            defaults.set(Date().timeIntervalSince1970, forKey: lastCheckKey)
            if AppVersion.isNewer(latest.version, than: currentVersion) {
                availableRelease = latest
                bannerDismissed = false
                statusMessage = L("发现新版本 v\(latest.version)", "New version v\(latest.version) available")
                if interactive {
                    showUpdateSheet = true
                }
            } else {
                availableRelease = nil
                statusMessage = L("当前已是最新版本 (v\(currentVersion))", "You're up to date (v\(currentVersion))")
                if interactive {
                    // 先让 SwiftUI 刷新掉「检查中…」按钮状态，再弹模态提示框
                    try? await Task.sleep(nanoseconds: 20_000_000)
                    let alert = NSAlert()
                    alert.messageText = L("当前已是最新版本", "TrunkSVN is Up to Date")
                    alert.informativeText = L("当前版本 v\(currentVersion) 已是 GitHub 上发布的最新版本（\(latest.tagName)）。",
                                              "TrunkSVN v\(currentVersion) is the latest version available (\(latest.tagName)).")
                    alert.addButton(withTitle: L("好的", "OK"))
                    alert.runModal()
                }
            }
        } catch {
            checking = false
            statusMessage = error.localizedDescription
            if interactive {
                try? await Task.sleep(nanoseconds: 20_000_000)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L("检查更新失败", "Update Check Failed")
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: L("确定", "OK"))
                alert.addButton(withTitle: L("打开 GitHub Releases", "Open GitHub Releases"))
                if alert.runModal() == .alertSecondButtonReturn,
                   let u = URL(string: "https://github.com/KarlexYan/TrunkSVN/releases") {
                    NSWorkspace.shared.open(u)
                }
            }
        }
    }

    func skipAvailableRelease() {
        if let v = availableRelease?.version {
            skippedVersion = v
        }
        bannerDismissed = true
        showUpdateSheet = false
    }
}

/// 发现新版本详情弹窗
struct UpdateAvailableSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let updater = UpdateManager.shared

    var body: some View {
        if let release = updater.availableRelease {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    TrunkSVNLogo()
                        .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("发现 TrunkSVN 新版本", "A New Version of TrunkSVN is Available"))
                            .font(.title3.weight(.bold))
                        HStack(spacing: 8) {
                            Text("v\(updater.currentVersion)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            Image(systemName: "arrow.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text("v\(release.version)")
                                .font(.caption.weight(.semibold).monospaced())
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Color.green.opacity(0.18), in: Capsule())
                                .foregroundStyle(.green)
                            if let size = release.assetSize {
                                Text("· \(Fmt.size(size))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let date = release.publishedAt {
                                Text("· \(Fmt.date(date))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer()
                }

                Divider()

                Text(L("更新内容", "Release Notes"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ScrollView {
                    Text(release.body.isEmpty ? L("暂无更新说明，点击下方前往 GitHub 查看。", "No release notes provided.") : release.body)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))

                GuideCallout(
                    icon: "checkmark.seal.fill",
                    color: .blue,
                    title: L("无痛升级提示", "Smooth Upgrade Tip"),
                    text: L("下载解压替换 /Applications/TrunkSVN.app 后，首次打开时若之前配过「本机固定签名」，首页顶部会弹出「沿用签名并重启」横幅，点一下即可无缝继续使用钥匙串密码。",
                            "After replacing /Applications/TrunkSVN.app, click the \"Re-sign & Relaunch\" banner on first launch if you use Local Code Signing to keep Keychain trust seamlessly.")
                )

                HStack(spacing: 10) {
                    Button(L("跳过此版本", "Skip This Version")) {
                        updater.skipAvailableRelease()
                        dismiss()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)

                    Spacer()

                    Button(L("稍后提醒", "Later")) {
                        updater.bannerDismissed = true
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)

                    Button(L("查看发布页", "View on GitHub")) {
                        NSWorkspace.shared.open(release.htmlURL)
                    }

                    Button {
                        NSWorkspace.shared.open(release.downloadURL ?? release.htmlURL)
                        dismiss()
                    } label: {
                        Label(L("下载安装包", "Download Update"), systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 600, height: 480)
        }
    }
}
