import AppKit
import SVNKit
import SwiftUI

/// 内置帮助文档窗口：面向 SVN 新手与日常团队开发，支持章节导航、实时关键词搜索与三语切换
struct HelpView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedTopic: HelpTopic = .gettingStarted
    @State private var searchText = ""

    enum HelpTopic: String, CaseIterable, Identifiable {
        case gettingStarted
        case statusBadges
        case commitAndIgnore
        case conflicts
        case branchAndMerge
        case advancedTools
        case maintenanceAndAuth
        case shortcutsAndFinder
        case faqTroubleshooting

        var id: String { rawValue }

        @MainActor var title: String {
            switch self {
            case .gettingStarted: return L("快速入门 & SVN 概念", "Quick Start & SVN Basics")
            case .statusBadges: return L("文件状态与角标图例", "Status Badges & Icons")
            case .commitAndIgnore: return L("提交、还原、删除与忽略", "Commit, Revert & Ignore")
            case .conflicts: return L("代码冲突解决指南", "Resolving Conflicts")
            case .branchAndMerge: return L("分支、标签、切换与合并", "Branch, Tag, Switch & Merge")
            case .advancedTools: return L("追溯、增量包与仓库浏览器", "Blame, Patch Export & Repo Browser")
            case .maintenanceAndAuth: return L("运维、锁、TLS 与安全隐私", "Cleanup, Locks, TLS & Security")
            case .shortcutsAndFinder: return L("双模式、快捷键与 Finder", "Modes, Shortcuts & Finder")
            case .faqTroubleshooting: return L("常见问题与排错 (FAQ)", "FAQ & Troubleshooting")
            }
        }

        var icon: String {
            switch self {
            case .gettingStarted: return "play.circle.fill"
            case .statusBadges: return "tag.fill"
            case .commitAndIgnore: return "checkmark.square.fill"
            case .conflicts: return "exclamationmark.triangle.fill"
            case .branchAndMerge: return "arrow.triangle.branch"
            case .advancedTools: return "shippingbox.fill"
            case .maintenanceAndAuth: return "wrench.and.screwdriver.fill"
            case .shortcutsAndFinder: return "keyboard.fill"
            case .faqTroubleshooting: return "questionmark.bubble.fill"
            }
        }

        var accent: Color {
            switch self {
            case .gettingStarted: return .blue
            case .statusBadges: return .teal
            case .commitAndIgnore: return .green
            case .conflicts: return .orange
            case .branchAndMerge: return .purple
            case .advancedTools: return .indigo
            case .maintenanceAndAuth: return .pink
            case .shortcutsAndFinder: return .cyan
            case .faqTroubleshooting: return .mint
            }
        }

        /// 用于全文搜索匹配的关键词（中英文兼顾，新手按口语搜也能命中）
        @MainActor var searchKeywords: String {
            switch self {
            case .gettingStarted:
                return "入门 新手 概念 git 对照 仓库 工作副本 working copy checkout 检出 export 导出 trunk branches tags 版本号 revision update 更新 commit 提交"
            case .statusBadges:
                return "状态 图标 角标 颜色 红点 蓝标 黄三角 incoming 冲突雷达 雷达 radar modified added deleted conflicted unversioned missing ignored locked"
            case .commitAndIgnore:
                return "提交 commit 防呆 安检 guard 前缀 feat fix 大文件 密钥 调试 console.log println 还原 revert 删除 delete 保留本地 忽略 ignore svn:ignore ignore-on-commit changelist 变更列表 分组 多任务 仅勾本组 auth.key application.properties 批量 勾选 树形 目录树 tree diff 词级 空白 横向滚动 换行"
            case .conflicts:
                return "冲突 conflict 雷达 radar 更新前预览 仅拉取安全项 合并 merge 编辑器 逐块 mine theirs base 标记 乱码 gbk gb18030 utf-8 树冲突 tree conflict 外部编辑器 vscode idea"
            case .branchAndMerge:
                return "分支 branch 标签 tag 切换 switch 合并 merge dry-run 预演 可合并版本 eligible 子目录 权限 单文件夹"
            case .advancedTools:
                return "日志 log 追溯 blame annotate 作者 热力图 heatmap 回溯 上一版本 增量包 变更包 补丁 patch zip changelog 仓库浏览器 repo browser 收藏 别名 alias 中文 url 对比 compare diff summarize"
            case .maintenanceAndAuth:
                return "清理 cleanup 锁 lock steal break 重定位 relocate 换ip tls 1.0 1.1 ssl 证书 certificate 钥匙串 keychain 弹窗 本机签名 codesign 隐私 安全 遥测 telemetry"
            case .shortcutsAndFinder:
                return "快捷键 shortcut 精简模式 lite mode 完整模式 idea 伴侣 更新 新版本 github 检查更新 update finder 访达 扩展 extension 右键菜单 状态栏 menubar 外观 主题 语言"
            case .faqTroubleshooting:
                return "faq 常见问题 报错 排错 已损坏 damaged xattr quarantine gatekeeper command not found brew install subversion e120171 e230001 e155004 locked 锁 钥匙串 反复弹窗 finder 不显示 角标 找不到 功能 隐藏 精简模式"
            }
        }
    }

    private var filteredTopics: [HelpTopic] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return HelpTopic.allCases }
        return HelpTopic.allCases.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.searchKeywords.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                // 搜索框
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L("搜索概念、报错或功能…", "Search topics, errors, or features…"), text: $searchText)
                        .textFieldStyle(.plain)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
                .padding(10)

                List(filteredTopics, selection: $selectedTopic) { topic in
                    Label {
                        Text(topic.title)
                    } icon: {
                        Image(systemName: topic.icon)
                            .foregroundStyle(topic.accent)
                    }
                    .tag(topic)
                }
                .listStyle(.sidebar)
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 245, max: 290)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    topicHeader(selectedTopic)
                    topicBody(selectedTopic)
                }
                .padding(26)
                .frame(maxWidth: 760, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        WindowRouter.shared.showMainWindow()
                        NotificationCenter.default.post(name: .svnOpenOnboarding, object: nil)
                    } label: {
                        Label(L("新手操作指引", "Interactive Guide"), systemImage: "hand.wave")
                    }
                    .help(L("在主窗口重新打开 6 步新手操作指引", "Reopen the 6-step interactive onboarding guide"))

                    Button {
                        Task { await UpdateManager.shared.checkNow(interactive: true) }
                    } label: {
                        Label(L("检查更新", "Check Updates"), systemImage: "arrow.down.circle")
                    }
                    .help(L("检查 GitHub 最新版本", "Check GitHub for the latest release"))

                    Button {
                        if let u = URL(string: "https://github.com/KarlexYan/TrunkSVN") {
                            NSWorkspace.shared.open(u)
                        }
                    } label: {
                        Label("GitHub", systemImage: "safari")
                    }
                    .help(L("访问 TrunkSVN GitHub 仓库", "Open TrunkSVN on GitHub"))
                }
            }
        }
        .navigationTitle(L("TrunkSVN 帮助文档", "TrunkSVN Help Center"))
        .onChange(of: searchText) { _, _ in
            if let first = filteredTopics.first, !filteredTopics.contains(selectedTopic) {
                selectedTopic = first
            }
        }
    }

    private func topicHeader(_ topic: HelpTopic) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(topic.accent.opacity(0.16))
                    .frame(width: 44, height: 44)
                Image(systemName: topic.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(topic.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(topic.title).font(.title2.weight(.bold))
                Text(L("TrunkSVN 内置操作手册 · 面向日常团队协作与 SVN 新手",
                       "Built-in manual for everyday SVN workflows and newcomers"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func topicBody(_ topic: HelpTopic) -> some View {
        switch topic {
        case .gettingStarted: gettingStartedSection
        case .statusBadges: statusBadgesSection
        case .commitAndIgnore: commitAndIgnoreSection
        case .conflicts: conflictsSection
        case .branchAndMerge: branchAndMergeSection
        case .advancedTools: advancedToolsSection
        case .maintenanceAndAuth: maintenanceAndAuthSection
        case .shortcutsAndFinder: shortcutsAndFinderSection
        case .faqTroubleshooting: faqTroubleshootingSection
        }
    }

    // MARK: - 1. 快速入门 & SVN 概念

    private var gettingStartedSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HelpCard(title: L("SVN 核心概念（用大白话讲清楚）", "SVN Core Concepts in Plain Language")) {
                termRow(L("远程仓库 (Repository)", "Repository"),
                        L("放在公司服务器上的唯一「总账本」，保存所有人的代码与完整历史版本（地址通常是 https://… 或 svn://…）。",
                          "The central server storing all files and complete revision history (usually an https:// or svn:// URL)."))
                termRow(L("工作副本 (Working Copy)", "Working Copy"),
                        L("检出到你电脑本地的项目文件夹（里面藏着 .svn 目录）。你在本地随便改代码，只有点「提交」才会上传到服务器。",
                          "Your local checkout folder containing a hidden .svn directory. Edits stay local until you Commit."))
                termRow(L("版本号 (Revision, 如 r1280)", "Revision (e.g. r1280)"),
                        L("全仓库统一递增的数字，每提交一次全局加 1。随时可以按版本号回看或恢复任意历史时刻的代码。",
                          "A repository-wide sequential number incremented on every commit, letting you inspect or restore any past snapshot."))
                termRow(L("trunk / branches / tags", "trunk / branches / tags"),
                        L("SVN 约定俗成的三目录：trunk 是主干开发线；branches 放并行开发或发版维护分支；tags 放发版快照（建完一般不再修改）。",
                          "Standard SVN layout: trunk for mainline work, branches for parallel/release lines, and tags for frozen release snapshots."))
            }

            HelpCard(title: L("每天上班标准 4 步工作流", "The Standard 4-Step Daily Loop")) {
                bullet(L("1. 看一眼左侧边栏：如果项目右边有蓝色 ↓N，说明同事提交了 N 项新改动。", "1. Glance at the sidebar: a blue ↓N badge means teammates pushed N remote updates."))
                bullet(L("2. 先点「更新 (⌘U)」：把远程新改动拉下来，保持本机代码最新，能避免 80% 的冲突。", "2. Click Update (⌘U) before editing to stay in sync and avoid most conflicts."))
                bullet(L("3. 正常写代码：在任何 IDE 里修改、新增或删除文件，TrunkSVN 会自动列出所有变动。", "3. Edit files in any IDE; TrunkSVN automatically lists every modification, addition, and deletion."))
                bullet(L("4. 勾选文件 → 写提交说明 → 点「提交 (⌘↩)」：上传前可单击每行在右侧预览左右 Diff，确认无误再提。", "4. Check files → review side-by-side diffs → write a commit message → Commit (⌘↩)."))
            }

            HelpCard(title: L("熟悉 Git？5 秒钟对应上 SVN 概念", "Coming from Git? 5-Second Mapping")) {
                mappingRow("git clone", L("检出 (Checkout, ⌘N)", "Checkout (⌘N)"))
                mappingRow("git pull", L("更新 (Update, ⌘U) — 可先开「冲突雷达」预览", "Update (⌘U) — preview first with Conflict Radar"))
                mappingRow("git add + commit + push", L("勾选文件 → 提交 (Commit, ⌘↩)（一步直接上库）", "Check files → Commit (⌘↩) (pushes directly to server)"))
                mappingRow("git restore / checkout --", L("还原 (Revert) — 丢弃本地修改恢复 BASE", "Revert — discard local edits and restore BASE"))
                mappingRow("git blame", L("逐行代码追溯 (Annotate / Blame + 热力图)", "Annotate / Blame (+ recency heatmap & rN-1)"))
                mappingRow("git update-index --assume-unchanged", L("提交时忽略 (ignore-on-commit)", "Ignore on Commit (ignore-on-commit)"))
                mappingRow("git checkout -b / switch", L("创建分支 (Branch) + 切换 (Switch)", "Branch / Tag + Switch"))
            }

            GuideCallout(
                icon: "questionmark.circle.fill",
                color: .blue,
                title: L("检出 (Checkout) 和 导出 (Export) 有什么区别？", "Checkout vs. Export — What's the difference?"),
                text: L("「检出」下载的文件夹带有 .svn 元数据，之后可以更新和提交（日常开发用这个）；「导出」只拷贝一份纯干净的文件副本、不含 .svn 目录，适合打包发给客户或部署上线。",
                        "Checkout includes .svn metadata so you can update and commit (use this for development). Export copies clean files without .svn folders — ideal for delivery or deployment.")
            )
        }
    }

    // MARK: - 2. 文件状态与角标图例

    private var statusBadgesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HelpCard(title: L("文件列表状态图标速查", "File Status Icon Reference")) {
                statusExplain(.normal, L("与服务器一致，无本地改动。", "Matches the server with no local changes."))
                statusExplain(.modified, L("本地已修改内容（或属性），勾选后会随本次提交上传。", "Modified locally; included when checked for commit."))
                statusExplain(.added, L("已执行 SVN Add 的新文件/目录，提交后将正式入库。", "Scheduled for addition on the next commit."))
                statusExplain(.deleted, L("已标记 SVN Delete，提交后将从远程删除。", "Scheduled for deletion from the repository on commit."))
                statusExplain(.conflicted, L("与远程改动冲突（文本冲突或树冲突），需双击解决并标记已解决后才能提交。", "Conflicts with remote edits; double-click to resolve before committing."))
                statusExplain(.unversioned, L("本地新建但未加入 SVN 管控的文件。默认不勾选，勾选提交时 TrunkSVN 会自动帮你先 Add 再提交。", "Untracked file. Unchecked by default; auto-added if you check it for commit."))
                statusExplain(.missing, L("文件在硬盘被直接删掉了但没告知 SVN。勾选提交时会自动补做 Delete，右键还原可找回文件。", "Removed from disk without svn delete. Revert restores it; committing deletes it from SVN."))
                statusExplain(.ignored, L("被 svn:ignore 规则忽略的文件（勾选「已忽略」才会显示）。", "Matched by svn:ignore (only shown when \"Ignored\" filter is enabled)."))
                statusExplain(.replaced, L("同路径先删除又新增替换的新对象。", "Deleted and replaced with a new object at the same path."))
            }

            HelpCard(title: L("侧边栏与 Finder 状态角标含义", "Sidebar & Finder Overlay Badges")) {
                termRow(L("红色数字（如 4）", "Red Counter (e.g. 4)"),
                        L("本工作副本中待提交的本地改动项数量（已排除未版本化文件与 ignore-on-commit 忽略项）。",
                          "Number of pending local changes (excludes unversioned and ignore-on-commit items)."))
                termRow(L("蓝色 ↓数字（如 ↓12）", "Blue ↓ Counter (e.g. ↓12)"),
                        L("远程仓库上有 N 项待拉取的更新（由后台静默检查或点左下角刷新按钮获取）。直接点击这个蓝色徽章即可打开「冲突雷达」提前预览远程改动与预计冲突，点「更新」拉平后即清零。",
                          "N remote updates waiting to be pulled. Click this blue badge directly to open Conflict Radar and inspect remote changes before updating."))
                termRow(L("橙色警告三角 ⚠️", "Orange Warning ⚠️"),
                        L("存在未解决的冲突文件，需先处理冲突才能顺利提交。",
                          "Unresolved conflict(s) present; resolve before committing."))
                termRow(L("Finder 文件夹角标汇总", "Finder Folder Propagation"),
                        L("子文件修改或冲突时，Finder 会自动把状态角标汇总传播到上级文件夹（绿勾=干净、红叹号=有改动、黄三角=有冲突、蓝加号=新增、橙锁=已锁定）。放入 ignore-on-commit 的本地配置不会把父目录标红。",
                          "Finder badges propagate up to parent folders (green check, red exclamation, orange warning, blue plus, lock). Files in ignore-on-commit do not mark parent folders red."))
            }
        }
    }

    // MARK: - 3. 提交、还原、删除与忽略

    private var commitAndIgnoreSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HelpCard(title: L("目录树视图、词级 Diff 与右键批量操作", "Tree View, Word-Level Diff & Batch Actions")) {
                bullet(L("平铺 / 压缩目录树切换：点击过滤栏右侧的视图切换按钮，可把超长公共路径（如 server/src/main/java/.../util）自动折叠成单层目录节点；每个目录自带三态勾选框（全选 / 半选 / 不选），且支持直接右键文件夹批量还原、更新或忽略。", "Flat / Compact Tree toggle: collapse single-child directory chains automatically, use tri-state folder checkboxes, and right-click any folder for batch revert, update, or ignore."))
                bullet(L("词级 Diff 高亮与视图选项：修改行会以深红/深绿精准标出真正改动的词块；顶部可随时勾选「仅差异」「忽略空白」（屏蔽纯缩进格式化噪音）或「换行」（关掉换行时行号固定不动、两栏联动横向滚动）。", "Word-level Diff: changed tokens are highlighted inline; toggle Changes Only, Ignore WS (skip indentation noise), or Wrap (unwrapped mode locks line numbers with synchronized horizontal scrolling)."))
                bullet(L("勾选提交与批量右键：只需提交部分文件时只勾目标项即可；勾选多个文件后右键任意已勾选行（或空白处），菜单自动标注件数并批量生效。", "Partial commit & batch context menu: check only what you want to commit; right-clicking any checked row applies actions across all checked items with counts shown."))
                bullet(L("历史提交说明与快捷前缀：提交框上方提供 feat: / fix: / refactor: / docs: / chore: 快捷前缀胶囊，右上角「历史说明」自动记住最近 25 条提交文案。", "Quick prefixes & history: use feat:/fix:/refactor:/docs:/chore: chips or reuse your last 25 commit messages."))
                bullet(L("提交前防呆安检 (Pre-Commit Guard)：点「提交」前自动毫秒级检查勾选文件，拦截残留冲突标记（<<<<<<<）、疑似密钥/本地私有配置（.env / *.key / local.properties）、超大文件及调试打印语句；发现风险时可一键移入 ignore-on-commit 或跳过风险项仅提交安全文件（可在设置 → 通用中按项开关）。", "Pre-Commit Guard: scans checked files before committing to catch leftover conflict markers, secrets/local configs, oversized files, and debug statements — with one-click skip or ignore-on-commit."))
            }

            HelpCard(title: L("多任务自定义变更列表（Changelist 分组）", "Multi-Task Custom Changelist Groups")) {
                bullet(L("适用场景：同时在开发新需求又插队修线上 Bug 时，可右键已版本化文件 →「变更列表 → 新建分组并移入…」，将改动按任务名分拆成多个可折叠分组。", "When juggling multiple tasks (e.g. a feature + an urgent hotfix), right-click tracked files → Changelist → New Changelist… to organize edits into collapsible groups."))
                bullet(L("一键按组提交：每个分组标题栏均带三态勾选框与「仅勾本组」按钮，点一下即可取消其他分组勾选、只提交当前任务，再也不用从几十个文件里逐个挑勾。", "One-click scoped commit: every group header has a tri-state checkbox and an \"Only\" button to check exclusively that group before committing."))
                bullet(L("支持分组重命名与解散：点分组标题右侧 ⋯ 菜单可随时重命名分组或解散移回默认列表；底层完全走原生 svn changelist，与 IntelliJ IDEA、命令行及其他 SVN 客户端 100% 互通。", "Rename or ungroup anytime via the ⋯ menu on the group header. Backed by native svn changelist for full interoperability with IntelliJ IDEA and the svn CLI."))
            }

            HelpCard(title: L("两种「忽略」千万别搞混！", "Two Ways to Ignore Files — Crucial Difference")) {
                termRow(L("svn:ignore（未入库文件）", "svn:ignore (Untracked Files)"),
                        L("适用：还没提交到仓库的编译产物、日志、缓存（如 target/、node_modules/、*.log）。勾选「未版本化」后右键 →「添加到忽略列表 (svn:ignore)」，然后提交父目录属性变更，全团队生效。",
                          "For untracked build outputs, logs, or caches. Right-click an unversioned item → Add to Ignore List (svn:ignore), then commit the parent folder."))
                termRow(L("ignore-on-commit（已入库配置）", "ignore-on-commit (Tracked Local Configs)"),
                        L("适用：已经在远程 SVN 仓库里、但你本机改过又不想提交的文件（如 auth.key、application.properties）。右键 →「变更列表 → 提交时忽略 (ignore-on-commit)」，文件移入底部折叠组，永不自动勾选、不影响他人，底层走原生 svn changelist，与主流 SVN 客户端、IDEA 及命令行完全互通。",
                          "For already-versioned config files (e.g. auth.key) you customize locally. Right-click → Changelist → Ignore on Commit to move into a collapsible section that is never auto-checked and compatible with all SVN clients."))
            }

            GuideCallout(
                icon: "trash.fill",
                color: .red,
                title: L("删除与还原的防误操作提醒", "Safety Notes on Delete & Revert"),
                text: L("• 「仅从 SVN 删除（保留本地文件）」：把文件移出版本库，但保留你硬盘上的本地副本（常用于把误提交的配置文件转成未版本化再加 svn:ignore）。\n• 「还原 (Revert)」：会把你本地未提交的修改彻底丢弃并恢复到服务器 BASE 版本，操作不可撤销，执行前请先看清右侧 Diff。",
                        "• \"Delete from SVN Only (Keep Local)\" unversions a file while keeping it on your Mac.\n• \"Revert\" permanently discards local uncommitted edits and restores BASE — always review the Diff first.")
            )
        }
    }

    // MARK: - 4. 代码冲突解决指南

    private var conflictsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HelpCard(title: L("更新前防踩雷：冲突雷达（Conflict Radar）", "Avoid Surprises Before Updating: Conflict Radar")) {
                bullet(L("打开方式：点击左侧边栏或工作副本顶部的蓝色「↓N」徽章，或点工具栏信号天线图标（冲突雷达）。", "How to open: click the blue ↓N badge in the sidebar or header, or click the antenna icon in the toolbar."))
                bullet(L("提前预警：自动把远程待拉取项拆成「⚠️ 预计冲突（本地与远程都改过，置顶标橙）」和「📥 安全更新（本地干净，标蓝）」两组。", "Early warning: splits incoming updates into Likely Conflicts (orange, pinned on top) and Safe Updates (blue)."))
                bullet(L("先看再更 + 仅拉取安全项：选中高危文件可直接预览「我的本地改动 vs 远程 HEAD」词级 Diff；若暂时不想合并冲突，可点左下角「仅拉取安全项（跳过冲突）」先把无冲突代码安全拉下来。", "Inspect & selective pull: preview \"My Local vs Remote HEAD\" diffs first, or click \"Pull Safe Items Only\" to skip likely conflicts for now."))
            }

            HelpCard(title: L("冲突标记到底怎么看？", "How to Read Conflict Markers")) {
                bullet(L("蓝色区块 <<<<<<< .mine ：你本地修改的代码。", "Blue block (<<<<<<< .mine): Your local changes."))
                bullet(L("橙色区块 ||||||| .r旧版（可选）：你和同事改动前的共同原始版本（diff3 基准），帮助你判断两边各自改了啥。", "Orange block (||||||| .rBase, optional): The common ancestor before both edits."))
                bullet(L("绿色区块 ======= 到 >>>>>>> .r新版 ：同事刚提交到服务器的代码。", "Green block (======= to >>>>>>> .rNew): Incoming remote changes from your teammate."))
            }

            HelpCard(title: L("内置冲突编辑器 3 种解决方式", "3 Ways to Resolve in the Built-in Resolver")) {
                termRow(L("1. 逐块合并（最省心）", "1. Per-Hunk Merge (Easiest)"),
                        L("切换顶部「逐块合并」标签，每个冲突块并排显示「我的 vs 他人」，直接点「采用我的 / 采用他人 / 保留双方」，点完零残留标记。",
                          "Switch to Per-Hunk Merge to compare each hunk side by side and click Use Mine, Use Theirs, or Keep Both."))
                termRow(L("2. 内置代码编辑器", "2. Built-in Code Editor"),
                        L("需要把两边代码融合改写时，直接在等宽编辑器里删掉标记并修改，支持「定位下一处」、⌘Z 撤销、自动保留 UTF-8 / GB18030 原编码保存。",
                          "Edit freely in the monospace editor with conflict highlighting, jump-to-next, undo/redo, and lossless UTF-8/GB18030 saving."))
                termRow(L("3. 外部编辑器联动", "3. External IDE / Editor"),
                        L("点右上角「外部编辑」可用 VS Code / IntelliJ IDEA / Cursor / Xcode 打开文件（可在设置里固定默认编辑器），保存后回到弹窗点刷新图标再点「标记为已解决」。",
                          "Launch VS Code, IDEA, Cursor, or Xcode from the top-right button, save your merge there, click Refresh, and Mark Resolved."))
            }

            GuideCallout(
                icon: "arrow.uturn.left.circle.fill",
                color: .orange,
                title: L("底栏三个快捷按钮的含义", "Quick Resolve Buttons at the Bottom"),
                text: L("• 使用我的版本 (mine-full)：整文件全部以你本地为准，放弃他人改动。\n• 使用他人版本 (theirs-full)：整文件全部以服务器最新为准，放弃你本地改动。\n• 标记为已解决 (working)：以你刚手工/逐块合并保存后的当前文件为准（推荐）。",
                        "• Use Mine (mine-full): Keep your entire local file and discard remote edits.\n• Use Theirs (theirs-full): Keep the entire remote file and discard local edits.\n• Mark Resolved (working): Accept the current merged file on disk (recommended).")
            )
        }
    }

    // MARK: - 5. 分支、标签、切换与合并

    private var branchAndMergeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HelpCard(title: L("Branch（分支）vs Tag（标签）", "Branch vs. Tag")) {
                termRow(L("创建分支 (Branch)", "Create Branch"),
                        L("在工具栏「更多 (⋯) → 创建分支/标签…」中把 trunk 复制到 branches/新功能名。适合大功能并行开发或维护已上线老版本，互不干扰。",
                          "Copy trunk to branches/<name> via More (⋯) → Branch / Tag. Ideal for parallel features or release maintenance."))
                termRow(L("创建标签 (Tag)", "Create Tag"),
                        L("复制到 tags/v1.0.0。在 SVN 中本质也是廉价服务器端拷贝（瞬间完成不占双倍空间），约定用作只读里程碑快照，方便随时回溯上线代码。",
                          "Copy to tags/v1.0.0 as a fast server-side snapshot marking a release milestone (conventionally kept read-only)."))
            }

            HelpCard(title: L("Switch（切换）与 Merge（合并）", "Switch & Merge")) {
                termRow(L("切换 (Switch)", "Switch"),
                        L("把当前本地文件夹原地切换到另一个分支 URL，不用重新检出一整份代码。切之前建议先提交或清理本地改动，以免把 A 分支的未提交修改带进 B 分支。",
                          "Switch your existing working copy to another branch URL in place. Commit or revert local changes first to keep branches clean."))
                termRow(L("合并 (Merge)", "Merge"),
                        L("把另一条分支（如 trunk 或某功能分支）的提交合并进当前工作副本：\n1) 选好源分支 URL；\n2) 点「查询可合并版本」自动列出尚未合过的提交，勾上想合的几条（或留空合全部）；\n3) 建议先点「Dry-Run 预演」预览受影响文件和潜在冲突，确认无误再执行「合并」并提交。",
                          "Bring commits from another branch into your current working copy:\n1) Pick the source branch URL;\n2) Click \"Query Eligible\" to check specific revisions (or leave blank for all);\n3) Run Dry-Run first to preview conflicts before applying and committing."))
            }

            GuideCallout(
                icon: "folder.badge.questionmark",
                color: .purple,
                title: L("我只有单个项目子目录的权限，平时用得上 Branch / Tag 吗？", "Only have access to one project folder — do I need Branch / Tag?"),
                text: L("SVN 的分支/标签本质是服务器上的目录拷贝（如 trunk/ → branches/xxx/）。如果你们团队只给你开放了某一个业务子目录的权限、大家都在同一条主线上协作开发，那日常完全不需要用 Branch / Switch / Merge；按 ⇧⌘L 切换到「精简模式」就能把这些用不上的高级入口全部隐藏起来。",
                        "In SVN, branches and tags are server-side directory copies (trunk/ → branches/xxx/). If your team only grants access to a single project folder on one shared line, you don't need Branch / Switch / Merge at all — press ⇧⌘L for Lite Mode to hide them cleanly.")
            )
        }
    }

    // MARK: - 6. 增量包、仓库浏览器与对比

    private var advancedToolsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HelpCard(title: L("逐行代码追溯（Blame / Annotate + 时间热力图）", "Line-by-Line Annotation (Blame / Annotate + Heatmap)")) {
                bullet(L("三大入口随处可查：在「变更列表」右键文件、「日志」右键某次提交的变更文件，或在「仓库浏览器」免检出直接右键远程文件 →「追溯作者 (Blame / Annotate)」即可打开独立追溯窗口。", "Three entry points: right-click any file in Changes, Log changed-files, or Repo Browser (no checkout needed!) → Annotate / Blame."))
                bullet(L("时间热力图与本地标识：左侧按修改时间冷暖着色（蓝=早期老代码、青=中期、橙=近期热点、绿=本地未提交改动），连续同版本行自动合并视觉块，一眼锁定最近动过的代码。", "Recency heatmap: color-coded from cool blue (oldest) through teal to warm orange (most recent), with green highlighting uncommitted local edits."))
                bullet(L("点击联动 + 一键回溯上一版本 (rN-1)：点击任意行自动高亮同版本所有代码行，并在底栏展示完整提交说明；遇到仅改了格式或重构的提交，可勾选「忽略空白」或直接点「回溯到 rN-1」层层追踪原始作者。", "Click-to-inspect & step back to rN-1: click any line to highlight sibling lines and read the full commit message; toggle Ignore Space (-x -w) or click \"Annotate rN-1\" to trace past refactoring commits."))
            }

            HelpCard(title: L("一键导出增量变更包（发补丁/上线交付神器）", "One-Click Incremental Patch Package Export")) {
                bullet(L("1. 在工作副本顶部切到「日志」，或在侧边栏/仓库浏览器右键任意目录选「显示日志」。", "1. Switch to the Log tab (or right-click any repo/folder → Show Log)."))
                bullet(L("2. 用 ⌘ / ⇧ 多选本次需求对应的若干次提交，点击右上角「导出增量包…」（也可直接在弹窗里输入 r起 → r止 区间）。", "2. Multi-select the revisions with ⌘/⇧ and click \"Export Patch…\" (or enter a revision range)."))
                bullet(L("3. 自动按原目录结构导出所有新增/修改文件，同时生成 CHANGELOG.txt（含提交说明与需要人工清理的已删除文件列表），并可一键打成 .zip。", "3. Exports added/modified files preserving exact directory layout, generates CHANGELOG.txt (including deleted paths), and optionally creates a .zip archive."))
            }

            HelpCard(title: L("远程仓库浏览器 (⌘B) & 跨分支对比", "Repo Browser (⌘B) & Cross-Branch Compare")) {
                termRow(L("仓库浏览器 (⌘B) 与自定义收藏别名", "Repo Browser (⌘B) & Custom Bookmark Aliases"),
                        L("无需把庞大的远程库整份检出到本地，输入 URL 即可像访达一样浏览目录、点星标收藏并自定义显示别名（左侧边栏右键星标可随时「修改别名…」）、切版本号看历史快照、双击预览文本文件，并支持新建文件夹、复制建分支、重命名与导出。",
                          "Explore any remote SVN repository without checking out: bookmark URLs with custom display aliases (right-click sidebar bookmarks anytime to rename), inspect historical revisions, preview files, and run remote mkdir/copy/move/export."))
                termRow(L("跨分支 / 跨版本对比", "Cross-Branch / Revision Compare"),
                        L("在仓库浏览器点击「对比分支/版本…」或在收藏夹右键触发，基于 svn diff --summarize 快速列出两个分支、标签或版本间的全部差异，点击任意文件看左右对比，也能直接导出差异增量包。",
                          "List all differences between two branches, tags, or revisions via svn diff --summarize, inspect side-by-side diffs, or export the diff as a patch package."))
            }
        }
    }

    // MARK: - 7. 运维、锁、TLS 与钥匙串

    private var maintenanceAndAuthSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HelpCard(title: L("工作副本运维工具（右上角 ⋯ 菜单）", "Maintenance Tools (Toolbar ⋯ Menu)")) {
                termRow(L("清理 (Cleanup)", "Cleanup"),
                        L("遇到报错「working copy locked / 请运行 cleanup」时的首选修复工具：可一键中断残留锁、清理未版本化/忽略文件、压缩 .svn/pristine 释放硬盘空间。",
                          "First aid for \"working copy locked\" errors; also clears unversioned/ignored clutter and vacuums .svn/pristine to reclaim disk space."))
                termRow(L("重定位 (Relocate)", "Relocate"),
                        L("当公司 SVN 服务器更换 IP、端口、域名或从 http 升级为 https 时使用（仓库本身是同一个，只是访问地址变了）。注意：切分支请用 Switch，不要用 Relocate。",
                          "Use when your SVN server changes IP, port, domain, or http→https (same repo, new URL). For switching branches, use Switch instead."))
                termRow(L("锁管理 (Lock / Steal / Break)", "Locks (Get / Steal / Break)"),
                        L("针对 Word / Excel / 设计稿等无法合并的二进制文件，修改前先右键「锁管理 → 获取锁」，防止同事同时编辑造成覆盖；同事离职忘解锁时可用「强制抢锁 / 强制解锁」。",
                          "Lock unmergeable binary files (Word/Excel/PSD) before editing; use Steal Lock or Break Lock if a stale lock blocks the team."))
            }

            HelpCard(title: L("企业旧版 HTTPS / 证书与钥匙串免弹窗", "Legacy Corporate HTTPS, Certificates & Keychain")) {
                termRow(L("旧版 HTTPS / TLS 1.0–1.1 兼容", "Legacy TLS 1.0–1.1 Support"),
                        L("连接企业老版本 VisualSVN 遇到 SSL 握手失败（E120171）时，请保持「设置 → 通用 → 兼容旧版 HTTPS/TLS 1.0–1.1」开启（默认已开启，现代服务器仍优先用 TLS 1.3）。自签名内网证书可开启「信任自签名证书」。",
                          "Keep \"Allow legacy TLS 1.0/1.1 servers\" enabled in Settings → General to fix SSL E120171 errors on older corporate VisualSVN servers."))
                termRow(L("一键配置本机代码签名（告别钥匙串弹窗）", "One-Click Local Code Signing"),
                        L("因为免费开源版本未使用付费 Apple Developer 证书签名，每次升级后 macOS 钥匙串会以为是新程序而反复弹密码框。在「设置 → 账号与凭据」点一次「一键配置本机签名…」，TrunkSVN 会在登录钥匙串生成你专属的 10 年期本地签名证书并重签应用，从此彻底免弹窗。",
                          "In Settings → Credentials, click \"Set Up Local Signing…\" once to generate a 10-year local certificate in your Login Keychain and sign TrunkSVN, eliminating repeated Keychain prompts across upgrades."))
                termRow(L("仅本次运行记住密码", "Session-Only Credentials"),
                        L("在公用电脑或不希望写入系统钥匙串时，可在「设置 → 账号与凭据」切换为「仅本次运行记住（退出即清除）」，凭据仅驻留内存，零落盘。",
                          "Switch credential storage to \"Session Only\" in Settings → Credentials to keep passwords in RAM only and wipe them on quit."))
            }

            GuideCallout(
                icon: "lock.shield.fill",
                color: .green,
                title: L("本地优先 & 零遥测隐私承诺", "Local-First & Zero Telemetry"),
                text: L("TrunkSVN 是完全开源的纯本地客户端：所有 SVN 操作直接调用你本机的 svn 命令行与企业服务器直连，绝不经过第三方中转，不收集任何使用统计、代码或仓库路径。仅当开启「自动检查更新」时会向 GitHub Releases API 查询最新版本号（可随时在设置中关闭）。",
                        "TrunkSVN is 100% open-source and local-first: every SVN operation runs directly through your local svn CLI to your own server with zero analytics, telemetry, or third-party relays. Only the optional GitHub Release update check contacts api.github.com (can be disabled anytime in Settings).")
            )
        }
    }

    // MARK: - 8. 双模式、快捷键与 Finder 扩展

    private var shortcutsAndFinderSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HelpCard(title: L("完整模式 vs 精简模式（IDEA 伴侣，⇧⌘L 实时切换）", "Full Mode vs. Lite Mode (IDE Companion, ⇧⌘L)")) {
                HStack(spacing: 10) {
                    Text(L("当前模式：\(model.interfaceMode.displayName)", "Current Mode: \(model.interfaceMode.displayName)"))
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Button(model.isLiteMode ? L("切换为完整模式", "Switch to Full Mode") : L("切换为精简模式", "Switch to Lite Mode")) {
                        model.interfaceMode = model.isLiteMode ? .full : .lite
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                }
                .padding(.bottom, 4)
                termRow(L("精简模式保留（核心 + 高频效率工具）", "Kept in Lite Mode (Core + Essentials)"),
                        L("更新 / 提交 / 还原 / 添加 / 删除 / 日志 / Cleanup / Relocate / 属性 / 导出、Finder 角标与精简右键菜单、远程仓库浏览器（含中文解码与自定义别名）、平铺/压缩目录树、词级高亮 Diff、ignore-on-commit、外部编辑器解冲突，以及自动检查更新、外观与三语切换。",
                          "Update / Commit / Revert / Add / Delete / Log / Cleanup / Relocate / Properties / Export, Finder badges & streamlined menu, Repo Browser (UTF-8 & aliases), Compact Tree, Word-Level Diff, ignore-on-commit, external conflict editor, auto-updates, themes & languages."))
                termRow(L("精简模式自动隐藏（进阶工作台）", "Hidden in Lite Mode (Advanced Workbench)"),
                        L("冲突雷达、提交前防呆安检、多任务自定义变更列表、逐行 Blame 追溯、增量变更包导出、跨分支对比、Branch / Tag / Switch / Merge、锁管理、提交快捷前缀、内置 3-Way 冲突代码编辑器，以及顶部菜单栏常驻监控与后台定时轮询。",
                          "Conflict Radar, Pre-Commit Guard, custom changelist groups, Blame / Annotate, Patch Package export, Cross-Branch Compare, Branch / Tag / Switch / Merge, Locks, quick commit prefixes, built-in 3-way conflict editor, and menu bar background polling."))
            }

            HelpCard(title: L("常用快捷键速查表", "Keyboard Shortcuts")) {
                shortcutRow("⌘ 0", L("显示 / 回到主窗口", "Show Main Window"))
                shortcutRow("⌘ N", L("检出远程仓库 (Checkout)", "Checkout Repository"))
                shortcutRow("⌘ O", L("打开本地工作副本", "Open Local Working Copy"))
                shortcutRow("⌘ B", L("打开远程仓库浏览器", "Open Repo Browser"))
                shortcutRow("⌘ U", L("SVN 更新当前工作副本", "SVN Update Working Copy"))
                shortcutRow("⌘ R", L("刷新当前状态", "Refresh Status"))
                shortcutRow("⌘ ↩", L("提交已勾选的改动", "Commit Checked Changes"))
                shortcutRow("⇧ ⌘ L", L("在「精简模式 (IDEA 伴侣)」与「完整模式」间实时切换", "Toggle Lite Mode (IDE Companion) / Full Mode"))
                shortcutRow("⌘ ,", L("打开偏好设置", "Open Settings"))
                shortcutRow("⌘ ?", L("打开本帮助文档", "Open Help Center"))
            }

            HelpCard(title: L("Finder 扩展与顶部状态栏图标", "Finder Extension & Menu Bar Monitor")) {
                bullet(L("启用 Finder 扩展：在「设置 → 通用 → Finder 扩展」点「一键启用扩展」，或前往 macOS 系统设置 → 通用 → 登录项与扩展 → 文件提供程序/访达扩展 勾选 TrunkSVN。", "Enable Finder Extension in Settings → General (or macOS System Settings → Extensions → Finder)."))
                bullet(L("避免冲突：若之前装过 SnailSVN / Cornerstone 等其他 SVN 访达扩展，建议只保留勾选 TrunkSVN，以免角标互相覆盖。", "Avoid conflicts: disable other SVN Finder extensions (such as SnailSVN) so overlay badges do not clash."))
                bullet(L("状态栏监控图标开关：完整模式下如果不想在屏幕顶部菜单栏常驻 TrunkSVN 图标，可在「设置 → 通用」直接关闭「在顶部状态栏显示监控图标」，实时生效。", "Menu Bar toggle: show or hide the top menu bar icon anytime in Settings → General."))
                bullet(L("软件内自动检查更新：TrunkSVN 会自动检查 GitHub 最新 Release（有新版时在顶部提示并提供一键下载与更新日志），也可随时从菜单栏「TrunkSVN → 检查更新…」或「设置 → 通用 → 软件更新」手动检测。", "In-app GitHub updates: TrunkSVN checks GitHub Releases automatically and also supports manual checks from TrunkSVN → Check for Updates… or Settings → General."))
            }
        }
    }

    // MARK: - 9. 常见问题与排错 (FAQ)

    private var faqTroubleshootingSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HelpCard(title: L("安装、环境与连接排错", "Setup, CLI & Connection Troubleshooting")) {
                termRow(L("Q: 首次打开提示「TrunkSVN 已损坏，无法打开」或无法验证开发者？",
                          "Q: macOS says \"TrunkSVN is damaged\" or cannot verify the developer?"),
                        L("开源免费版未使用付费 Apple Developer 证书公证，macOS 会给从浏览器下载的压缩包打上隔离标记。在终端运行一次 xattr -cr /Applications/TrunkSVN.app 即可正常启动。",
                          "Open-source builds are not notarized with a paid Apple Developer account. Run `xattr -cr /Applications/TrunkSVN.app` once in Terminal to clear the download quarantine flag."))
                termRow(L("Q: 提示「未检测到 svn」或命令执行失败？",
                          "Q: \"svn not found\" or CLI errors?"),
                        L("macOS 不再预装 Subversion，请在终端执行 brew install subversion。如果安装在了自定义路径，可在「设置 → 通用 → SVN 可执行文件路径」手动指定。",
                          "macOS no longer ships Subversion. Install it via `brew install subversion`, or point TrunkSVN to a custom binary in Settings → General."))
                termRow(L("Q: 连接公司 HTTPS 仓库报 SSL 握手失败（E120171）或证书不受信任（E230001）？",
                          "Q: SSL handshake failed (E120171) or untrusted certificate (E230001)?"),
                        L("在「设置 → 通用」中保持开启「兼容旧版 HTTPS/TLS 1.0–1.1」（适配老版 VisualSVN），内网自签名证书请勾选「信任自签名/不受信任的服务器证书」。",
                          "In Settings → General, keep \"Allow legacy TLS 1.0/1.1 servers\" enabled for older VisualSVN servers, and enable \"Trust self-signed server certificates\" for internal CAs."))
            }

            HelpCard(title: L("日常使用与界面高频问题", "Everyday Workflow & UI FAQ")) {
                termRow(L("Q: 报错「Working copy locked (E155004) / 请运行 cleanup」怎么办？",
                          "Q: Error \"Working copy locked (E155004)\"?"),
                        L("通常是上次更新/提交被强行中断留下了残留锁。点击工作副本右上角「更多 (⋯) → 清理 (Cleanup)…」执行一次清理即可立即恢复。",
                          "An interrupted operation left a stale lock. Open Toolbar More (⋯) → Cleanup… to unlock and repair the working copy."))
                termRow(L("Q: 每次更新完 TrunkSVN，macOS 钥匙串总反复弹出密码框？",
                          "Q: macOS Keychain keeps asking for my password after app updates?"),
                        L("前往「设置 → 账号与凭据」点击一次「一键配置本机签名…」，生成本机专属 10 年签名证书；以后升级新版时首页顶部会提示「沿用签名并重启」，点一下即可永久免弹窗。",
                          "Open Settings → Credentials → \"Set Up Local Signing…\" once to create a local 10-year certificate. On future updates, click \"Re-sign & Relaunch\" on the top banner to keep Keychain access seamless."))
                termRow(L("Q: Finder 里看不到文件角标或右键菜单？",
                          "Q: Finder overlay badges or context menus aren't showing?"),
                        L("1) 确保 TrunkSVN 正在运行（或在设置中点「一键启用扩展」）；\n2) 在系统设置 → 通用 → 登录项与扩展 → 访达扩展 中取消勾选其他竞品 SVN 扩展（如 SnailSVN），避免 macOS 扩展互相覆盖；\n3) 确认该目录已添加到 TrunkSVN 左侧工作副本列表。",
                          "1) Ensure TrunkSVN is running and enabled in Settings → General → Finder Extension;\n2) Disable competing SVN Finder extensions (e.g. SnailSVN) in System Settings so badges don't clash;\n3) Make sure the folder is added to TrunkSVN's sidebar."))
                termRow(L("Q: 为什么找不到冲突雷达、Blame、分支合并或顶部状态栏图标？",
                          "Q: Why are Conflict Radar, Blame, Branch/Merge, or the Menu Bar icon missing?"),
                        L("你当前很可能开启了「精简模式（IDEA 伴侣）」。按快捷键 ⇧⌘L 或在「设置 → 通用 → 界面模式」切回「完整模式」，所有高级工作台功能就会立即恢复。",
                          "You are likely in Lite Mode (IDE Companion). Press ⇧⌘L or switch back to Full Mode in Settings → General to restore all advanced tools immediately."))
            }
        }
    }

    // MARK: - 排版辅助组件

    private func mappingRow(_ gitCmd: String, _ svnDesc: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(gitCmd)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                .frame(minWidth: 165, alignment: .leading)
            Image(systemName: "arrow.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(svnDesc)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 1)
    }

    private func termRow(_ term: String, _ desc: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(term).font(.callout.weight(.semibold))
            Text(desc)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func statusExplain(_ kind: StatusKind, _ desc: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            StatusBadge(kind: kind, compact: false)
                .font(.callout.weight(.medium))
                .frame(width: 96, alignment: .leading)
            Text(desc)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private func shortcutRow(_ keys: String, _ action: String) -> some View {
        HStack {
            Text(action).font(.callout)
            Spacer()
            Text(keys)
                .font(.system(.caption, design: .rounded).weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(.primary)
        }
        .padding(.vertical, 2)
    }
}

private struct HelpCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                content
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
