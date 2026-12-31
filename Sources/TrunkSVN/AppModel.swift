import AppKit
import Observation
import SVNKit
import SwiftUI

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

enum SidebarItem: Hashable {
    case workingCopy(UUID)
    case repoBrowser(String?)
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
    var showUnversioned: Bool { didSet { defaults.set(showUnversioned, forKey: "showUnversioned") } }
    /// 后台静默检查远程更新间隔（分钟），0 表示关闭
    var monitorIntervalMinutes: Int { didSet { defaults.set(monitorIntervalMinutes, forKey: "monitorIntervalMinutes") } }
    var notifyOnRemoteChanges: Bool { didSet { defaults.set(notifyOnRemoteChanges, forKey: "notifyOnRemoteChanges") } }
    var workingCopies: [WorkingCopyRef] {
        didSet {
            persist(workingCopies, "workingCopies")
            FinderBridge.shared.scheduleRefresh(delayMs: 50)
        }
    }
    var repoURLs: [String] { didSet { defaults.set(repoURLs, forKey: "repoURLs") } }
    var recentURLs: [String] { didSet { defaults.set(recentURLs, forKey: "recentURLs") } }
    var messageHistory: [String] { didSet { defaults.set(messageHistory, forKey: "messageHistory") } }

    var selection: SidebarItem?
    /// 工作副本内容变化时自增，通知各视图刷新
    var refreshToken = 0

    private init() {
        language = L10n.language
        theme = defaults.string(forKey: "appTheme").flatMap(AppTheme.init(rawValue:)) ?? .system
        svnPath = defaults.string(forKey: "svnPath") ?? SVNConfig.locateSVN() ?? "/opt/homebrew/bin/svn"
        trustServerCert = defaults.bool(forKey: "trustServerCert")
        allowLegacyTLS = defaults.object(forKey: "allowLegacyTLS") as? Bool ?? true
        logPageSize = defaults.object(forKey: "logPageSize") as? Int ?? 100
        savePasswords = defaults.object(forKey: "savePasswords") as? Bool ?? true
        credentialStorageMode = CredentialStore.storageMode
        showUnversioned = defaults.object(forKey: "showUnversioned") as? Bool ?? true
        monitorIntervalMinutes = defaults.object(forKey: "monitorIntervalMinutes") as? Int ?? 10
        notifyOnRemoteChanges = defaults.object(forKey: "notifyOnRemoteChanges") as? Bool ?? true
        workingCopies = (defaults.data(forKey: "workingCopies"))
            .flatMap { try? JSONDecoder().decode([WorkingCopyRef].self, from: $0) } ?? []
        repoURLs = defaults.stringArray(forKey: "repoURLs") ?? []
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
        if selection == .workingCopy(id) { selection = workingCopies.first.map { .workingCopy($0.id) } }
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
        let saveTitle = CredentialStore.storageMode == .localEncrypted
            ? L("记住密码（本地加密保存）", "Remember password (encrypted locally)")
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
        return ByteCountFormatter.string(fromByteCount: s, countStyle: .file)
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
