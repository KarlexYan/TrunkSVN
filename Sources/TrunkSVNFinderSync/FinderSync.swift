import Cocoa
import FinderSync

private struct StatusSnapshot: Decodable {
    var roots: [String]
    var exact: [String: String]
    var ignored: [String]
    var unversionedDirs: [String]
    var language: String
    var liteMode: Bool?
    var revision: Int
}

@objc(FinderSync)
final class FinderSync: FIFinderSync {
    private static let statusEndpoint = URL(string: "http://127.0.0.1:47621/status")!
    private static let refreshEndpoint = URL(string: "http://127.0.0.1:47621/refresh")!
    private static let statusNotification = Notification.Name("io.github.trunksvn.statusUpdated")

    private let lock = NSLock()
    private var snapshot = StatusSnapshot(roots: [], exact: [:], ignored: [], unversionedDirs: [], language: "zh-Hans", liteMode: false, revision: -1)
    private var observedItems: Set<URL> = []
    private var lastTriggerTime: Date = .distantPast
    private var pollTimer: Timer?
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.5
        cfg.timeoutIntervalForResource = 2.0
        return URLSession(configuration: cfg)
    }()

    override init() {
        super.init()
        registerBadges()

        // 监听主程序广播的状态变更通知，第一时间刷新 Finder 角标
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleStatusNotification(_:)),
            name: Self.statusNotification,
            object: nil,
            suspensionBehavior: .deliverImmediately
        )

        // 定期兜底拉取一次（主程序启动/重启后也能自动接上）
        DispatchQueue.main.async { [weak self] in
            self?.fetchStatus()
            self?.pollTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                self?.fetchStatus()
            }
        }
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        pollTimer?.invalidate()
    }

    // MARK: - 角标注册（Apple 简洁风 + TortoiseSVN 语义配色）

    private func registerBadges() {
        let ctrl = FIFinderSyncController.default()
        let defs: [(String, String, NSImage)] = [
            ("normal",      "Clean / Normal",    BadgeArt.circle(rgb: (0.16, 0.78, 0.42), glyph: .check)),
            ("modified",    "Modified",          BadgeArt.circle(rgb: (0.94, 0.27, 0.23), glyph: .bang)),
            ("added",       "Added",             BadgeArt.circle(rgb: (0.04, 0.52, 1.00), glyph: .plus)),
            ("deleted",     "Deleted",           BadgeArt.circle(rgb: (0.90, 0.22, 0.22), glyph: .minus)),
            ("conflicted",  "Conflicted",        BadgeArt.triangle(rgb: (0.98, 0.72, 0.08))),
            ("locked",      "Locked",            BadgeArt.circle(rgb: (0.95, 0.60, 0.07), glyph: .lock)),
            ("unversioned", "Unversioned",       BadgeArt.circle(rgb: (0.55, 0.58, 0.63), glyph: .question)),
        ]
        for (id, label, img) in defs {
            ctrl.setBadgeImage(img, label: label, forBadgeIdentifier: id)
        }
    }

    // MARK: - 目录观察与状态同步

    @objc private func handleStatusNotification(_ note: Notification) {
        fetchStatus()
    }

    override func beginObservingDirectory(at url: URL) {
        triggerHostRefreshIfNeeded(for: url.path)
        fetchStatus()
    }

    override func endObservingDirectory(at url: URL) {
        let dirPath = normalize(url.path)
        lock.lock()
        observedItems = observedItems.filter { !normalize($0.path).hasPrefix(dirPath + "/") }
        lock.unlock()
    }

    override func requestBadgeIdentifier(for url: URL) {
        lock.lock()
        if observedItems.count > 6000 { observedItems.removeAll() }
        observedItems.insert(url)
        let snap = snapshot
        lock.unlock()

        let badge = badgeIdentifier(for: url.path, in: snap)
        FIFinderSyncController.default().setBadgeIdentifier(badge, for: url)
    }

    private func triggerHostRefreshIfNeeded(for path: String? = nil) {
        let now = Date()
        guard now.timeIntervalSince(lastTriggerTime) >= 1.5 else { return }
        lastTriggerTime = now
        var url = Self.refreshEndpoint
        if let path, var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            comps.queryItems = [URLQueryItem(name: "path", value: normalize(path))]
            if let built = comps.url { url = built }
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        session.dataTask(with: req) { _, _, _ in }.resume()
    }

    private func fetchStatus() {
        session.dataTask(with: Self.statusEndpoint) { [weak self] data, _, _ in
            guard let self, let data, let snap = try? JSONDecoder().decode(StatusSnapshot.self, from: data) else { return }
            self.applySnapshot(snap)
        }.resume()
    }

    private func applySnapshot(_ newSnap: StatusSnapshot) {
        lock.lock()
        let prevRev = snapshot.revision
        let prevRoots = snapshot.roots
        snapshot = newSnap
        let items = observedItems
        lock.unlock()

        if newSnap.roots != prevRoots {
            let urls = Set(newSnap.roots.map { URL(fileURLWithPath: $0) })
            FIFinderSyncController.default().directoryURLs = urls
        }
        if newSnap.revision != prevRev {
            let ctrl = FIFinderSyncController.default()
            for u in items {
                let badge = badgeIdentifier(for: u.path, in: newSnap)
                ctrl.setBadgeIdentifier(badge, for: u)
            }
        }
    }

    private func badgeIdentifier(for rawPath: String, in snap: StatusSnapshot) -> String {
        let path = normalize(rawPath)
        // .svn 内部元数据目录不贴角标
        if path.hasSuffix("/.svn") || path.contains("/.svn/") { return "" }

        // 确认在受控工作副本内
        guard snap.roots.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else { return "" }

        if let exact = snap.exact[path] {
            return exact
        }
        if snap.ignored.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
            return ""
        }
        if snap.unversionedDirs.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
            return "unversioned"
        }
        // 在工作副本内且非忽略、非未版本化、无改动 -> 干净受控文件/目录，显示绿勾
        return "normal"
    }

    private func normalize(_ p: String) -> String {
        var s = (p as NSString).standardizingPath
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    // MARK: - Finder 工具栏按钮

    override var toolbarItemName: String { "TrunkSVN" }
    override var toolbarItemToolTip: String { t("TrunkSVN 快捷操作", "TrunkSVN 快捷操作", "TrunkSVN Actions") }
    override var toolbarItemImage: NSImage { BadgeArt.toolbarLogoIcon() }

    // MARK: - Finder 右键菜单（对标 TortoiseSVN：更新 + 提交 + TrunkSVN 子菜单）

    override func menu(for menuKind: FIMenuKind) -> NSMenu {
        let menu = NSMenu(title: "TrunkSVN")
        let isDark = BadgeArt.isSystemDarkMode()
        let paths = targetPaths(for: menuKind)
        guard !paths.isEmpty else {
            let item = makeItem(
                t("检出仓库…", "檢出倉庫…", "SVN Checkout…"),
                cmd: "checkout", paths: [], symbol: "square.and.arrow.down", isDark: isDark
            )
            menu.addItem(item)
            return menu
        }

        lock.lock()
        let snap = snapshot
        lock.unlock()

        let fm = FileManager.default
        var hasFile = false
        var hasDir = false
        var hasUnversioned = false
        var hasVersionedFile = false
        for p in paths {
            var isDirObj: ObjCBool = false
            let isDir = fm.fileExists(atPath: p, isDirectory: &isDirObj) && isDirObj.boolValue
            let badge = badgeIdentifier(for: p, in: snap)
            let isUnversioned = (badge == "unversioned" || badge.isEmpty)
            if isDir {
                hasDir = true
            } else {
                hasFile = true
                if !isUnversioned { hasVersionedFile = true }
            }
            if isUnversioned { hasUnversioned = true }
        }

        // 高频顶层入口：SVN 更新 / SVN 提交…
        menu.addItem(makeItem(t("SVN 更新", "SVN 更新", "SVN Update"), cmd: "update", paths: paths, symbol: "arrow.down.circle", isDark: isDark))
        menu.addItem(makeItem(t("SVN 提交…", "SVN 提交…", "SVN Commit…"), cmd: "commit", paths: paths, symbol: "arrow.up.circle", isDark: isDark))

        // 其余完整 SVN 操作收进 TrunkSVN 二级子菜单，不刷屏 Finder 右键菜单
        let subRoot = NSMenuItem(title: "TrunkSVN", action: nil, keyEquivalent: "")
        subRoot.image = BadgeArt.appMenuIcon()
        let sub = NSMenu(title: "TrunkSVN")

        sub.addItem(makeItem(t("显示日志", "顯示日誌", "Show Log"), cmd: "log", paths: [paths[0]], symbol: "clock.arrow.circlepath", isDark: isDark))
        sub.addItem(makeItem(t("对比差异", "對比差異", "Diff with BASE"), cmd: "diff", paths: [paths[0]], symbol: "doc.text.magnifyingglass", isDark: isDark))
        sub.addItem(.separator())

        if hasDir || hasUnversioned {
            sub.addItem(makeItem(t("添加到 SVN", "新增至 SVN", "Add to SVN"), cmd: "add", paths: paths, symbol: "plus.circle", isDark: isDark))
        }
        sub.addItem(makeItem(t("还原…", "還原…", "Revert…"), cmd: "revert", paths: paths, symbol: "arrow.uturn.backward", isDark: isDark))
        sub.addItem(makeItem(t("删除…", "刪除…", "Delete…"), cmd: "delete", paths: paths, symbol: "trash", isDark: isDark))

        let isLite = snap.liteMode ?? false

        if !isLite && (hasVersionedFile || (hasFile && !hasDir)) {
            sub.addItem(.separator())
            sub.addItem(makeItem(t("获取锁…", "取得鎖…", "Get Lock…"), cmd: "lock", paths: paths, symbol: "lock", isDark: isDark))
            sub.addItem(makeItem(t("释放锁", "釋放鎖", "Release Lock"), cmd: "unlock", paths: paths, symbol: "lock.open", isDark: isDark))
        }

        sub.addItem(.separator())
        if !isLite {
            sub.addItem(makeItem(t("创建分支 / 标签…", "建立分支 / 標籤…", "Branch / Tag…"), cmd: "branch", paths: [paths[0]], symbol: "arrow.triangle.branch", isDark: isDark))
            sub.addItem(makeItem(t("切换分支…", "切換分支…", "Switch…"), cmd: "switch", paths: [paths[0]], symbol: "arrow.left.arrow.right", isDark: isDark))
            sub.addItem(makeItem(t("合并…", "合併…", "Merge…"), cmd: "merge", paths: [paths[0]], symbol: "arrow.triangle.merge", isDark: isDark))
        }
        sub.addItem(makeItem(t("清理…", "清理…", "Cleanup…"), cmd: "cleanup", paths: [paths[0]], symbol: "sparkles", isDark: isDark))
        if !isLite {
            sub.addItem(makeItem(t("重定位…", "重定位…", "Relocate…"), cmd: "relocate", paths: [paths[0]], symbol: "link", isDark: isDark))
        }
        sub.addItem(.separator())
        sub.addItem(makeItem(t("仓库浏览器", "倉庫瀏覽器", "Repo Browser"), cmd: "repoBrowser", paths: [paths[0]], symbol: "globe", isDark: isDark))
        sub.addItem(makeItem(t("检出新仓库…", "檢出新倉庫…", "Checkout…"), cmd: "checkout", paths: [], symbol: "square.and.arrow.down", isDark: isDark))
        sub.addItem(makeItem(t("在 TrunkSVN 中打开", "在 TrunkSVN 中開啟", "Open in TrunkSVN"), cmd: "open", paths: [paths[0]], symbol: "macwindow", isDark: isDark))

        subRoot.submenu = sub
        menu.addItem(subRoot)
        return menu
    }

    private func targetPaths(for kind: FIMenuKind) -> [String] {
        let ctrl = FIFinderSyncController.default()
        if kind == .contextualMenuForItems || kind == .toolbarItemMenu {
            if let items = ctrl.selectedItemURLs(), !items.isEmpty {
                return items.map { normalize($0.path) }
            }
        }
        if let target = ctrl.targetedURL() {
            return [normalize(target.path)]
        }
        return []
    }

    private func makeItem(_ title: String, cmd: String, paths: [String], symbol: String? = nil, isDark: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(handleMenuAction(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = MenuActionPayload(cmd: cmd, paths: paths)
        if let symbol {
            item.image = BadgeArt.menuSymbol(symbol, isDark: isDark)
        }
        return item
    }

    @objc private func handleMenuAction(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? MenuActionPayload else { return }
        var comps = URLComponents()
        comps.scheme = "trunksvn"
        comps.host = "action"
        var q: [URLQueryItem] = [URLQueryItem(name: "cmd", value: payload.cmd)]
        for p in payload.paths {
            q.append(URLQueryItem(name: "path", value: p))
        }
        comps.queryItems = q
        guard let url = comps.url else { return }
        NSWorkspace.shared.open(url)
    }

    private func t(_ hans: String, _ hant: String, _ en: String) -> String {
        lock.lock()
        let lang = snapshot.language
        lock.unlock()
        switch lang {
        case "en": return en
        case "zh-Hant": return hant
        default: return hans
        }
    }
}

private final class MenuActionPayload: NSObject {
    let cmd: String
    let paths: [String]
    init(cmd: String, paths: [String]) {
        self.cmd = cmd
        self.paths = paths
    }
}

// MARK: - 矢量绘制 Retina 状态角标（免外部图片资源，16pt@2x 锐利清晰）

private enum BadgeArt {
    enum Glyph { case check, bang, plus, minus, lock, question }

    static func circle(rgb: (CGFloat, CGFloat, CGFloat), glyph: Glyph) -> NSImage {
        render(px: 64) { ctx, s in
            let inset = s * 0.08
            let box = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)

            // 白色外描边保证在浅/深 Finder 背景上都清晰
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
            ctx.fillEllipse(in: box.insetBy(dx: -s * 0.04, dy: -s * 0.04))

            ctx.setFillColor(CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1))
            ctx.fillEllipse(in: box)

            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setLineWidth(s * 0.115)

            switch glyph {
            case .check:
                ctx.move(to: CGPoint(x: s * 0.28, y: s * 0.49))
                ctx.addLine(to: CGPoint(x: s * 0.44, y: s * 0.33))
                ctx.addLine(to: CGPoint(x: s * 0.72, y: s * 0.65))
                ctx.strokePath()
            case .bang:
                ctx.move(to: CGPoint(x: s * 0.50, y: s * 0.70))
                ctx.addLine(to: CGPoint(x: s * 0.50, y: s * 0.46))
                ctx.strokePath()
                let dr = s * 0.068
                ctx.fillEllipse(in: CGRect(x: s * 0.50 - dr, y: s * 0.30 - dr, width: dr * 2, height: dr * 2))
            case .plus:
                ctx.move(to: CGPoint(x: s * 0.50, y: s * 0.28))
                ctx.addLine(to: CGPoint(x: s * 0.50, y: s * 0.72))
                ctx.move(to: CGPoint(x: s * 0.28, y: s * 0.50))
                ctx.addLine(to: CGPoint(x: s * 0.72, y: s * 0.50))
                ctx.strokePath()
            case .minus:
                ctx.move(to: CGPoint(x: s * 0.28, y: s * 0.50))
                ctx.addLine(to: CGPoint(x: s * 0.72, y: s * 0.50))
                ctx.strokePath()
            case .lock:
                let body = CGRect(x: s * 0.32, y: s * 0.26, width: s * 0.36, height: s * 0.27)
                let bp = CGPath(roundedRect: body, cornerWidth: s * 0.06, cornerHeight: s * 0.06, transform: nil)
                ctx.addPath(bp)
                ctx.fillPath()
                ctx.setLineWidth(s * 0.085)
                ctx.addArc(center: CGPoint(x: s * 0.50, y: s * 0.54), radius: s * 0.115, startAngle: 0, endAngle: .pi, clockwise: false)
                ctx.strokePath()
            case .question:
                let str = NSAttributedString(string: "?", attributes: [
                    .font: NSFont.systemFont(ofSize: s * 0.62, weight: .bold),
                    .foregroundColor: NSColor.white,
                ])
                let sz = str.size()
                str.draw(at: NSPoint(x: (s - sz.width) / 2, y: (s - sz.height) / 2 - s * 0.02))
            }
        }
    }

    static func triangle(rgb: (CGFloat, CGFloat, CGFloat)) -> NSImage {
        render(px: 64) { ctx, s in
            let path = CGMutablePath()
            path.move(to: CGPoint(x: s * 0.50, y: s * 0.88))
            path.addLine(to: CGPoint(x: s * 0.12, y: s * 0.16))
            path.addLine(to: CGPoint(x: s * 0.88, y: s * 0.16))
            path.closeSubpath()

            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
            ctx.setLineJoin(.round)
            ctx.setLineWidth(s * 0.12)
            ctx.addPath(path)
            ctx.strokePath()

            ctx.setFillColor(CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1))
            ctx.addPath(path)
            ctx.fillPath()

            ctx.setStrokeColor(CGColor(red: 0.16, green: 0.12, blue: 0.0, alpha: 1))
            ctx.setFillColor(CGColor(red: 0.16, green: 0.12, blue: 0.0, alpha: 1))
            ctx.setLineCap(.round)
            ctx.setLineWidth(s * 0.095)
            ctx.move(to: CGPoint(x: s * 0.50, y: s * 0.63))
            ctx.addLine(to: CGPoint(x: s * 0.50, y: s * 0.42))
            ctx.strokePath()
            let dr = s * 0.056
            ctx.fillEllipse(in: CGRect(x: s * 0.50 - dr, y: s * 0.28 - dr, width: dr * 2, height: dr * 2))
        }
    }

    private static let cacheLock = NSLock()
    private static var symbolCache: [String: NSImage] = [:]
    private static var cachedAppMenuIcon: NSImage?
    private static var cachedToolbarIcon: NSImage?

    /// 实时检测系统 Finder 所处的深浅色模式（支持切换深/浅色即时生效）
    static func isSystemDarkMode() -> Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        if let style = CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication) as? String {
            return style.caseInsensitiveCompare("Dark") == .orderedSame
        }
        if let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") {
            return style.caseInsensitiveCompare("Dark") == .orderedSame
        }
        if let app = NSApp {
            return app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        return false
    }

    /// 显式按 2x Retina 渲染菜单 SF Symbol 到 16×16pt 居中画布，绕过 FinderSync XPC 丢失 isTemplate 变黑的问题
    static func menuSymbol(_ name: String, isDark: Bool) -> NSImage {
        let key = "\(name)|\(isDark ? "d" : "l")"
        cacheLock.lock()
        if let cached = symbolCache[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let color = isDark
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.90)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.78)
        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))

        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg) else {
            return NSImage(size: NSSize(width: 16, height: 16))
        }

        let pt: CGFloat = 16
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: pt, height: pt)

        NSGraphicsContext.saveGraphicsState()
        if let gctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = gctx
            gctx.imageInterpolation = .high
            let s = sym.size
            let maxDim: CGFloat = 15.0
            let scale = min(1.0, maxDim / max(s.width, s.height, 1))
            let w = s.width * scale
            let h = s.height * scale
            sym.draw(in: NSRect(x: (pt - w) / 2, y: (pt - h) / 2, width: w, height: h),
                     from: .zero, operation: .sourceOver, fraction: 1.0)
        }
        NSGraphicsContext.restoreGraphicsState()

        let img = NSImage(size: NSSize(width: pt, height: pt))
        img.addRepresentation(rep)
        img.isTemplate = false

        cacheLock.lock()
        symbolCache[key] = img
        cacheLock.unlock()
        return img
    }

    /// 16×16pt Retina 全彩 TrunkSVN 应用图标（C2-C 苹果白底圆角方 + 蓝青 Y 树干），在深/浅色与蓝色高亮下都清晰锐利
    static func appMenuIcon() -> NSImage {
        cacheLock.lock()
        if let cached = cachedAppMenuIcon {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let px = 64
        let rep = makePixelBitmap(px: px) { ctx, s in
            let m = s * 0.05
            let rect = CGRect(x: m, y: m, width: s - m * 2, height: s - m * 2)
            let sqPath = squirclePath(in: rect, radius: rect.width * 0.235)
            let cs = CGColorSpaceCreateDeviceRGB()

            ctx.saveGState()
            ctx.addPath(sqPath)
            ctx.clip()
            let bg = CGGradient(colorsSpace: cs, colors: [
                CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
                CGColor(red: 0.96, green: 0.97, blue: 0.985, alpha: 1.0),
                CGColor(red: 0.92, green: 0.935, blue: 0.955, alpha: 1.0),
            ] as CFArray, locations: [0.0, 0.55, 1.0])!
            ctx.drawLinearGradient(bg, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
            ctx.restoreGState()

            ctx.addPath(sqPath)
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.14))
            ctx.setLineWidth(s * 0.03)
            ctx.strokePath()

            let maskRep = makeYMaskBitmap(px: px)
            guard let mask = maskRep.cgImage else { return }
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.clip(to: CGRect(x: 0, y: 0, width: s, height: s), mask: mask)
            let grad = CGGradient(colorsSpace: cs, colors: [
                CGColor(red: 0.0, green: 0.42, blue: 0.96, alpha: 1),
                CGColor(red: 0.05, green: 0.57, blue: 0.98, alpha: 1),
                CGColor(red: 0.12, green: 0.78, blue: 0.62, alpha: 1),
            ] as CFArray, locations: [0.0, 0.46, 1.0])!
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: s * 0.315, y: s * 0.24),
                end: CGPoint(x: s * 0.80, y: s * 0.74),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        rep.size = NSSize(width: 16, height: 16)
        let img = NSImage(size: NSSize(width: 16, height: 16))
        img.addRepresentation(rep)
        img.isTemplate = false

        cacheLock.lock()
        cachedAppMenuIcon = img
        cacheLock.unlock()
        return img
    }

    /// Finder 顶部工具栏模板图标（C2-C Y 树干单色剪影，自动跟随工具栏深浅色）
    static func toolbarLogoIcon() -> NSImage {
        cacheLock.lock()
        if let cached = cachedToolbarIcon {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let rep = makeYMaskBitmap(px: 36, insetScale: 1.08)
        rep.size = NSSize(width: 18, height: 18)
        let img = NSImage(size: NSSize(width: 18, height: 18))
        img.addRepresentation(rep)
        img.isTemplate = true

        cacheLock.lock()
        cachedToolbarIcon = img
        cacheLock.unlock()
        return img
    }

    private static func makeYMaskBitmap(px: Int, insetScale: CGFloat = 1.0) -> NSBitmapImageRep {
        makePixelBitmap(px: px) { mctx, ms in
            let xMid = ms * 0.50
            let dx = ms * 0.185 * insetScale
            let xL = xMid - dx, xR = xMid + dx
            let yBot = ms * (0.50 - 0.26 * insetScale)
            let yFork = ms * (0.50 - 0.07 * insetScale)
            let yTop = ms * (0.50 + 0.24 * insetScale)
            let stroke = ms * 0.088
            let outerR = ms * 0.112
            let innerR = ms * 0.044

            mctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
            mctx.setFillColor(CGColor(gray: 0, alpha: 1))
            mctx.setLineWidth(stroke)
            mctx.setLineCap(.round)
            mctx.setLineJoin(.round)

            mctx.move(to: CGPoint(x: xMid, y: yBot))
            mctx.addLine(to: CGPoint(x: xMid, y: yFork))
            mctx.move(to: CGPoint(x: xMid, y: yFork))
            mctx.addCurve(to: CGPoint(x: xL, y: yTop),
                          control1: CGPoint(x: xMid, y: ms * (0.50 + 0.07 * insetScale)),
                          control2: CGPoint(x: xL, y: ms * (0.50 + 0.08 * insetScale)))
            mctx.move(to: CGPoint(x: xMid, y: yFork))
            mctx.addCurve(to: CGPoint(x: xR, y: yTop),
                          control1: CGPoint(x: xMid, y: ms * (0.50 + 0.07 * insetScale)),
                          control2: CGPoint(x: xR, y: ms * (0.50 + 0.08 * insetScale)))
            mctx.strokePath()

            let nodes = [CGPoint(x: xMid, y: yBot), CGPoint(x: xL, y: yTop), CGPoint(x: xR, y: yTop)]
            for pt in nodes {
                mctx.fillEllipse(in: CGRect(x: pt.x - outerR, y: pt.y - outerR, width: outerR * 2, height: outerR * 2))
            }
            mctx.setBlendMode(.clear)
            for pt in nodes {
                mctx.fillEllipse(in: CGRect(x: pt.x - innerR, y: pt.y - innerR, width: innerR * 2, height: innerR * 2))
            }
        }
    }

    private static func squirclePath(in rect: CGRect, radius: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let x0 = rect.minX, y0 = rect.minY, x1 = rect.maxX, y1 = rect.maxY
        let r = radius, k: CGFloat = r * 1.28
        p.move(to: CGPoint(x: x0 + k, y: y1))
        p.addLine(to: CGPoint(x: x1 - k, y: y1))
        p.addCurve(to: CGPoint(x: x1, y: y1 - k), control1: CGPoint(x: x1 - r * 0.25, y: y1), control2: CGPoint(x: x1, y: y1 - r * 0.25))
        p.addLine(to: CGPoint(x: x1, y: y0 + k))
        p.addCurve(to: CGPoint(x: x1 - k, y: y0), control1: CGPoint(x: x1, y: y0 + r * 0.25), control2: CGPoint(x: x1 - r * 0.25, y: y0))
        p.addLine(to: CGPoint(x: x0 + k, y: y0))
        p.addCurve(to: CGPoint(x: x0, y: y0 + k), control1: CGPoint(x: x0 + r * 0.25, y: y0), control2: CGPoint(x: x0, y: y0 + r * 0.25))
        p.addLine(to: CGPoint(x: x0, y: y1 - k))
        p.addCurve(to: CGPoint(x: x0 + k, y: y1), control1: CGPoint(x: x0, y: y1 - r * 0.25), control2: CGPoint(x: x0 + r * 0.25, y: y1))
        p.closeSubpath()
        return p
    }

    private static func makePixelBitmap(px: Int, draw: (CGContext, CGFloat) -> Void) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        draw(ctx, CGFloat(px))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private static func render(px: Int, draw: (CGContext, CGFloat) -> Void) -> NSImage {
        let rep = makePixelBitmap(px: px, draw: draw)
        let img = NSImage(size: NSSize(width: 16, height: 16))
        img.addRepresentation(rep)
        return img
    }
}
