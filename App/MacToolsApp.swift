import AppKit
import SwiftUI
import WidgetKit

@main
struct MacToolsApp {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            application.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let monitor = SystemMonitor()
    private let drive = DriveController()
    private var settingsWindow: NSWindow?
    private var openedURL = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitor.start()
        drive.start()
        installShortcuts()
        let event = NSAppleEventManager.shared().currentAppleEvent
        let reason = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        guard !openedURL, event?.eventID == kAEOpenApplication,
              reason != keyAELaunchedAsLogInItem, reason != keyAELaunchedAsServiceItem,
              event?.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem) == nil else { return }
        showSettings()
    }

    // An accessory app has no storyboard to install the standard editing shortcuts.
    private func installShortcuts() {
        let menu = NSMenu()
        let appMenu = NSMenu(title: "Miku Tools")
        appMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "退出 Miku Tools", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(withTitle: appMenu.title, action: nil, keyEquivalent: "").submenu = appMenu
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(withTitle: edit.title, action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = menu
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    private func showSettings() {
        drive.refresh()
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(drive: drive, monitor: monitor)))
            window.title = "Miku Tools 设置"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        settingsWindow = nil
    }

    func windowDidBecomeKey(_ notification: Notification) {
        drive.refresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
        WidgetCenter.shared.reloadTimelines(ofKind: SharedMonitorStore.widgetKind)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        openedURL = true
        for url in urls {
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  components.scheme == "mac-tools" else { continue }
            if components.host == "refresh-monitor" {
                monitor.requestWidgetRefresh()
                continue
            }
            let paths = (components.queryItems ?? []).filter { $0.name == "path" }
                .compactMap(\.value).filter { $0.hasPrefix("/") }
            guard !paths.isEmpty else { continue }
            if components.host == "open-vscode" {
                openInVSCode(paths: paths)
            } else if components.host == "open-iterm" {
                for path in paths { ITermLauncher.open(path: path) }
            }
        }
    }

    private func openInVSCode(paths: [String]) {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") else {
            showError("没有找到 vscode，请先安装。")
            return
        }
        let urls = paths.map { URL(fileURLWithPath: $0) }
        // Open the whole selection in one request, without the `code` CLI.
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error {
                DispatchQueue.main.async { self.showError("无法使用 vscode 打开：\(error.localizedDescription)") }
            }
        }
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Miku Tools"
        alert.informativeText = message
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
