import Foundation

/// 语义化版本解析与比较（支持 `v0.4.0-alpha`、`0.5.0-beta.2`、`0.5.0-rc1`、`1.0.0`）
public struct AppVersion: Comparable, Hashable, Sendable {
    public var raw: String
    public var core: [Int]
    public var prerelease: String?

    public init(_ string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = (trimmed.hasPrefix("v") || trimmed.hasPrefix("V")) ? String(trimmed.dropFirst()) : trimmed
        self.raw = stripped
        let parts = stripped.split(separator: "-", maxSplits: 1).map(String.init)
        self.core = parts[0].split(separator: ".").map { Int($0) ?? 0 }
        self.prerelease = parts.count > 1 && !parts[1].isEmpty ? parts[1].lowercased() : nil
    }

    private static func prereleaseRank(_ pre: String?) -> (Int, Int, String) {
        guard let pre, !pre.isEmpty else { return (100, 0, "") } // 正式版始终高于任何预发布版
        let digits = Int(pre.filter(\.isNumber)) ?? 0
        if pre.hasPrefix("alpha") || pre.hasPrefix("a") { return (10, digits, pre) }
        if pre.hasPrefix("beta") || pre.hasPrefix("b") { return (20, digits, pre) }
        if pre.hasPrefix("rc") { return (30, digits, pre) }
        return (5, digits, pre)
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.core.count, rhs.core.count)
        for i in 0..<count {
            let a = i < lhs.core.count ? lhs.core[i] : 0
            let b = i < rhs.core.count ? rhs.core[i] : 0
            if a != b { return a < b }
        }
        let lp = prereleaseRank(lhs.prerelease)
        let rp = prereleaseRank(rhs.prerelease)
        if lp.0 != rp.0 { return lp.0 < rp.0 }
        if lp.1 != rp.1 { return lp.1 < rp.1 }
        return lp.2 < rp.2
    }

    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        AppVersion(candidate) > AppVersion(current)
    }
}

/// GitHub Release 信息模型
public struct GitHubReleaseInfo: Sendable, Equatable {
    public var tagName: String
    public var version: String
    public var name: String
    public var body: String
    public var htmlURL: URL
    public var publishedAt: Date?
    public var downloadURL: URL?
    public var assetName: String?
    public var assetSize: Int64?

    public init(
        tagName: String,
        version: String,
        name: String,
        body: String,
        htmlURL: URL,
        publishedAt: Date? = nil,
        downloadURL: URL? = nil,
        assetName: String? = nil,
        assetSize: Int64? = nil
    ) {
        self.tagName = tagName
        self.version = version
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.downloadURL = downloadURL
        self.assetName = assetName
        self.assetSize = assetSize
    }
}

public enum GitHubUpdateError: LocalizedError {
    case httpStatus(Int)
    case invalidPayload

    public var errorDescription: String? {
        switch self {
        case .httpStatus(403):
            return L10n.t("GitHub API 请求达到频率限制，请稍后再试或直接访问 Releases 页面。",
                          "GitHub API rate limit reached. Please try again later or open the Releases page directly.")
        case .httpStatus(let code):
            return L10n.t("检查更新失败（HTTP \(code)）。", "Update check failed (HTTP \(code)).")
        case .invalidPayload:
            return L10n.t("无法解析 GitHub Release 响应数据。", "Unable to parse GitHub Release metadata.")
        }
    }
}

/// 查询 GitHub Releases Latest API（纯 URLSession，无第三方依赖）
public enum GitHubUpdateClient {
    private struct APIRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let size: Int64
            let browser_download_url: String
        }
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let published_at: String?
        let assets: [Asset]?
    }

    public static func fetchLatest(owner: String = "KarlexYan", repo: String = "TrunkSVN") async throws -> GitHubReleaseInfo {
        let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("TrunkSVN-App", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw GitHubUpdateError.httpStatus(http.statusCode)
        }
        let decoded = try JSONDecoder().decode(APIRelease.self, from: data)
        guard let htmlURL = URL(string: decoded.html_url) else {
            throw GitHubUpdateError.invalidPayload
        }

        let cleanVersion = AppVersion(decoded.tag_name).raw
        let assets = decoded.assets ?? []
        let bestAsset = assets.first { $0.name.lowercased().hasSuffix("arm64.zip") }
            ?? assets.first { $0.name.lowercased().hasSuffix(".zip") }
            ?? assets.first

        return GitHubReleaseInfo(
            tagName: decoded.tag_name,
            version: cleanVersion,
            name: (decoded.name?.isEmpty == false ? decoded.name! : decoded.tag_name),
            body: decoded.body ?? "",
            htmlURL: htmlURL,
            publishedAt: SVNDate.parse(decoded.published_at),
            downloadURL: bestAsset.flatMap { URL(string: $0.browser_download_url) },
            assetName: bestAsset?.name,
            assetSize: bestAsset?.size
        )
    }
}
