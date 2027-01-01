import Foundation

public enum SVNError: LocalizedError, Sendable {
    case svnNotFound
    case launchFailed(String)
    case parseFailed(String)
    case commandFailed(code: Int32, message: String, command: String)
    case authRequired(host: String, message: String)
    case certificateFailed(host: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .svnNotFound:
            return L10n.t(
                "找不到 svn 命令行工具。请先执行 `brew install subversion`，或在设置里指定 svn 路径。",
                "Could not find the `svn` CLI tool. Run `brew install subversion` or set the svn path in Settings."
            )
        case .launchFailed(let m): return L10n.t("无法启动 svn：\(m)", "Failed to launch svn: \(m)")
        case .parseFailed(let m): return L10n.t("解析 svn 输出失败：\(m)", "Failed to parse svn output: \(m)")
        case .commandFailed(_, let m, _): return m
        case .authRequired(let h, let m): return L10n.t("认证失败（\(h)）：\(m)", "Authentication failed (\(h)): \(m)")
        case .certificateFailed(let h, let m):
            return L10n.t(
                "服务器证书校验失败（\(h)）：\(m)\n可在设置中开启「信任服务器证书」后重试。",
                "Server certificate verification failed (\(h)): \(m)\nEnable \"Trust Server Certificates\" in Settings and retry."
            )
        }
    }
}

public enum NodeKind: String, Sendable, Codable {
    case file, dir, none, unknown
}

/// 对应 svn status 的 item 值
public enum StatusKind: String, Sendable, CaseIterable {
    case none, normal, modified, added, deleted, replaced, conflicted
    case unversioned, missing, obstructed, ignored, external, incomplete, merged

    /// 提交对话框里默认勾选哪些
    public var isCommittable: Bool {
        switch self {
        case .modified, .added, .deleted, .replaced, .missing, .conflicted: return true
        default: return false
        }
    }

    public var label: String {
        switch self {
        case .none: return L10n.t("无", "None")
        case .normal: return L10n.t("正常", "Normal")
        case .modified: return L10n.t("已修改", "Modified")
        case .added: return L10n.t("已添加", "Added")
        case .deleted: return L10n.t("已删除", "Deleted")
        case .replaced: return L10n.t("已替换", "Replaced")
        case .conflicted: return L10n.t("冲突", "Conflicted")
        case .unversioned: return L10n.t("未版本化", "Unversioned")
        case .missing: return L10n.t("丢失", "Missing")
        case .obstructed: return L10n.t("受阻", "Obstructed")
        case .ignored: return L10n.t("已忽略", "Ignored")
        case .external: return L10n.t("外部引用", "External")
        case .incomplete: return L10n.t("不完整", "Incomplete")
        case .merged: return L10n.t("已合并", "Merged")
        }
    }
}

public struct StatusEntry: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public var path: String            // 绝对路径
    public var relativePath: String    // 相对工作副本根
    public var item: StatusKind
    public var props: StatusKind
    public var revision: Int?
    public var treeConflicted: Bool
    public var copied: Bool
    public var switched: Bool
    public var wcLocked: Bool
    public var lockToken: Bool         // 本工作副本持有锁
    public var lockOwner: String?
    public var reposItem: StatusKind?  // status -u 时服务器端状态
    public var reposProps: StatusKind?
    public var reposLockOwner: String?
    public var isDirectory: Bool
    /// 所属 SVN 变更列表名称（例如 TortoiseSVN 约定的 "ignore-on-commit"）
    public var changelist: String? = nil

    public init(
        path: String,
        relativePath: String,
        item: StatusKind,
        props: StatusKind = .none,
        revision: Int? = nil,
        treeConflicted: Bool = false,
        copied: Bool = false,
        switched: Bool = false,
        wcLocked: Bool = false,
        lockToken: Bool = false,
        lockOwner: String? = nil,
        reposItem: StatusKind? = nil,
        reposProps: StatusKind? = nil,
        reposLockOwner: String? = nil,
        isDirectory: Bool = false,
        changelist: String? = nil
    ) {
        self.path = path
        self.relativePath = relativePath
        self.item = item
        self.props = props
        self.revision = revision
        self.treeConflicted = treeConflicted
        self.copied = copied
        self.switched = switched
        self.wcLocked = wcLocked
        self.lockToken = lockToken
        self.lockOwner = lockOwner
        self.reposItem = reposItem
        self.reposProps = reposProps
        self.reposLockOwner = reposLockOwner
        self.isDirectory = isDirectory
        self.changelist = changelist
    }

    public static let ignoreOnCommitChangelist = "ignore-on-commit"
    public var isIgnoredOnCommit: Bool { changelist == Self.ignoreOnCommitChangelist }

    /// 综合状态：内容状态优先，内容正常但属性改了就显示属性状态
    public var effective: StatusKind {
        if treeConflicted || item == .conflicted || props == .conflicted { return .conflicted }
        if item == .normal || item == .none {
            return props == .modified ? .modified : item
        }
        return item
    }

    public var isConflicted: Bool { effective == .conflicted }
    public var hasIncoming: Bool {
        if let r = reposItem, r != .none, r != .normal { return true }
        if let r = reposProps, r != .none, r != .normal { return true }
        return false
    }
}

public struct InfoEntry: Hashable, Sendable {
    public var path: String
    public var kind: NodeKind
    public var revision: Int?
    public var url: String
    public var relativeURL: String?
    public var rootURL: String
    public var uuid: String?
    public var wcRoot: String?
    public var lastChangedRevision: Int?
    public var lastChangedAuthor: String?
    public var lastChangedDate: Date?
    public var lockOwner: String?
    public var lockComment: String?
    public var conflictFiles: ConflictFiles?
}

/// 文本冲突时 svn 生成的三个辅助文件
public struct ConflictFiles: Hashable, Sendable {
    public var base: String?     // .rOLD
    public var theirs: String?   // .rNEW
    public var mine: String?     // .mine
}

public struct ChangedPath: Hashable, Sendable, Identifiable {
    public var id: String { action + path }
    public var action: String     // A M D R
    public var path: String       // 仓库内路径，如 /trunk/a.txt
    public var kind: NodeKind
    public var copyFromPath: String?
    public var copyFromRevision: Int?
}

public struct LogEntry: Hashable, Sendable, Identifiable {
    public var id: Int { revision }
    public var revision: Int
    public var author: String
    public var date: Date?
    public var message: String
    public var paths: [ChangedPath]
}

public struct ListEntry: Hashable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var kind: NodeKind
    public var size: Int64?
    public var revision: Int?
    public var author: String?
    public var date: Date?
    public var lockOwner: String?
}

/// 逐行代码追溯（svn blame / Annotate）单行记录
public struct BlameLine: Identifiable, Hashable, Sendable {
    public var id: Int { lineNumber }
    public var lineNumber: Int
    /// 为 nil 表示工作副本中尚未提交的本地改动行
    public var revision: Int?
    public var author: String?
    public var date: Date?
    public var text: String

    public init(
        lineNumber: Int,
        revision: Int? = nil,
        author: String? = nil,
        date: Date? = nil,
        text: String
    ) {
        self.lineNumber = lineNumber
        self.revision = revision
        self.author = author
        self.date = date
        self.text = text
    }
}

/// 逐行代码追溯（svn blame / Annotate）完整结果
public struct BlameResult: Sendable {
    public var lines: [BlameLine]
    public var encoding: String
    public var isBinary: Bool

    public init(lines: [BlameLine], encoding: String, isBinary: Bool = false) {
        self.lines = lines
        self.encoding = encoding
        self.isBinary = isBinary
    }
}

/// svn diff --summarize --xml 的单条差异摘要
public struct DiffSummaryEntry: Hashable, Sendable, Identifiable {
    public var id: String { path }
    public var path: String        // 完整 URL 或相对路径
    public var item: String        // added / modified / deleted / none
    public var props: String       // modified / none
    public var kind: NodeKind

    public var actionCode: String {
        switch item {
        case "added": return "A"
        case "deleted": return "D"
        case "modified": return "M"
        default: return props == "modified" ? "M" : "M"
        }
    }
}

public struct Credential: Codable, Sendable, Hashable {
    public var username: String
    public var password: String
    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }
}

public enum Depth: String, Sendable, CaseIterable, Identifiable {
    case infinity, immediates, files, empty
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .infinity: return L10n.t("全递归", "Fully recursive")
        case .immediates: return L10n.t("直接子项（含文件夹）", "Immediate children, including folders")
        case .files: return L10n.t("仅文件", "Only file children")
        case .empty: return L10n.t("仅此项", "Only this item")
        }
    }
}

public enum ConflictChoice: String, Sendable {
    case working          // 以当前工作文件为准（手工改完后）
    case mineFull = "mine-full"
    case theirsFull = "theirs-full"
    case base
    case mineConflict = "mine-conflict"
    case theirsConflict = "theirs-conflict"
}

/// 版本号表达：HEAD / 具体版本 / BASE
public enum Revision: Hashable, Sendable {
    case head, base, working, number(Int)
    public var arg: String {
        switch self {
        case .head: return "HEAD"
        case .base: return "BASE"
        case .working: return "WORKING"
        case .number(let n): return String(n)
        }
    }
}
