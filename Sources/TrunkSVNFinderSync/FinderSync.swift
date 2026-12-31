import Cocoa
import FinderSync

private struct StatusSnapshot: Decodable {
    var roots: [String]
    var exact: [String: String]
    var ignored: [String]
    var unversionedDirs: [String]
    var language: String
    var revision: Int
}

@objc(FinderSync)
final class FinderSync: FIFinderSync {
    private static let statusEndpoint = URL(string: "http://127.0.0.1:47621/status")!
    private static let refreshEndpoint = URL(string: "http://127.0.0.1:47621/refresh")!
    private static let statusNotification = Notification.Name("io.github.trunksvn.statusUpdated")

    private let lock = NSLock()
    private var snapshot = StatusSnapshot(roots: [], exact: [:], ignored: [], unversionedDirs: [], language: "zh-Hans", revision: -1)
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
        triggerHostRefreshIfNeeded()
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

    private func triggerHostRefreshIfNeeded() {
        let now = Date()
        guard now.timeIntervalSince(lastTriggerTime) >= 1.5 else { return }
        lastTriggerTime = now
        var req = URLRequest(url: Self.refreshEndpoint)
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
    override var toolbarItemImage: NSImage { BadgeArt.toolbarBranchIcon() }

    // MARK: - Finder 右键菜单（对标 TortoiseSVN：更新 + 提交 + TrunkSVN 子菜单）

    override func menu(for menuKind: FIMenuKind) -> NSMenu {
        let menu = NSMenu(title: "TrunkSVN")
        let paths = targetPaths(for: menuKind)
        guard !paths.isEmpty else {
            let item = makeItem(t("检出仓库 (Checkout)…", "檢出倉庫 (Checkout)…", "SVN Checkout…"), cmd: "checkout", paths: [])
            menu.addItem(item)
            return menu
        }

        // 高频顶层入口：SVN 更新 / SVN 提交…
        menu.addItem(makeItem(t("SVN 更新 (Update)", "SVN 更新 (Update)", "SVN Update"), cmd: "update", paths: paths, symbol: "arrow.down.circle"))
        menu.addItem(makeItem(t("SVN 提交… (Commit)", "SVN 提交… (Commit)", "SVN Commit…"), cmd: "commit", paths: paths, symbol: "arrow.up.circle"))

        // 其余完整 SVN 操作收进 TrunkSVN 二级子菜单，不刷屏 Finder 右键菜单
        let subRoot = NSMenuItem(title: "TrunkSVN", action: nil, keyEquivalent: "")
        subRoot.image = BadgeArt.toolbarBranchIcon()
        let sub = NSMenu(title: "TrunkSVN")

        sub.addItem(makeItem(t("显示日志 (Show Log)", "顯示日誌 (Show Log)", "Show Log"), cmd: "log", paths: [paths[0]], symbol: "clock.arrow.circlepath"))
        sub.addItem(makeItem(t("对比差异 (Diff)", "對比差異 (Diff)", "Diff with BASE"), cmd: "diff", paths: [paths[0]], symbol: "doc.text.magnifyingglass"))
        sub.addItem(.separator())
        sub.addItem(makeItem(t("添加到 SVN (Add)", "添加到 SVN (Add)", "Add to SVN"), cmd: "add", paths: paths, symbol: "plus.circle"))
        sub.addItem(makeItem(t("还原 (Revert)…", "還原 (Revert)…", "Revert…"), cmd: "revert", paths: paths, symbol: "arrow.uturn.backward"))
        sub.addItem(makeItem(t("删除 (Delete)…", "刪除 (Delete)…", "Delete…"), cmd: "delete", paths: paths, symbol: "trash"))
        sub.addItem(.separator())
        sub.addItem(makeItem(t("获取锁 (Lock)…", "取得鎖 (Lock)…", "Get Lock…"), cmd: "lock", paths: paths, symbol: "lock"))
        sub.addItem(makeItem(t("释放锁 (Unlock)", "釋放鎖 (Unlock)", "Release Lock"), cmd: "unlock", paths: paths, symbol: "lock.open"))
        sub.addItem(.separator())
        sub.addItem(makeItem(t("创建分支 / 标签…", "建立分支 / 標籤…", "Branch / Tag…"), cmd: "branch", paths: [paths[0]], symbol: "arrow.triangle.branch"))
        sub.addItem(makeItem(t("切换分支 (Switch)…", "切換分支 (Switch)…", "Switch…"), cmd: "switch", paths: [paths[0]], symbol: "arrow.left.arrow.right"))
        sub.addItem(makeItem(t("合并 (Merge)…", "合併 (Merge)…", "Merge…"), cmd: "merge", paths: [paths[0]], symbol: "arrow.triangle.merge"))
        sub.addItem(makeItem(t("清理 (Cleanup)…", "清理 (Cleanup)…", "Cleanup…"), cmd: "cleanup", paths: [paths[0]], symbol: "sparkles"))
        sub.addItem(makeItem(t("重定位 (Relocate)…", "重定位 (Relocate)…", "Relocate…"), cmd: "relocate", paths: [paths[0]], symbol: "link"))
        sub.addItem(.separator())
        sub.addItem(makeItem(t("仓库浏览器 (Repo Browser)", "倉庫瀏覽器 (Repo Browser)", "Repo Browser"), cmd: "repoBrowser", paths: [paths[0]], symbol: "globe"))
        sub.addItem(makeItem(t("检出新仓库 (Checkout)…", "檢出新倉庫 (Checkout)…", "Checkout…"), cmd: "checkout", paths: [], symbol: "square.and.arrow.down"))
        sub.addItem(makeItem(t("在 TrunkSVN 中打开", "在 TrunkSVN 中打開", "Open in TrunkSVN"), cmd: "open", paths: [paths[0]], symbol: "macwindow"))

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

    private func makeItem(_ title: String, cmd: String, paths: [String], symbol: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(handleMenuAction(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = MenuActionPayload(cmd: cmd, paths: paths)
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            img.isTemplate = true
            item.image = img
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

    static func toolbarBranchIcon() -> NSImage {
        if let img = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "TrunkSVN") {
            img.isTemplate = true
            return img
        }
        return NSImage(size: NSSize(width: 16, height: 16))
    }

    private static func render(px: Int, draw: (CGContext, CGFloat) -> Void) -> NSImage {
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
        let img = NSImage(size: NSSize(width: 16, height: 16))
        img.addRepresentation(rep)
        return img
    }
}
