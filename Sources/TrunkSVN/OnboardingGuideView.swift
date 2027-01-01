import AppKit
import SVNKit
import SwiftUI

/// 首次启动自动触发、也可从「帮助」菜单随时手动打开的交互式操作指引
struct OnboardingGuideView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    var onCheckout: (() -> Void)?
    var onAddWorkingCopy: (() -> Void)?

    @State private var step = 0
    @State private var svnVersion: String?
    @State private var finderEnabled = false
    @State private var signStatus: LocalCodeSigner.Status?

    private let totalSteps = 6

    var body: some View {
        VStack(spacing: 0) {
            // 顶部标题条与进度条
            headerBar
            Divider()

            // 主体内容区（可滚动，确保小窗口也完整展示）
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    stepContent
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            // 底部步骤指示器与翻页按钮
            footerBar
        }
        .frame(width: 720, height: 560)
        .task {
            async let extTask = Task.detached(priority: .utility) { FinderBridge.extensionStatus().enabled }.value
            async let verTask = try? await model.client.version()
            async let signTask = LocalCodeSigner.inspect()
            finderEnabled = await extTask
            svnVersion = await verTask
            signStatus = await signTask
        }
        .onKeyPress(.leftArrow) {
            if step > 0 { withAnimation(.easeInOut(duration: 0.18)) { step -= 1 }; return .handled }
            return .ignored
        }
        .onKeyPress(.rightArrow) {
            if step < totalSteps - 1 { withAnimation(.easeInOut(duration: 0.18)) { step += 1 }; return .handled }
            return .ignored
        }
    }

    // MARK: - 顶部与底部栏

    private var headerBar: some View {
        HStack(spacing: 12) {
            TrunkSVNLogo()
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("TrunkSVN 新手操作指引", "TrunkSVN Interactive Guide"))
                    .font(.headline)
                Text(L("第 \(step + 1) 步，共 \(totalSteps) 步 · 随时可在菜单栏「帮助」中重新打开",
                       "Step \(step + 1) of \(totalSteps) · Reopen anytime from the Help menu"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                openWindow(id: "help")
            } label: {
                Label(L("完整帮助文档", "Full Help Docs"), systemImage: "book")
                    .font(.callout)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            Button(L("跳过指引", "Skip")) {
                finish()
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Spacer()

            // 可点击的步骤圆点
            HStack(spacing: 7) {
                ForEach(0..<totalSteps, id: \.self) { idx in
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { step = idx }
                    } label: {
                        Capsule()
                            .fill(idx == step ? Color.accentColor : Color.secondary.opacity(0.3))
                            .frame(width: idx == step ? 20 : 7, height: 7)
                    }
                    .buttonStyle(.plain)
                    .help(stepTitle(idx))
                }
            }

            Spacer()

            HStack(spacing: 8) {
                if step > 0 {
                    Button(L("上一步", "Previous")) {
                        withAnimation(.easeInOut(duration: 0.18)) { step -= 1 }
                    }
                    .controlSize(.regular)
                }
                if step < totalSteps - 1 {
                    Button(L("下一步", "Next")) {
                        withAnimation(.easeInOut(duration: 0.18)) { step += 1 }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: [])
                } else {
                    Button(L("开始使用", "Get Started")) {
                        finish()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: [])
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private func finish() {
        model.hasCompletedOnboarding = true
        dismiss()
    }

    private func stepTitle(_ idx: Int) -> String {
        switch idx {
        case 0: return L("30 秒懂 SVN 核心流程", "SVN Basics in 30 Seconds")
        case 1: return L("添加你的第一个项目", "Add Your First Project")
        case 2: return L("看懂颜色状态与防误提交", "Status Badges & Safe Commits")
        case 3: return L("遇到冲突别慌：3 步解决", "Resolving Conflicts in 3 Steps")
        case 4: return L("团队高频利器一览", "Power Tools for Daily Work")
        default: return L("免弹窗签章与随时求助", "Local Signing & Getting Help")
        }
    }

    // MARK: - 6 个引导步骤内容

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case 0: stepWelcomeWorkflow
        case 1: stepAddProject
        case 2: stepStatusAndCommit
        case 3: stepConflictResolution
        case 4: stepPowerTools
        default: stepFinishAndTips
        }
    }

    // Step 1: 30 秒懂 SVN 工作流 + 环境自检
    private var stepWelcomeWorkflow: some View {
        VStack(alignment: .leading, spacing: 18) {
            GuideStepHero(
                icon: "arrow.triangle.2.circlepath.circle.fill",
                color: .blue,
                title: L("30 秒搞懂 SVN 日常节奏", "Master the Daily SVN Loop in 30 Seconds"),
                subtitle: L("以前没怎么用过 SVN 也没关系——它比 Git 简单直观得多，日常只需要记住「先更新、改代码、再提交」三步循环。",
                            "New to SVN? It's much simpler than Git. Your entire daily workflow comes down to three steps: Update, Edit, Commit.")
            )

            // 3 步循环卡片
            HStack(spacing: 12) {
                GuideMiniCard(
                    step: "1",
                    icon: "arrow.down.circle.fill",
                    color: .blue,
                    title: L("先更新 (Update)", "1. Update First"),
                    bodyText: L("开工前按 ⌘U 或点顶部「更新」，把同事最新提交的代码拉到本地，避免改旧代码产生冲突。",
                                "Press ⌘U before coding to pull your teammates' latest changes and avoid unnecessary conflicts.")
                )
                GuideMiniCard(
                    step: "2",
                    icon: "pencil.and.outline",
                    color: .orange,
                    title: L("本地改代码", "2. Edit Locally"),
                    bodyText: L("照常用 IDEA / VS Code / Xcode 写代码，TrunkSVN 会自动检测所有新增、修改和删除。",
                                "Code in IDEA, VS Code, or Xcode as usual. TrunkSVN automatically tracks every change.")
                )
                GuideMiniCard(
                    step: "3",
                    icon: "arrow.up.circle.fill",
                    color: .green,
                    title: L("勾选提交 (Commit)", "3. Check & Commit"),
                    bodyText: L("勾选要发上去的文件，写一句修改说明，按 ⌘↩ 提交；未版本化的新文件会自动帮你 Add。",
                                "Check the files you want to share, write a short note, and press ⌘↩. New files are auto-added.")
                )
            }

            // 实时环境自检条
            VStack(alignment: .leading, spacing: 8) {
                Text(L("本机环境自检", "Environment Check"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    envPill(
                        ok: svnVersion != nil,
                        title: svnVersion.map { L("SVN 命令行就绪 (\($0))", "SVN CLI Ready (\($0))") }
                            ?? L("未检测到 svn（请执行 brew install subversion）", "svn not found (run: brew install subversion)")
                    )
                    envPill(
                        ok: finderEnabled,
                        title: finderEnabled
                            ? L("Finder 右键与角标扩展已启用", "Finder Extension Enabled")
                            : L("Finder 扩展未启用", "Finder Extension Disabled")
                    )
                    if !finderEnabled {
                        Button(L("一键启用", "Enable")) {
                            FinderBridge.enableExtension()
                            finderEnabled = FinderBridge.extensionStatus().enabled
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

            // 选择工作模式（完整 vs 精简 IDEA 伴侣）
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("选择你的工作模式（随时可按 ⇧⌘L 切换）", "Choose Your Workspace Mode (toggle anytime with ⇧⌘L)"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Picker("", selection: Bindable(model).interfaceMode) {
                    ForEach(InterfaceMode.allCases) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                Text(model.isLiteMode
                     ? L("精简模式：专为主要在 IDEA 里操作 SVN 的开发者设计，只保留基础提交/更新/日志/清理、Finder 扩展、仓库浏览器、树形视图、词级 Diff 与 ignore-on-commit。",
                         "Lite Mode: streamlined for IntelliJ IDEA users — keeps core SVN operations, Finder extension, Repo Browser, Compact Tree, Word Diff, and ignore-on-commit.")
                     : L("完整模式：启用全部工作台功能（冲突雷达、防呆安检、自定义变更列表、Blame 追溯、增量变更包、跨分支对比、内置冲突编辑器与状态栏监控）。",
                         "Full Mode: enables all workbench tools including Conflict Radar, Pre-Commit Guard, custom changelists, Blame, patch export, and menu bar monitoring."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    // Step 2: 添加第一个项目（Checkout vs Open Local）
    private var stepAddProject: some View {
        VStack(alignment: .leading, spacing: 18) {
            GuideStepHero(
                icon: "folder.badge.plus",
                color: .teal,
                title: L("把项目接进 TrunkSVN：两种方式别选错", "Add Your Project: Checkout vs. Open Local"),
                subtitle: L("SVN 里把你电脑上的项目目录叫做「工作副本（Working Copy）」，里面藏着一个 .svn 文件夹记录版本信息。",
                            "Your local project folder is called a Working Copy — it contains a hidden .svn folder tracking repository metadata.")
            )

            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Label(L("电脑里还没有代码 → 检出 (Checkout)", "No local copy yet → Checkout"), systemImage: "square.and.arrow.down")
                        .font(.headline)
                        .foregroundStyle(.blue)
                    Text(L("拿到公司/团队给的 SVN 地址（https:// 或 svn://），通过「检出仓库 (⌘N)」下载一份完整代码到本机目录。",
                           "Have a repository URL (https:// or svn://)? Use Checkout (⌘N) to download a fresh working copy to your Mac."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if let onCheckout {
                        Button {
                            finish()
                            onCheckout()
                        } label: {
                            Label(L("立即检出仓库 (⌘N)…", "Checkout Now (⌘N)…"), systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                .background(Color.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.blue.opacity(0.18)))

                VStack(alignment: .leading, spacing: 10) {
                    Label(L("电脑里已经有代码 → 直接打开或拖入", "Already checked out → Open or Drag & Drop"), systemImage: "folder.fill")
                        .font(.headline)
                        .foregroundStyle(.green)
                    Text(L("如果之前用 IDEA 或命令行拉过代码，直接把项目文件夹拖进 TrunkSVN 窗口，或点「打开本地工作副本 (⌘O)」即可无损接管。",
                           "Already checked out via IDEA or CLI? Just drag the folder into TrunkSVN or press ⌘O to manage it instantly."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if let onAddWorkingCopy {
                        Button {
                            finish()
                            onAddWorkingCopy()
                        } label: {
                            Label(L("选择本地文件夹 (⌘O)…", "Choose Local Folder (⌘O)…"), systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                .background(Color.green.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.green.opacity(0.18)))
            }

            GuideCallout(
                icon: "lightbulb.fill",
                color: .orange,
                title: L("小提示：移除不会删文件", "Tip: Removing from sidebar never deletes files"),
                text: L("在左侧边栏右键工作副本选择「从列表移除」，只会把它从 TrunkSVN 侧边栏拿掉，你硬盘里的代码完好无损。",
                        "Removing a working copy from the sidebar only removes the shortcut — your local files stay untouched on disk.")
            )
        }
    }

    // Step 3: 看懂状态角标 + ignore-on-commit 防误提交
    private var stepStatusAndCommit: some View {
        VStack(alignment: .leading, spacing: 16) {
            GuideStepHero(
                icon: "checkmark.circle.fill",
                color: .indigo,
                title: L("看懂颜色角标，并且永远不再误提交本机配置", "Read Status Badges & Never Commit Local Configs"),
                subtitle: L("单击文件秒看词级高亮 Diff（支持忽略空白与同步横滚）；过滤栏可一键切换「压缩目录树」按文件夹批量勾选。",
                            "Click any file for word-level diffs (with ignore-whitespace & synced h-scroll), or toggle Compact Tree view for folder-level batch checks.")
            )

            // 紧凑图标速查网格
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                badgeExplainRow(kind: .modified, desc: L("本地改过的内容，默认自动勾选准备提交", "Edited locally; auto-checked for commit"))
                badgeExplainRow(kind: .added, desc: L("已标记加入 SVN 的新文件，提交后入库", "Scheduled to be added on next commit"))
                badgeExplainRow(kind: .conflicted, desc: L("与同事改动重叠，双击解决后才能提交", "Overlaps remote change; double-click to resolve"))
                badgeExplainRow(kind: .unversioned, desc: L("尚未入库的新文件，勾选提交时会自动 Add", "Untracked file; auto-added if checked"))
                HStack(spacing: 8) {
                    Text("↓12")
                        .font(.caption2.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.blue.opacity(0.18), in: Capsule())
                        .foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("侧边栏蓝色 ↓N 角标（点我开雷达）", "Blue ↓N Badge (Click for Radar)")).font(.caption.weight(.semibold))
                        Text(L("点击可直接打开「冲突雷达」预览远程改动，支持仅拉取安全项", "Click to open Conflict Radar, preview remote diffs, or pull safe items only"))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(8)
                .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 8) {
                    Text("ignore-on-commit")
                        .font(.caption2)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.secondary.opacity(0.18), in: Capsule())
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("提交时忽略分组", "Ignore on Commit")).font(.caption.weight(.semibold))
                        Text(L("收纳本机配置改动，永不自动勾选、不标红", "Hides local config edits from auto-check & badges"))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(8)
                .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            }

            GuideCallout(
                icon: "shield.lefthalf.filled",
                color: .purple,
                title: L("高频避坑：像 auth.key / application.properties 这种已入库文件怎么忽略？",
                         "Pro Tip: How to ignore already-tracked files like auth.key or local configs?"),
                text: L("千万别从 SVN 删除它（否则同事更新时他们的也会被删）！右键它 → 选择「提交时忽略 (ignore-on-commit)」，它会自动收进底部折叠组，与主流 SVN 客户端、IDEA 及命令行完全互通。",
                        "Never delete it from SVN (that would delete it for teammates too)! Right-click → \"Ignore on Commit (ignore-on-commit)\" to safely keep local edits out of commits, fully compatible with other SVN clients, IDEs, and the CLI.")
            )
        }
    }

    // Step 4: 遇到冲突别慌
    private var stepConflictResolution: some View {
        VStack(alignment: .leading, spacing: 16) {
            GuideStepHero(
                icon: "exclamationmark.triangle.fill",
                color: .orange,
                title: L("遇到代码冲突别慌，3 步稳稳解决", "Don't Panic on Conflicts — Fix Them in 3 Steps"),
                subtitle: L("当你和同事修改了同一个文件的同一块代码，执行「更新」时就会出现橙色「冲突」标记。你的本地代码绝不会丢失。",
                            "When you and a teammate edit the same lines, SVN marks the file as Conflicted during Update. None of your work is lost.")
            )

            VStack(alignment: .leading, spacing: 10) {
                numberedStep("1", L("双击橙色冲突文件", "Double-click the conflicted file"),
                             L("会弹出「解决冲突」窗口，同时内置等宽代码编辑器、逐块合并面板，以及「我的 vs 他人」差异视图。",
                               "Opens the Conflict Resolver with a built-in code editor, Per-Hunk Merge view, and Mine-vs-Theirs diff."))
                numberedStep("2", L("逐块点选，或手改 / 交外部编辑器", "Pick per hunk, edit inline, or open in your IDE"),
                             L("切到「逐块合并」可对每一处冲突一键点「采用我的 / 采用他人 / 保留双方」；复杂逻辑也可点右上角用 VS Code / IDEA 打开改完保存再点刷新。",
                               "Use Per-Hunk Merge to pick Mine / Theirs / Both per block, or launch VS Code / IDEA and click Refresh after saving."))
                numberedStep("3", L("确认无残留标记 → 点「标记为已解决」", "Verify zero markers → Mark Resolved"),
                             L("只要顶部不再提示「剩余 N 处冲突标记」，点右下角蓝色「标记为已解决」，SVN 会自动清理 .mine / .rN 临时文件，即可正常提交。",
                               "Once zero conflict markers remain, click \"Mark Resolved\" — SVN cleans up .mine/.rN files so you can commit."))
            }

            GuideCallout(
                icon: "doc.text.magnifyingglass",
                color: .blue,
                title: L("中文项目防乱码保障", "Encoding-Safe Saving"),
                text: L("内置编辑器自动识别 UTF-8（含 BOM）与 GB18030，保存时严格按原文件编码写回，老项目中文注释不会乱码。",
                        "The built-in editor detects UTF-8 (with BOM) and GB18030 and writes back in the original encoding without corrupting characters.")
            )
        }
    }

    // Step 5: 高效进阶利器
    private var stepPowerTools: some View {
        VStack(alignment: .leading, spacing: 14) {
            GuideStepHero(
                icon: "sparkles",
                color: .purple,
                title: L("补齐 IDE 短板的 6 个高频利器", "6 Everyday Power Tools Beyond Basic IDE Plugins"),
                subtitle: L("除了常规提交更新，TrunkSVN 还内置了 SVN 团队最常踩坑、但命令行或 IDE 很繁琐的实用能力：",
                            "Beyond Update & Commit, TrunkSVN packs six high-value tools for real-world SVN teams:")
            )

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                featureCard(
                    icon: "antenna.radiowaves.left.and.right",
                    color: .orange,
                    title: L("更新前冲突雷达", "Pre-Update Conflict Radar"),
                    desc: L("更新前先扫描远程改动、标红预计冲突并预览「本地 vs HEAD」Diff，支持一键「仅拉取安全项」。",
                            "Scan incoming changes before pulling, preview Local vs. HEAD diffs, and pull safe items only.")
                )
                featureCard(
                    icon: "checkmark.shield.fill",
                    color: .green,
                    title: L("提交前防呆安检", "Pre-Commit Guard"),
                    desc: L("提交前毫秒级拦截冲突标记残留、密钥/私有配置、超大文件与调试语句，支持一键跳过风险项。",
                            "Catch stray conflict markers, secrets, huge files & debug logs before committing.")
                )
                featureCard(
                    icon: "flame.fill",
                    color: .pink,
                    title: L("逐行追溯 + 热力图 (Blame)", "Annotate / Blame + Heatmap"),
                    desc: L("变更、日志、仓库浏览器（免检出）均可追溯每行原作者，冷暖热力图着色并支持一键回溯 rN-1。",
                            "Trace every line's author with a recency heatmap and one-click step back to rN-1.")
                )
                featureCard(
                    icon: "tag.fill",
                    color: .indigo,
                    title: L("多任务自定义分组", "Multi-Task Changelists"),
                    desc: L("并行开发多个需求时按任务建分组，一键「仅勾本组」分开提交，100% 互通原生 svn changelist。",
                            "Split concurrent tasks into collapsible groups with one-click \"Only\" commits, 100% IDEA/CLI compatible.")
                )
                featureCard(
                    icon: "shippingbox.fill",
                    color: .blue,
                    title: L("一键导出增量变更包", "Incremental Patch Export"),
                    desc: L("在日志多选提交或版本区间，按原目录结构导出修改文件，附 CHANGELOG.txt 与 .zip 上线交付。",
                            "Export changed files from selected revisions preserving folder layout, CHANGELOG.txt & .zip.")
                )
                featureCard(
                    icon: "globe",
                    color: .teal,
                    title: L("仓库浏览器 & 跨分支对比", "Repo Browser & Compare"),
                    desc: L("免检出浏览远程目录、自定义收藏别名、中文 URL 自动解码、跨分支对比并直接导出差异包。",
                            "Browse remotely with custom aliases & UTF-8 URL decoding, compare branches, and export diffs.")
                )
            }
        }
    }

    // Step 6: 免弹窗本机签名 + 随时求助
    private var stepFinishAndTips: some View {
        VStack(alignment: .leading, spacing: 16) {
            GuideStepHero(
                icon: "checkmark.seal.fill",
                color: .green,
                title: L("准备就绪！最后两个省心小技巧", "You're All Set! Two Final Pro Tips"),
                subtitle: L("以后遇到任何不懂的 SVN 概念（比如 Switch、Relocate、锁管理、Cleanup），随时都能直接翻软件里的帮助手册。",
                            "Whenever you run into an unfamiliar SVN term (Switch, Relocate, Locks, Cleanup), the built-in Help Center is one click away.")
            )

            // 本机签名状态卡
            HStack(spacing: 12) {
                Image(systemName: signStatus?.hasStableSignature == true ? "checkmark.shield.fill" : "key.fill")
                    .font(.title2)
                    .foregroundStyle(signStatus?.hasStableSignature == true ? .green : .orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text(signStatus?.hasStableSignature == true
                         ? L("已配置本机固定代码签名，钥匙串无需反复授权", "Local Code Signing Active — Smooth Keychain Access")
                         : L("推荐：在设置中「一键配置本机签名」告别钥匙串弹窗", "Recommended: Enable One-Click Local Signing"))
                        .font(.callout.weight(.semibold))
                    Text(signStatus?.hasStableSignature == true
                         ? L("后续升级新版本时，首页顶部会自动提示一键沿用本机证书重签，无缝保留钥匙串密码。",
                             "When upgrading to newer versions, a top banner will offer one-click re-signing with your local certificate.")
                         : L("打开「设置 (⌘,) → 账号与凭据」点一次「一键配置本机签名…」，无需 Xcode 或命令行，彻底消除免开发者证书版反复弹钥匙串密码框。",
                             "Open Settings (⌘,) → Credentials → \"Set Up Local Signing…\" once (no Xcode needed) to stop repeated macOS Keychain prompts."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if signStatus?.hasStableSignature != true {
                    SettingsLink {
                        Text(L("去设置", "Settings"))
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }
            }
            .padding(12)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

            // 哪里找帮助文档与指引
            VStack(alignment: .leading, spacing: 8) {
                Text(L("随时呼出帮助与操作指引", "How to Reopen Help & This Guide"))
                    .font(.callout.weight(.semibold))
                HStack(spacing: 12) {
                    Label(L("顶部菜单栏「帮助」→ 帮助文档 (⌘?)", "Menu Bar \"Help\" → Help Center (⌘?)"), systemImage: "book")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Label(L("顶部菜单栏「帮助」→ 新手操作指引…", "Menu Bar \"Help\" → Interactive Guide…"), systemImage: "hand.wave")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(Color.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))

            HStack {
                Button {
                    model.hasCompletedOnboarding = true
                    dismiss()
                    openWindow(id: "help")
                } label: {
                    Label(L("打开完整帮助文档（含 SVN 概念详解与速查表）", "Open Full Help Center (SVN Concepts & Cheat Sheet)"), systemImage: "book.fill")
                }
                .buttonStyle(.bordered)
                Spacer()
            }
        }
    }

    // MARK: - 辅助组件

    private func envPill(ok: Bool, title: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(ok ? Color.green : Color.orange).frame(width: 7, height: 7)
            Text(title).font(.caption).foregroundStyle(.primary)
        }
    }

    private func badgeExplainRow(kind: StatusKind, desc: String) -> some View {
        HStack(spacing: 8) {
            StatusBadge(kind: kind, compact: true)
                .font(.body)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StatusBadge.color(kind))
                Text(desc)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(8)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }

    private func numberedStep(_ num: String, _ title: String, _ desc: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(num)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.accentColor, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.callout.weight(.semibold))
                Text(desc).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private func featureCard(icon: String, color: Color, title: String, desc: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.callout.weight(.semibold))
                .foregroundStyle(color)
            Text(desc)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.16)))
    }
}

private struct GuideStepHero: View {
    let icon: String
    let color: Color
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(color.opacity(0.16))
                    .frame(width: 46, height: 46)
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.weight(.bold))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct GuideMiniCard: View {
    let step: String
    let icon: String
    let color: Color
    let title: String
    let bodyText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(color)
                Spacer()
                Text("#\(step)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(color)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(color.opacity(0.14), in: Capsule())
            }
            Text(title).font(.callout.weight(.semibold))
            Text(bodyText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct GuideCallout: View {
    let icon: String
    let color: Color
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .font(.callout)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.callout.weight(.semibold))
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.22)))
    }
}
