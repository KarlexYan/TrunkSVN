import Foundation

/// 增量导出项
public struct IncrementalItem: Identifiable, Hashable, Sendable {
    public var id: String { relativePath }
    public var relativePath: String   // 相对 baseURL 的路径
    public var fullURL: String        // 完整仓库 URL
    public var action: String         // A / M / D / R
    public var kind: NodeKind
    public var revision: Int          // 导出时应取的 peg revision
}

public struct IncrementalExportResult: Sendable {
    public var outputDir: String
    public var zipPath: String?
    public var exportedFiles: Int
    public var deletedFiles: Int
    public var manifestPath: String?
}

/// 增量变更包导出器：按原目录结构导出变更文件，生成变更清单并可选打包 zip
public enum IncrementalExporter {
    /// 从选中的若干条 LogEntry 汇总最终要导出的文件列表（按时间先后合并，后删的标为 D）
    public static func plan(from entries: [LogEntry], rootURL: String, baseURL: String) -> [IncrementalItem] {
        let normRoot = rootURL.hasSuffix("/") ? String(rootURL.dropLast()) : rootURL
        let normBase = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        let basePrefix: String
        if normBase.hasPrefix(normRoot) {
            let sub = String(normBase.dropFirst(normRoot.count))
            basePrefix = sub.isEmpty ? "/" : (sub.hasSuffix("/") ? sub : sub + "/")
        } else {
            basePrefix = "/"
        }

        // 按版本号升序处理，保证后一次提交覆盖前一次
        let sorted = entries.sorted { $0.revision < $1.revision }
        var map: [String: IncrementalItem] = [:]

        for e in sorted {
            for p in e.paths {
                let repoPath = p.path.hasPrefix("/") ? p.path : "/" + p.path
                guard repoPath.hasPrefix(basePrefix) else { continue }
                let rel = String(repoPath.dropFirst(basePrefix.count))
                guard !rel.isEmpty else { continue }
                let full = normRoot + repoPath

                if p.action == "D" {
                    // 若删了目录，其下先前记录的文件也标为删除
                    let dirPrefix = rel + "/"
                    for k in Array(map.keys) where k.hasPrefix(dirPrefix) {
                        map[k]?.action = "D"
                        map[k]?.revision = e.revision
                    }
                    map[rel] = IncrementalItem(relativePath: rel, fullURL: full, action: "D", kind: p.kind, revision: e.revision)
                } else {
                    let prev = map[rel]
                    let mergedAction: String
                    if let prev {
                        mergedAction = (prev.action == "A" && p.action == "M") ? "A" : p.action
                    } else {
                        mergedAction = p.action
                    }
                    map[rel] = IncrementalItem(relativePath: rel, fullURL: full, action: mergedAction, kind: p.kind, revision: e.revision)
                }
            }
        }
        return map.values.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    /// 从 diff --summarize 结果生成导出计划
    public static func plan(from summary: [DiffSummaryEntry], baseURL: String, targetRevision: Int) -> [IncrementalItem] {
        let normBase = baseURL.hasSuffix("/") ? baseURL : baseURL + "/"
        return summary.compactMap { s in
            let rel: String
            if s.path.hasPrefix(normBase) {
                rel = String(s.path.dropFirst(normBase.count))
            } else if s.path == String(normBase.dropLast()) {
                return nil
            } else {
                rel = s.path
            }
            guard !rel.isEmpty else { return nil }
            return IncrementalItem(relativePath: rel, fullURL: s.path, action: s.actionCode, kind: s.kind, revision: targetRevision)
        }
        .sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    /// 执行导出
    public static func export(
        items: [IncrementalItem],
        logEntries: [LogEntry] = [],
        title: String,
        toDirectory dir: String,
        writeManifest: Bool = true,
        createZip: Bool = true,
        client: SVNClient,
        authURL: String?,
        handle: ProcessHandle? = nil,
        onLine: SVNClient.LineHandler? = nil
    ) async throws -> IncrementalExportResult {
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)

        var exported = 0
        var deleted = 0
        var addedList: [String] = []
        var modifiedList: [String] = []
        var deletedList: [String] = []

        for item in items {
            if handle?.isCancelled == true { throw CancellationError() }
            if item.action == "D" {
                deleted += 1
                deletedList.append(item.relativePath)
                onLine?(L10n.t("D  \(item.relativePath)（已删除，记录到清单）", "D  \(item.relativePath) (deleted, listed in manifest)"), false)
                continue
            }
            if item.kind == .dir {
                let dPath = (dir as NSString).appendingPathComponent(item.relativePath)
                try fm.createDirectory(atPath: dPath, withIntermediateDirectories: true)
                continue
            }
            let destPath = (dir as NSString).appendingPathComponent(item.relativePath)
            let parent = (destPath as NSString).deletingLastPathComponent
            try fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
            let data = try await client.cat(item.fullURL, revision: .number(item.revision), pegRevision: item.revision, authURL: authURL)
            try data.write(to: URL(fileURLWithPath: destPath), options: .atomic)
            exported += 1
            if item.action == "A" { addedList.append(item.relativePath) } else { modifiedList.append(item.relativePath) }
            onLine?("\(item.action)  \(item.relativePath) (r\(item.revision))", false)
        }

        var manifestPath: String?
        if writeManifest {
            let p = (dir as NSString).appendingPathComponent("CHANGELOG.txt")
            var lines: [String] = []
            lines.append(L10n.t("增量变更清单 — \(title)", "Incremental Release Manifest — \(title)"))
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd HH:mm:ss"
            lines.append(L10n.t("导出时间：\(df.string(from: Date()))", "Exported at: \(df.string(from: Date()))"))
            lines.append(L10n.t(
                "文件统计：新增 \(addedList.count) / 修改 \(modifiedList.count) / 删除 \(deletedList.count)",
                "Summary: Added \(addedList.count) / Modified \(modifiedList.count) / Deleted \(deletedList.count)"
            ))
            lines.append("")
            if !logEntries.isEmpty {
                lines.append(L10n.t("===== 包含提交记录 =====", "===== Included Revisions ====="))
                for e in logEntries.sorted(by: { $0.revision > $1.revision }) {
                    let d = e.date.map { df.string(from: $0) } ?? ""
                    lines.append("r\(e.revision) | \(e.author) | \(d)")
                    if !e.message.isEmpty {
                        for ml in e.message.split(separator: "\n", omittingEmptySubsequences: false) {
                            lines.append("  \(ml)")
                        }
                    }
                }
                lines.append("")
            }
            if !addedList.isEmpty {
                lines.append(L10n.t("===== 新增文件 (\(addedList.count)) =====", "===== Added Files (\(addedList.count)) ====="))
                lines.append(contentsOf: addedList.map { "A  \($0)" })
                lines.append("")
            }
            if !modifiedList.isEmpty {
                lines.append(L10n.t("===== 修改文件 (\(modifiedList.count)) =====", "===== Modified Files (\(modifiedList.count)) ====="))
                lines.append(contentsOf: modifiedList.map { "M  \($0)" })
                lines.append("")
            }
            if !deletedList.isEmpty {
                lines.append(L10n.t(
                    "===== 删除文件（需在目标环境清理）(\(deletedList.count)) =====",
                    "===== Deleted Files (remove on target) (\(deletedList.count)) ====="
                ))
                lines.append(contentsOf: deletedList.map { "D  \($0)" })
                lines.append("")
            }
            try lines.joined(separator: "\n").write(toFile: p, atomically: true, encoding: .utf8)
            manifestPath = p
            onLine?(L10n.t("已生成变更清单：CHANGELOG.txt", "Generated manifest: CHANGELOG.txt"), false)
        }

        var zipPath: String?
        if createZip {
            let zip = dir + ".zip"
            try? fm.removeItem(atPath: zip)
            onLine?(L10n.t(
                "正在打包压缩：\(URL(fileURLWithPath: zip).lastPathComponent)…",
                "Creating archive: \(URL(fileURLWithPath: zip).lastPathComponent)..."
            ), false)
            let res = try await ProcessRunner.run(
                executable: "/usr/bin/ditto",
                arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent", dir, zip],
                handle: handle)
            if res.exitCode == 0 {
                zipPath = zip
                onLine?(L10n.t("压缩包已生成：\(zip)", "Archive created: \(zip)"), false)
            } else {
                onLine?(L10n.t("打包 zip 失败：\(res.stderrString)", "Failed to create zip: \(res.stderrString)"), true)
            }
        }

        return IncrementalExportResult(outputDir: dir, zipPath: zipPath, exportedFiles: exported, deletedFiles: deleted, manifestPath: manifestPath)
    }
}
