import Foundation

/// 认证回调：由界面层提供（弹窗输入账号密码）
public struct AuthHooks: Sendable {
    /// 返回钥匙串中保存的凭据
    public var stored: @Sendable (_ key: String) -> Credential?
    /// 认证失败时弹窗询问；返回 nil 表示用户取消。第二个返回值表示是否保存
    public var prompt: @Sendable (_ key: String, _ message: String, _ lastUser: String?) async -> (Credential, Bool)?
    /// 认证成功后保存
    public var save: @Sendable (_ key: String, _ cred: Credential) -> Void

    public init(stored: @escaping @Sendable (String) -> Credential?,
                prompt: @escaping @Sendable (String, String, String?) async -> (Credential, Bool)?,
                save: @escaping @Sendable (String, Credential) -> Void) {
        self.stored = stored
        self.prompt = prompt
        self.save = save
    }

    public static let keychainOnly = AuthHooks(
        stored: { CredentialStore.load(key: $0) },
        prompt: { _, _, _ in nil },
        save: { CredentialStore.save($1, key: $0) }
    )
}

public struct SVNConfig: Sendable {
    public var svnPath: String
    public var trustServerCert: Bool
    /// 允许 OpenSSL 3 连接仅支持 TLS 1.0/1.1 或旧密码套件的企业内网 SVN 服务器
    public var allowLegacyTLS: Bool

    public init(svnPath: String, trustServerCert: Bool = false, allowLegacyTLS: Bool = true) {
        self.svnPath = svnPath
        self.trustServerCert = trustServerCert
        self.allowLegacyTLS = allowLegacyTLS
    }

    /// 自动查找 svn 可执行文件
    public static func locateSVN() -> String? {
        let candidates = ["/opt/homebrew/bin/svn", "/usr/local/bin/svn", "/opt/local/bin/svn", "/usr/bin/svn"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// svn 命令行的高层封装。所有方法都在后台执行，可安全地从主线程 await
public final class SVNClient: Sendable {
    public let config: SVNConfig
    public let auth: AuthHooks

    public init(config: SVNConfig, auth: AuthHooks = .keychainOnly) {
        self.config = config
        self.auth = auth
    }

    // MARK: - 底层执行

    static let baseEnvironment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        // 固定英文消息、UTF-8 文件名，便于解析
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        env["LC_MESSAGES"] = "C"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        return env
    }()

    /// 确保 OpenSSL 3 兼容配置存在（降低最低协议至 TLSv1，现代服务器仍优先协商 TLS 1.3）
    private static let legacyOpenSSLConfigLock = NSLock()
    private static var cachedLegacyOpenSSLConfigPath: String?
    private static var verifiedExecutablePaths: Set<String> = []
    private static let legacyOpenSSLConfigContent = """
    openssl_conf = openssl_init

    [openssl_init]
    ssl_conf = ssl_sect

    [ssl_sect]
    system_default = system_default_sect

    [system_default_sect]
    MinProtocol = TLSv1
    CipherString = DEFAULT:@SECLEVEL=0
    Options = UnsafeLegacyRenegotiation,UnsafeLegacyServerConnect
    """

    private static func ensureLegacyOpenSSLConfigPath() -> String? {
        legacyOpenSSLConfigLock.lock()
        defer { legacyOpenSSLConfigLock.unlock() }
        if let cached = cachedLegacyOpenSSLConfigPath { return cached }
        let fm = FileManager.default
        let dir: URL
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            dir = caches.appendingPathComponent("io.github.trunksvn", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        } else {
            dir = fm.temporaryDirectory
        }
        let file = dir.appendingPathComponent("openssl-legacy.cnf")
        if fm.fileExists(atPath: file.path) {
            cachedLegacyOpenSSLConfigPath = file.path
            return file.path
        }
        do {
            try legacyOpenSSLConfigContent.write(to: file, atomically: true, encoding: .utf8)
            cachedLegacyOpenSSLConfigPath = file.path
            return file.path
        } catch {
            return nil
        }
    }

    private static func isVerifiedExecutable(_ path: String) -> Bool {
        legacyOpenSSLConfigLock.lock()
        if verifiedExecutablePaths.contains(path) {
            legacyOpenSSLConfigLock.unlock()
            return true
        }
        legacyOpenSSLConfigLock.unlock()
        guard FileManager.default.isExecutableFile(atPath: path) else { return false }
        legacyOpenSSLConfigLock.lock()
        verifiedExecutablePaths.insert(path)
        legacyOpenSSLConfigLock.unlock()
        return true
    }

    private func buildEnvironment() -> [String: String] {
        var env = Self.baseEnvironment
        if config.allowLegacyTLS, let conf = Self.ensureLegacyOpenSSLConfigPath() {
            env["OPENSSL_CONF"] = conf
        }
        return env
    }

    /// 本地路径里含 @ 时需在末尾追加 @，否则会被当成 peg revision
    public static func pegSafe(_ path: String) -> String {
        path.contains("@") ? path + "@" : path
    }

    /// 执行 svn；authURL 决定用哪个主机的凭据。认证失败时会弹窗重试
    @discardableResult
    public func run(_ args: [String],
                    authURL: String? = nil,
                    cwd: String? = nil,
                    handle: ProcessHandle? = nil,
                    onLine: (@Sendable (String, Bool) -> Void)? = nil) async throws -> ProcessResult {
        guard Self.isVerifiedExecutable(config.svnPath) else { throw SVNError.svnNotFound }
        let key = authURL.flatMap { CredentialStore.key(for: $0) }
        var cred: Credential? = key.flatMap { auth.stored($0) }
        var shouldSave = false
        var attempt = 0

        while true {
            attempt += 1
            var full = args + ["--non-interactive"]
            if config.trustServerCert {
                full += ["--trust-server-cert-failures", "unknown-ca,cn-mismatch,expired,not-yet-valid,other"]
            }
            var stdin: Data?
            if let cred {
                full += ["--username", cred.username, "--password-from-stdin", "--no-auth-cache"]
                stdin = Data((cred.password + "\n").utf8)
            }
            let result = try await ProcessRunner.run(
                executable: config.svnPath, arguments: full,
                environment: buildEnvironment(), currentDirectory: cwd,
                stdin: stdin, handle: handle, onLine: onLine)

            if result.exitCode == 0 {
                if shouldSave, let key, let cred { auth.save(key, cred) }
                return result
            }
            let err = result.stderrString
            let message = Self.extractError(err)
            let host = key ?? authURL ?? ""

            if Self.isCertError(err, trustAlreadyEnabled: config.trustServerCert) {
                throw SVNError.certificateFailed(host: host, message: message)
            }
            if Self.isAuthError(err), let key, attempt <= 4 {
                if let (newCred, save) = await auth.prompt(key, message, cred?.username) {
                    cred = newCred
                    shouldSave = save
                    continue
                }
                throw SVNError.authRequired(host: host, message: message)
            }
            if Self.isAuthError(err) {
                throw SVNError.authRequired(host: host, message: message)
            }
            throw SVNError.commandFailed(code: result.exitCode, message: message,
                                         command: "svn " + args.joined(separator: " "))
        }
    }

    static func extractError(_ stderr: String) -> String {
        let lines = stderr.split(separator: "\n").map(String.init)
        let svnLines = lines.filter { $0.hasPrefix("svn: ") }
        let picked = svnLines.isEmpty ? lines : svnLines
        let text = picked.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? L10n.t("svn 命令执行失败", "svn command failed") : text
    }

    static func isAuthError(_ s: String) -> Bool {
        s.contains("E170001") || s.contains("E215004")
    }

    static func isCertError(_ s: String, trustAlreadyEnabled: Bool = false) -> Bool {
        s.contains("E230001")
            || s.contains("certificate verification failed")
            || (!trustAlreadyEnabled && s.contains("E120171"))
    }

    // MARK: - 查询类

    public func version() async throws -> String {
        try await run(["--version", "--quiet"]).stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func info(_ target: String, revision: Revision? = nil, authURL: String? = nil) async throws -> InfoEntry {
        var args = ["info", "--xml"]
        if let revision { args += ["-r", revision.arg] }
        args.append(target.contains("://") ? target : Self.pegSafe(target))
        let r = try await run(args, authURL: authURL ?? (target.contains("://") ? target : nil))
        guard let e = try SVNParsers.info(r.stdout).first else { throw SVNError.parseFailed(L10n.t("info 无结果", "No info entry returned")) }
        return e
    }

    public func status(_ wcRoot: String, showUpdates: Bool = false, noIgnore: Bool = false,
                       depth: Depth? = nil, authURL: String? = nil) async throws -> [StatusEntry] {
        var args = ["status", "--xml"]
        if showUpdates { args.append("-u") }
        if noIgnore { args.append("--no-ignore") }
        if let depth { args += ["--depth", depth.rawValue] }
        args.append(Self.pegSafe(wcRoot))
        let r = try await run(args, authURL: showUpdates ? authURL : nil)
        return try SVNParsers.status(r.stdout, wcRoot: wcRoot)
    }

    /// 读取日志；startRevision 为 nil 时从 HEAD 开始倒序
    public func log(_ target: String, limit: Int = 100, startRevision: Int? = nil, endRevision: Int? = nil,
                    verbose: Bool = true, stopOnCopy: Bool = false, pegRevision: Int? = nil, authURL: String? = nil) async throws -> [LogEntry] {
        var args = ["log", "--xml", "-l", String(limit)]
        if verbose { args.append("-v") }
        if stopOnCopy { args.append("--stop-on-copy") }
        let start = startRevision.map(String.init) ?? "HEAD"
        let end = endRevision.map(String.init) ?? "1"
        args += ["-r", "\(start):\(end)"]
        var t = target.contains("://") ? target : Self.pegSafe(target)
        if let pegRevision { t = target + "@\(pegRevision)" }
        args.append(t)
        let r = try await run(args, authURL: authURL ?? (target.contains("://") ? target : nil))
        return try SVNParsers.log(r.stdout)
    }

    /// 取文件内容。target 可为 URL 或本地路径；pegRevision 用于追踪改名历史
    public func cat(_ target: String, revision: Revision? = nil, pegRevision: Int? = nil, authURL: String? = nil) async throws -> Data {
        var args = ["cat"]
        if let revision { args += ["-r", revision.arg] }
        var t = target.contains("://") ? target : Self.pegSafe(target)
        if let pegRevision { t = target + "@\(pegRevision)" }
        args.append(t)
        return try await run(args, authURL: authURL ?? (target.contains("://") ? target : nil)).stdout
    }

    /// 逐行代码追溯（svn blame --xml + 文件正文，支持工作副本未提交改动、历史版本及远程仓库 URL）
    public func blame(_ target: String, revision: Revision? = nil, pegRevision: Int? = nil,
                      ignoreWhitespace: Bool = false, authURL: String? = nil) async throws -> BlameResult {
        var args = ["blame", "--xml"]
        if ignoreWhitespace { args += ["-x", "-w"] }
        if let revision { args += ["-r", revision.arg] }
        var t = target.contains("://") ? target : Self.pegSafe(target)
        if let pegRevision { t = target + "@\(pegRevision)" }
        args.append(t)
        let effectiveAuth = authURL ?? (target.contains("://") ? target : nil)

        let isLocalWorking = !target.contains("://")
            && revision == nil
            && pegRevision == nil
            && FileManager.default.fileExists(atPath: target)

        let finalArgs = args
        async let blameCmd = run(finalArgs, authURL: effectiveAuth)
        let contentData: Data
        if isLocalWorking {
            contentData = (try? Data(contentsOf: URL(fileURLWithPath: target))) ?? Data()
        } else {
            contentData = try await cat(target, revision: revision, pegRevision: pegRevision, authURL: effectiveAuth)
        }
        let r = try await blameCmd
        return try SVNParsers.blame(r.stdout, contentData: contentData)
    }

    public func diffText(_ args: [String], authURL: String? = nil) async throws -> String {
        let r = try await run(["diff"] + args, authURL: authURL)
        return TextDecoding.decode(r.stdout).text
    }

    /// 跨版本或跨分支差异文件清单（svn diff --summarize --xml）
    public func diffSummarize(from oldURL: String, oldRev: Revision, to newURL: String, newRev: Revision,
                              authURL: String? = nil) async throws -> [DiffSummaryEntry] {
        let args = ["diff", "--summarize", "--xml", "--old", "\(oldURL)@\(oldRev.arg)", "--new", "\(newURL)@\(newRev.arg)"]
        let r = try await run(args, authURL: authURL ?? newURL)
        return try SVNParsers.diffSummary(r.stdout)
    }

    /// 重定位工作副本的仓库根地址（服务器换 IP/域名/协议）
    public func relocate(from oldPrefix: String, to newPrefix: String, path: String,
                         handle: ProcessHandle? = nil, onLine: LineHandler? = nil) async throws {
        // relocate 目标路径按字面解析
        try await run(["relocate", oldPrefix, newPrefix, path], authURL: newPrefix, handle: handle, onLine: onLine)
    }

    public func list(_ url: String, revision: Revision? = nil, authURL: String? = nil) async throws -> [ListEntry] {
        var args = ["list", "--xml"]
        if let revision { args += ["-r", revision.arg] }
        args.append(url)
        let r = try await run(args, authURL: authURL ?? url)
        return try SVNParsers.list(r.stdout)
            .sorted { ($0.kind == .dir ? 0 : 1, $0.name.lowercased()) < ($1.kind == .dir ? 0 : 1, $1.name.lowercased()) }
    }

    public func propget(_ name: String, path: String) async throws -> String {
        do {
            return try await run(["propget", name, Self.pegSafe(path)]).stdoutString
        } catch SVNError.commandFailed(_, let m, _) where m.contains("W200017") || m.contains("E200017") {
            return ""
        }
    }

    public func propset(_ name: String, value: String, path: String) async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("trunksvn-prop-\(UUID().uuidString)")
        try value.write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try await run(["propset", name, "-F", tmp.path, Self.pegSafe(path)])
    }

    /// 返回可从 source 合并到 target 的版本号列表
    public func mergeinfoEligible(source: String, target: String, authURL: String? = nil) async throws -> [Int] {
        let r = try await run(["mergeinfo", "--show-revs", "eligible", source, Self.pegSafe(target)], authURL: authURL ?? source)
        return r.stdoutString.split(separator: "\n").compactMap { line in
            Int(line.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "r*")))
        }
    }

    // MARK: - 修改类（长操作支持逐行输出与取消）

    public typealias LineHandler = @Sendable (String, Bool) -> Void

    public func checkout(url: String, to path: String, revision: Revision = .head, depth: Depth = .infinity,
                         ignoreExternals: Bool = false, handle: ProcessHandle? = nil, onLine: LineHandler? = nil) async throws {
        var args = ["checkout", "-r", revision.arg, "--depth", depth.rawValue]
        if ignoreExternals { args.append("--ignore-externals") }
        // 目标目录按字面解析，不能追加 @
        args += [url, path]
        try await run(args, authURL: url, handle: handle, onLine: onLine)
    }

    /// 更新，返回更新后的版本号
    @discardableResult
    public func update(_ paths: [String], revision: Revision = .head, depth: Depth? = nil, setDepth: Bool = false,
                       parents: Bool = false, ignoreExternals: Bool = false, authURL: String?,
                       handle: ProcessHandle? = nil, onLine: LineHandler? = nil) async throws -> Int? {
        var args = ["update", "-r", revision.arg, "--accept", "postpone"]
        if let depth { args += [setDepth ? "--set-depth" : "--depth", depth.rawValue] }
        if parents { args.append("--parents") }
        if ignoreExternals { args.append("--ignore-externals") }
        args += paths.map(Self.pegSafe)
        let r = try await run(args, authURL: authURL, handle: handle, onLine: onLine)
        return Self.parseRevision(r.stdoutString)
    }

    /// 提交，返回新版本号。depthEmpty=true 时只提交列出的路径本身（与 TortoiseSVN 一致）
    @discardableResult
    public func commit(_ paths: [String], message: String, depthEmpty: Bool = true, keepLocks: Bool = false,
                       authURL: String?, handle: ProcessHandle? = nil, onLine: LineHandler? = nil) async throws -> Int? {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("trunksvn-msg-\(UUID().uuidString)")
        try message.write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var args = ["commit", "-F", tmp.path, "--encoding", "UTF-8"]
        if depthEmpty { args += ["--depth", "empty"] }
        if keepLocks { args.append("--no-unlock") }
        args += paths.map(Self.pegSafe)
        let r = try await run(args, authURL: authURL, handle: handle, onLine: onLine)
        return Self.parseRevision(r.stdoutString)
    }

    public func add(_ paths: [String], depth: Depth = .infinity, force: Bool = false, parents: Bool = true) async throws {
        var args = ["add", "--depth", depth.rawValue]
        if force { args.append("--force") }
        if parents { args.append("--parents") }
        try await run(args + paths.map(Self.pegSafe))
    }

    public func delete(_ paths: [String], keepLocal: Bool = false, force: Bool = true) async throws {
        var args = ["delete"]
        if keepLocal { args.append("--keep-local") }
        if force { args.append("--force") }
        try await run(args + paths.map(Self.pegSafe))
    }

    public func revert(_ paths: [String], recursive: Bool = false) async throws {
        var args = ["revert"]
        if recursive { args += ["--depth", "infinity"] }
        try await run(args + paths.map(Self.pegSafe))
    }

    public func cleanup(_ path: String, removeUnversioned: Bool = false, removeIgnored: Bool = false,
                        includeExternals: Bool = false, vacuumPristines: Bool = false) async throws {
        var args = ["cleanup"]
        if removeUnversioned { args.append("--remove-unversioned") }
        if removeIgnored { args.append("--remove-ignored") }
        if includeExternals { args.append("--include-externals") }
        if vacuumPristines { args.append("--vacuum-pristines") }
        try await run(args + [Self.pegSafe(path)])
    }

    public func lock(_ paths: [String], message: String, steal: Bool = false, authURL: String?) async throws {
        var args = ["lock", "-m", message]
        if steal { args.append("--force") }
        try await run(args + paths.map(Self.pegSafe), authURL: authURL)
    }

    public func unlock(_ paths: [String], force: Bool = false, authURL: String?) async throws {
        var args = ["unlock"]
        if force { args.append("--force") }
        try await run(args + paths.map(Self.pegSafe), authURL: authURL)
    }

    public func resolve(_ paths: [String], accept: ConflictChoice) async throws {
        try await run(["resolve", "--accept", accept.rawValue] + paths.map(Self.pegSafe))
    }

    /// 复制（创建分支/标签）。source 可为 URL 或工作副本路径
    @discardableResult
    public func copy(from source: String, revision: Revision? = nil, to dest: String, message: String,
                     parents: Bool = true, authURL: String?, onLine: LineHandler? = nil) async throws -> Int? {
        var args = ["copy"]
        if let revision { args += ["-r", revision.arg] }
        args.append(source.contains("://") ? source : Self.pegSafe(source))
        args += [dest, "-m", message]
        if parents { args.append("--parents") }
        let r = try await run(args, authURL: authURL ?? dest, onLine: onLine)
        return Self.parseRevision(r.stdoutString)
    }

    public func switchTo(_ url: String, path: String, revision: Revision = .head, ignoreAncestry: Bool = false,
                         handle: ProcessHandle? = nil, onLine: LineHandler? = nil) async throws {
        var args = ["switch", "-r", revision.arg, "--accept", "postpone"]
        if ignoreAncestry { args.append("--ignore-ancestry") }
        args += [url, path]   // switch 的目标路径按字面解析
        try await run(args, authURL: url, handle: handle, onLine: onLine)
    }

    public enum MergeRange: Sendable {
        case all                       // 自动合并所有可合并版本（同步分支）
        case changes([Int])            // -c r1,r2（负数表示反向合并/撤销）
        case range(from: Int, to: Int) // -r from:to
    }

    public func merge(source: String, into path: String, range: MergeRange, dryRun: Bool = false,
                      recordOnly: Bool = false, ignoreAncestry: Bool = false,
                      handle: ProcessHandle? = nil, onLine: LineHandler? = nil) async throws {
        var args = ["merge", "--accept", "postpone"]
        switch range {
        case .all: break
        case .changes(let revs): args += ["-c", revs.map(String.init).joined(separator: ",")]
        case .range(let a, let b): args += ["-r", "\(a):\(b)"]
        }
        if dryRun { args.append("--dry-run") }
        if recordOnly { args.append("--record-only") }
        if ignoreAncestry { args.append("--ignore-ancestry") }
        args += [source, path]   // merge 的目标路径按字面解析
        try await run(args, authURL: source, handle: handle, onLine: onLine)
    }

    public func mkdir(url: String, message: String) async throws {
        try await run(["mkdir", "--parents", "-m", message, url], authURL: url)
    }

    public func removeURL(_ url: String, message: String) async throws {
        try await run(["delete", "-m", message, url], authURL: url)
    }

    public func moveURL(_ from: String, to: String, message: String) async throws {
        try await run(["move", "-m", message, from, to], authURL: from)
    }

    public func rename(_ from: String, to: String) async throws {
        try await run(["move", Self.pegSafe(from), to])
    }

    /// 导出；revision 为 nil 且源为工作副本时，导出含本地修改的当前内容
    public func export(_ source: String, to path: String, revision: Revision? = .head, force: Bool = false,
                       handle: ProcessHandle? = nil, onLine: LineHandler? = nil) async throws {
        var args = ["export"]
        if let revision { args += ["-r", revision.arg] }
        if force { args.append("--force") }
        args += [source.contains("://") ? source : Self.pegSafe(source), path]
        try await run(args, authURL: source.contains("://") ? source : nil, handle: handle, onLine: onLine)
    }

    /// 把文件名加入父目录的 svn:ignore
    public func addToIgnore(_ path: String) async throws {
        let url = URL(fileURLWithPath: path)
        let dir = url.deletingLastPathComponent().path
        let name = url.lastPathComponent
        var lines = try await propget("svn:ignore", path: dir)
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !lines.contains(name) { lines.append(name) }
        try await propset("svn:ignore", value: lines.joined(separator: "\n") + "\n", path: dir)
    }

    /// 将已版本化文件加入指定变更列表（如 TortoiseSVN 约定的 "ignore-on-commit"）
    public func changelistAdd(_ name: String, paths: [String]) async throws {
        guard !paths.isEmpty else { return }
        try await run(["changelist", name] + paths.map(Self.pegSafe))
    }

    /// 将文件从其所属的 SVN 变更列表中移出
    public func changelistRemove(_ paths: [String]) async throws {
        guard !paths.isEmpty else { return }
        try await run(["changelist", "--remove"] + paths.map(Self.pegSafe))
    }

    // MARK: - 工具

    private static let revisionRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?:Committed|Updated to|At|Checked out|Exported) revision (\d+)\."#
    )

    /// 从 "Committed revision 12." / "At revision 12." / "Updated to revision 12." 中取版本号
    static func parseRevision(_ out: String) -> Int? {
        guard let re = revisionRegex else { return nil }
        let ns = out as NSString
        let matches = re.matches(in: out, range: NSRange(location: 0, length: ns.length))
        guard let m = matches.last else { return nil }
        return Int(ns.substring(with: m.range(at: 1)))
    }
}
