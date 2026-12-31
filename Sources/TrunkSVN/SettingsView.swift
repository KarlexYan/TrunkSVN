import AppKit
import SVNKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(WorkspaceMonitor.self) private var monitor

    @State private var svnVersion: String = ""
    @State private var keys: [String] = []
    @State private var legacyKeychainCount: Int = 0
    @State private var finderExtStatus: (installed: Bool, enabled: Bool) = (false, false)

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label(L("通用", "General"), systemImage: "gearshape") }

            credentialsTab
                .tabItem { Label(L("账号与凭据", "Credentials"), systemImage: "key.fill") }
        }
        .padding(16)
        .frame(width: 560, height: 550)
        .task {
            await checkVersion()
            refreshCredentials()
            finderExtStatus = FinderBridge.extensionStatus()
        }
    }

    private var generalTab: some View {
        Form {
            Section(L("外观与语言 / Appearance & Language", "Appearance & Language")) {
                Picker(L("外观主题", "Appearance"), selection: Bindable(model).theme) {
                    ForEach(AppTheme.allCases) { t in
                        Label(t.displayName, systemImage: t.icon).tag(t)
                    }
                }
                .pickerStyle(.segmented)

                Picker(L("显示语言", "Display Language"), selection: Bindable(model).language) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .onChange(of: model.language) { _, _ in
                    model.bumpRefresh()
                }
            }

            Section(L("SVN 命令行", "SVN CLI")) {
                HStack {
                    TextField(L("svn 路径", "svn path"), text: Bindable(model).svnPath)
                    Button(L("自动查找", "Auto Detect")) {
                        if let p = SVNConfig.locateSVN() {
                            model.svnPath = p
                            Task { await checkVersion() }
                        }
                    }
                    Button(L("检测", "Verify")) { Task { await checkVersion() } }
                }
                LabeledContent(L("当前版本", "Version"), value: svnVersion.isEmpty ? L("检测中…", "Checking…") : svnVersion)
                Toggle(L("信任自签名 / 异常 HTTPS 服务器证书", "Trust self-signed / untrusted HTTPS certificates"),
                       isOn: Bindable(model).trustServerCert)
                Toggle(L("兼容旧版 HTTPS/TLS 1.0–1.1 服务器（企业旧版 VisualSVN）", "Allow legacy TLS 1.0/1.1 servers (older corporate VisualSVN)"),
                       isOn: Bindable(model).allowLegacyTLS)
            }

            Section(L("日志与监控", "Log & Monitor")) {
                Picker(L("日志每次加载条数", "Log Page Size"), selection: Bindable(model).logPageSize) {
                    Text("50").tag(50)
                    Text("100").tag(100)
                    Text("200").tag(200)
                    Text("500").tag(500)
                }

                Picker(L("后台静默检查远程更新", "Background Remote Check"), selection: Bindable(model).monitorIntervalMinutes) {
                    Text(L("关闭", "Off")).tag(0)
                    Text(L("每 5 分钟", "Every 5 min")).tag(5)
                    Text(L("每 10 分钟", "Every 10 min")).tag(10)
                    Text(L("每 30 分钟", "Every 30 min")).tag(30)
                    Text(L("每 60 分钟", "Every 60 min")).tag(60)
                }
                .onChange(of: model.monitorIntervalMinutes) { _, _ in
                    monitor.restartTimer()
                }

                Toggle(L("发现远程新提交时发送 macOS 系统通知", "Send macOS notification on new remote commits"),
                       isOn: Bindable(model).notifyOnRemoteChanges)
                    .disabled(model.monitorIntervalMinutes == 0)
            }

            Section(L("Finder 扩展（右键菜单与状态角标）", "Finder Extension (Context Menu & Badges)")) {
                LabeledContent(L("扩展状态", "Status")) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(finderExtStatus.enabled ? Color.green : (finderExtStatus.installed ? Color.orange : Color.secondary))
                            .frame(width: 8, height: 8)
                        Text(finderExtStatus.enabled
                             ? L("已启用", "Enabled")
                             : (finderExtStatus.installed ? L("已安装，需在系统设置中勾选启用", "Installed (enable in System Settings)") : L("未检测到（需运行打包后的 .app）", "Not registered (run bundled .app)")))
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    if !finderExtStatus.enabled {
                        Button(L("一键启用扩展", "Enable Extension")) {
                            FinderBridge.enableExtension()
                            FinderBridge.shared.scheduleRefresh(delayMs: 0)
                            finderExtStatus = FinderBridge.extensionStatus()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button(L("打开系统扩展设置…", "Open System Extensions…")) {
                        if let u = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences") {
                            NSWorkspace.shared.open(u)
                        }
                    }
                    Button(L("立即刷新 Finder 角标", "Refresh Finder Badges")) {
                        FinderBridge.shared.scheduleRefresh(delayMs: 0)
                        finderExtStatus = FinderBridge.extensionStatus()
                    }
                }
                Text(L("提示：若同时装有其他 SVN Finder 扩展（如 SnailSVN），建议在系统扩展设置中只勾选 TrunkSVN 以免角标冲突。",
                       "Tip: If another SVN Finder extension (e.g. SnailSVN) is enabled on the same folder, disable it in System Settings to avoid badge conflicts."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var credentialsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L("登录 SVN 仓库时默认记住账号密码", "Remember SVN credentials by default"),
                   isOn: Bindable(model).savePasswords)

            HStack {
                Text(L("凭据存储方式", "Credential Storage"))
                Spacer()
                Picker("", selection: Bindable(model).credentialStorageMode) {
                    ForEach(CredentialStorageMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
                .onChange(of: model.credentialStorageMode) { _, _ in
                    refreshCredentials()
                }
            }

            Text(model.credentialStorageMode == .localEncrypted
                 ? L("采用 AES-256-GCM 加密保存在仅当前用户可读（0600）的本地凭据库中，版本升级与后台更新检查不会反复弹出 macOS 钥匙串密码框。",
                     "Encrypted with AES-256-GCM in an owner-only (0600) local vault. Upgrades and background checks never trigger macOS Keychain prompts.")
                 : L("保存在 macOS 登录钥匙串中。注意：未经过 Apple 开发者证书签名的版本每次升级后，系统钥匙串都会重新请求输入开机密码授权。",
                     "Stored in macOS Login Keychain. Note: ad-hoc signed builds will prompt for your macOS Keychain password again after every upgrade."))
                .font(.caption)
                .foregroundStyle(.secondary)

            if model.credentialStorageMode == .localEncrypted && legacyKeychainCount > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle").foregroundStyle(.blue)
                    Text(L("检测到旧版 macOS 钥匙串中仍有 \(legacyKeychainCount) 条历史记录（已不再读取，不会再弹窗）",
                           "\(legacyKeychainCount) legacy macOS Keychain item(s) found (no longer read, won't prompt)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L("清理旧记录", "Clean Up")) {
                        CredentialStore.clearLegacyKeychainItems()
                        refreshCredentials()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            }

            Text(L("已保存的仓库凭据（按协议 + 主机区分）：", "Saved repository credentials (keyed by scheme + host):"))
                .font(.caption).foregroundStyle(.secondary)

            if keys.isEmpty {
                Text(L("暂无保存的账号密码。连接需要认证的仓库时会自动弹出登录框并保存。",
                       "No saved credentials yet. You will be prompted when connecting to an authenticated repository."))
                    .font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            } else {
                List(keys, id: \.self) { key in
                    HStack {
                        Image(systemName: "key.fill").foregroundStyle(.orange)
                        VStack(alignment: .leading) {
                            Text(key).font(.callout)
                            if let user = CredentialStore.username(for: key) {
                                Text(L("用户名：\(user)", "Username: \(user)")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button(L("修改", "Edit")) { editCredential(key: key) }.controlSize(.small)
                        Button(L("删除", "Delete"), role: .destructive) {
                            CredentialStore.delete(key: key)
                            refreshCredentials()
                        }
                        .controlSize(.small)
                    }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
            }

            HStack {
                Button(L("手动添加仓库账号…", "Add Credential…")) { addCredential() }
                Spacer()
                Button(L("刷新列表", "Refresh")) { refreshCredentials() }
            }
        }
    }

    private func refreshCredentials() {
        keys = CredentialStore.allKeys()
        legacyKeychainCount = model.credentialStorageMode == .localEncrypted
            ? CredentialStore.legacyKeychainKeys().count
            : 0
    }

    private func checkVersion() async {
        do {
            svnVersion = try await model.client.version()
        } catch {
            svnVersion = L("未找到：\(error.localizedDescription)", "Not found: \(error.localizedDescription)")
        }
    }

    private func addCredential() {
        guard let url = AuthPrompter.input(L("添加仓库账号", "Add Repository Credential"),
                                           detail: L("输入仓库 URL（如 https://svn.company.com:8443）：", "Repository URL (e.g. https://svn.company.com:8443):")),
              let key = CredentialStore.key(for: url.trimmingCharacters(in: .whitespaces)) else { return }
        editCredential(key: key)
    }

    private func editCredential(key: String) {
        if let (cred, save) = AuthPrompter.prompt(
            key: key,
            message: L("输入该主机的 SVN 账号和密码", "Enter SVN username and password for this host"),
            lastUser: CredentialStore.username(for: key),
            defaultSave: true
        ), save {
            CredentialStore.save(cred, key: key)
            refreshCredentials()
        }
    }
}
