import AppKit
import Foundation
import SVNKit

/// 本机自签名代码签名管理：帮助未购买 Apple Developer ID 的用户一键创建本机固定证书并重签 .app，
/// 使 macOS 登录钥匙串在版本升级后持续信任 TrunkSVN，不再反复弹出钥匙串密码框。
enum LocalCodeSigner {
    static let certName = "TrunkSVN Local Sign"

    struct Status: Sendable, Equatable {
        /// 当前是否以打包后的 .app 形态运行
        var isBundledApp: Bool
        /// 当前 .app 路径是否可写（若从只读 DMG 运行则为 false）
        var isBundleWritable: Bool
        /// 当前 .app 是否为临时签名（ad-hoc）
        var isAdHocSigned: Bool
        /// 当前 .app 的签名证书名称（临时签名为 nil）
        var currentAuthority: String?
        /// 本机钥匙串中是否已存在有效的 "TrunkSVN Local Sign" 代码签名证书（及其 SHA-1）
        var localCertHash: String?
        /// 存在同名证书但尚未设为信任（比如上次中途取消了信任弹窗）
        var hasUntrustedLocalCert: Bool

        var hasValidLocalCert: Bool { localCertHash != nil }
        /// 已用有效固定证书签名（本机自签证书或正式 Apple Developer ID）
        var hasStableSignature: Bool { !isAdHocSigned && currentAuthority != nil }
        /// 用户已配置过本机证书，但刚升级了新的临时签名版本，可一键沿用重签
        var needsUpgradeResign: Bool { isBundledApp && isAdHocSigned && hasValidLocalCert }
    }

    enum SignError: LocalizedError {
        case notBundledApp
        case bundleNotWritable(String)
        case commandFailed(step: String, detail: String)
        case identityNotFoundAfterTrust

        var errorDescription: String? {
            switch self {
            case .notBundledApp:
                return L10n.t(
                    "当前不是以打包后的 TrunkSVN.app 运行，请运行 .app 版本后再配置签名。",
                    "Not running from a bundled TrunkSVN.app. Launch the .app bundle to configure local signing."
                )
            case .bundleNotWritable(let path):
                return L10n.t(
                    "当前应用目录不可写（\(path)）。请先把 TrunkSVN.app 拖到「应用程序」文件夹后再重新打开配置。",
                    "App bundle is not writable (\(path)). Move TrunkSVN.app to Applications first, then try again."
                )
            case .commandFailed(let step, let detail):
                return L10n.t("\(step) 失败：\(detail)", "\(step) failed: \(detail)")
            case .identityNotFoundAfterTrust:
                return L10n.t(
                    "证书已导入但未获得代码签名信任。请重试并在系统弹窗中输入密码 / Touch ID 确认信任。",
                    "Certificate was imported but is not yet trusted for code signing. Please retry and approve the macOS trust prompt."
                )
            }
        }
    }

    private static var loginKeychainPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Keychains/login.keychain-db").path
    }

    /// 检测当前 .app 的签名状态与本机证书状态
    static func inspect() async -> Status {
        let appPath = Bundle.main.bundlePath
        let isApp = appPath.hasSuffix(".app")
        let writable = isApp && FileManager.default.isWritableFile(atPath: appPath)

        var isAdHoc = true
        var authority: String?
        if isApp {
            let res = await runTool("/usr/bin/codesign", ["-dvv", appPath])
            let text = res.stderr + "\n" + res.stdout
            for line in text.split(separator: "\n") {
                if line.hasPrefix("Authority=") {
                    let val = String(line.dropFirst("Authority=".count)).trimmingCharacters(in: .whitespaces)
                    if !val.isEmpty {
                        authority = val
                        isAdHoc = false
                        break
                    }
                }
            }
            if authority == nil {
                isAdHoc = text.contains("Signature=adhoc") || text.contains("flags=0x2(adhoc)")
            }
        }

        let validHash = await findValidLocalCertHash()
        var untrusted = false
        if validHash == nil {
            let check = await runTool("/usr/bin/security", ["find-certificate", "-c", certName, loginKeychainPath])
            untrusted = (check.exitCode == 0)
        }

        return Status(
            isBundledApp: isApp,
            isBundleWritable: writable,
            isAdHocSigned: isAdHoc,
            currentAuthority: authority,
            localCertHash: validHash,
            hasUntrustedLocalCert: untrusted
        )
    }

    /// 一键配置本机代码签名证书（若已存在则直接复用）并由内向外重签当前 .app
    static func setupAndSignCurrentApp(progress: (@Sendable (String) -> Void)? = nil) async throws {
        let appPath = Bundle.main.bundlePath
        guard appPath.hasSuffix(".app") else { throw SignError.notBundledApp }
        guard FileManager.default.isWritableFile(atPath: appPath) else {
            throw SignError.bundleNotWritable(appPath)
        }

        let hash: String
        if let existing = await findValidLocalCertHash() {
            hash = existing
            progress?(L10n.t("检测到已有本机签名证书，直接沿用…", "Found existing local signing certificate…"))
        } else {
            hash = try await createOrTrustLocalCertificate(progress: progress)
        }

        // 1. 先签内置 Finder Sync 扩展，保留 app-sandbox 与 network.client 权限声明
        let appexPath = (appPath as NSString).appendingPathComponent("Contents/PlugIns/TrunkSVNFinderSync.appex")
        if FileManager.default.fileExists(atPath: appexPath) {
            progress?(L10n.t("正在签名内置 Finder 扩展…", "Signing Finder Sync extension…"))
            let extRes = await runTool("/usr/bin/codesign", [
                "--force", "--sign", hash,
                "--preserve-metadata=entitlements",
                "--timestamp=none",
                appexPath,
            ])
            if extRes.exitCode != 0 {
                throw SignError.commandFailed(
                    step: L10n.t("签名 Finder 扩展", "Sign Finder extension"),
                    detail: extRes.combinedError
                )
            }
        }

        // 2. 再签主应用包
        progress?(L10n.t("正在签名 TrunkSVN.app…", "Signing TrunkSVN.app…"))
        let appRes = await runTool("/usr/bin/codesign", [
            "--force", "--sign", hash,
            "--timestamp=none",
            appPath,
        ])
        if appRes.exitCode != 0 {
            throw SignError.commandFailed(
                step: L10n.t("签名主应用", "Sign app bundle"),
                detail: appRes.combinedError
            )
        }

        // 3. 严格校验签名完整性
        let verifyRes = await runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", appPath])
        if verifyRes.exitCode != 0 {
            throw SignError.commandFailed(
                step: L10n.t("校验签名", "Verify signature"),
                detail: verifyRes.combinedError
            )
        }

        // 4. 刷新 Finder 扩展注册（不中断用户，失败不阻塞）
        if FileManager.default.fileExists(atPath: appexPath) {
            _ = await runTool("/usr/bin/pluginkit", ["-a", appexPath])
            _ = await runTool("/usr/bin/killall", ["TrunkSVNFinderSync"])
        }
    }

    /// 退出并重新启动刚重签完成的 .app，使新签名立即生效
    @MainActor
    static func relaunchCurrentApp() {
        let appPath = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.5; open -n \"$1\"", "_", appPath]
        try? p.run()
        NSApp.terminate(nil)
    }

    // MARK: - 内部：证书查找 / 生成 / 导入 / 信任

    private static func findValidLocalCertHash() async -> String? {
        let res = await runTool("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"])
        guard res.exitCode == 0 else { return nil }
        for line in res.stdout.split(separator: "\n") {
            let s = String(line)
            guard s.contains("\"\(certName)\"") else { continue }
            // 行格式示例：  1) 0123456789ABCDEF... "TrunkSVN Local Sign"
            let parts = s.split(whereSeparator: \.isWhitespace)
            if parts.count >= 2 {
                let candidate = String(parts[1])
                if candidate.count == 40, candidate.allSatisfy({ $0.isHexDigit }) {
                    return candidate
                }
            }
        }
        return nil
    }

    private static func createOrTrustLocalCertificate(progress: (@Sendable (String) -> Void)?) async throws -> String {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("trunksvn-sign-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: tmpDir) }

        let certPEM = tmpDir.appendingPathComponent("cert.pem").path
        let certDER = tmpDir.appendingPathComponent("cert.cer").path

        // 检查钥匙串中是否已有未信任的同名证书：若有则直接给它补信任，避免重复生成多张同名证书
        let existingPEM = await runTool("/usr/bin/security", ["find-certificate", "-c", certName, "-p", loginKeychainPath])
        let hasExisting = (existingPEM.exitCode == 0 && existingPEM.stdout.contains("BEGIN CERTIFICATE"))

        if hasExisting {
            progress?(L10n.t("检测到已存在的本机证书，正在补全代码签名信任…", "Existing certificate found, trusting for code signing…"))
            try existingPEM.stdout.write(toFile: certPEM, atomically: true, encoding: .utf8)
            let derRes = await runTool("/usr/bin/openssl", ["x509", "-in", certPEM, "-outform", "DER", "-out", certDER])
            if derRes.exitCode != 0 {
                throw SignError.commandFailed(step: L10n.t("导出证书", "Export certificate"), detail: derRes.combinedError)
            }
        } else {
            progress?(L10n.t("正在生成 10 年期本机专属代码签名证书…", "Generating 10-year local code-signing certificate…"))
            let cnfPath = tmpDir.appendingPathComponent("cert.cnf").path
            let keyPath = tmpDir.appendingPathComponent("key.pem").path
            let p12Path = tmpDir.appendingPathComponent("cert.p12").path
            let cnf = """
            [ req ]
            default_bits       = 2048
            distinguished_name = req_dn
            x509_extensions    = v3_codesign
            prompt             = no

            [ req_dn ]
            CN = \(certName)

            [ v3_codesign ]
            basicConstraints       = critical, CA:false
            keyUsage               = critical, digitalSignature
            extendedKeyUsage       = critical, codeSigning
            subjectKeyIdentifier   = hash
            """
            try cnf.write(toFile: cnfPath, atomically: true, encoding: .utf8)

            let reqRes = await runTool("/usr/bin/openssl", [
                "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "3650",
                "-config", cnfPath,
                "-keyout", keyPath, "-out", certPEM,
            ])
            if reqRes.exitCode != 0 {
                throw SignError.commandFailed(step: L10n.t("生成证书", "Generate certificate"), detail: reqRes.combinedError)
            }

            let derRes = await runTool("/usr/bin/openssl", ["x509", "-in", certPEM, "-outform", "DER", "-out", certDER])
            if derRes.exitCode != 0 {
                throw SignError.commandFailed(step: L10n.t("转换证书格式", "Convert certificate"), detail: derRes.combinedError)
            }

            let tempPass = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let p12Res = await runTool("/usr/bin/openssl", [
                "pkcs12", "-export",
                "-inkey", keyPath, "-in", certPEM,
                "-out", p12Path,
                "-passout", "pass:\(tempPass)",
            ])
            if p12Res.exitCode != 0 {
                throw SignError.commandFailed(step: L10n.t("打包证书", "Export PKCS#12"), detail: p12Res.combinedError)
            }

            progress?(L10n.t("正在导入证书到登录钥匙串…", "Importing certificate into Login Keychain…"))
            let impRes = await runTool("/usr/bin/security", [
                "import", p12Path,
                "-k", loginKeychainPath,
                "-P", tempPass,
                "-T", "/usr/bin/codesign",
                "-T", "/usr/bin/security",
            ])
            if impRes.exitCode != 0 {
                throw SignError.commandFailed(step: L10n.t("导入钥匙串", "Import to Keychain"), detail: impRes.combinedError)
            }
        }

        progress?(L10n.t("请在系统弹窗中确认信任代码签名证书…", "Approve the macOS trust prompt for code signing…"))
        let trustRes = await runTool("/usr/bin/security", [
            "add-trusted-cert",
            "-r", "trustRoot",
            "-p", "codeSign",
            "-k", loginKeychainPath,
            certDER,
        ])
        if trustRes.exitCode != 0 {
            throw SignError.commandFailed(step: L10n.t("设置证书信任", "Trust certificate"), detail: trustRes.combinedError)
        }

        guard let hash = await findValidLocalCertHash() else {
            throw SignError.identityNotFoundAfterTrust
        }
        return hash
    }

    private struct ToolResult: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
        var combinedError: String {
            let s = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty ? stdout.trimmingCharacters(in: .whitespacesAndNewlines) : s
        }
    }

    private static func runTool(_ executable: String, _ args: [String]) async -> ToolResult {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: executable)
                p.arguments = args
                let outPipe = Pipe()
                let errPipe = Pipe()
                p.standardOutput = outPipe
                p.standardError = errPipe
                do {
                    try p.run()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    p.waitUntilExit()
                    cont.resume(returning: ToolResult(
                        exitCode: p.terminationStatus,
                        stdout: String(decoding: outData, as: UTF8.self),
                        stderr: String(decoding: errData, as: UTF8.self)
                    ))
                } catch {
                    cont.resume(returning: ToolResult(exitCode: -1, stdout: "", stderr: error.localizedDescription))
                }
            }
        }
    }
}
