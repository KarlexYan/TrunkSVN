import Foundation

/// 压缩目录树行模型（类似 IDEA / VS Code Compact Folders：自动把单链空目录合并成一行）
public enum ChangeTreeItem: Identifiable, Hashable, Sendable {
    public struct Folder: Hashable, Sendable {
        public var id: String               // 完整相对目录路径（如 "server/src/main/java/com/acme/util"）
        public var displayPath: String      // 压缩后的展示段（如 "server/src/main/java/com/acme/util" 或 "traceid"）
        public var depth: Int
        public var fileCount: Int
        public var filePaths: [String]      // 旗下全部文件绝对路径
        public var committablePaths: [String] // 旗下可勾选文件绝对路径（排除 normal）
        public var hasConflict: Bool
        public var isCollapsed: Bool
    }

    case folder(Folder)
    case file(entry: StatusEntry, fileName: String, depth: Int)

    public var id: String {
        switch self {
        case .folder(let f): return "dir:\(f.id)"
        case .file(let e, _, _): return e.path
        }
    }
}

public enum ChangeTreeBuilder {
    private final class Node {
        var name: String
        var fullPath: String
        var children: [String: Node] = [:]
        var files: [StatusEntry] = []

        var allPaths: [String] = []
        var committablePaths: [String] = []
        var hasConflict = false

        init(name: String, fullPath: String) {
            self.name = name
            self.fullPath = fullPath
        }
    }

    /// 把平铺的变更条目构造成「压缩单链空目录」的可视化展平树列表
    public static func build(from entries: [StatusEntry], collapsedDirs: Set<String>) -> [ChangeTreeItem] {
        let root = Node(name: "", fullPath: "")
        for entry in entries {
            let rel = entry.relativePath
            if rel == "." || !rel.contains("/") {
                root.files.append(entry)
                continue
            }
            let parts = rel.split(separator: "/").map(String.init)
            guard parts.count >= 2 else {
                root.files.append(entry)
                continue
            }
            var cur = root
            var prefix = ""
            for dirPart in parts.dropLast() {
                prefix = prefix.isEmpty ? dirPart : "\(prefix)/\(dirPart)"
                if let existing = cur.children[dirPart] {
                    cur = existing
                } else {
                    let child = Node(name: dirPart, fullPath: prefix)
                    cur.children[dirPart] = child
                    cur = child
                }
            }
            cur.files.append(entry)
        }

        // 单次自底向上遍历：同时完成单链空目录压缩与目录统计聚合，避免 O(depth * N) 重复遍历
        func compactAndSummarize(_ node: Node) {
            for child in node.children.values { compactAndSummarize(child) }
            // 子节点已先完成压缩与统计，若当前非根目录下仅有唯一子目录且无直属文件，直接合并并继承其统计结果
            if node !== root, node.files.isEmpty, node.children.count == 1,
               let only = node.children.values.first {
                node.name = "\(node.name)/\(only.name)"
                node.fullPath = only.fullPath
                node.files = only.files
                node.children = only.children
                node.allPaths = only.allPaths
                node.committablePaths = only.committablePaths
                node.hasConflict = only.hasConflict
                return
            }
            var all: [String] = []
            var committable: [String] = []
            var conflict = false
            all.reserveCapacity(node.files.count)
            committable.reserveCapacity(node.files.count)
            for f in node.files {
                all.append(f.path)
                if f.effective != .normal { committable.append(f.path) }
                if f.isConflicted { conflict = true }
            }
            for child in node.children.values {
                all.append(contentsOf: child.allPaths)
                committable.append(contentsOf: child.committablePaths)
                if child.hasConflict { conflict = true }
            }
            node.allPaths = all
            node.committablePaths = committable
            node.hasConflict = conflict
        }
        compactAndSummarize(root)

        var result: [ChangeTreeItem] = []
        result.reserveCapacity(entries.count + 16)

        func emit(_ node: Node, depth: Int) {
            let sortedDirs = node.children.values.sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            for dir in sortedDirs {
                let collapsed = collapsedDirs.contains(dir.fullPath)
                result.append(.folder(.init(
                    id: dir.fullPath,
                    displayPath: dir.name,
                    depth: depth,
                    fileCount: dir.allPaths.count,
                    filePaths: dir.allPaths,
                    committablePaths: dir.committablePaths,
                    hasConflict: dir.hasConflict,
                    isCollapsed: collapsed
                )))
                if !collapsed {
                    emit(dir, depth: depth + 1)
                }
            }
            let sortedFiles = node.files.sorted {
                let a = ($0.relativePath as NSString).lastPathComponent
                let b = ($1.relativePath as NSString).lastPathComponent
                return a.localizedStandardCompare(b) == .orderedAscending
            }
            for file in sortedFiles {
                let fileName = file.relativePath == "." ? "." : (file.relativePath as NSString).lastPathComponent
                result.append(.file(entry: file, fileName: fileName, depth: depth))
            }
        }

        emit(root, depth: 0)
        return result
    }
}

/// 更新前冲突雷达分类结果
public struct IncomingRadarSummary: Sendable {
    /// 预计冲突（本地有未提交改动/冲突/同名未版本化，且远程也有改动）
    public var likelyConflicts: [StatusEntry]
    /// 安全更新（本地无改动，可直接拉取）
    public var safeUpdates: [StatusEntry]

    public init(likelyConflicts: [StatusEntry] = [], safeUpdates: [StatusEntry] = []) {
        self.likelyConflicts = likelyConflicts
        self.safeUpdates = safeUpdates
    }

    public var totalIncoming: Int { likelyConflicts.count + safeUpdates.count }

    /// 提取可安全单向拉取的路径（仅挑选非冲突文件，排除可能顺带触发冲突的父目录）
    public var safeFileUpdatePaths: [String] {
        let conflictPaths = Set(likelyConflicts.map(\.path))
        return safeUpdates.compactMap { entry in
            if entry.relativePath == "." { return nil }
            // 如果某目录是高危冲突文件的祖先，绝不传该目录给 update，以免递归把冲突文件一起拉下来
            let prefix = entry.path.hasSuffix("/") ? entry.path : entry.path + "/"
            if conflictPaths.contains(where: { $0.hasPrefix(prefix) || $0 == entry.path }) {
                return nil
            }
            // 对非目录项（包括远程新增、修改、删除的文件）可安全用 svn update --parents 拉取
            if entry.isDirectory { return nil }
            return entry.path
        }
    }
}

public enum IncomingRadarClassifier {
    public static func classify(_ entries: [StatusEntry]) -> IncomingRadarSummary {
        var conflicts: [StatusEntry] = []
        var safe: [StatusEntry] = []

        for e in entries where e.hasIncoming {
            // 忽略根目录 "." 仅因版本递增产生的纯目录元信息变动（除非本身有属性冲突风险）
            if e.relativePath == "." && e.reposProps == nil && e.props == .none && e.item == .normal {
                continue
            }
            let localDirty = e.isConflicted
                || (e.effective != .normal && e.effective != .none && e.effective != .unversioned && e.effective != .ignored)
            let unversionedCollision = (e.item == .unversioned && e.reposItem == .added)
            if localDirty || unversionedCollision {
                conflicts.append(e)
            } else {
                safe.append(e)
            }
        }

        conflicts.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
        safe.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
        return IncomingRadarSummary(likelyConflicts: conflicts, safeUpdates: safe)
    }
}
