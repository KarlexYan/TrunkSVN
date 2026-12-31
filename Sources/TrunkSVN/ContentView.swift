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
            Image(systemName: "shippingbox.and.arrow.backward.fill")
                .font(.system(size: 52))
                .foregroundStyle(Color.accentColor)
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
