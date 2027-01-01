import Foundation

/// 把 svn 的 XML 输出转成模型
enum SVNParsers {
    static func status(_ data: Data, wcRoot: String) throws -> [StatusEntry] {
        let root = try XNode.parse(data)
        var result: [StatusEntry] = []
        var entries: [(node: XNode, changelist: String?)] = []
        for target in root.all("target") {
            for e in target.all("entry") { entries.append((e, nil)) }
        }
        for cl in root.all("changelist") {
            let clName = cl["name"]
            for e in cl.all("entry") { entries.append((e, clName)) }
        }
        let rootPrefix = wcRoot.hasSuffix("/") ? wcRoot : wcRoot + "/"
        let fm = FileManager.default
        result.reserveCapacity(entries.count)
        for (e, clName) in entries {
            guard let rawPath = e["path"], let wc = e.child("wc-status") else { continue }
            let abs = rawPath.hasPrefix("/") ? rawPath : (rootPrefix + rawPath)
            var rel = abs.hasPrefix(rootPrefix) ? String(abs.dropFirst(rootPrefix.count)) : abs
            if abs == wcRoot || rawPath == "." { rel = "." }
            let itemKind = StatusKind(rawValue: wc["item"] ?? "none") ?? .none
            let lock = wc.child("lock")
            let repos = e.child("repos-status")
            var isDir: ObjCBool = false
            // 被忽略条目（如 node_modules / target）在 --no-ignore 扫描中动辄数千条，跳过 stat() 系统调用显著降低 IO 开销
            if itemKind != .ignored {
                fm.fileExists(atPath: abs, isDirectory: &isDir)
            }
            result.append(StatusEntry(
                path: abs,
                relativePath: rel,
                item: itemKind,
                props: StatusKind(rawValue: wc["props"] ?? "none") ?? .none,
                revision: wc["revision"].flatMap(Int.init),
                treeConflicted: wc["tree-conflicted"] == "true",
                copied: wc["copied"] == "true",
                switched: wc["switched"] == "true",
                wcLocked: wc["wc-locked"] == "true",
                lockToken: lock != nil,
                lockOwner: lock?.childText("owner"),
                reposItem: repos.flatMap { StatusKind(rawValue: $0["item"] ?? "") },
                reposProps: repos.flatMap { StatusKind(rawValue: $0["props"] ?? "") },
                reposLockOwner: repos?.path("lock/owner")?.text,
                isDirectory: isDir.boolValue,
                changelist: clName
            ))
        }
        return result
    }

    static func info(_ data: Data) throws -> [InfoEntry] {
        let root = try XNode.parse(data)
        return root.all("entry").map { e in
            let commit = e.child("commit")
            let lock = e.child("lock")
            var conflict: ConflictFiles?
            if let c = e.path("wc-info")?.all("conflict").first ?? e.child("conflict") {
                var cf = ConflictFiles()
                // svn 1.8+：<conflict type="text"><version side="source-left" .../>... 同时给出 prev-base-file 等
                cf.base = c.childText("prev-base-file")
                cf.theirs = c.childText("cur-base-file")
                cf.mine = c.childText("prev-wc-file")
                if cf.base != nil || cf.theirs != nil || cf.mine != nil { conflict = cf }
            }
            return InfoEntry(
                path: e["path"] ?? "",
                kind: NodeKind(rawValue: e["kind"] ?? "") ?? .unknown,
                revision: e["revision"].flatMap(Int.init),
                url: e.childText("url") ?? "",
                relativeURL: e.childText("relative-url"),
                rootURL: e.path("repository/root")?.text ?? "",
                uuid: e.path("repository/uuid")?.text,
                wcRoot: e.path("wc-info/wcroot-abspath")?.text,
                lastChangedRevision: commit?["revision"].flatMap(Int.init),
                lastChangedAuthor: commit?.childText("author"),
                lastChangedDate: SVNDate.parse(commit?.childText("date")),
                lockOwner: lock?.childText("owner"),
                lockComment: lock?.childText("comment"),
                conflictFiles: conflict
            )
        }
    }

    static func log(_ data: Data) throws -> [LogEntry] {
        let root = try XNode.parse(data)
        return root.all("logentry").compactMap { e in
            guard let rev = e["revision"].flatMap(Int.init) else { return nil }
            let paths = (e.child("paths")?.all("path") ?? []).map { p in
                ChangedPath(
                    action: p["action"] ?? "M",
                    path: p.text,
                    kind: NodeKind(rawValue: p["kind"] ?? "") ?? .unknown,
                    copyFromPath: p["copyfrom-path"],
                    copyFromRevision: p["copyfrom-rev"].flatMap(Int.init)
                )
            }
            return LogEntry(
                revision: rev,
                author: e.childText("author") ?? "",
                date: SVNDate.parse(e.childText("date")),
                message: e.childText("msg") ?? "",
                paths: paths
            )
        }
    }

    static func list(_ data: Data) throws -> [ListEntry] {
        let root = try XNode.parse(data)
        let entries = root.all("list").flatMap { $0.all("entry") }
        return entries.map { e in
            let commit = e.child("commit")
            return ListEntry(
                name: e.childText("name") ?? "",
                kind: NodeKind(rawValue: e["kind"] ?? "") ?? .unknown,
                size: e.childText("size").flatMap { Int64($0) },
                revision: commit?["revision"].flatMap(Int.init),
                author: commit?.childText("author"),
                date: SVNDate.parse(commit?.childText("date")),
                lockOwner: e.path("lock/owner")?.text
            )
        }
    }

    static func diffSummary(_ data: Data) throws -> [DiffSummaryEntry] {
        let root = try XNode.parse(data)
        let paths = root.all("paths").flatMap { $0.all("path") }
        return paths.map { p in
            DiffSummaryEntry(
                path: p.text,
                item: p["item"] ?? "none",
                props: p["props"] ?? "none",
                kind: NodeKind(rawValue: p["kind"] ?? "") ?? .unknown
            )
        }
    }

    static func blame(_ xmlData: Data, contentData: Data) throws -> BlameResult {
        let decoded = TextDecoding.decode(contentData)
        if decoded.isBinary {
            return BlameResult(lines: [], encoding: "binary", isBinary: true)
        }
        let root = try XNode.parse(xmlData)
        let textLines = LineDiff.lines(decoded.text)
        let entries = root.all("target").flatMap { $0.all("entry") }
        if entries.isEmpty && !textLines.isEmpty {
            let fallback = textLines.enumerated().map { idx, text in
                BlameLine(lineNumber: idx + 1, revision: nil, author: nil, date: nil, text: text)
            }
            return BlameResult(lines: fallback, encoding: decoded.encoding, isBinary: false)
        }
        var result: [BlameLine] = []
        result.reserveCapacity(entries.count)
        for (idx, e) in entries.enumerated() {
            let lineNo = e["line-number"].flatMap(Int.init) ?? (idx + 1)
            let commit = e.child("commit")
            let rev = commit?["revision"].flatMap(Int.init)
            let author = commit?.childText("author")
            let date = SVNDate.parse(commit?.childText("date"))
            let text = (lineNo >= 1 && lineNo <= textLines.count) ? textLines[lineNo - 1] : ""
            result.append(BlameLine(
                lineNumber: lineNo,
                revision: rev,
                author: author,
                date: date,
                text: text
            ))
        }
        return BlameResult(lines: result, encoding: decoded.encoding, isBinary: false)
    }
}
