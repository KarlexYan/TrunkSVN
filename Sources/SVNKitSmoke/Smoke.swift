import Foundation
import SVNKit

// 冒烟测试：建本地仓库，覆盖 checkout/add/commit/status/diff/log/list/冲突/锁/分支/切换/合并/忽略
@main
struct Smoke {
    static var failures = 0

    static func check(_ cond: Bool, _ msg: String) {
        print(cond ? "  ✅ \(msg)" : "  ❌ \(msg)")
        if !cond { failures += 1 }
    }

    static func sh(_ args: String...) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: args[0])
        p.arguments = Array(args.dropFirst())
        try p.run(); p.waitUntilExit()
    }

    static func main() async {
        do { try await runAll() } catch {
            print("❌ 异常：\(error.localizedDescription)")
            failures += 1
        }
        print(failures == 0 ? "\n全部通过" : "\n失败 \(failures) 项")
        exit(failures == 0 ? 0 : 1)
    }

    static func runAll() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("trunksvn-smoke-\(UUID().uuidString.prefix(6))").resolvingSymlinksInPath().path
        try fm.createDirectory(atPath: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: base) }
        let repo = base + "/repo"
        guard let svn = SVNConfig.locateSVN() else { throw SVNError.svnNotFound }
        let svnDir = (svn as NSString).deletingLastPathComponent
        let svnadminCandidates = [
            svnDir + "/svnadmin",
            "/opt/homebrew/bin/svnadmin",
            "/usr/local/bin/svnadmin",
            "/opt/local/bin/svnadmin",
            "/usr/bin/svnadmin",
        ]
        guard let svnadmin = svnadminCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw SVNError.launchFailed("svnadmin not found")
        }
        try sh(svnadmin, "create", repo)
        // 允许改 revprop 无关紧要；锁需要用户名，file:// 下 svn 使用系统用户名
        let root = "file://" + repo
        let c = SVNClient(config: SVNConfig(svnPath: svn))

        print("版本：\(try await c.version())")

        print("1. 建目录 / 检出")
        try await c.mkdir(url: root + "/trunk", message: "init trunk")
        try await c.mkdir(url: root + "/branches", message: "init branches")
        let list = try await c.list(root)
        check(list.map(\.name) == ["branches", "trunk"], "list 根目录：\(list.map(\.name))")
        let wc = base + "/wc 中文@1"   // 带空格、中文、@ 的路径
        try await c.checkout(url: root + "/trunk", to: wc)
        let info = try await c.info(wc)
        check(info.url.hasSuffix("/trunk") && info.revision == 2, "info url=\(info.url) rev=\(info.revision ?? -1)")
        check(info.wcRoot == wc, "wcRoot=\(info.wcRoot ?? "nil")")

        print("2. 新增 / 提交")
        try "line1\nline2\nline3\n".write(toFile: wc + "/a.txt", atomically: true, encoding: .utf8)
        try fm.createDirectory(atPath: wc + "/sub", withIntermediateDirectories: true)
        try "x\n".write(toFile: wc + "/sub/b.txt", atomically: true, encoding: .utf8)
        var st = try await c.status(wc)
        check(st.contains { $0.relativePath == "a.txt" && $0.item == .unversioned }, "a.txt 未版本化")
        check(st.contains { $0.relativePath == "sub" && $0.isDirectory }, "sub 目录识别")
        try await c.add([wc + "/a.txt", wc + "/sub"])
        st = try await c.status(wc)
        check(st.filter { $0.item == .added }.count == 3, "add 后 3 项 added：\(st.map { "\($0.relativePath)=\($0.item)" })")
        let lines = Lock()
        let rev = try await c.commit(st.map(\.path), message: "添加文件\n第二行", authURL: root) { l, _ in lines.add(l) }
        check(rev == 3, "提交版本号 \(rev ?? -1)，输出 \(lines.count) 行")

        print("3. 修改 / diff")
        try "line1\nline2 changed\nline3\nline4\n".write(toFile: wc + "/a.txt", atomically: true, encoding: .utf8)
        st = try await c.status(wc)
        check(st.count == 1 && st[0].item == .modified, "a.txt modified")
        let baseText = TextDecoding.decode(try await c.cat(wc + "/a.txt", revision: .base)).text
        let rows = LineDiff.rows(old: baseText, new: try String(contentsOfFile: wc + "/a.txt", encoding: .utf8))
        let s = LineDiff.stats(rows)
        check(rows.count == 4 && s.added == 2 && s.removed == 1, "diff 行 \(rows.count) +\(s.added) -\(s.removed)")
        try await c.commit([wc + "/a.txt"], message: "修改 a", authURL: root)

        print("4. 日志")
        let log = try await c.log(wc, limit: 10)
        check(log.first?.revision == 4 && log.first?.message == "修改 a", "log 最新 r\(log.first?.revision ?? -1) \(log.first?.message ?? "")")
        check(log.contains { $0.message == "添加文件\n第二行" && $0.paths.count == 3 }, "多行提交信息与变更路径")
        let page2 = try await c.log(root, limit: 2, startRevision: 2)
        check(page2.map(\.revision) == [2, 1], "分页 \(page2.map(\.revision))")
        let prev = TextDecoding.decode(try await c.cat(root + "/trunk/a.txt", revision: .number(3), pegRevision: 4)).text
        check(prev == "line1\nline2\nline3\n", "cat 历史版本")

        print("5. 冲突")
        let wc2 = base + "/wc2"
        try await c.checkout(url: root + "/trunk", to: wc2)
        try "line1\nline2 THEIRS\nline3\nline4\n".write(toFile: wc2 + "/a.txt", atomically: true, encoding: .utf8)
        try await c.commit([wc2 + "/a.txt"], message: "theirs", authURL: root)
        try "line1\nline2 MINE\nline3\nline4\n".write(toFile: wc + "/a.txt", atomically: true, encoding: .utf8)
        let upRev = try await c.update([wc], authURL: root)
        check(upRev == 5, "update 到 r\(upRev ?? -1)")
        st = try await c.status(wc)
        check(st.contains { $0.relativePath == "a.txt" && $0.isConflicted }, "a.txt 冲突")
        let cinfo = try await c.info(wc + "/a.txt")
        check(cinfo.conflictFiles?.mine != nil && cinfo.conflictFiles?.theirs != nil, "冲突文件 \(String(describing: cinfo.conflictFiles))")
        try await c.resolve([wc + "/a.txt"], accept: .theirsFull)
        let resolved = try String(contentsOfFile: wc + "/a.txt", encoding: .utf8)
        check(resolved.contains("THEIRS"), "theirs-full 解决")

        print("6. 远程更新检查 / 锁")
        try "y\n".write(toFile: wc2 + "/sub/b.txt", atomically: true, encoding: .utf8)
        try await c.commit([wc2 + "/sub/b.txt"], message: "b", authURL: root)
        st = try await c.status(wc, showUpdates: true, authURL: root)
        check(st.contains { $0.relativePath == "sub/b.txt" && $0.hasIncoming }, "status -u 发现远程修改")
        try await c.update([wc], authURL: root)
        try await c.lock([wc + "/a.txt"], message: "editing", authURL: root)
        st = try await c.status(wc)
        check(st.contains { $0.relativePath == "a.txt" && $0.lockToken }, "已加锁")
        try await c.unlock([wc + "/a.txt"], authURL: root)

        print("7. 分支 / 切换 / 合并")
        let br = root + "/branches/feature"
        let brRev = try await c.copy(from: root + "/trunk", to: br, message: "建分支", authURL: root)
        check(brRev != nil, "建分支 r\(brRev ?? -1)")
        try "z\n".write(toFile: wc2 + "/c.txt", atomically: true, encoding: .utf8)
        try await c.update([wc2], authURL: root)
        try await c.add([wc2 + "/c.txt"])
        try await c.commit([wc2 + "/c.txt"], message: "trunk 新增 c", authURL: root)
        try await c.switchTo(br, path: wc)
        check(try await c.info(wc).url == br, "切换到分支")
        let eligible = try await c.mergeinfoEligible(source: root + "/trunk", target: wc)
        check(!eligible.isEmpty, "可合并版本 \(eligible)")
        try await c.merge(source: root + "/trunk", into: wc, range: .all)
        check(fm.fileExists(atPath: wc + "/c.txt"), "合并后 c.txt 出现")
        try await c.revert([wc], recursive: true)

        print("8. 忽略 / ignore-on-commit / 清理 / 删除 / 还原")
        try "tmp\n".write(toFile: wc + "/build.log", atomically: true, encoding: .utf8)
        try await c.addToIgnore(wc + "/build.log")
        st = try await c.status(wc)
        check(!st.contains { $0.relativePath == "build.log" }, "build.log 已忽略")
        try "local-cfg\n".write(toFile: wc + "/a.txt", atomically: true, encoding: .utf8)
        try await c.changelistAdd(StatusEntry.ignoreOnCommitChangelist, paths: [wc + "/a.txt"])
        st = try await c.status(wc)
        check(st.contains { $0.relativePath == "a.txt" && $0.isIgnoredOnCommit }, "a.txt 已加入 ignore-on-commit 变更列表")
        try await c.changelistRemove([wc + "/a.txt"])
        st = try await c.status(wc)
        check(st.contains { $0.relativePath == "a.txt" && !$0.isIgnoredOnCommit }, "a.txt 已移出 ignore-on-commit 变更列表")
        try await c.revert([wc], recursive: true)
        try await c.delete([wc + "/sub/b.txt"])
        st = try await c.status(wc)
        check(st.contains { $0.relativePath == "sub/b.txt" && $0.item == .deleted }, "删除标记")
        try await c.revert([wc + "/sub/b.txt"])
        try await c.cleanup(wc)
        st = try await c.status(wc)
        check(st.filter { $0.item != .unversioned }.isEmpty, "还原后干净：\(st.map(\.relativePath))")

        print("9. 跨版本差异摘要与增量变更包导出")
        let diffSum = try await c.diffSummarize(from: root + "/trunk", oldRev: .number(3), to: root + "/trunk", newRev: .number(8))
        check(diffSum.contains { $0.path.hasSuffix("c.txt") && $0.actionCode == "A" }, "diffSummarize 发现新增 c.txt：\(diffSum.map { "\($0.actionCode):\($0.path)" })")
        let trunkLogs = try await c.log(root + "/trunk", limit: 10)
        let pickedLogs = trunkLogs.filter { $0.revision >= 4 }
        let plan = IncrementalExporter.plan(from: pickedLogs, rootURL: root, baseURL: root + "/trunk")
        let patchDir = base + "/patch-out"
        let expRes = try await IncrementalExporter.export(
            items: plan, logEntries: pickedLogs, title: "trunk", toDirectory: patchDir,
            writeManifest: true, createZip: true, client: c, authURL: root)
        check(expRes.exportedFiles >= 2 && fm.fileExists(atPath: patchDir + "/c.txt") && fm.fileExists(atPath: patchDir + "/CHANGELOG.txt"),
              "增量导出 \(expRes.exportedFiles) 文件 + CHANGELOG.txt")
        check(expRes.zipPath != nil && fm.fileExists(atPath: expRes.zipPath!), "生成 zip 压缩包 \(expRes.zipPath ?? "nil")")

        print("10. 三语本地化检查（简/繁/英）")
        let savedLang = L10n.language
        defer { L10n.language = savedLang }
        L10n.language = .zhHans
        check(StatusKind.modified.label == "已修改" && L10n.t("文件夹", "Folder") == "文件夹", "简体中文正常")
        L10n.language = .zhHant
        check(StatusKind.conflicted.label == "衝突" && L10n.t("保存到钥匙串", "Save to Keychain") == "儲存到鑰匙圈", "繁體中文术语+字形正常：\(L10n.t("保存到钥匙串", "Save to Keychain"))")
        L10n.language = .en
        check(StatusKind.modified.label == "Modified" && Depth.infinity.label == "Fully recursive", "English normal")
        L10n.language = savedLang

        print("11. 凭据存储与内存缓存（sessionOnly 模式）")
        let savedMode = CredentialStore.storageMode
        defer { CredentialStore.storageMode = savedMode }
        CredentialStore.storageMode = .sessionOnly
        let testHost = "https://svn.example.test:8443"
        let secretPass = "s3cr3t-pass-xyz"
        check(CredentialStore.save(Credential(username: "alice", password: secretPass), key: testHost), "写入内存凭据")
        let loaded = CredentialStore.load(key: testHost)
        check(loaded?.username == "alice" && loaded?.password == secretPass, "读取内存凭据一致")
        check(CredentialStore.allKeys() == [testHost] && CredentialStore.username(for: testHost) == "alice", "主机列表与用户名读取正常")
        CredentialStore.delete(key: testHost)
        check(CredentialStore.load(key: testHost) == nil && CredentialStore.allKeys().isEmpty, "删除凭据后已清空")

        print("12. 内置冲突解析与编码无损保存")
        let sampleConflict = """
        header
        <<<<<<< .mine
        let a = 1
        ||||||| .r10
        let a = 0
        =======
        let a = 2
        >>>>>>> .r11
        middle
        <<<<<<< .mine
        mine2
        =======
        theirs2
        >>>>>>> .r11
        footer
        """
        let parsedHunks = ConflictParser.parse(sampleConflict)
        check(parsedHunks.count == 2 && parsedHunks[0].startLine == 2 && parsedHunks[0].baseText?.contains("let a = 0") == true,
              "解析出 2 处冲突块（含 diff3 base）：lines=\(parsedHunks.map(\.startLine))")
        let step1 = ConflictParser.resolve(sampleConflict, hunkIndex: 0, choice: .mine)
        check(ConflictParser.parse(step1).count == 1 && step1.contains("let a = 1") && !step1.contains("let a = 2"), "解决第 1 处冲突（采用我的）")
        let step2 = ConflictParser.resolve(step1, hunkIndex: 0, choice: .bothMineFirst)
        check(ConflictParser.parse(step2).isEmpty && step2.contains("mine2\ntheirs2"), "解决第 2 处冲突（保留双方）且无残留标记")
        let gbData = TextDecoding.encode("中文注释", encoding: "GB18030", hasBOM: false)
        let gbBack = TextDecoding.decode(gbData)
        check(gbBack.encoding == "GB18030" && gbBack.text == "中文注释", "GB18030 编码保存还原一致")

        print("13. 词级 Diff、忽略空白、压缩目录树与冲突雷达分类")
        let wordRows = LineDiff.rows(
            old: "final BigDecimal fee = new BigDecimal(\"99.00\");\n    return fee;\n",
            new: "final BigDecimal fee = new BigDecimal(\"129.00\");\n        return fee;\n",
            ignoreWhitespace: true
        )
        check(wordRows.count == 2 && wordRows[0].kind == .changed && wordRows[1].kind == .same,
              "忽略空白后仅逻辑行变化，纯缩进变动归为 same")
        let lChanged = wordRows[0].leftSpans?.filter(\.isHighlighted).map(\.text) ?? []
        let rChanged = wordRows[0].rightSpans?.filter(\.isHighlighted).map(\.text) ?? []
        check(lChanged == ["99"] && rChanged == ["129"],
              "词级高亮精准命中变动词元：\(lChanged) -> \(rChanged)")

        let mockTreeEntries: [StatusEntry] = [
            StatusEntry(path: "/wc/server/src/main/java/util/A.java", relativePath: "server/src/main/java/util/A.java", item: .modified, props: .none, isDirectory: false),
            StatusEntry(path: "/wc/server/src/main/java/util/sub/B.java", relativePath: "server/src/main/java/util/sub/B.java", item: .conflicted, props: .none, isDirectory: false),
            StatusEntry(path: "/wc/pda/App.vue", relativePath: "pda/App.vue", item: .added, props: .none, isDirectory: false),
        ]
        let treeRows = ChangeTreeBuilder.build(from: mockTreeEntries, collapsedDirs: [])
        let folderPaths = treeRows.compactMap { item -> String? in
            if case .folder(let f) = item { return "\(f.depth):\(f.displayPath)(\(f.fileCount))" }
            return nil
        }
        check(folderPaths == ["0:pda(1)", "0:server/src/main/java/util(2)", "1:sub(1)"],
              "单链空目录自动压缩成功：\(folderPaths)")

        let mockRadarEntries: [StatusEntry] = [
            StatusEntry(path: "/wc/src", relativePath: "src", item: .normal, props: .none, reposItem: .modified, isDirectory: true),
            StatusEntry(path: "/wc/src/Order.java", relativePath: "src/Order.java", item: .modified, props: .none, reposItem: .modified, isDirectory: false),
            StatusEntry(path: "/wc/src/NewHelper.java", relativePath: "src/NewHelper.java", item: .normal, props: .none, reposItem: .added, isDirectory: false),
        ]
        let radar = IncomingRadarClassifier.classify(mockRadarEntries)
        check(radar.likelyConflicts.map(\.relativePath) == ["src/Order.java"]
              && radar.safeUpdates.contains { $0.relativePath == "src/NewHelper.java" }
              && radar.safeFileUpdatePaths == ["/wc/src/NewHelper.java"],
              "冲突雷达准确分离高危冲突与安全更新，且排除冲突祖先目录")

        print("14. 语义化版本比较与提交前防呆安检 (Pre-Commit Guard)")
        check(AppVersion.isNewer("v0.5.0-alpha", than: "0.4.0-alpha"), "0.5.0-alpha > 0.4.0-alpha")
        check(AppVersion.isNewer("0.5.0-beta", than: "0.5.0-alpha"), "beta > alpha")
        check(AppVersion.isNewer("0.5.0", than: "0.5.0-rc1"), "正式版 > rc")
        check(!AppVersion.isNewer("0.4.0-alpha", than: "0.4.0-alpha"), "同版本不误报更新")

        let guardDir = base + "/guard-test"
        try fm.createDirectory(atPath: guardDir, withIntermediateDirectories: true)
        let fKey = guardDir + "/auth.key"
        let fEnvExample = guardDir + "/.env.example"
        let fJava = guardDir + "/Demo.java"
        try "secret".write(toFile: fKey, atomically: true, encoding: .utf8)
        try "API_URL=https://example.com\n".write(toFile: fEnvExample, atomically: true, encoding: .utf8)
        try "class Demo {\n<<<<<<< .mine\nSystem.out.println(\"hi\");\n=======\nint x = 1;\n>>>>>>> .r9\n}\n"
            .write(toFile: fJava, atomically: true, encoding: .utf8)

        let guardEntries = [
            StatusEntry(path: fKey, relativePath: "auth.key", item: .modified),
            StatusEntry(path: fEnvExample, relativePath: ".env.example", item: .added),
            StatusEntry(path: fJava, relativePath: "Demo.java", item: .modified),
        ]
        let foundIssues = PreCommitGuard.scan(entries: guardEntries, config: PreCommitGuardConfig())
        check(foundIssues.contains { $0.relativePath == "auth.key" && $0.severity == .high }, "拦截敏感密钥文件 auth.key")
        check(!foundIssues.contains { $0.relativePath == ".env.example" }, "不误报模板文件 .env.example")
        check(foundIssues.contains { if case .conflictMarkers = $0.kind { return true }; return false }, "拦截残留冲突标记")
        check(foundIssues.contains { if case .debugStatements = $0.kind { return true }; return false }, "提示调试打印语句 System.out.println")

        print("15. 逐行代码追溯 (svn blame) 与多任务自定义变更列表")
        let blameFile = wc + "/blame-demo.txt"
        try "line 1\nline 2\n".write(toFile: blameFile, atomically: true, encoding: .utf8)
        try await c.add([blameFile])
        let revB1 = try await c.commit([blameFile], message: "blame rev 1", authURL: nil)
        try "line 1\nline 2 edited\nline 3\n".write(toFile: blameFile, atomically: true, encoding: .utf8)
        let revB2 = try await c.commit([blameFile], message: "blame rev 2", authURL: nil)
        // 再加一行未提交的本地修改
        try "line 1\nline 2 edited\nline 3\nlocal uncommitted line\n".write(toFile: blameFile, atomically: true, encoding: .utf8)
        let blameWorking = try await c.blame(blameFile)
        check(!blameWorking.isBinary && blameWorking.lines.count == 4, "blame 工作副本返回 4 行：\(blameWorking.lines.count)")
        check(blameWorking.lines[0].revision == revB1 && blameWorking.lines[0].text == "line 1",
              "第 1 行归属 r\(revB1 ?? 0)：\(blameWorking.lines[0])")
        check(blameWorking.lines[1].revision == revB2 && blameWorking.lines[1].text == "line 2 edited",
              "第 2 行归属 r\(revB2 ?? 0)：\(blameWorking.lines[1])")
        check(blameWorking.lines[3].revision == nil && blameWorking.lines[3].text == "local uncommitted line",
              "第 4 行本地未提交改动 revision 为 nil")
        if let r1 = revB1 {
            let blamePrev = try await c.blame(blameFile, revision: .number(r1))
            check(blamePrev.lines.count == 2 && blamePrev.lines[1].text == "line 2",
                  "回溯历史版本 r\(r1) 成功：\(blamePrev.lines.map(\.text))")
        }
        // 自定义变更列表分组 & 重命名 & 解散
        try await c.changelistAdd("task-login-fix", paths: [blameFile])
        var stCL = try await c.status(wc)
        check(stCL.first(where: { $0.path == blameFile })?.changelist == "task-login-fix",
              "已移入自定义分组 task-login-fix")
        try await c.changelistAdd("task-hotfix-v2", paths: [blameFile])
        stCL = try await c.status(wc)
        check(stCL.first(where: { $0.path == blameFile })?.changelist == "task-hotfix-v2",
              "变更列表重命名后归属 task-hotfix-v2")
        try await c.changelistRemove([blameFile])
        stCL = try await c.status(wc)
        check(stCL.first(where: { $0.path == blameFile })?.changelist == nil,
              "解散分组后移回默认变更列表")
        try await c.revert([blameFile])

        print("16. 错误处理")
        do {
            _ = try await c.info(base + "/not-a-wc")
            check(false, "非工作副本应报错")
        } catch {
            check(error.localizedDescription.contains("E155007") || error.localizedDescription.contains("not a working copy"),
                  "非工作副本报错：\(error.localizedDescription)")
        }
    }

    final class Lock: @unchecked Sendable {
        private let l = NSLock(); private var n = 0
        func add(_ s: String) { l.lock(); n += 1; l.unlock() }
        var count: Int { l.lock(); defer { l.unlock() }; return n }
    }
}
