import AppKit
import SVNKit
import SwiftUI

/// 统一管理主窗口唤起：避免配合 MenuBarExtra 使用时，点红叉关闭主窗口后点 Dock 图标无法重新打开
@MainActor
final class WindowRouter {
    static let shared = WindowRouter()
    var openMain: (() -> Void)?
    var openHelp: (() -> Void)?

    func showHelpWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { Self.isHelpWindow($0) && ($0.isVisible || $0.isMiniaturized) }) {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
            return
        }
        openHelp?()
    }

    static func isHelpWindow(_ w: NSWindow) -> Bool {
        guard let id = w.identifier?.rawValue else { return false }
        return id == "help" || id.hasPrefix("help-")
    }

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { Self.isMainWindow($0) && ($0.isVisible || $0.isMiniaturized) }) {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
            return
        }
        openMain?()
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            if let w = NSApp.windows.first(where: { Self.isMainWindow($0) }) {
                if w.isMiniaturized { w.deminiaturize(nil) }
                w.makeKeyAndOrderFront(nil)
            }
        }
    }

    static func isMainWindow(_ w: NSWindow) -> Bool {
        guard let id = w.identifier?.rawValue else { return false }
        return id == "main" || id.hasPrefix("main-")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var mainOps: OperationController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        Task { @MainActor in
            AppModel.shared.theme.apply()
            WorkspaceMonitor.shared.start()
            FinderBridge.shared.start()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            let ops = mainOps ?? OperationController()
            for url in urls {
                FinderBridge.shared.handleURL(url, ops: ops)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let hasVisibleAppWindow = sender.windows.contains { w in
            guard w.isVisible, w.canBecomeMain else { return false }
            let cls = String(describing: type(of: w))
            return !cls.contains("StatusBar") && !cls.contains("MenuBarExtra")
        }
        if !flag || !hasVisibleAppWindow {
            Task { @MainActor in WindowRouter.shared.showMainWindow() }
            return false
        }
        return true
    }
}

@main
struct TrunkSVNApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared
    @State private var monitor = WorkspaceMonitor.shared
    @State private var ops = OperationController()

    var body: some Scene {
        Window("TrunkSVN", id: "main") {
            ContentView()
                .environment(model)
                .environment(monitor)
                .operationChrome(ops)
                .frame(minWidth: 960, minHeight: 620)
                .onAppear { delegate.mainOps = ops }
        }
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(L("检查更新…", "Check for Updates…")) {
                    Task { await UpdateManager.shared.checkNow(interactive: true) }
                }
                Divider()
                Button(model.isLiteMode
                       ? L("切换为完整模式", "Switch to Full Mode")
                       : L("切换为精简模式（IDEA 伴侣）", "Switch to Lite Mode (IDE Companion)")) {
                    model.interfaceMode = model.isLiteMode ? .full : .lite
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .newItem) {
                Button(L("显示主窗口", "Show Main Window")) {
                    WindowRouter.shared.showMainWindow()
                }
                .keyboardShortcut("0", modifiers: .command)

                Divider()

                Button(L("检出仓库 (Checkout)…", "Checkout Repository…")) {
                    WindowRouter.shared.showMainWindow()
                    NotificationCenter.default.post(name: .svnOpenCheckout, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button(L("打开本地工作副本…", "Open Working Copy…")) {
                    WindowRouter.shared.showMainWindow()
                    NotificationCenter.default.post(name: .svnAddWorkingCopy, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)

                Button(L("仓库浏览器", "Repo Browser")) {
                    WindowRouter.shared.showMainWindow()
                    NotificationCenter.default.post(name: .svnOpenRepoBrowser, object: nil)
                }
                .keyboardShortcut("b", modifiers: .command)
            }

            CommandGroup(replacing: .help) {
                Button(L("TrunkSVN 帮助文档", "TrunkSVN Help Center")) {
                    WindowRouter.shared.showHelpWindow()
                }
                .keyboardShortcut("?", modifiers: .command)

                Button(L("新手操作指引…", "Interactive Onboarding Guide…")) {
                    WindowRouter.shared.showMainWindow()
                    NotificationCenter.default.post(name: .svnOpenOnboarding, object: nil)
                }

                Divider()

                Button(L("检查更新…", "Check for Updates…")) {
                    Task { await UpdateManager.shared.checkNow(interactive: true) }
                }

                Button(L("访问 GitHub 项目主页…", "Visit GitHub Repository…")) {
                    if let u = URL(string: "https://github.com/KarlexYan/TrunkSVN") {
                        NSWorkspace.shared.open(u)
                    }
                }
            }
        }

        Window(L("TrunkSVN 帮助文档", "TrunkSVN Help Center"), id: "help") {
            HelpView()
                .environment(model)
                .frame(minWidth: 780, minHeight: 540)
        }
        .defaultSize(width: 960, height: 660)

        WindowGroup(L("日志", "Log"), for: LogTarget.self) { $target in
            if let target {
                LogWindowView(target: target)
                    .environment(model)
            }
        }
        .defaultSize(width: 980, height: 640)

        WindowGroup(L("分支 / 版本差异对比", "Compare Branches / Revisions"), for: RemoteCompareTarget.self) { $target in
            if let target {
                RemoteCompareWindowView(target: target)
                    .environment(model)
            }
        }
        .defaultSize(width: 1020, height: 660)

        WindowGroup(L("代码追溯 (Blame / Annotate)", "Annotate / Blame"), for: BlameTarget.self) { $target in
            if let target {
                BlameWindowView(target: target)
                    .environment(model)
            }
        }
        .defaultSize(width: 1100, height: 700)

        MenuBarExtra(isInserted: Bindable(model).effectiveShowMenuBarIcon) {
            MenuBarView()
                .environment(model)
                .environment(monitor)
        } label: {
            let incoming = monitor.totalIncoming
            let conflicts = monitor.totalConflicts
            HStack(spacing: 3) {
                Image(systemName: conflicts > 0 ? "exclamationmark.triangle.fill" : (incoming > 0 ? "arrow.down.circle.fill" : "arrow.triangle.branch"))
                if incoming > 0 {
                    Text("\(incoming)")
                }
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
                .environment(monitor)
        }
    }
}
