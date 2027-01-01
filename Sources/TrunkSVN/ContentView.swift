import AppKit
import SVNKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(WorkspaceMonitor.self) private var monitor
    @Environment(OperationController.self) private var ops
    @Environment(\.openWindow) private var openWindow
    @State private var showCheckout = false
    @State private var showOnboarding = false
    @State private var dropTargeted = false
    @State private var svnVersionText: String?
    @State private var finderEnabled = false
    @State private var showUpgradeResignBanner = false
    @State private var resigningUpgrade = false
    @State private var resignBannerError: String?
    private let updater = UpdateManager.shared

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .onAppear {
            WindowRouter.shared.openMain = { openWindow(id: "main") }
            WindowRouter.shared.openHelp = { openWindow(id: "help") }
            FinderBridge.shared.openLogHandler = { target in openWindow(value: target) }
            FinderBridge.shared.openCheckoutHandler = { showCheckout = true }
            refreshEnvironmentStatus()
            Task {
                let s = await LocalCodeSigner.inspect()
                if s.needsUpgradeResign && s.isBundleWritable {
                    showUpgradeResignBanner = true
                }
            }
            updater.checkInBackgroundIfDue()
            if !model.hasCompletedOnboarding {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    if !model.hasCompletedOnboarding {
                        showOnboarding = true
                    }
                }
            }
        }
        .sheet(isPresented: $showCheckout) {
            CheckoutSheet()
        }
        .sheet(isPresented: Bindable(updater).showUpdateSheet) {
            UpdateAvailableSheet()
        }
        .sheet(isPresented: $showOnboarding, onDismiss: {
            model.hasCompletedOnboarding = true
        }) {
            OnboardingGuideView(
                onCheckout: {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                        showCheckout = true
                    }
                },
                onAddWorkingCopy: {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                        addLocalWorkingCopy()
                    }
                }
            )
            .environment(model)
        }
        .onReceive(NotificationCenter.default.publisher(for: .svnOpenCheckout)) { _ in
            showCheckout = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .svnAddWorkingCopy)) { _ in
            addLocalWorkingCopy()
        }
        .onReceive(NotificationCenter.default.publisher(for: .svnOpenRepoBrowser)) { _ in
            model.selection = .repoBrowser(nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: .svnOpenOnboarding)) { _ in
            showOnboarding = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await monitor.refreshLocalIfStale(minInterval: 8.0) }
        }
    }

    // MARK: - 侧边栏（直接以 List 为根视图，原生贴合 macOS 26/27 悬浮液态玻璃侧边栏，彻底消除双竖线和裁切）

    private var sidebar: some View {
        List(selection: Bindable(model).selection) {
            Section(L("本地工作副本", "Working Copies")) {
                ForEach(model.workingCopies) { ref in
                    SidebarWCRow(
                        ref: ref,
                        summary: monitor.summaries[ref.id],
                        isLiteMode: model.isLiteMode
                    ) {
                        model.selection = .workingCopy(ref.id)
                        if !model.isLiteMode {
                            model.pendingConflictRadarWCID = ref.id
                        }
                    }
                    .tag(SidebarItem.workingCopy(ref.id))
                    .contextMenu { wcMenu(ref) }
                }
                if model.workingCopies.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("暂无工作副本", "No working copies"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text(L("拖入 SVN 文件夹，或点下方按钮添加", "Drop an SVN folder or use the dock below"))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section(L("远程仓库", "Repositories")) {
                Label(L("仓库浏览器", "Repo Browser"), systemImage: "globe")
                    .tag(SidebarItem.repoBrowser(nil))

                ForEach(model.repoURLs, id: \.self) { url in
                    let displayName = model.repoDisplayName(for: url)
                    let decodedURL = url.removingPercentEncoding ?? url
                    Label(displayName, systemImage: "star.fill")
                        .help(decodedURL)
                        .tag(SidebarItem.repoBrowser(url))
                        .contextMenu {
                            Button(L("打开浏览", "Browse")) { model.selection = .repoBrowser(url) }
                            Button(L("修改别名…", "Rename Alias…")) {
                                guard let alias = AuthPrompter.input(
                                    L("修改收藏别名", "Rename Bookmark"),
                                    detail: L("为 \(decodedURL) 设置显示名称（留空则恢复为默认目录名「\(url.lastURLComponent)」）：",
                                              "Set a custom label for \(decodedURL) (leave empty to reset to \"\(url.lastURLComponent)\"):"),
                                    defaultValue: displayName,
                                    ok: L("保存", "Save")
                                ) else { return }
                                model.setRepoAlias(alias, for: url)
                            }
                            Divider()
                            Button(L("显示日志", "Show Log")) {
                                openWindow(value: LogTarget(target: url, title: displayName, wcPath: nil))
                            }
                            if !model.isLiteMode {
                                Button(L("对比分支/版本…", "Compare Branches/Revisions…")) {
                                    openWindow(value: RemoteCompareTarget(oldURL: url, oldRev: "HEAD", newURL: url, newRev: "HEAD"))
                                }
                            }
                            Button(L("复制 URL", "Copy URL")) { Shell.copy(decodedURL) }
                            Divider()
                            Button(L("取消收藏", "Remove Bookmark"), role: .destructive) {
                                model.removeRepoBookmark(url)
                            }
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            sidebarBottomDock
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(8)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .navigationSplitViewColumnWidth(min: 232, ideal: 256, max: 320)
    }

    /// 居中对称的悬浮液态玻璃底栏：5 个等宽图标按钮，在任何宽度和三语下都绝不裁切、绝对对称
    private var sidebarBottomDock: some View {
        HStack(spacing: 0) {
            SidebarDockIconButton(
                systemImage: "folder.badge.plus",
                help: L("打开本地工作副本 (⌘O)", "Open Local Working Copy (⌘O)"),
                action: addLocalWorkingCopy
            )
            Spacer(minLength: 2)
            SidebarDockIconButton(
                systemImage: "square.and.arrow.down",
                help: L("检出仓库 (⌘N)", "Checkout Repository (⌘N)"),
                action: { showCheckout = true }
            )
            Spacer(minLength: 2)
            Button {
                Task { await monitor.checkAll(remote: !model.isLiteMode) }
            } label: {
                Group {
                    if monitor.checking {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13.5, weight: .medium))
                    }
                }
                .frame(width: 34, height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.isLiteMode
                  ? L("刷新所有工作副本本地状态", "Refresh local status for all working copies")
                  : L("检查所有工作副本远程更新", "Check all working copies for remote updates"))
            Spacer(minLength: 2)
            Menu {
                ForEach(AppTheme.allCases) { t in
                    Button {
                        model.theme = t
                    } label: {
                        HStack {
                            Label(t.displayName, systemImage: t.icon)
                            if model.theme == t { Image(systemName: "checkmark") }
                        }
                    }
                }
            } label: {
                Image(systemName: model.theme.icon)
                    .font(.system(size: 13.5, weight: .medium))
                    .frame(width: 34, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("外观主题：\(model.theme.displayName)", "Appearance: \(model.theme.displayName)"))
            Spacer(minLength: 2)
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 13.5, weight: .medium))
                    .frame(width: 34, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("设置 (⌘,)", "Settings (⌘,)"))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .liquidGlass(Capsule(), interactive: true)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }

    // MARK: - 主内容区

    @ViewBuilder
    private var detail: some View {
        VStack(spacing: 0) {
            if showUpgradeResignBanner {
                upgradeResignBanner
                Divider()
            }
            if updater.shouldShowBanner, let rel = updater.availableRelease {
                updateAvailableBanner(rel)
                Divider()
            }
            Group {
                switch model.selection {
                case .workingCopy(let id):
                    if let ref = model.workingCopy(id) {
                        WorkingCopyView(ref: ref)
                            .id(id)
                    } else {
                        welcomeView
                    }
                case .repoBrowser(let url):
                    RepoBrowserView(initialURL: url)
                case nil:
                    welcomeView
                }
            }
        }
    }

    private var upgradeResignBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("检测到已升级新版本，点此沿用本机证书重签即可无缝复用钥匙串密码",
                       "New version detected — re-sign with your local certificate to reuse Keychain credentials seamlessly"))
                    .font(.callout)
                if let err = resignBannerError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if resigningUpgrade {
                ProgressView().controlSize(.small)
            } else {
                Button(L("沿用签名并重启", "Re-sign & Relaunch")) {
                    resigningUpgrade = true
                    resignBannerError = nil
                    Task {
                        do {
                            try await LocalCodeSigner.setupAndSignCurrentApp()
                            LocalCodeSigner.relaunchCurrentApp()
                        } catch {
                            resigningUpgrade = false
                            resignBannerError = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Button(L("稍后", "Later")) { showUpgradeResignBanner = false }
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.orange.opacity(0.10))
    }

    private func updateAvailableBanner(_ release: GitHubReleaseInfo) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue)
            Text(L("发现 TrunkSVN 新版本 v\(release.version)（当前 v\(updater.currentVersion)）",
                   "TrunkSVN v\(release.version) is available (current: v\(updater.currentVersion))"))
                .font(.callout)
            Spacer()
            Button(L("查看更新…", "View Update…")) {
                updater.showUpdateSheet = true
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button(L("跳过此版本", "Skip")) {
                updater.skipAvailableRelease()
            }
            .controlSize(.small)
            Button(L("稍后", "Later")) {
                updater.bannerDismissed = true
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.blue.opacity(0.09))
    }

    // MARK: - 欢迎页（macOS 26/27 Liquid Glass 视觉层次）

    private var welcomeView: some View {
        ZStack {
            // 柔和的蓝→翡翠绿环境光晕，呼应 C2-C 图标色系，告别「纯灰太素」
            ambientBackdrop

            VStack(spacing: 28) {
                // Hero 区域
                VStack(spacing: 14) {
                    TrunkSVNLogo()
                        .frame(width: 96, height: 96)

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("TrunkSVN")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                        if let ver = appVersionString {
                            Text("v\(ver)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .liquidGlass(Capsule())
                        }
                    }

                    Text(L("轻量原生 macOS SVN 客户端",
                           "Lightweight native macOS SVN client"))
                        .font(.body)
                        .foregroundStyle(.secondary)
                }

                // 3 张对称液态玻璃操作卡片
                welcomeCards

                // 底部环境状态胶囊 + 拖放提示
                VStack(spacing: 12) {
                    statusPillBar
                    dropHintBar
                }
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 32)
            .frame(maxWidth: 780)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .navigationTitle("")
        .hideWindowToolbarBackground()
    }

    private var ambientBackdrop: some View {
        GeometryReader { geo in
            ZStack {
                RadialGradient(
                    colors: [
                        Color(red: 0.0, green: 0.48, blue: 1.0).opacity(0.14),
                        Color(red: 0.0, green: 0.48, blue: 1.0).opacity(0.0),
                    ],
                    center: UnitPoint(x: 0.36, y: 0.28),
                    startRadius: 10,
                    endRadius: min(geo.size.width, geo.size.height) * 0.56
                )
                RadialGradient(
                    colors: [
                        Color(red: 0.12, green: 0.78, blue: 0.62).opacity(0.13),
                        Color(red: 0.12, green: 0.78, blue: 0.62).opacity(0.0),
                    ],
                    center: UnitPoint(x: 0.66, y: 0.34),
                    startRadius: 10,
                    endRadius: min(geo.size.width, geo.size.height) * 0.52
                )
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private var welcomeCards: some View {
        let cards = HStack(spacing: 14) {
            WelcomeActionCard(
                icon: "square.and.arrow.down",
                accent: Color(red: 0.04, green: 0.50, blue: 1.0),
                title: L("检出仓库", "Checkout"),
                subtitle: L("从远程 SVN URL 拉取工作副本", "Clone a remote SVN repository"),
                shortcut: "⌘N",
                prominent: true,
                action: { showCheckout = true }
            )
            WelcomeActionCard(
                icon: "folder.badge.plus",
                accent: Color(red: 0.12, green: 0.76, blue: 0.56),
                title: L("打开本地副本", "Open Working Copy"),
                subtitle: L("直接接管已有的 .svn 目录", "Add an existing local .svn folder"),
                shortcut: "⌘O",
                prominent: false,
                action: addLocalWorkingCopy
            )
            WelcomeActionCard(
                icon: "globe",
                accent: Color(red: 0.35, green: 0.44, blue: 0.96),
                title: L("仓库浏览器", "Repo Browser"),
                subtitle: L("免检出浏览、建分支与对比差异", "Browse, branch & compare remotely"),
                shortcut: "⌘B",
                prominent: false,
                action: { model.selection = .repoBrowser(nil) }
            )
        }
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 14) { cards }
        } else {
            cards
        }
        #else
        cards
        #endif
    }

    private var statusPillBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Circle()
                    .fill(svnVersionText != nil ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(svnVersionText.map { "SVN \($0)" } ?? L("未检测到 svn", "svn not found"))
                    .font(.caption.weight(.medium))
            }

            Divider().frame(height: 12)

            Button {
                if !finderEnabled {
                    FinderBridge.enableExtension()
                    finderEnabled = FinderBridge.extensionStatus().enabled
                } else if let u = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences") {
                    NSWorkspace.shared.open(u)
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(finderEnabled ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(finderEnabled ? L("Finder 扩展已就绪", "Finder Extension Ready") : L("点击启用 Finder 扩展", "Enable Finder Extension"))
                        .font(.caption.weight(.medium))
                }
            }
            .buttonStyle(.plain)

            Divider().frame(height: 12)

            Button {
                showOnboarding = true
            } label: {
                Label(L("新手指引", "Quick Guide"), systemImage: "hand.wave")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)

            Divider().frame(height: 12)

            Button {
                openWindow(id: "help")
            } label: {
                Label(L("帮助文档", "Help"), systemImage: "book")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)

            Divider().frame(height: 12)

            SettingsLink {
                Label(L("外观与三语设置", "Appearance & Language"), systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .liquidGlass(Capsule())
    }

    private var dropHintBar: some View {
        HStack(spacing: 8) {
            Image(systemName: dropTargeted ? "arrow.down.doc.fill" : "hand.draw")
                .foregroundStyle(dropTargeted ? Color.accentColor : .secondary)
            Text(dropTargeted
                 ? L("松开鼠标以添加工作副本", "Drop folder to add working copy")
                 : L("支持直接将本地 SVN 文件夹拖入窗口或左侧边栏", "Drag and drop any local SVN folder onto this window or sidebar"))
                .font(.caption)
                .foregroundStyle(dropTargeted ? Color.accentColor : .secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    dropTargeted ? Color.accentColor : Color.secondary.opacity(0.28),
                    style: StrokeStyle(lineWidth: dropTargeted ? 1.5 : 1, dash: [5, 4])
                )
        )
        .animation(.easeOut(duration: 0.16), value: dropTargeted)
    }

    private var appVersionString: String? {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    private func refreshEnvironmentStatus() {
        Task {
            async let extStatus = Task.detached(priority: .utility) { FinderBridge.extensionStatus().enabled }.value
            async let ver = try? await model.client.version()
            finderEnabled = await extStatus
            svnVersionText = await ver
        }
    }

    @ViewBuilder
    private func wcMenu(_ ref: WorkingCopyRef) -> some View {
        if !model.isLiteMode {
            Button(L("更新前预览（冲突雷达）…", "Pre-Update Preview (Conflict Radar)…")) {
                model.selection = .workingCopy(ref.id)
                model.pendingConflictRadarWCID = ref.id
            }
        }
        Button(L("更新 (Update)", "Update")) {
            Task {
                await ops.perform(L("更新 \(ref.name)", "Update \(ref.name)")) { c, h, out in
                    let info = try await c.info(ref.path)
                    let r = try await c.update([ref.path], authURL: info.url, handle: h, onLine: out)
                    return r.map { L10n.t("已更新到 r\($0)", "Updated to r\($0)") }
                }
                await monitor.checkAll(remote: !model.isLiteMode)
            }
        }
        Button(L("显示日志（新窗口）", "Show Log (New Window)")) {
            openWindow(value: LogTarget(target: ref.path, title: ref.name, wcPath: ref.path))
        }
        Divider()
        Button(L("在 Finder 中显示", "Reveal in Finder")) { Shell.revealInFinder(ref.path) }
        Button(L("在终端中打开", "Open in Terminal")) { Shell.openInTerminal(ref.path) }
        Divider()
        Button(L("从列表移除（不删除本地文件）", "Remove from List (Keep Local Files)"), role: .destructive) {
            model.removeWorkingCopy(ref.id)
        }
    }

    private func addLocalWorkingCopy() {
        guard let dir = Shell.chooseFolder(title: L("选择本地 SVN 工作副本目录", "Choose Local SVN Working Copy"), canCreate: false) else { return }
        Task {
            await ops.quick { _ in
                _ = try await model.addWorkingCopy(path: dir)
            }
            await monitor.checkAll(remote: false)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    Task { @MainActor in
                        await ops.quick { _ in
                            _ = try await model.addWorkingCopy(path: url.path)
                        }
                        await monitor.checkAll(remote: false)
                    }
                }
            }
        }
        return handled
    }
}

// MARK: - 侧边栏辅助组件

private struct SidebarDockIconButton: View {
    let systemImage: String
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(hovered ? .primary : .secondary)
                .frame(width: 34, height: 28)
                .background(hovered ? Color.primary.opacity(0.08) : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
    }
}

private struct WelcomeActionCard: View {
    let icon: String
    let accent: Color
    let title: String
    let subtitle: String
    let shortcut: String
    let prominent: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(accent.opacity(prominent ? 0.22 : 0.16))
                            .frame(width: 38, height: 38)
                        Image(systemName: icon)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    Spacer()
                    Text(shortcut)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .liquidGlass(
            RoundedRectangle(cornerRadius: 18, style: .continuous),
            interactive: true,
            tint: prominent ? accent.opacity(0.14) : nil
        )
        .scaleEffect(hovered ? 1.018 : 1.0)
        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: hovered)
        .onHover { hovered = $0 }
    }
}

private struct SidebarWCRow: View {
    let ref: WorkingCopyRef
    let summary: RepoSummary?
    var isLiteMode: Bool = false
    var onOpenRadar: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .foregroundStyle(Color.accentColor)
            Text(ref.name)
                .lineLimit(1)
                .help(ref.path)
            Spacer()
            if let s = summary {
                if s.conflicts > 0 {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2).foregroundStyle(.orange)
                        .help(L("\(s.conflicts) 个冲突", "\(s.conflicts) conflict(s)"))
                }
                if !isLiteMode && s.incoming > 0 {
                    Button {
                        onOpenRadar?()
                    } label: {
                        Text("↓\(s.incoming)")
                            .font(.caption2).monospacedDigit()
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.blue.opacity(0.18), in: Capsule())
                            .foregroundStyle(.blue)
                    }
                    .buttonStyle(.plain)
                    .help(L("远程有 \(s.incoming) 项更新，点击打开冲突雷达预览", "\(s.incoming) incoming remote update(s) — click to open Conflict Radar"))
                }
                if s.localChanges > 0 {
                    Text("\(s.localChanges)")
                        .font(.caption2).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(.red.opacity(0.16), in: Capsule())
                        .foregroundStyle(.red)
                        .help(L("本地有 \(s.localChanges) 项改动", "\(s.localChanges) local change(s)"))
                }
            }
        }
    }
}

// MARK: - macOS 26/27 Liquid Glass 兼容修饰器（macOS 14-15 自动降级为原生材质）

extension View {
    @ViewBuilder
    func hideWindowToolbarBackground() -> some View {
        if #available(macOS 15.0, *) {
            self.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            self.toolbarBackground(.hidden, for: .windowToolbar)
        }
    }

    @ViewBuilder
    func liquidGlass<S: Shape>(_ shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(Self.makeGlass(interactive: interactive, tint: tint), in: shape)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.10), lineWidth: 1))
        }
        #else
        self
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.stroke(Color.primary.opacity(0.10), lineWidth: 1))
        #endif
    }

    #if compiler(>=6.2)
    @available(macOS 26.0, *)
    private static func makeGlass(interactive: Bool, tint: Color?) -> Glass {
        var g: Glass = .regular
        if let tint { g = g.tint(tint) }
        if interactive { g = g.interactive() }
        return g
    }
    #endif
}

extension Notification.Name {
    static let svnOpenCheckout = Notification.Name("svnOpenCheckout")
    static let svnAddWorkingCopy = Notification.Name("svnAddWorkingCopy")
    static let svnOpenRepoBrowser = Notification.Name("svnOpenRepoBrowser")
    static let svnOpenOnboarding = Notification.Name("svnOpenOnboarding")
}

/// 与 AppIcon（方案 C2-C）完全一致的矢量徽标，确保欢迎页与 Dock 图标视觉统一
struct TrunkSVNLogo: View {
    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            let radius = s * 0.225
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 1.0, green: 1.0, blue: 1.0),
                                Color(red: 0.968, green: 0.974, blue: 0.984),
                                Color(red: 0.928, green: 0.938, blue: 0.955),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .stroke(Color.black.opacity(0.08), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.18), radius: s * 0.08, y: s * 0.04)

                LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.0, green: 0.42, blue: 0.96), location: 0.0),
                        .init(color: Color(red: 0.05, green: 0.57, blue: 0.98), location: 0.46),
                        .init(color: Color(red: 0.12, green: 0.78, blue: 0.62), location: 1.0),
                    ],
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                )
                .mask {
                    Canvas { context, size in
                        let w = size.width
                        let xMid = w * 0.50
                        let dx = w * 0.188
                        let xL = xMid - dx, xR = xMid + dx
                        let yTop = w * 0.235
                        let yFork = w * 0.580
                        let yBot = w * 0.775
                        let stroke = w * 0.068
                        let outerR = w * 0.098
                        let innerR = w * 0.042

                        var tree = Path()
                        tree.move(to: CGPoint(x: xMid, y: yBot))
                        tree.addLine(to: CGPoint(x: xMid, y: yFork))
                        tree.move(to: CGPoint(x: xMid, y: yFork))
                        tree.addCurve(to: CGPoint(x: xL, y: yTop),
                                      control1: CGPoint(x: xMid, y: w * 0.42),
                                      control2: CGPoint(x: xL, y: w * 0.41))
                        tree.move(to: CGPoint(x: xMid, y: yFork))
                        tree.addCurve(to: CGPoint(x: xR, y: yTop),
                                      control1: CGPoint(x: xMid, y: w * 0.42),
                                      control2: CGPoint(x: xR, y: w * 0.41))
                        context.stroke(tree, with: .color(.black),
                                       style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))

                        let nodes = [CGPoint(x: xMid, y: yBot), CGPoint(x: xL, y: yTop), CGPoint(x: xR, y: yTop)]
                        for pt in nodes {
                            context.fill(Path(ellipseIn: CGRect(x: pt.x - outerR, y: pt.y - outerR, width: outerR * 2, height: outerR * 2)),
                                         with: .color(.black))
                        }
                        context.blendMode = .destinationOut
                        for pt in nodes {
                            context.fill(Path(ellipseIn: CGRect(x: pt.x - innerR, y: pt.y - innerR, width: innerR * 2, height: innerR * 2)),
                                         with: .color(.black))
                        }
                    }
                }
                .shadow(color: Color(red: 0, green: 0.33, blue: 0.80).opacity(0.15), radius: s * 0.03, y: s * 0.015)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
