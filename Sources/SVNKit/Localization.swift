import Foundation

/// 应用语言设置：跟随系统 / 简体中文 / 繁體中文 / English
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable, Codable {
    case system
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return L10n.t("跟随系统", "System Default", zhHant: "跟隨系統")
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .en: return "English"
        }
    }
}

/// 轻量三语本地化核心（简体中文 / 繁體中文 / English），支持运行时实时切换
public enum L10n {
    public enum Resolved: Sendable { case zhHans, zhHant, en }

    private static let lock = NSLock()
    private static let defaultsKey = "appLanguage"

    private static var _override: AppLanguage = {
        if let raw = UserDefaults.standard.string(forKey: defaultsKey),
           let lang = AppLanguage(rawValue: raw) {
            return lang
        }
        return .system
    }()

    private static func resolveLanguage(_ lang: AppLanguage) -> Resolved {
        switch lang {
        case .zhHans: return .zhHans
        case .zhHant: return .zhHant
        case .en: return .en
        case .system:
            let pref = Locale.preferredLanguages.first?.lowercased() ?? ""
            if pref.hasPrefix("zh-hant") || pref.hasPrefix("zh-tw") || pref.hasPrefix("zh-hk") || pref.hasPrefix("zh-mo") {
                return .zhHant
            }
            if pref.hasPrefix("zh") { return .zhHans }
            return .en
        }
    }

    private static var _cachedResolved: Resolved = resolveLanguage(_override)
    private static var _traditionalCache: [String: String] = [:]
    private static let traditionalCacheLimit = 2048

    public static var language: AppLanguage {
        get {
            lock.lock(); defer { lock.unlock() }
            return _override
        }
        set {
            lock.lock()
            _override = newValue
            _cachedResolved = resolveLanguage(newValue)
            lock.unlock()
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }

    public static var resolved: Resolved {
        lock.lock(); defer { lock.unlock() }
        return _cachedResolved
    }

    /// 常见 macOS / 开发术语的简繁转换表（在 ICU Hans-Hant 字形转换之前应用）
    private static let zhHantTerms: [(String, String)] = [
        ("文件夹", "檔案夾"),
        ("文件名", "檔案名稱"),
        ("文件", "檔案"),
        ("默认", "預設"),
        ("服务器", "伺服器"),
        ("证书", "憑證"),
        ("钥匙串", "鑰匙圈"),
        ("废纸篓", "垃圾桶"),
        ("缓存", "快取"),
        ("压缩包", "壓縮檔"),
        ("本地", "本機"),
        ("远程", "遠端"),
        ("刷新", "重新整理"),
        ("设置", "設定"),
        ("提交说明", "提交訊息"),
        ("历史说明", "歷史訊息"),
        ("信息", "資訊"),
        ("导出", "匯出"),
        ("保存", "儲存"),
        ("存储", "儲存"),
        ("登录", "登入"),
        ("用户名", "使用者名稱"),
        ("重命名", "重新命名"),
        ("命令行", "命令列"),
        ("终端", "終端機"),
        ("窗口", "視窗"),
        ("菜单栏", "選單列"),
        ("状态栏", "狀態列"),
        ("侧边栏", "側邊欄"),
        ("内置", "內建"),
        ("搜索", "搜尋"),
        ("过滤", "篩選"),
        ("查找", "尋找"),
        ("创建", "建立"),
        ("查看", "檢視"),
        ("支持", "支援"),
        ("兼容", "相容"),
        ("当前", "目前"),
        ("加载", "載入"),
        ("点击", "點擊"),
        ("递归", "遞迴"),
        ("应用", "應用程式"),
        ("程序", "程式"),
        ("网络", "網路"),
        ("剪贴板", "剪貼簿"),
        ("自定义", "自訂"),
        ("打包", "封裝"),
        ("快捷键", "快捷鍵"),
        ("教程", "教學"),
        ("手册", "手冊"),
        ("磁盘", "磁碟"),
        ("硬盘", "硬碟"),
        ("空文件", "空白檔案"),
        ("新文件", "新檔案"),
    ]

    public static func toTraditional(_ zh: String) -> String {
        guard !zh.isEmpty else { return zh }
        lock.lock()
        if let cached = _traditionalCache[zh] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var r = zh
        for (hans, hant) in zhHantTerms {
            if r.contains(hans) { r = r.replacingOccurrences(of: hans, with: hant) }
        }
        let converted = r.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? r

        lock.lock()
        if _traditionalCache.count >= traditionalCacheLimit {
            _traditionalCache.removeAll(keepingCapacity: true)
        }
        _traditionalCache[zh] = converted
        lock.unlock()
        return converted
    }

    /// 返回当前语言对应的文案（繁體中文自动做术语 + 字形转换，也可传 zhHant 覆盖）
    public static func t(_ zh: String, _ en: String, zhHant: String? = nil) -> String {
        switch resolved {
        case .zhHans: return zh
        case .zhHant: return zhHant ?? toTraditional(zh)
        case .en: return en
        }
    }
}
