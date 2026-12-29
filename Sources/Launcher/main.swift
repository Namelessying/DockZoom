import AppKit
import SwiftUI

final class LauncherAppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private let state = LauncherState()
    private var timeout: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        DockZoomIcon.install()
        NSApp.setActivationPolicy(.regular)
        state.toggle = { [weak self] in self?.post("togglePause") }
        state.open = { [weak self] in self?.openDashboard() }
        state.quit = { [weak self] in self?.post("quit") }
        state.uninstall = { [weak self] in self?.openApp("卸载 DockZoom", settings: false) }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == "com.dockzoom.app" else { return }
                self?.refresh()
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.dockzoom.status"),
                                                            object: nil, queue: .main) { [weak self] note in
            guard let self, let paused = note.userInfo?["paused"] as? Bool else { return }
            self.timeout?.cancel()
            self.state.mode = paused ? .paused : .running
            self.state.shortcut = note.userInfo?["shortcut"] as? String
            if let version = note.userInfo?["version"] as? String { self.state.version = version }
        }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 356, height: 284),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "DockZoom 开关"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: LauncherView(state: state))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        refresh()
    }

    func applicationDidBecomeActive(_ notification: Notification) { refresh() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private var running: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.dockzoom.app")
            .contains { $0.processIdentifier > 0 && !$0.isTerminated }
    }

    private func refresh() {
        timeout?.cancel()
        guard running else { state.mode = .stopped; return }
        post("requestStatus")
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.state.mode = self.running ? .unavailable : .stopped
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func post(_ action: String) {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.dockzoom." + action), object: nil, userInfo: nil, deliverImmediately: true
        )
    }

    private func openDashboard() {
        if running { post("openSettings") }
        else { openApp("DockZoom", settings: true) }
    }

    private func openApp(_ name: String, settings: Bool) {
        let url = URL(fileURLWithPath: "/Applications/\(name).app")
        let config = NSWorkspace.OpenConfiguration()
        if settings { config.arguments = ["--settings"] }
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error {
                    let alert = DockZoomIcon.alert()
                    alert.messageText = "无法打开 \(name)"
                    alert.informativeText = "请确认「应用程序」里已安装 \(name)。\n\(error.localizedDescription)"
                    alert.runModal()
                }
                self?.refresh()
            }
        }
    }
}

let app = NSApplication.shared
let delegate = LauncherAppDelegate()
app.delegate = delegate
app.run()
