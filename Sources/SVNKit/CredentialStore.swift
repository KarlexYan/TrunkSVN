import CryptoKit
import Darwin
import Foundation
import Security

/// 凭据存储方式：本地 AES-256-GCM 加密凭据库（默认，免签升级不弹窗）或 macOS 登录钥匙串
public enum CredentialStorageMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case localEncrypted = "local"
    case keychain = "keychain"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .localEncrypted:
            return L10n.t("本地加密凭据库（推荐）", "Local Encrypted Vault (Recommended)")
        case .keychain:
            return L10n.t("macOS 钥匙串", "macOS Keychain")
        }
    }
}

/// 仓库账号密码管理：按 scheme://host:port 区分，内置进程内内存缓存，支持本地 AES-256-GCM 加密库与 macOS 钥匙串
public enum CredentialStore {
    static let service = "io.github.trunksvn"
    private static let modeDefaultsKey = "credentialStorageMode"

    private static let lock = NSLock()
    private static var memoryCache: [String: Credential] = [:]
    private static var localVaultLoaded = false
    private static var _vaultDirectoryOverride: URL?
    private static var _mode: CredentialStorageMode = {
        if let raw = UserDefaults.standard.string(forKey: modeDefaultsKey),
           let m = CredentialStorageMode(rawValue: raw) {
            return m
        }
        return .localEncrypted
    }()

    /// 当前存储模式（默认本地加密凭据库，避免免开发者签名升级版本时反复弹出系统钥匙串密码框）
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
                localVaultLoaded = false
            }
            lock.unlock()
            UserDefaults.standard.set(newValue.rawValue, forKey: modeDefaultsKey)
        }
    }

    /// 供测试隔离本地凭据目录（生产环境保持 nil，使用 ~/Library/Application Support/io.github.trunksvn）
    public static var vaultDirectoryOverride: URL? {
        get { lock.lock(); defer { lock.unlock() }; return _vaultDirectoryOverride }
        set {
            lock.lock()
            _vaultDirectoryOverride = newValue
            memoryCache.removeAll()
            localVaultLoaded = false
            lock.unlock()
        }
    }

    /// 清空进程内内存缓存（下次读取重新从底层存储加载）
    public static func clearMemoryCache() {
        lock.lock()
        memoryCache.removeAll()
        localVaultLoaded = false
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
        if mode == .localEncrypted {
            ensureLocalVaultLoadedLocked()
            let found = memoryCache[key]
            lock.unlock()
            return found
        }
        lock.unlock()

        // 仅在显式选择 macOS 钥匙串模式时访问系统钥匙串，读到后写入内存缓存避免同会话重复弹窗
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
        if mode == .localEncrypted {
            ensureLocalVaultLoadedLocked()
            let u = memoryCache[key]?.username
            lock.unlock()
            return u
        }
        lock.unlock()
        return keychainUsernameAttribute(key: key)
    }

    @discardableResult
    public static func save(_ cred: Credential, key: String) -> Bool {
        lock.lock()
        let mode = _mode
        if mode == .localEncrypted {
            ensureLocalVaultLoadedLocked()
            memoryCache[key] = cred
            let ok = persistLocalVaultLocked()
            lock.unlock()
            return ok
        }
        memoryCache[key] = cred
        lock.unlock()
        return saveToKeychain(cred, key: key)
    }

    public static func delete(key: String) {
        lock.lock()
        let mode = _mode
        if mode == .localEncrypted {
            ensureLocalVaultLoadedLocked()
            memoryCache.removeValue(forKey: key)
            _ = persistLocalVaultLocked()
            lock.unlock()
            return
        }
        memoryCache.removeValue(forKey: key)
        lock.unlock()
        deleteFromKeychain(key: key)
    }

    /// 列出当前存储后端中已保存的所有主机
    public static func allKeys() -> [String] {
        lock.lock()
        let mode = _mode
        if mode == .localEncrypted {
            ensureLocalVaultLoadedLocked()
            let keys = memoryCache.keys.sorted()
            lock.unlock()
            return keys
        }
        lock.unlock()
        return allKeychainKeys()
    }

    /// 检查旧版 macOS 钥匙串中是否残留 TrunkSVN 凭据（只读非敏感属性，不触发密码弹窗）
    public static func legacyKeychainKeys() -> [String] {
        allKeychainKeys()
    }

    /// 删除旧版 macOS 钥匙串中所有 TrunkSVN 凭据记录
    @discardableResult
    public static func clearLegacyKeychainItems() -> Int {
        let keys = allKeychainKeys()
        for k in keys { deleteFromKeychain(key: k) }
        return keys.count
    }

    /// 本地加密凭据文件当前路径（用于展示或测试校验）
    public static func localVaultFileURL() -> URL {
        lock.lock()
        let dir = vaultDirectoryLocked()
        lock.unlock()
        return dir.appendingPathComponent("credentials.enc")
    }

    // MARK: - 本地 AES-256-GCM 加密凭据库（0700 目录 + 0600 文件）

    private static func vaultDirectoryLocked() -> URL {
        if let override = _vaultDirectoryOverride {
            return override
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(service, isDirectory: true)
    }

    private static func ensureVaultDirectoryLocked() -> URL? {
        let dir = vaultDirectoryLocked()
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                return nil
            }
        }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        return dir
    }

    private static func loadOrCreateMasterKeyLocked(in dir: URL) -> SymmetricKey? {
        let keyURL = dir.appendingPathComponent(".vault.key")
        if let raw = try? Data(contentsOf: keyURL), raw.count == 32 {
            return SymmetricKey(data: raw)
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        guard writeSecureFile(data, to: keyURL) else { return nil }
        return key
    }

    private static func ensureLocalVaultLoadedLocked() {
        guard !localVaultLoaded else { return }
        localVaultLoaded = true
        let dir = vaultDirectoryLocked()
        let vaultURL = dir.appendingPathComponent("credentials.enc")
        let keyURL = dir.appendingPathComponent(".vault.key")
        guard let sealedBytes = try? Data(contentsOf: vaultURL),
              let keyBytes = try? Data(contentsOf: keyURL), keyBytes.count == 32,
              let box = try? AES.GCM.SealedBox(combined: sealedBytes),
              let plain = try? AES.GCM.open(box, using: SymmetricKey(data: keyBytes)),
              let map = try? JSONDecoder().decode([String: Credential].self, from: plain) else {
            return
        }
        memoryCache = map
    }

    private static func persistLocalVaultLocked() -> Bool {
        guard let dir = ensureVaultDirectoryLocked(),
              let key = loadOrCreateMasterKeyLocked(in: dir),
              let plain = try? JSONEncoder().encode(memoryCache),
              let sealed = try? AES.GCM.seal(plain, using: key),
              let combined = sealed.combined else {
            return false
        }
        let vaultURL = dir.appendingPathComponent("credentials.enc")
        return writeSecureFile(combined, to: vaultURL)
    }

    /// 原子写入且全程保持 0600（仅当前 macOS 用户可读写），避免凭据短暂暴露权限
    private static func writeSecureFile(_ data: Data, to url: URL) -> Bool {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return false }
        let written: Bool = data.withUnsafeBytes { buf in
            guard let base = buf.baseAddress else { return true }
            var total = 0
            while total < buf.count {
                let n = write(fd, base.advanced(by: total), buf.count - total)
                if n <= 0 { return false }
                total += n
            }
            return true
        }
        _ = fchmod(fd, S_IRUSR | S_IWUSR)
        close(fd)
        guard written else {
            unlink(tmp.path)
            return false
        }
        if rename(tmp.path, url.path) != 0 {
            unlink(tmp.path)
            return false
        }
        return true
    }

    // MARK: - macOS 登录钥匙串（可选模式）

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
