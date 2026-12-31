import Foundation
import Security

/// 凭据存储方式：macOS 登录钥匙串（默认，真正系统级安全）或仅内存记住（退出即清除，零落盘）
public enum CredentialStorageMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case keychain = "keychain"
    case sessionOnly = "session"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .keychain:
            return L10n.t("macOS 钥匙串（推荐）", "macOS Keychain (Recommended)")
        case .sessionOnly:
            return L10n.t("仅本次运行记住（退出即清除）", "Memory Only (Cleared on Quit)")
        }
    }
}

/// 仓库账号密码管理：按 scheme://host:port 区分，内置进程内内存缓存避免单次会话重复访问钥匙串
public enum CredentialStore {
    static let service = "io.github.trunksvn"
    private static let modeDefaultsKey = "credentialStorageMode"

    private static let lock = NSLock()
    private static var memoryCache: [String: Credential] = [:]
    private static var _mode: CredentialStorageMode = {
        if let raw = UserDefaults.standard.string(forKey: modeDefaultsKey),
           let m = CredentialStorageMode(rawValue: raw) {
            return m
        }
        return .keychain
    }()

    /// 当前凭据存储模式（默认 macOS 钥匙串）
    public static var storageMode: CredentialStorageMode {
        get {
            lock.lock(); defer { lock.unlock() }
            return _mode
        }
        set {
            lock.lock()
            if _mode != newValue {
                _mode = newValue
                memoryCache.removeAll()
            }
            lock.unlock()
            UserDefaults.standard.set(newValue.rawValue, forKey: modeDefaultsKey)
        }
    }

    /// 清空进程内内存缓存
    public static func clearMemoryCache() {
        lock.lock()
        memoryCache.removeAll()
        lock.unlock()
    }

    /// 规范化仓库地址为 scheme://host:port，作为凭据键
    public static func key(for urlString: String) -> String? {
        guard let u = URL(string: urlString) ?? URL(string: urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""),
              let scheme = u.scheme, scheme != "file", let host = u.host else { return nil }
        if let port = u.port { return "\(scheme)://\(host):\(port)" }
        return "\(scheme)://\(host)"
    }

    public static func load(key: String) -> Credential? {
        lock.lock()
        let mode = _mode
        if let cached = memoryCache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard mode == .keychain else { return nil }

        let loaded = loadFromKeychain(key: key)
        if let loaded {
            lock.lock()
            if _mode == .keychain { memoryCache[key] = loaded }
            lock.unlock()
        }
        return loaded
    }

    /// 读取非敏感的用户名用于界面展示（钥匙串模式下只查属性，不触发解密密码弹窗）
    public static func username(for key: String) -> String? {
        lock.lock()
        let mode = _mode
        if let cached = memoryCache[key] {
            lock.unlock()
            return cached.username
        }
        lock.unlock()

        guard mode == .keychain else { return nil }
        return keychainUsernameAttribute(key: key)
    }

    @discardableResult
    public static func save(_ cred: Credential, key: String) -> Bool {
        lock.lock()
        let mode = _mode
        memoryCache[key] = cred
        lock.unlock()

        guard mode == .keychain else { return true }
        return saveToKeychain(cred, key: key)
    }

    public static func delete(key: String) {
        lock.lock()
        let mode = _mode
        memoryCache.removeValue(forKey: key)
        lock.unlock()

        if mode == .keychain {
            deleteFromKeychain(key: key)
        }
    }

    /// 列出当前存储模式中已保存的所有主机
    public static func allKeys() -> [String] {
        lock.lock()
        let mode = _mode
        if mode == .sessionOnly {
            let keys = memoryCache.keys.sorted()
            lock.unlock()
            return keys
        }
        lock.unlock()
        return allKeychainKeys()
    }

    // MARK: - macOS 登录钥匙串

    private static func loadFromKeychain(key: String) -> Credential? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Credential.self, from: data)
    }

    private static func keychainUsernameAttribute(key: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let attrs = out as? [String: Any] else { return nil }
        if let comment = attrs[kSecAttrComment as String] as? String, !comment.isEmpty {
            return comment
        }
        return nil
    }

    private static func saveToKeychain(_ cred: Credential, key: String) -> Bool {
        guard let data = try? JSONEncoder().encode(cred) else { return false }
        deleteFromKeychain(key: key)
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrLabel as String: "TrunkSVN: \(key)",
            kSecAttrComment as String: cred.username,
            kSecValueData as String: data,
        ]
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    private static func deleteFromKeychain(key: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(q as CFDictionary)
    }

    private static func allKeychainKeys() -> [String] {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let items = out as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }
}
