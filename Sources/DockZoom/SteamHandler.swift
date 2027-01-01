//
//  SteamHandler.swift
//  DockZoom
//
//  Steam 的 Dock 图标属于主程序，前台进程和持有窗口的辅助进程可以不同。
//  合并判断前台状态，窗口操作仍然指向持有窗口的进程。
//

import Cocoa

enum SteamHandler {
    static let mainBundleID = "com.valvesoftware.steam"
    static let helperBundleID = "com.valvesoftware.steam.helper"

    static func handles(_ bundleID: String?) -> Bool {
        bundleID == mainBundleID || bundleID == helperBundleID
    }

    static func settingsBundleID(for bundleID: String?) -> String? {
        handles(bundleID) ? mainBundleID : bundleID
    }

    static func rank(visible: Int, active: Bool, recent: Bool, regular: Bool, lastOwner: Bool = false) -> Int {
        (visible > 0 ? 16 : 0) + (recent ? 8 : 0) + (lastOwner ? 4 : 0) + (active ? 2 : 0) + (regular ? 1 : 0)
    }

    static func windowOwner(in apps: [NSRunningApplication]) -> NSRunningApplication? {
        let candidates = apps.filter { handles($0.bundleIdentifier) && !$0.isTerminated && $0.processIdentifier > 0 }
        let lastOwner = WindowStateTracker.shared.lastVisibleSteamPID
        return candidates.map { app in
            let score = rank(visible: WindowStateTracker.shared.cgVisibleCount(for: app.processIdentifier),
                             active: app.isActive, recent: WindowManager.shared.wasRecentlyMinimized(app),
                             regular: app.activationPolicy == .regular, lastOwner: app.processIdentifier == lastOwner)
            return (app, score)
        }.max { $0.1 < $1.1 }?.0
    }

    static func resolvedAction(_ action: DockQuickAction, ownerActive: Bool, ownerHidden: Bool,
                               frontmostBundleID: String?) -> DockQuickAction {
        guard action == .minimize || action == .activate else { return action }
        if ownerHidden { return .unhideActivate }
        // The host can be frontmost while an inactive helper owns the AX windows.
        // Recheck at execution time in case focus changed after the Dock click.
        let active = frontmostBundleID.map { handles($0) } ?? ownerActive
        return active ? .minimize : .activate
    }

    static func decide(app: NSRunningApplication, action: DockQuickAction) {
        guard !app.isTerminated else { return }
        let resolved = resolvedAction(action, ownerActive: app.isActive, ownerHidden: app.isHidden,
                                      frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        switch resolved {
        case .minimize:
            let windows = WindowThumbnailService.shared.windows(for: app)
            let visible = WindowThumbnailService.shared.visibleStandardWindows(windows)
            if !visible.isEmpty {
                WindowManager.shared.minimize(windows: visible, app: app)
            } else if !WindowThumbnailService.shared.minimizedWindows(windows).isEmpty {
                WindowManager.shared.restoreAll(windows: windows, app: app)
            } else if app.isActive {
                WindowManager.shared.fallbackMinimize(app: app)
            } else {
                activate(app)
            }

        case .restore:
            WindowManager.shared.restoreAll(
                windows: WindowThumbnailService.shared.windows(for: app),
                app: app
            )

        case .unhideActivate:
            let windows = WindowThumbnailService.shared.windows(for: app)
            if !WindowThumbnailService.shared.minimizedWindows(windows).isEmpty {
                WindowManager.shared.restoreAll(windows: windows, app: app)
                return
            }
            activate(app)

        case .activate:
            activate(app)

        case .none:
            break
        }
    }

    private static func activate(_ app: NSRunningApplication) {
        if app.isHidden {
            app.unhide()
        }
        if app.activate(options: [.activateAllWindows]) {
            WindowStateTracker.shared.refreshNow(for: app)
            return
        }

        // Helper 偶尔拒绝直接 activate；改由主 .app 交给 LaunchServices 唤起。
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: mainBundleID) else {
            DebugLogger.shared.log("Steam 激活失败：找不到主应用")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error {
                DebugLogger.shared.log("Steam 激活失败：\(error.localizedDescription)")
            }
        }
    }
}
