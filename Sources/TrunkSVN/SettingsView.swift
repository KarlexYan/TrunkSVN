import AppKit
import SVNKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(WorkspaceMonitor.self) private var monitor

    @State private var svnVersion: String = ""
    @State private var keys: [String] = []
    @State private var finderExtStatus: (installed: Bool, enabled: Bool) = (false, false)
    @State private var signStatus: LocalCodeSigner.Status?
    @State private var signingInProgress = false
    @State private var signingProgressText = ""
    @State private var signingError: String?

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label(L("通用", "General"), systemImage: "gearshape") }

            credentialsTab
                .tabItem { Label(L("账号与凭据", "Credentials"), systemImage: "key.fill") }
        }
        .padding(16)
        .frame(width: 580, height: 590)
        .task {
            await checkVersion()
            refreshCredentials()
            finderExtStatus = FinderBridge.extensionStatus()
            signStatus = await LocalCodeSigner.inspect()
        }
    }

    private var generalTab: some View {
        Form {
            Section(L("界面模式 / Workspace Mode", "Workspace Mode")) {
                Picker(L("工作模式", "Mode"), selection: Bindable(model).interfaceMode) {
                    ForEach(InterfaceMode.allCases) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                Text(model.isLiteMode
                     ? L("精简模式（⇧⌘L 可随时切换）：只保留核心提交/更新/还原/日志/清理、Finder 扩展、仓库浏览器、压缩目录树、词级 Diff、ignore-on-commit 与外部编辑器解冲突；自动隐藏冲突雷达、防呆安检、自定义分组、Blame、增量包、跨分支对比、分支合并、锁管理及顶部状态栏常驻监控。",
                         "Lite Mode (⇧⌘L to toggle anytime): keeps core SVN operations, Finder extension, Repo Browser, Compact Tree, Word Diff, ignore-on-commit, and external conflict resolution; hides Conflict Radar, Pre-Commit Guard, custom changelists, Blame, patch export, branch/merge/locks, and menu bar monitoring.")
                     : L("完整模式（⇧⌘L 可随时切换）：展示全部进阶工具与工作台功能。如果日常代码操作主要在 IDEA 内完成，可切换为「精简模式」获得更纯粹的界面。",
                         "Full Mode (⇧⌘L to toggle anytime): shows all advanced tools. Switch to Lite Mode if you perform most daily operations inside IntelliJ IDEA."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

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

                if !model.isLiteMode {
                    Toggle(L("在顶部状态栏显示监控图标", "Show monitor icon in menu bar"),
                           isOn: Bindable(model).showMenuBarIcon)
                }
            }

            Section(L("外部编辑器", "External Editor")) {
                HStack {
                    LabeledContent(L("默认外部编辑器", "Default External Editor")) {
                        Text(model.preferredEditorPath.isEmpty
                             ? L("系统默认应用", "System Default App")
                             : URL(fileURLWithPath: model.preferredEditorPath).deletingPathExtension().lastPathComponent)
                            .foregroundStyle(.secondary)
                    }
                    Button(L("选择应用…", "Choose…")) {
                        if let picked = Shell.chooseApplication(title: L("选择外部代码编辑器", "Choose External Code Editor")) {
                            model.preferredEditorPath = picked
                        }
                    }
                    if !model.preferredEditorPath.isEmpty {
                        Button(L("重置", "Reset")) { model.preferredEditorPath = "" }
                    }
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

            Section(model.isLiteMode ? L("日志", "Log") : L("日志与监控", "Log & Monitor")) {
                Picker(L("日志每次加载条数", "Log Page Size"), selection: Bindable(model).logPageSize) {
                    Text("50").tag(50)
                    Text("100").tag(100)
                    Text("200").tag(200)
                    Text("500").tag(500)
                }

                if !model.isLiteMode {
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

            if !model.isLiteMode {
                Section(L("提交前防呆安检 (Pre-Commit Guard)", "Pre-Commit Guard")) {
                    Toggle(L("提交前自动扫描勾选文件风险", "Scan checked files for risks before committing"),
                           isOn: Bindable(model).preCommitGuardEnabled)

                    if model.preCommitGuardEnabled {
                        Toggle(L("拦截残留冲突标记（<<<<<<< / ======= / >>>>>>>）", "Block unresolved conflict markers (<<<<<<< / >>>>>>>)"),
                               isOn: Bindable(model).guardConflictMarkers)
                        Toggle(L("提醒疑似密钥与本地私有配置（.env / *.key / local.properties 等）", "Warn on secrets & local-only configs (.env, *.key, local.properties)"),
                               isOn: Bindable(model).guardSensitiveFiles)
                        HStack {
                            Toggle(L("提醒超大文件", "Warn on large files"),
                                   isOn: Bindable(model).guardLargeFiles)
                            Spacer()
                            Picker("", selection: Bindable(model).guardLargeFileMB) {
                                Text("5 MB").tag(5)
                                Text("10 MB").tag(10)
                                Text("20 MB").tag(20)
                                Text("50 MB").tag(50)
                                Text("100 MB").tag(100)
                            }
                            .labelsHidden()
                            .frame(width: 96)
                            .disabled(!model.guardLargeFiles)
                        }
                        Toggle(L("提醒常见调试打印语句（System.out.println / console.log / debugger）", "Warn on debug statements (System.out.println / console.log / debugger)"),
                               isOn: Bindable(model).guardDebugStatements)
                    }
                }
            }

            Section(L("软件更新", "Software Updates")) {
                let updater = UpdateManager.shared
                LabeledContent(L("当前版本", "Current Version"), value: "v\(updater.currentVersion)")
                Toggle(L("自动检查 GitHub 新版本更新", "Automatically check GitHub for new releases"),
                       isOn: Bindable(model).autoCheckUpdates)
                HStack(spacing: 10) {
                    Button {
                        Task { await updater.checkNow(interactive: true) }
                    } label: {
                        if updater.checking {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text(L("检查中…", "Checking…"))
                            }
                        } else {
                            Text(L("立即检查更新…", "Check for Updates…"))
                        }
                    }
                    .disabled(updater.checking)

                    if let msg = updater.statusMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var credentialsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            signingStatusCard

            Divider()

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

            Text(model.credentialStorageMode == .keychain
                 ? L("密码由 macOS 系统登录钥匙串安全托管（磁盘不落明文、不存额外密钥文件），进程内已缓存避免单次会话重复读取。配合上方「一键配置本机签名」后，版本升级不再反复弹窗。",
                     "Credentials are secured by macOS Login Keychain and cached in memory per session. Enable Local Code Signing above so upgrades keep Keychain trust without repeated prompts.")
                 : L("密码仅在当前运行期间保存在内存中，退出 TrunkSVN 即彻底清除，不写入硬盘也不触碰系统钥匙串。",
                     "Credentials live only in memory for this session and are wiped on quit. Nothing is written to disk or Keychain."))
                .font(.caption)
                .foregroundStyle(.secondary)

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

    @ViewBuilder
    private var signingStatusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let s = signStatus {
                    Circle()
                        .fill(s.hasStableSignature ? Color.green : (s.needsUpgradeResign ? Color.orange : Color.secondary))
                        .frame(width: 8, height: 8)
                    Text(signingHeadline(s))
                        .font(.callout.weight(.medium))
                } else {
                    ProgressView().controlSize(.mini)
                    Text(L("正在检测应用代码签名状态…", "Checking code signing status…"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if signingInProgress {
                    ProgressView().controlSize(.small)
                } else if let s = signStatus, !s.hasStableSignature, s.isBundledApp {
                    Button(s.needsUpgradeResign
                           ? L("沿用本机证书重签并重启", "Re-sign & Relaunch")
                           : L("一键配置本机签名…", "Set Up Local Signing…")) {
                        runLocalSigning()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!s.isBundleWritable)
                }
            }

            if signingInProgress && !signingProgressText.isEmpty {
                Text(signingProgressText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let err = signingError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            } else if let s = signStatus {
                Text(signingDetail(s))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    }

    private func signingHeadline(_ s: LocalCodeSigner.Status) -> String {
        if s.hasStableSignature, let auth = s.currentAuthority {
            return L("固定代码签名已启用（\(auth)）", "Stable Code Signing Active (\(auth))")
        }
        if !s.isBundledApp {
            return L("开发调试运行模式（未打包 .app）", "Running Outside .app Bundle")
        }
        if s.needsUpgradeResign {
            return L("检测到已升级新版本，可一键沿用本机证书重签", "New Version Detected — Ready to Re-sign")
        }
        return L("当前为临时签名（升级版本后会重复弹钥匙串授权）", "Ad-hoc Signed (Keychain Prompts After Updates)")
    }

    private func signingDetail(_ s: LocalCodeSigner.Status) -> String {
        if s.hasStableSignature {
            return L("macOS 登录钥匙串可稳定识别 TrunkSVN 身份；首次授权「始终允许」后，后续升级沿用此证书即可免弹窗。",
                     "macOS Keychain recognizes TrunkSVN consistently. After granting \"Always Allow\" once, future re-signed upgrades keep Keychain trust.")
        }
        if !s.isBundledApp {
            return L("请使用打包后的 TrunkSVN.app 运行后再配置本机代码签名。",
                     "Launch the packaged TrunkSVN.app bundle to configure local code signing.")
        }
        if !s.isBundleWritable {
            return L("当前应用位于只读位置，请先把 TrunkSVN.app 拖到「应用程序」文件夹后再重新打开配置。",
                     "App bundle is in a read-only location. Move TrunkSVN.app to /Applications first.")
        }
        if s.needsUpgradeResign {
            return L("本机钥匙串已存在「\(LocalCodeSigner.certName)」证书。点击右侧按钮 1 秒重签并重启，即可无缝复用已保存的钥匙串密码。",
                     "Local certificate \"\(LocalCodeSigner.certName)\" is already installed. Click Re-sign & Relaunch to reuse Keychain items seamlessly.")
        }
        return L("自动生成 10 年期本机专属代码签名证书并重签 TrunkSVN.app（无需 Xcode，全程约 2 秒；仅首次需一次 Touch ID / 开机密码确认信任）。",
                 "Generates a 10-year local code-signing certificate and re-signs TrunkSVN.app (no Xcode required; one macOS trust prompt on first setup).")
    }

    private func runLocalSigning() {
        signingError = nil
        signingInProgress = true
        signingProgressText = L("正在准备本机签名…", "Preparing local signing…")
        Task {
            do {
                try await LocalCodeSigner.setupAndSignCurrentApp { step in
                    Task { @MainActor in signingProgressText = step }
                }
                signingInProgress = false
                LocalCodeSigner.relaunchCurrentApp()
            } catch {
                signingInProgress = false
                signingProgressText = ""
                signingError = error.localizedDescription
                signStatus = await LocalCodeSigner.inspect()
            }
        }
    }

    private func refreshCredentials() {
        keys = CredentialStore.allKeys()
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
