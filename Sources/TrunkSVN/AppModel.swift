import AppKit
import Observation
import SVNKit
import SwiftUI
import UniformTypeIdentifiers

struct WorkingCopyRef: Codable, Hashable, Identifiable {
    var id = UUID()
    var path: String
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

/// 日志窗口的打开参数
struct LogTarget: Codable, Hashable {
    var target: String        // 本地路径或 URL
    var title: String
    var wcPath: String?       // 来自工作副本时，可执行「更新到此版本」等操作
}

/// 远程分支/版本差异对比窗口参数
struct RemoteCompareTarget: Codable, Hashable {
    var oldURL: String
    var oldRev: String = "HEAD"
    var newURL: String
    var newRev: String = "HEAD"
}

/// 代码追溯（svn blame / Annotate）窗口参数
struct BlameTarget: Codable, Hashable {
    var target: String        // 本地路径或远程 URL
    var title: String
    var revision: Int? = nil
    var pegRevision: Int? = nil
    var authURL: String? = nil
    var wcPath: String? = nil
}

enum SidebarItem: Hashable {
    case workingCopy(UUID)
    case repoBrowser(String?)
}

/// 界面模式：完整工作台 / 精简模式（IDEA 伴侣）
enum InterfaceMode: String, CaseIterable, Identifiable, Codable {
    case full
    case lite

    var id: String { rawValue }

    @MainActor var displayName: String {
        switch self {
        case .full: return L("完整模式", "Full Mode")
        case .lite: return L("精简模式（IDEA 伴侣）", "Lite Mode (IDE Companion)")
        }
    }

    @MainActor var shortName: String {
        switch self {
        case .full: return L("完整模式", "Full")
        case .lite: return L("精简模式", "Lite")
        }
    }
}

/// 应用外观主题：跟随系统 / 浅色 / 深色
enum AppTheme: String, CaseIterable, Identifiable, Codable {
    case system, light, dark
    var id: String { rawValue }

    @MainActor var displayName: String {
        switch self {
        case .system: return L("跟随系统", "System")
        case .light: return L("浅色模式", "Light")
        case .dark: return L("深色模式", "Dark")
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// 快捷双语函数：在 SwiftUI 视图中自动建立对 AppModel.shared.language 的依赖，切换语言立即生效
@MainActor
@inline(__always)
func L(_ zh: String, _ en: String) -> String {
    _ = AppModel.shared.language
    return L10n.t(zh, en)
}

/// 全局状态：设置、工作副本列表、收藏的仓库地址、提交信息历史
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    private let defaults = UserDefaults.standard

    var language: AppLanguage {
        didSet {
            L10n.language = language
            FinderBridge.shared.scheduleRefresh(delayMs: 50)
        }
    }
    var theme: AppTheme {
        didSet {
            defaults.set(theme.rawValue, forKey: "appTheme")
            theme.apply()
        }
    }
    var interfaceMode: InterfaceMode {
        didSet {
            defaults.set(interfaceMode.rawValue, forKey: "interfaceMode")
            WorkspaceMonitor.shared.restartTimer()
            FinderBridge.shared.scheduleRefresh(delayMs: 50)
        }
    }
    var isLiteMode: Bool { interfaceMode == .lite }
    /// 精简模式下自动隐藏顶部状态栏常驻图标，且不覆盖用户在完整模式下的原始偏好
    var effectiveShowMenuBarIcon: Bool {
        get { !isLiteMode && showMenuBarIcon }
        set { showMenuBarIcon = newValue }
    }
    var svnPath: String { didSet { defaults.set(svnPath, forKey: "svnPath") } }
    var trustServerCert: Bool { didSet { defaults.set(trustServerCert, forKey: "trustServerCert") } }
    var allowLegacyTLS: Bool { didSet { defaults.set(allowLegacyTLS, forKey: "allowLegacyTLS") } }
    var logPageSize: Int { didSet { defaults.set(logPageSize, forKey: "logPageSize") } }
    var savePasswords: Bool { didSet { defaults.set(savePasswords, forKey: "savePasswords") } }
    var credentialStorageMode: CredentialStorageMode {
        didSet {
            CredentialStore.storageMode = credentialStorageMode
        }
    }
    /// 用户偏好的外部编辑器 .app 路径（空字符串表示使用系统默认应用）
    var preferredEditorPath: String { didSet { defaults.set(preferredEditorPath, forKey: "preferredEditorPath") } }
    /// 全局过滤开关：WorkingCopyModel.rebuildDerived() 依赖此属性，变更时需通知所有缓存实例刷新派生列表
    /// （若日后在此新增其他影响工作副本列表的全局过滤开关，需同样遍历 wcModels 调用 rebuildDerived()）
    var showUnversioned: Bool {
        didSet {
            defaults.set(showUnversioned, forKey: "showUnversioned")
            for m in wcModels.values { m.rebuildDerived() }
        }
    }
    /// 后台静默检查远程更新间隔（分钟），0 表示关闭
    var monitorIntervalMinutes: Int { didSet { defaults.set(monitorIntervalMinutes, forKey: "monitorIntervalMinutes") } }
    var notifyOnRemoteChanges: Bool { didSet { defaults.set(notifyOnRemoteChanges, forKey: "notifyOnRemoteChanges") } }
    /// 是否在顶部系统状态栏显示 TrunkSVN 图标
    var showMenuBarIcon: Bool { didSet { defaults.set(showMenuBarIcon, forKey: "showMenuBarIcon") } }
    /// 是否已完成首次启动的新手操作指引（false 时首次打开自动弹出，也可随时在「帮助」手动触发）
    var hasCompletedOnboarding: Bool { didSet { defaults.set(hasCompletedOnboarding, forKey: "hasCompletedOnboarding") } }
    /// 是否自动检查 GitHub 最新版本更新
    var autoCheckUpdates: Bool { didSet { defaults.set(autoCheckUpdates, forKey: "autoCheckUpdates") } }
    /// 提交前防呆安检配置
    var preCommitGuardEnabled: Bool { didSet { defaults.set(preCommitGuardEnabled, forKey: "preCommitGuardEnabled") } }
    var guardConflictMarkers: Bool { didSet { defaults.set(guardConflictMarkers, forKey: "guardConflictMarkers") } }
    var guardSensitiveFiles: Bool { didSet { defaults.set(guardSensitiveFiles, forKey: "guardSensitiveFiles") } }
    var guardLargeFiles: Bool { didSet { defaults.set(guardLargeFiles, forKey: "guardLargeFiles") } }
    var guardLargeFileMB: Int { didSet { defaults.set(guardLargeFileMB, forKey: "guardLargeFileMB") } }
    var guardDebugStatements: Bool { didSet { defaults.set(guardDebugStatements, forKey: "guardDebugStatements") } }

    var preCommitGuardConfig: PreCommitGuardConfig {
        PreCommitGuardConfig(
            enabled: preCommitGuardEnabled,
            checkConflictMarkers: guardConflictMarkers,
            checkSensitiveFiles: guardSensitiveFiles,
            checkLargeFiles: guardLargeFiles,
            largeFileThresholdMB: guardLargeFileMB,
            checkDebugStatements: guardDebugStatements
        )
    }
    var workingCopies: [WorkingCopyRef] {
        didSet {
            persist(workingCopies, "workingCopies")
            FinderBridge.shared.scheduleRefresh(delayMs: 50)
        }
    }
    var repoURLs: [String] { didSet { defaults.set(repoURLs, forKey: "repoURLs") } }
    /// 远程收藏地址的自定义别名映射（url -> alias，未设置时默认显示末级目录名）
    var repoAliases: [String: String] { didSet { defaults.set(repoAliases, forKey: "repoAliases") } }
    var recentURLs: [String] { didSet { defaults.set(recentURLs, forKey: "recentURLs") } }
    var messageHistory: [String] { didSet { defaults.set(messageHistory, forKey: "messageHistory") } }

    var selection: SidebarItem?
    /// 工作副本内容变化时自增，通知各视图刷新
    var refreshToken = 0
    /// 点击侧边栏蓝色 ↓N 徽章或右键触发冲突雷达时，待打开的工作副本 ID
    var pendingConflictRadarWCID: UUID?
    /// 持久化工作副本模型缓存：切换侧边栏工作副本或往返仓库浏览器时 0ms 瞬切并保留选中/勾选/草稿
    @ObservationIgnored private var wcModels: [UUID: WorkingCopyModel] = [:]

    func workingCopyModel(for ref: WorkingCopyRef) -> WorkingCopyModel {
        if let existing = wcModels[ref.id] { return existing }
        let created = WorkingCopyModel(ref: ref)
        wcModels[ref.id] = created
        return created
    }

    private init() {
        language = L10n.language
        theme = defaults.string(forKey: "appTheme").flatMap(AppTheme.init(rawValue:)) ?? .system
        interfaceMode = defaults.string(forKey: "interfaceMode").flatMap(InterfaceMode.init(rawValue:)) ?? .full
        svnPath = defaults.string(forKey: "svnPath") ?? SVNConfig.locateSVN() ?? "/opt/homebrew/bin/svn"
        trustServerCert = defaults.bool(forKey: "trustServerCert")
        allowLegacyTLS = defaults.object(forKey: "allowLegacyTLS") as? Bool ?? true
        logPageSize = defaults.object(forKey: "logPageSize") as? Int ?? 100
        savePasswords = defaults.object(forKey: "savePasswords") as? Bool ?? true
        credentialStorageMode = CredentialStore.storageMode
        preferredEditorPath = defaults.string(forKey: "preferredEditorPath") ?? ""
        showUnversioned = defaults.object(forKey: "showUnversioned") as? Bool ?? true
        monitorIntervalMinutes = defaults.object(forKey: "monitorIntervalMinutes") as? Int ?? 10
        notifyOnRemoteChanges = defaults.object(forKey: "notifyOnRemoteChanges") as? Bool ?? true
        showMenuBarIcon = defaults.object(forKey: "showMenuBarIcon") as? Bool ?? true
        hasCompletedOnboarding = defaults.bool(forKey: "hasCompletedOnboarding")
        autoCheckUpdates = defaults.object(forKey: "autoCheckUpdates") as? Bool ?? true
        preCommitGuardEnabled = defaults.object(forKey: "preCommitGuardEnabled") as? Bool ?? true
        guardConflictMarkers = defaults.object(forKey: "guardConflictMarkers") as? Bool ?? true
        guardSensitiveFiles = defaults.object(forKey: "guardSensitiveFiles") as? Bool ?? true
        guardLargeFiles = defaults.object(forKey: "guardLargeFiles") as? Bool ?? true
        guardLargeFileMB = defaults.object(forKey: "guardLargeFileMB") as? Int ?? 20
        guardDebugStatements = defaults.object(forKey: "guardDebugStatements") as? Bool ?? true
        workingCopies = (defaults.data(forKey: "workingCopies"))
            .flatMap { try? JSONDecoder().decode([WorkingCopyRef].self, from: $0) } ?? []
        repoURLs = defaults.stringArray(forKey: "repoURLs") ?? []
        repoAliases = (defaults.dictionary(forKey: "repoAliases") as? [String: String]) ?? [:]
        recentURLs = defaults.stringArray(forKey: "recentURLs") ?? []
        messageHistory = defaults.stringArray(forKey: "messageHistory") ?? []
        if let first = workingCopies.first { selection = .workingCopy(first.id) }
    }

    private func persist<T: Encodable>(_ v: T, _ key: String) {
        if let d = try? JSONEncoder().encode(v) { defaults.set(d, forKey: key) }
    }

    var client: SVNClient {
        let save = savePasswords
        return SVNClient(
            config: SVNConfig(svnPath: svnPath, trustServerCert: trustServerCert, allowLegacyTLS: allowLegacyTLS),
            auth: AuthHooks(
                stored: { CredentialStore.load(key: $0) },
                prompt: { key, message, lastUser in
                    await MainActor.run { AuthPrompter.prompt(key: key, message: message, lastUser: lastUser, defaultSave: save) }
                },
                save: { key, cred in CredentialStore.save(cred, key: key) }
            ))
    }

    func workingCopy(_ id: UUID) -> WorkingCopyRef? { workingCopies.first { $0.id == id } }

    /// 添加工作副本（会先校验是否为 svn 工作副本，自动定位到根目录）
    @discardableResult
    func addWorkingCopy(path: String) async throws -> WorkingCopyRef {
        let info = try await client.info(path)
        let root = info.wcRoot ?? path
        if let existing = workingCopies.first(where: { $0.path == root }) {
            selection = .workingCopy(existing.id)
            return existing
        }
        let ref = WorkingCopyRef(path: root)
        workingCopies.append(ref)
        selection = .workingCopy(ref.id)
        noteURL(info.url)
        return ref
    }

    func removeWorkingCopy(_ id: UUID) {
        workingCopies.removeAll { $0.id == id }
        wcModels.removeValue(forKey: id)
        if selection == .workingCopy(id) { selection = workingCopies.first.map { .workingCopy($0.id) } }
    }

    func repoDisplayName(for url: String) -> String {
        if let alias = repoAliases[url]?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty {
            return alias
        }
        return url.lastURLComponent
    }

    func setRepoAlias(_ alias: String?, for url: String) {
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed == url.lastURLComponent {
            repoAliases.removeValue(forKey: url)
        } else {
            repoAliases[url] = trimmed
        }
    }

    func addRepoBookmark(_ url: String, alias: String? = nil) {
        if !repoURLs.contains(url) {
            repoURLs.append(url)
        }
        setRepoAlias(alias, for: url)
    }

    func removeRepoBookmark(_ url: String) {
        repoURLs.removeAll { $0 == url }
        repoAliases.removeValue(forKey: url)
    }

    func noteURL(_ url: String) {
        guard !url.isEmpty else { return }
        recentURLs.removeAll { $0 == url }
        recentURLs.insert(url, at: 0)
        if recentURLs.count > 30 { recentURLs.removeLast(recentURLs.count - 30) }
    }

    func noteMessage(_ msg: String) {
        let m = msg.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !m.isEmpty else { return }
        messageHistory.removeAll { $0 == m }
        messageHistory.insert(m, at: 0)
        if messageHistory.count > 25 { messageHistory.removeLast(messageHistory.count - 25) }
    }

    func bumpRefresh() {
        refreshToken += 1
        FinderBridge.shared.scheduleRefresh(delayMs: 120)
    }
}

/// 用 NSAlert 弹出账号密码输入框：任意窗口、任意时机都能用
enum AuthPrompter {
    @MainActor
    static func prompt(key: String, message: String, lastUser: String?, defaultSave: Bool) -> (Credential, Bool)? {
        let alert = NSAlert()
        alert.messageText = L("需要登录 \(key)", "Sign in to \(key)")
        alert.informativeText = message
        alert.addButton(withTitle: L("登录", "Sign In"))
        alert.addButton(withTitle: L("取消", "Cancel"))

        let user = NSTextField(frame: NSRect(x: 0, y: 58, width: 280, height: 24))
        user.placeholderString = L("用户名", "Username")
        user.stringValue = lastUser ?? CredentialStore.username(for: key) ?? NSUserName()
        let pass = NSSecureTextField(frame: NSRect(x: 0, y: 28, width: 280, height: 24))
        pass.placeholderString = L("密码", "Password")
        let saveTitle = CredentialStore.storageMode == .sessionOnly
            ? L("本次运行记住密码（退出即清除）", "Remember for this session only")
            : L("保存到钥匙串", "Save to Keychain")
        let save = NSButton(checkboxWithTitle: saveTitle, target: nil, action: nil)
        save.frame = NSRect(x: 0, y: 0, width: 280, height: 20)
        save.state = defaultSave ? .on : .off
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 84))
        box.addSubview(user); box.addSubview(pass); box.addSubview(save)
        alert.accessoryView = box
        alert.window.initialFirstResponder = lastUser == nil ? user : pass

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let cred = Credential(username: user.stringValue, password: pass.stringValue)
        if save.state != .on { CredentialStore.delete(key: key) }
        return (cred, save.state == .on)
    }

    @MainActor
    static func confirm(_ title: String, _ detail: String = "", ok: String? = nil, destructive: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.alertStyle = destructive ? .critical : .informational
        let b = alert.addButton(withTitle: ok ?? L("确定", "OK"))
        if destructive { b.hasDestructiveAction = true }
        alert.addButton(withTitle: L("取消", "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    @MainActor
    static func input(_ title: String, detail: String = "", defaultValue: String = "", ok: String? = nil) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: ok ?? L("确定", "OK"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        field.stringValue = defaultValue
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }
}

// MARK: - 小工具

enum Fmt {
    static let date: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static func date(_ d: Date?) -> String { d.map { date.string(from: $0) } ?? "" }

    static func size(_ s: Int64?) -> String {
        guard let s else { return "" }
        if s < 1000 {
            let unit = L10n.t("字节", "B", zhHant: "位元組")
            return "\(s) \(unit)"
        }
        let kb = Double(s) / 1000.0
        if kb < 1000.0 {
            return kb < 10 ? String(format: "%.1f KB", kb) : String(format: "%.0f KB", kb)
        }
        let mb = kb / 1000.0
        if mb < 1000.0 {
            return String(format: "%.1f MB", mb)
        }
        let gb = mb / 1000.0
        return String(format: "%.2f GB", gb)
    }

    static func firstLine(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
    }
}

enum Shell {
    static func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    static func openInTerminal(_ path: String) {
        let url = URL(fileURLWithPath: path)
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    static func open(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    /// 用指定外部编辑器（.app 路径）打开文件；appPath 为空时使用系统默认应用
    static func open(_ path: String, withApplication appPath: String?) {
        let fileURL = URL(fileURLWithPath: path)
        if let appPath, !appPath.isEmpty, FileManager.default.fileExists(atPath: appPath) {
            let appURL = URL(fileURLWithPath: appPath)
            NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(fileURL)
        }
    }

    /// 扫描本机常见已安装的代码编辑器
    static func installedEditors() -> [(name: String, path: String)] {
        let candidates: [(String, [String])] = [
            ("IntelliJ IDEA", ["/Applications/IntelliJ IDEA.app", "/Applications/IntelliJ IDEA Ultimate.app", "/Applications/IntelliJ IDEA CE.app", NSHomeDirectory() + "/Applications/IntelliJ IDEA.app"]),
            ("Visual Studio Code", ["/Applications/Visual Studio Code.app", NSHomeDirectory() + "/Applications/Visual Studio Code.app"]),
            ("Cursor", ["/Applications/Cursor.app", NSHomeDirectory() + "/Applications/Cursor.app"]),
            ("Xcode", ["/Applications/Xcode.app"]),
            ("Sublime Text", ["/Applications/Sublime Text.app"]),
            ("WebStorm", ["/Applications/WebStorm.app", NSHomeDirectory() + "/Applications/WebStorm.app"]),
            ("PyCharm", ["/Applications/PyCharm.app", NSHomeDirectory() + "/Applications/PyCharm.app"]),
            ("GoLand", ["/Applications/GoLand.app", NSHomeDirectory() + "/Applications/GoLand.app"]),
            ("Zed", ["/Applications/Zed.app"]),
            ("Trae", ["/Applications/Trae.app"]),
            ("TextEdit", ["/System/Applications/TextEdit.app"]),
        ]
        var found: [(String, String)] = []
        let fm = FileManager.default
        for (name, paths) in candidates {
            if let hit = paths.first(where: { fm.fileExists(atPath: $0) }) {
                found.append((name, hit))
            }
        }
        return found
    }

    @MainActor
    static func chooseApplication(title: String) -> String? {
        let p = NSOpenPanel()
        p.title = title
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = false
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.applicationBundle]
        return p.runModal() == .OK ? p.url?.path : nil
    }

    static func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    @MainActor
    static func chooseFolder(title: String, canCreate: Bool = true, start: String? = nil) -> String? {
        let p = NSOpenPanel()
        p.title = title
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = canCreate
        p.allowsMultipleSelection = false
        if let start { p.directoryURL = URL(fileURLWithPath: start) }
        return p.runModal() == .OK ? p.url?.path : nil
    }

    /// 把数据写到临时文件并打开（查看历史版本文件）
    static func openTemp(data: Data, name: String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TrunkSVN-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = dir.appendingPathComponent(name)
        try? data.write(to: f)
        NSWorkspace.shared.open(f)
    }
}

extension String {
    /// URL 拼接，自动处理斜杠
    func appendingURLPath(_ p: String) -> String {
        let a = hasSuffix("/") ? String(dropLast()) : self
        let b = p.hasPrefix("/") ? String(p.dropFirst()) : p
        return b.isEmpty ? a : a + "/" + b
    }

    var urlParent: String {
        var s = self
        if s.hasSuffix("/") { s.removeLast() }
        guard let r = s.range(of: "/", options: .backwards), !s[..<r.lowerBound].hasSuffix("/") else { return s }
        return String(s[..<r.lowerBound])
    }

    var lastURLComponent: String {
        var s = self
        if s.hasSuffix("/") { s.removeLast() }
        let name = s.split(separator: "/").last.map(String.init) ?? s
        return name.removingPercentEncoding ?? name
    }
}
