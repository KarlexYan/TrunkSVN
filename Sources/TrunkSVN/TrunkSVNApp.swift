import AppKit
import SVNKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Task { @MainActor in
            WorkspaceMonitor.shared.start()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            sender.windows.first?.makeKeyAndOrderFront(nil)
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
        WindowGroup("TrunkSVN", id: "main") {
            ContentView()
                .environment(model)
                .environment(monitor)
                .operationChrome(ops)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L("检出仓库 (Checkout)…", "Checkout Repository…")) {
                    NotificationCenter.default.post(name: .svnOpenCheckout, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button(L("打开本地工作副本…", "Open Working Copy…")) {
                    NotificationCenter.default.post(name: .svnAddWorkingCopy, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)
            }
        }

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

        MenuBarExtra {
            MenuBarView()
                .environment(model)
                .environment(monitor)
        } label: {
            let incoming = monitor.totalIncoming
            let conflicts = monitor.totalConflicts
            HStack(spacing: 3) {
                Image(systemName: conflicts > 0 ? "exclamationmark.triangle.fill" : (incoming > 0 ? "arrow.down.circle.fill" : "shippingbox"))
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
