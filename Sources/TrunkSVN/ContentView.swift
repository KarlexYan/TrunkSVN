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
    @State private var dropTargeted = false

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .onAppear {
            WindowRouter.shared.openMain = { openWindow(id: "main") }
            FinderBridge.shared.openLogHandler = { target in openWindow(value: target) }
            FinderBridge.shared.openCheckoutHandler = { showCheckout = true }
        }
        .sheet(isPresented: $showCheckout) {
            CheckoutSheet()
        }
        .onReceive(NotificationCenter.default.publisher(for: .svnOpenCheckout)) { _ in
            showCheckout = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .svnAddWorkingCopy)) { _ in
            addLocalWorkingCopy()
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: Bindable(model).selection) {
                Section(L("本地工作副本", "Working Copies")) {
                    ForEach(model.workingCopies) { ref in
                        SidebarWCRow(ref: ref, summary: monitor.summaries[ref.id])
                            .tag(SidebarItem.workingCopy(ref.id))
                            .contextMenu { wcMenu(ref) }
                    }
                    if model.workingCopies.isEmpty {
                        Text(L("拖入 SVN 文件夹，或点击下方添加", "Drop an SVN folder here or click below"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section(L("远程仓库", "Repositories")) {
                    Label(L("仓库浏览器", "Repo Browser"), systemImage: "globe")
                        .tag(SidebarItem.repoBrowser(nil))

                    ForEach(model.repoURLs, id: \.self) { url in
                        Label(url.lastURLComponent, systemImage: "star.fill")
                            .help(url)
                            .tag(SidebarItem.repoBrowser(url))
                            .contextMenu {
                                Button(L("打开浏览", "Browse")) { model.selection = .repoBrowser(url) }
                                Button(L("显示日志", "Show Log")) {
                                    openWindow(value: LogTarget(target: url, title: url.lastURLComponent, wcPath: nil))
                                }
                                Button(L("对比分支/版本…", "Compare Branches/Revisions…")) {
                                    openWindow(value: RemoteCompareTarget(oldURL: url, oldRev: "HEAD", newURL: url, newRev: "HEAD"))
                                }
                                Button(L("复制 URL", "Copy URL")) { Shell.copy(url) }
                                Divider()
                                Button(L("取消收藏", "Remove Bookmark"), role: .destructive) {
                                    model.repoURLs.removeAll { $0 == url }
                                }
                            }
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                        .padding(6)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                handleDrop(providers)
            }

            Divider()

            HStack(spacing: 8) {
                Button { addLocalWorkingCopy() } label: {
                    Label(L("打开", "Open"), systemImage: "folder.badge.plus")
                }
                .help(L("添加已有的本地 SVN 工作副本 (⌘O)", "Open existing local SVN working copy (⌘O)"))

                Button { showCheckout = true } label: {
                    Label(L("检出", "Checkout"), systemImage: "square.and.arrow.down")
                }
                .help(L("从远程仓库 Checkout (⌘N)", "Checkout from remote repository (⌘N)"))

                Spacer()

                Button {
                    Task { await monitor.checkAll(remote: true) }
                } label: {
                    if monitor.checking {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .help(L("检查所有工作副本远程更新", "Check all working copies for remote updates"))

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
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("外观主题：\(model.theme.displayName)", "Appearance: \(model.theme.displayName)"))

                SettingsLink {
                    Image(systemName: "gearshape")
                }
                .help(L("设置 (⌘,)", "Settings (⌘,)"))
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .navigationSplitViewColumnWidth(min: 210, ideal: 245, max: 320)
    }

    @ViewBuilder
    private var detail: some View {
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

    private var welcomeView: some View {
        VStack(spacing: 16) {
            TrunkSVNLogo()
                .frame(width: 96, height: 96)
            Text("TrunkSVN").font(.largeTitle).bold()
            Text(L("轻量原生 macOS SVN 客户端 · 参考 TortoiseSVN 工作流", "Lightweight native macOS SVN client inspired by TortoiseSVN"))
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button { showCheckout = true } label: {
                    Label(L("检出仓库 (Checkout)", "Checkout Repository"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)

                Button { addLocalWorkingCopy() } label: {
                    Label(L("打开本地工作副本", "Open Working Copy"), systemImage: "folder.badge.plus")
                }

                Button { model.selection = .repoBrowser(nil) } label: {
                    Label(L("仓库浏览器", "Repo Browser"), systemImage: "globe")
                }
            }
            .controlSize(.large)

            Text(L("提示：可以直接把本地 SVN 文件夹拖到左侧边栏添加。", "Tip: Drag and drop local SVN folders directly into the sidebar."))
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func wcMenu(_ ref: WorkingCopyRef) -> some View {
        Button(L("更新 (Update)", "Update")) {
            Task {
                await ops.perform(L("更新 \(ref.name)", "Update \(ref.name)")) { c, h, out in
                    let info = try await c.info(ref.path)
                    let r = try await c.update([ref.path], authURL: info.url, handle: h, onLine: out)
                    return r.map { L10n.t("已更新到 r\($0)", "Updated to r\($0)") }
                }
                await monitor.checkAll(remote: true)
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

private struct SidebarWCRow: View {
    let ref: WorkingCopyRef
    let summary: RepoSummary?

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
                if s.incoming > 0 {
                    Text("↓\(s.incoming)")
                        .font(.caption2).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(.blue.opacity(0.18), in: Capsule())
                        .foregroundStyle(.blue)
                        .help(L("远程有 \(s.incoming) 项更新", "\(s.incoming) incoming remote update(s)"))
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

extension Notification.Name {
    static let svnOpenCheckout = Notification.Name("svnOpenCheckout")
    static let svnAddWorkingCopy = Notification.Name("svnAddWorkingCopy")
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
                        // SwiftUI 坐标系 Y 向下：对应 CoreGraphics yTop=0.715 -> 0.235, yBot=0.275 -> 0.775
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
