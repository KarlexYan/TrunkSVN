import AppKit
import Foundation
import Network
import Observation
import SVNKit

/// 通过本地环回接口与 Finder Sync 扩展交换数据（沙盒安全、无需受限 Entitlement）
struct FinderStatusSnapshot: Codable, Equatable, Sendable {
    var roots: [String]
    /// 精确路径 -> 角标标识（normal / modified / added / deleted / conflicted / unversioned / locked）
    var exact: [String: String]
    /// 被忽略的路径前缀（不显示绿勾）
    var ignored: [String]
    /// 未版本化目录前缀（其下子项显示问号）
    var unversionedDirs: [String]
    /// 当前界面语言（zh-Hans / zh-Hant / en）
    var language: String
    /// 是否处于精简模式（IDEA 伴侣）：为 true 时精简 Finder 右键子菜单
    var liteMode: Bool = false
    /// 单调递增版本号，便于扩展判断是否有变更
    var revision: Int
}

/// 来自 Finder 右键菜单的待执行动作，由对应工作副本视图或主窗口消费
struct PendingFinderSheet: Equatable {
    let wcID: UUID
    let sheet: WCSheet
}

struct PendingFinderSelect: Equatable {
    let wcID: UUID
    let paths: [String]
    let openCommit: Bool
}

@MainActor @Observable
final class FinderBridge {
    static let shared = FinderBridge()
    static let port: UInt16 = 47621
    nonisolated static let statusChangedNotification = Notification.Name("io.github.trunksvn.statusUpdated")

    var pendingSheet: PendingFinderSheet?
    var pendingSelect: PendingFinderSelect?
    var openLogHandler: ((LogTarget) -> Void)?
    var openCheckoutHandler: (() -> Void)?

    private struct PerRootBadges: Equatable, Sendable {
        var root: String
        var exact: [String: String]
        var ignored: [String]
        var unversionedDirs: [String]
    }

    private final class JSONBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data("{\"roots\":[],\"exact\":{},\"ignored\":[],\"unversionedDirs\":[],\"language\":\"zh-Hans\",\"revision\":0}".utf8)
        func set(_ d: Data) { lock.lock(); data = d; lock.unlock() }
        func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
    }

    private var listener: NWListener?
    private var snapshotRevision = 0
    private let jsonBox = JSONBox()
    /// 串行后台队列：保证按 snapshotRevision 顺序编码并写入 jsonBox，防止乱序覆盖
    private let encodeQueue = DispatchQueue(label: "io.github.trunksvn.finder-encode", qos: .utility)
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var perRootCache: [String: PerRootBadges] = [:]
    /// 每个工作副本缓存的单调版本号，用于防止旧的后台扫描结果覆盖更新的 ingestEntries 数据
    @ObservationIgnored private var rootCacheVersion: [String: Int] = [:]
    @ObservationIgnored private var pendingTargets: Set<String> = []
    @ObservationIgnored private var pendingFullRefresh = false
    /// 上一次实际广播的快照内容（revision 固定为 0），用于零重复编码去重
    @ObservationIgnored private var lastBroadcastSnapshot: FinderStatusSnapshot?

    private init() {}

    func start() {
        registerEmbeddedExtensionIfNeeded()
        startServerIfNeeded()
        scheduleRefresh(delayMs: 250)
    }

    /// 首次运行时自动向系统 pluginkit 注册内置的 Finder Sync 扩展，确保「系统设置 → 扩展」中立即可见
    private func registerEmbeddedExtensionIfNeeded() {
        guard let extURL = Bundle.main.builtInPlugInsURL?.appendingPathComponent("TrunkSVNFinderSync.appex"),
              FileManager.default.fileExists(atPath: extURL.path) else { return }
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
            p.arguments = ["-a", extURL.path]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
        }
    }

    /// 一键注册并启用内置 Finder 扩展
    @discardableResult
    static func enableExtension() -> Bool {
        if let extURL = Bundle.main.builtInPlugInsURL?.appendingPathComponent("TrunkSVNFinderSync.appex"),
           FileManager.default.fileExists(atPath: extURL.path) {
            let add = Process()
            add.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
            add.arguments = ["-a", extURL.path]
            try? add.run()
            add.waitUntilExit()
        }
        let use = Process()
        use.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        use.arguments = ["-e", "use", "-i", "io.github.trunksvn.FinderSync"]
        try? use.run()
        use.waitUntilExit()
        return use.terminationStatus == 0
    }

    /// 工作副本状态或语言变更时调用：防抖并在后台线程池异步重算角标映射（支持仅刷新单个变化的工作副本，不阻塞主线程）
    func scheduleRefresh(for wcRoot: String? = nil, delayMs: Int = 350) {
        if let wcRoot {
            pendingTargets.insert(Self.normalize(wcRoot))
        } else {
            pendingFullRefresh = true
        }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(for: .milliseconds(delayMs))
            }
            if Task.isCancelled { return }
            await self?.rebuildSnapshot()
        }
    }

    /// 当工作副本已携带 `--no-ignore` 完成 status 扫描时，直接复用条目生成角标快照，免去二次子进程开销
    func ingestEntries(_ entries: [StatusEntry], for wcRoot: String) {
        let root = Self.normalize(wcRoot)
        let badges = Self.buildBadges(root: root, entries: entries)
        perRootCache[root] = badges
        rootCacheVersion[root, default: 0] &+= 1
        pendingTargets.remove(root)
        publishFromCache()
    }

    private func rebuildSnapshot() async {
        let model = AppModel.shared
        let normalizedRoots = model.workingCopies.map { Self.normalize($0.path) }
        let cfg = SVNConfig(svnPath: model.svnPath, trustServerCert: model.trustServerCert, allowLegacyTLS: model.allowLegacyTLS)

        let fullRefresh = pendingFullRefresh
        let dirtySet = pendingTargets
        pendingFullRefresh = false
        pendingTargets.removeAll()

        let rootsToScan: [String] = fullRefresh
            ? normalizedRoots
            : normalizedRoots.filter { dirtySet.contains($0) || perRootCache[$0] == nil }
        let scanStartVersions: [String: Int] = Dictionary(
            uniqueKeysWithValues: rootsToScan.map { ($0, rootCacheVersion[$0] ?? 0) }
        )

        // 仅在后台并发扫描变更的工作副本，回到 MainActor 后按版本号按项合并，避免整份覆盖并发更新的缓存
        let scanned: [PerRootBadges]
        if rootsToScan.isEmpty {
            scanned = []
        } else {
            scanned = await Task.detached(priority: .utility) {
                let client = SVNClient(config: cfg, auth: .keychainOnly)
                return await withTaskGroup(of: PerRootBadges?.self) { group in
                    for root in rootsToScan {
                        group.addTask {
                            if Task.isCancelled { return nil }
                            return await Self.scanRoot(root, client: client)
                        }
                    }
                    var list: [PerRootBadges] = []
                    for await item in group {
                        if let item { list.append(item) }
                    }
                    return list
                }
            }.value
        }

        if Task.isCancelled { return }

        for item in scanned {
            // 若扫描期间该仓库已被更新的 ingestEntries 写入，保留更新的结果不回退覆盖
            guard (rootCacheVersion[item.root] ?? 0) == scanStartVersions[item.root] else { continue }
            perRootCache[item.root] = item
            rootCacheVersion[item.root, default: 0] &+= 1
        }

        publishFromCache()
    }

    /// 汇总当前 perRootCache 并按内容去重广播；JSON 编码投递到串行后台队列，保持主线程零编码且广播严格有序
    private func publishFromCache() {
        let model = AppModel.shared
        let normalizedRoots = model.workingCopies.map { Self.normalize($0.path) }
        let validSet = Set(normalizedRoots)
        perRootCache = perRootCache.filter { validSet.contains($0.key) }
        rootCacheVersion = rootCacheVersion.filter { validSet.contains($0.key) }

        let lang: String = {
            switch L10n.resolved {
            case .zhHans: return "zh-Hans"
            case .zhHant: return "zh-Hant"
            case .en: return "en"
            }
        }()

        var exact: [String: String] = [:]
        var ignored: [String] = []
        var unversionedDirs: [String] = []
        for root in normalizedRoots {
            if let r = perRootCache[root] {
                exact.merge(r.exact) { _, new in new }
                ignored.append(contentsOf: r.ignored)
                unversionedDirs.append(contentsOf: r.unversionedDirs)
            } else {
                exact[root] = "normal"
            }
        }

        let comparableSnap = FinderStatusSnapshot(
            roots: normalizedRoots,
            exact: exact,
            ignored: ignored,
            unversionedDirs: unversionedDirs,
            language: lang,
            liteMode: model.isLiteMode,
            revision: 0
        )
        guard comparableSnap != lastBroadcastSnapshot else { return }
        lastBroadcastSnapshot = comparableSnap
        snapshotRevision += 1

        var finalSnap = comparableSnap
        finalSnap.revision = snapshotRevision
        let box = jsonBox
        let revString = String(snapshotRevision)
        encodeQueue.async {
            guard let payload = try? JSONEncoder().encode(finalSnap) else { return }
            box.set(payload)
            // 广播状态变更通知给 Finder Sync 扩展立即刷新角标
            DistributedNotificationCenter.default().postNotificationName(
                Self.statusChangedNotification,
                object: revString,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }

    nonisolated private static func scanRoot(_ root: String, client: SVNClient) async -> PerRootBadges {
        guard let entries = try? await client.status(root, showUpdates: false, noIgnore: true, authURL: nil) else {
            return PerRootBadges(root: root, exact: [root: "normal"], ignored: [], unversionedDirs: [])
        }
        return buildBadges(root: root, entries: entries)
    }

    nonisolated private static func buildBadges(root: String, entries: [StatusEntry]) -> PerRootBadges {
        var exact: [String: String] = [root: "normal"]
        var ignored: [String] = []
        var unversionedDirs: [String] = []

        // 优先级：conflicted(4) > modified/deleted/missing/replaced(3) > added(2) > normal(1)
        func priority(_ badge: String) -> Int {
            switch badge {
            case "conflicted": return 4
            case "modified", "deleted": return 3
            case "added": return 2
            default: return 1
            }
        }

        func propagateToAncestors(of path: String, badge: String) {
            var cur = (path as NSString).deletingLastPathComponent
            while cur.count >= root.count {
                let prev = exact[cur] ?? "normal"
                if priority(badge) > priority(prev) {
                    exact[cur] = badge
                }
                if cur == root { break }
                let parent = (cur as NSString).deletingLastPathComponent
                if parent == cur { break }
                cur = parent
            }
        }

        for e in entries {
            let p = Self.normalize(e.path)
            if e.item == .ignored {
                ignored.append(p)
                continue
            }
            if e.item == .unversioned {
                exact[p] = "unversioned"
                if e.isDirectory { unversionedDirs.append(p) }
                continue
            }
            if e.isConflicted {
                exact[p] = "conflicted"
                propagateToAncestors(of: p, badge: "conflicted")
            } else {
                switch e.effective {
                case .modified, .replaced, .missing, .obstructed, .incomplete:
                    exact[p] = "modified"
                    // ignore-on-commit 的本地配置改动不再把父目录整棵标红，避免项目文件夹常年挂红叹号
                    if !e.isIgnoredOnCommit {
                        propagateToAncestors(of: p, badge: "modified")
                    }
                case .deleted:
                    exact[p] = "deleted"
                    if !e.isIgnoredOnCommit {
                        propagateToAncestors(of: p, badge: "modified")
                    }
                case .added:
                    exact[p] = "added"
                    if !e.isIgnoredOnCommit {
                        propagateToAncestors(of: p, badge: "added")
                    }
                case .normal, .none, .external, .merged:
                    if e.lockToken {
                        exact[p] = "locked"
                    } else if exact[p] == nil {
                        exact[p] = "normal"
                    }
                case .conflicted:
                    exact[p] = "conflicted"
                    propagateToAncestors(of: p, badge: "conflicted")
                case .unversioned, .ignored:
                    break
                }
            }
        }

        return PerRootBadges(root: root, exact: exact, ignored: ignored, unversionedDirs: unversionedDirs)
    }

    // MARK: - 处理来自 Finder 扩展的 URL Scheme 动作（trunksvn://action?cmd=...&path=...）

    func handleURL(_ url: URL, ops: OperationController) {
        guard url.scheme?.lowercased() == "trunksvn" else { return }
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let items = comps.queryItems ?? []
        let cmd = items.first(where: { $0.name == "cmd" })?.value ?? "open"
        let paths = items.filter { $0.name == "path" }.compactMap(\.value).map(Self.normalize)
        handleAction(cmd: cmd, paths: paths, ops: ops)
    }

    func handleAction(cmd: String, paths: [String], ops: OperationController) {
        WindowRouter.shared.showMainWindow()

        if cmd == "checkout" {
            openCheckoutHandler?()
            return
        }
        guard let first = paths.first else { return }

        Task { @MainActor in
            let model = AppModel.shared
            // 找到匹配的工作副本；如果尚不在侧边栏则自动添加
            var targetRef = model.workingCopies.first { ref in
                let r = Self.normalize(ref.path)
                return first == r || first.hasPrefix(r + "/")
            }
            if targetRef == nil {
                targetRef = try? await model.addWorkingCopy(path: first)
            }
            guard let ref = targetRef else {
                ops.errorMessage = L("所选路径不在 SVN 工作副本中：\(first)", "Selected path is not inside an SVN working copy: \(first)")
                return
            }
            model.selection = .workingCopy(ref.id)

            switch cmd {
            case "open":
                break
            case "commit":
                pendingSelect = PendingFinderSelect(wcID: ref.id, paths: paths, openCommit: true)
            case "diff":
                pendingSelect = PendingFinderSelect(wcID: ref.id, paths: [first], openCommit: false)
            case "log":
                let name = URL(fileURLWithPath: first).lastPathComponent
                openLogHandler?(LogTarget(target: first, title: name, wcPath: ref.path))
            case "update":
                await ops.perform(L("更新 \(URL(fileURLWithPath: first).lastPathComponent)", "Update \(URL(fileURLWithPath: first).lastPathComponent)")) { c, h, out in
                    let info = try await c.info(ref.path)
                    let r = try await c.update(paths, authURL: info.url, handle: h, onLine: out)
                    return r.map { L10n.t("已更新到 r\($0)", "Updated to r\($0)") }
                }
            case "add":
                if await ops.quick({ try await $0.add(paths) }) {
                    model.bumpRefresh()
                }
            case "revert":
                let names = paths.prefix(5).map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "\n")
                guard AuthPrompter.confirm(
                    L("还原 \(paths.count) 项？", "Revert \(paths.count) item(s)?"),
                    L("本地未提交的修改将被丢弃：\n\(names)", "Local uncommitted changes will be discarded:\n\(names)"),
                    ok: L("还原", "Revert"), destructive: true
                ) else { return }
                let hasDir = paths.contains { p in
                    var isDir: ObjCBool = false
                    return FileManager.default.fileExists(atPath: p, isDirectory: &isDir) && isDir.boolValue
                }
                if await ops.quick({ try await $0.revert(paths, recursive: hasDir) }) {
                    model.bumpRefresh()
                }
            case "delete":
                let names = paths.prefix(5).map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "\n")
                guard AuthPrompter.confirm(
                    L("从 SVN 删除 \(paths.count) 项？", "Delete \(paths.count) item(s) from SVN?"),
                    names, ok: L("删除", "Delete"), destructive: true
                ) else { return }
                if await ops.quick({ try await $0.delete(paths, keepLocal: false) }) {
                    model.bumpRefresh()
                }
            case "lock":
                let files = paths.filter { p in
                    var isDir: ObjCBool = false
                    return FileManager.default.fileExists(atPath: p, isDirectory: &isDir) && !isDir.boolValue
                }
                guard !files.isEmpty else {
                    ops.errorMessage = L("SVN 只能锁定文件，不能锁定文件夹", "SVN can only lock files, not folders")
                    return
                }
                guard let msg = AuthPrompter.input(L("获取锁 (\(files.count) 个文件)", "Get Lock (\(files.count) file(s))"),
                                                   detail: L("输入锁定说明（可留空）：", "Lock comment (optional):")) else { return }
                if await ops.quick({ c in
                    let info = try await c.info(ref.path)
                    try await c.lock(files, message: msg, authURL: info.url)
                }) { model.bumpRefresh() }
            case "unlock":
                let files = paths.filter { p in
                    var isDir: ObjCBool = false
                    return FileManager.default.fileExists(atPath: p, isDirectory: &isDir) && !isDir.boolValue
                }
                guard !files.isEmpty else { return }
                if await ops.quick({ c in
                    let info = try await c.info(ref.path)
                    try await c.unlock(files, authURL: info.url)
                }) { model.bumpRefresh() }
            case "branch":
                pendingSheet = PendingFinderSheet(wcID: ref.id, sheet: .branchTag)
            case "switch":
                pendingSheet = PendingFinderSheet(wcID: ref.id, sheet: .switchTo)
            case "merge":
                pendingSheet = PendingFinderSheet(wcID: ref.id, sheet: .merge)
            case "cleanup":
                pendingSheet = PendingFinderSheet(wcID: ref.id, sheet: .cleanup)
            case "relocate":
                pendingSheet = PendingFinderSheet(wcID: ref.id, sheet: .relocate)
            case "properties":
                pendingSheet = PendingFinderSheet(wcID: ref.id, sheet: .properties)
            case "repoBrowser":
                if let info = await ops.fetch({ try await $0.info(first) }) {
                    model.selection = .repoBrowser(info.url)
                }
            default:
                break
            }
        }
    }

    // MARK: - 本地 127.0.0.1 HTTP 状态服务（供沙盒内的 FinderSync 扩展读取角标数据）

    private func startServerIfNeeded() {
        guard listener == nil else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: Self.port)!)
        guard let l = try? NWListener(using: params) else { return }
        l.newConnectionHandler = { [weak self] conn in
            self?.handleConnection(conn)
        }
        l.start(queue: DispatchQueue.global(qos: .utility))
        listener = l
    }

    nonisolated private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: DispatchQueue.global(qos: .utility))
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self else { conn.cancel(); return }
            let reqText = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let firstLine = reqText.split(separator: "\r\n").first.map(String.init) ?? ""
            let body: Data
            if firstLine.contains("POST /refresh") {
                let requestedPath: String? = {
                    let parts = firstLine.split(separator: " ")
                    guard parts.count >= 2,
                          let comps = URLComponents(string: "http://127.0.0.1" + String(parts[1])) else { return nil }
                    return comps.queryItems?.first(where: { $0.name == "path" })?.value
                }()
                Task { @MainActor in
                    if let raw = requestedPath {
                        let norm = Self.normalize(raw)
                        if let matched = AppModel.shared.workingCopies.first(where: {
                            let r = Self.normalize($0.path)
                            return norm == r || norm.hasPrefix(r + "/")
                        }) {
                            // 仅增量刷新 Finder 当前浏览的工作副本，避免重扫全部其他仓库
                            self.scheduleRefresh(for: matched.path, delayMs: 120)
                            return
                        }
                    }
                    self.scheduleRefresh(delayMs: 120)
                }
                body = Data("{\"ok\":true}".utf8)
            } else {
                body = self.currentJSON()
            }
            let header = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            var resp = Data(header.utf8)
            resp.append(body)
            conn.send(content: resp, completion: .contentProcessed { _ in conn.cancel() })
        }
    }

    nonisolated private func currentJSON() -> Data {
        jsonBox.get()
    }

    nonisolated static func normalize(_ p: String) -> String {
        var s = (p as NSString).standardizingPath
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// 检查 Finder 扩展是否已在系统中注册并启用
    nonisolated static func extensionStatus() -> (installed: Bool, enabled: Bool) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        p.arguments = ["-m", "-p", "com.apple.FinderSync"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (false, false) }
        p.waitUntilExit()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        for line in out.split(separator: "\n") {
            if line.contains("io.github.trunksvn.FinderSync") {
                let enabled = line.trimmingCharacters(in: .whitespaces).hasPrefix("+")
                return (true, enabled)
            }
        }
        return (false, false)
    }
}
