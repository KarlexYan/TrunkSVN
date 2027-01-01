import Foundation

/// 提交前防呆安检配置
public struct PreCommitGuardConfig: Sendable, Equatable {
    public var enabled: Bool
    public var checkConflictMarkers: Bool
    public var checkSensitiveFiles: Bool
    public var checkLargeFiles: Bool
    public var largeFileThresholdMB: Int
    public var checkDebugStatements: Bool

    public init(
        enabled: Bool = true,
        checkConflictMarkers: Bool = true,
        checkSensitiveFiles: Bool = true,
        checkLargeFiles: Bool = true,
        largeFileThresholdMB: Int = 20,
        checkDebugStatements: Bool = true
    ) {
        self.enabled = enabled
        self.checkConflictMarkers = checkConflictMarkers
        self.checkSensitiveFiles = checkSensitiveFiles
        self.checkLargeFiles = checkLargeFiles
        self.largeFileThresholdMB = largeFileThresholdMB
        self.checkDebugStatements = checkDebugStatements
    }
}

/// 提交前安检发现的单条风险项
public struct PreCommitIssue: Identifiable, Hashable, Sendable {
    public enum Severity: Int, Comparable, Sendable {
        case high = 0    // 高危：冲突标记残留、密钥/私钥文件
        case medium = 1  // 中危：超大文件
        case info = 2    // 提醒：疑似调试语句残留

        public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public enum Kind: Hashable, Sendable {
        case conflictMarkers(count: Int)
        case sensitiveFile(reason: String)
        case largeFile(bytes: Int64)
        case debugStatements(count: Int, sample: String)
    }

    public var id: String
    public var path: String
    public var relativePath: String
    public var severity: Severity
    public var kind: Kind
    public var message: String

    public init(path: String, relativePath: String, severity: Severity, kind: Kind, message: String) {
        self.id = "\(path)::\(severity.rawValue)::\(message)"
        self.path = path
        self.relativePath = relativePath
        self.severity = severity
        self.kind = kind
        self.message = message
    }
}

/// 毫秒级静态安全扫描：提交前防呆拦截残留冲突标记、密钥/本地配置、超大文件与调试语句
public enum PreCommitGuard {
    private static let sensitiveExactNames: Set<String> = [
        ".env", "id_rsa", "id_dsa", "id_ed25519", "id_ecdsa",
        "auth.key", "local.properties", "secrets.yml", "secrets.yaml",
        "secrets.json", "credentials.json", ".npmrc", ".pypirc", ".netrc",
    ]

    private static let sensitiveExtensions: Set<String> = [
        "key", "pem", "p12", "pfx", "jks", "keystore", "mobileprovision",
    ]

    private static let sourceCodeExtensions: Set<String> = [
        "java", "kt", "swift", "js", "jsx", "ts", "tsx", "vue", "py", "go", "cs", "cpp", "c", "m", "mm",
    ]

    private static let debugPatterns: [(token: String, label: String)] = [
        ("System.out.println(", "System.out.println"),
        ("System.err.println(", "System.err.println"),
        (".printStackTrace(", "printStackTrace"),
        ("console.log(", "console.log"),
        ("debugger;", "debugger"),
    ]

    public static func scan(entries: [StatusEntry], config: PreCommitGuardConfig) -> [PreCommitIssue] {
        guard config.enabled else { return [] }
        let fm = FileManager.default
        let thresholdBytes = Int64(max(1, config.largeFileThresholdMB)) * 1024 * 1024
        var issues: [PreCommitIssue] = []

        for entry in entries {
            // 仅扫描实际会上传新内容的文件（跳过目录与删除项）
            if entry.isDirectory || entry.item == .deleted || entry.item == .missing { continue }
            guard fm.fileExists(atPath: entry.path) else { continue }

            let url = URL(fileURLWithPath: entry.path)
            let fileName = url.lastPathComponent
            let lowerName = fileName.lowercased()
            let ext = url.pathExtension.lowercased()

            // 1. 敏感密钥 / 本地私有配置文件检测
            if config.checkSensitiveFiles, let reason = sensitiveReason(lowerName: lowerName, ext: ext) {
                issues.append(PreCommitIssue(
                    path: entry.path,
                    relativePath: entry.relativePath,
                    severity: .high,
                    kind: .sensitiveFile(reason: reason),
                    message: L10n.t("疑似密钥或本地私有配置（\(reason)）", "Possible secret or local-only config (\(reason))")
                ))
            }

            // 2. 文件大小检查
            let attrs = try? fm.attributesOfItem(atPath: entry.path)
            let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            if config.checkLargeFiles && fileSize >= thresholdBytes {
                let mbText = String(format: "%.1f MB", Double(fileSize) / (1024.0 * 1024.0))
                issues.append(PreCommitIssue(
                    path: entry.path,
                    relativePath: entry.relativePath,
                    severity: .medium,
                    kind: .largeFile(bytes: fileSize),
                    message: L10n.t("超大文件（\(mbText)，超过 \(config.largeFileThresholdMB) MB 阈值）",
                                    "Large file (\(mbText), exceeds \(config.largeFileThresholdMB) MB limit)")
                ))
            }

            // 3 & 4. 文本内容检查（冲突标记 + 调试打印语句；仅扫描 <= 4 MB 的文本文件保证毫秒级速度）
            guard fileSize > 0 && fileSize <= 4 * 1024 * 1024 else { continue }
            let needConflict = config.checkConflictMarkers
            let needDebug = config.checkDebugStatements && sourceCodeExtensions.contains(ext) && fileSize <= 2 * 1024 * 1024
            guard needConflict || needDebug else { continue }

            guard let data = try? Data(contentsOf: url) else { continue }
            let decoded = TextDecoding.decode(data)
            if decoded.isBinary { continue }

            if needConflict {
                let hunks = ConflictParser.parse(decoded.text)
                if !hunks.isEmpty {
                    issues.append(PreCommitIssue(
                        path: entry.path,
                        relativePath: entry.relativePath,
                        severity: .high,
                        kind: .conflictMarkers(count: hunks.count),
                        message: L10n.t("检测到 \(hunks.count) 处残留冲突标记（<<<<<<< / ======= / >>>>>>>）",
                                        "Found \(hunks.count) unresolved conflict marker block(s)")
                    ))
                } else if hasStrayConflictMarker(in: decoded.text) {
                    issues.append(PreCommitIssue(
                        path: entry.path,
                        relativePath: entry.relativePath,
                        severity: .high,
                        kind: .conflictMarkers(count: 1),
                        message: L10n.t("检测到疑似残留冲突标记行（<<<<<<< / >>>>>>>）",
                                        "Found stray conflict marker line (<<<<<<< / >>>>>>>)")
                    ))
                }
            }

            if needDebug {
                var hitCount = 0
                var firstSample = ""
                for rawLine in decoded.text.split(separator: "\n", omittingEmptySubsequences: true) {
                    let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") || trimmed.hasPrefix("#") {
                        continue
                    }
                    for pat in debugPatterns where trimmed.contains(pat.token) {
                        hitCount += 1
                        if firstSample.isEmpty { firstSample = pat.label }
                        break
                    }
                }
                if hitCount > 0 {
                    issues.append(PreCommitIssue(
                        path: entry.path,
                        relativePath: entry.relativePath,
                        severity: .info,
                        kind: .debugStatements(count: hitCount, sample: firstSample),
                        message: L10n.t("包含 \(hitCount) 处调试输出语句（如 \(firstSample)）",
                                        "Contains \(hitCount) debug statement(s) (e.g. \(firstSample))")
                    ))
                }
            }
        }

        return issues.sorted { ($0.severity, $0.relativePath) < ($1.severity, $1.relativePath) }
    }

    private static func sensitiveReason(lowerName: String, ext: String) -> String? {
        if sensitiveExactNames.contains(lowerName) { return lowerName }
        if lowerName.hasPrefix(".env.") {
            let safeSuffixes = [".example", ".sample", ".template", ".dist"]
            if !safeSuffixes.contains(where: { lowerName.hasSuffix($0) }) {
                return ".env.*"
            }
        }
        if lowerName.hasPrefix("application-local.") || lowerName.hasPrefix("application-dev-local.") {
            return "application-local.*"
        }
        if sensitiveExtensions.contains(ext) {
            return "*.\(ext)"
        }
        return nil
    }

    private static func hasStrayConflictMarker(in text: String) -> Bool {
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("<<<<<<< ") || line.hasPrefix(">>>>>>> ") {
                return true
            }
        }
        return false
    }
}
