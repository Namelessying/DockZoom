//
//  WindowManager.swift
//  DockZoom
//
//  核心窗口管理：点击 Dock 图标 → 最小化（AX，系统播放原生 genie 动画）/ 恢复切换。
//  降级链：kAXMinimized → kAXHidden → NSRunningApplication.hide() → 合成 ⌘M。
//  特殊应用：Finder（永不 hide、AppleScript 恢复）、微信（主窗口/文章窗口区分、辅助进程）。
//

import Cocoa
import ApplicationServices

/// kAXFullscreenAttribute 未在公开常量中导出（参考 DockDoor / alt-tab-macos）
let kAXFullscreenAttribute = "AXFullScreen"

final class WindowManager {
    static let shared = WindowManager()

    private let service = WindowThumbnailService.shared
    private let workQueue = DispatchQueue(label: "com.dockzoom.windows", qos: .userInteractive)
    private let transitionLock = NSLock()
    private var recentMinimizations: [pid_t: (at: TimeInterval, windows: [WindowThumbnailService.WindowInfo])] = [:]
    private let recentClickInterval: TimeInterval = 1.5
    private let rememberedWindowInterval: TimeInterval = 8.0

    // MARK: - 入口

    /// 点击 Dock 图标的总入口；返回 true 表示已接管（吞事件）
    @discardableResult
    func handleDockClick(
        app: NSRunningApplication,
        isWeChatHelper: Bool,
        quickAction: DockQuickAction? = nil
    ) -> Bool {
        guard let bundleID = app.bundleIdentifier else { return false }
        if SettingsManager.shared.shouldSkipDockHandling(
            bundleID: SteamHandler.settingsBundleID(for: bundleID)
        ) { return false }

        // 自身应用：直接最小化自己的窗口（注意 Bundle.main.bundleIdentifier 可能为 nil）
        if let ownID = Bundle.main.bundleIdentifier, bundleID == ownID {
            return handleSelfApp(app: app)
        }

        if isWeChatHelper {
            WeChatHandler.decideHelper(app: app)
            return true
        }
        if WeChatHandler.handles(bundleID) {
            if WeChatHandler.decide(app: app) { return true }
            // 快照与执行之间窗口可能已变化；事件已经被接管时至少复现系统激活语义。
            app.activate()
            return true
        }
        if FinderHandler.handles(bundleID) {
            if FinderHandler.decide(app: app) { return true }
            app.activate()
            return true
        }
        if SteamHandler.handles(bundleID) {
            SteamHandler.decide(
                app: app,
                action: quickAction ?? WindowStateTracker.shared.quickAction(for: app)
            )
            return true
        }
        return decideGeneric(app: app, quickAction: quickAction)
    }

    /// 快捷键唤出/隐藏（跳过黑名单；未运行则启动）
    func toggleViaHotkey(bundleID: String) {
        workQueue.async {
            guard let app = RunningAppsCache.runningTarget(for: bundleID) else {
                self.openApplication(bundleID: bundleID)
                return
            }
            if SteamHandler.handles(app.bundleIdentifier) {
                let action = WindowStateTracker.shared.quickAction(for: app)
                SteamHandler.decide(app: app, action: action == .none ? .unhideActivate : action)
                return
            }
            if app.isHidden {
                app.unhide()
                app.activate()
                WindowStateTracker.shared.refreshNow(for: app)
                return
            }
            let windows = self.service.windows(for: app)
            let visible = self.service.visibleStandardWindows(windows)
            if app.isActive && !visible.isEmpty && !self.wasRecentlyMinimized(app) {
                self.minimize(windows: visible, app: app)
            } else {
                self.restoreAll(windows: windows, app: app)
            }
        }
    }

    /// 后台队列执行入口（供 Handler 使用）
    func async(_ block: @escaping () -> Void) {
        workQueue.async(execute: block)
    }

    /// 预览条卡片点击：单窗口最小化/恢复切换（独立窗口控制）
    func toggleWindow(windowId: CGWindowID, app: NSRunningApplication, completion: @escaping () -> Void) {
        workQueue.async {
            defer {
                self.service.invalidateWindowCache()
                WindowStateTracker.shared.refreshAfterWindowTransition(for: app)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: completion)
            }
            guard !app.isTerminated, !SettingsManager.shared.paused,
                  let window = self.service.windows(for: app).first(where: { $0.windowId == windowId }) else { return }
            let restore = window.isMinimized || !SettingsManager.shared.enableIndependentWindowControl
            if window.isMinimized || !restore {
                let err = AXUIElementSetAttributeValue(window.axElement, kAXMinimizedAttribute as CFString,
                                                       restore ? kCFBooleanFalse : kCFBooleanTrue)
                guard err == .success else {
                    DebugLogger.shared.log("预览操作失败: windowId=\(windowId) (\(err))")
                    return
                }
            }
            if restore {
                if app.isHidden { app.unhide() }
                app.activate()
                _ = AXUIElementPerformAction(window.axElement, kAXRaiseAction as CFString)
            }
        }
    }

    /// 老板键：最小化所有应用窗口
    func minimizeAllWindows() {
        workQueue.async {
            let myPID = ProcessInfo.processInfo.processIdentifier
            for app in RunningAppsCache.shared.apps() where app.activationPolicy == .regular {
                if app.processIdentifier == myPID { continue }
                let windows = self.service.windows(for: app)
                let visible = self.service.visibleStandardWindows(windows)
                for w in visible {
                    _ = AXUIElementSetAttributeValue(w.axElement, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                }
            }
            DebugLogger.shared.log("老板键：已最小化所有窗口")
        }
    }

    // MARK: - 摇窗聚焦

    /// 摇窗聚焦快照（恢复用）
    private var shakeSnapshot: [(window: WindowThumbnailService.WindowInfo, app: NSRunningApplication)] = []

    /// Only restore successful minimizations from this gesture. Do not unhide apps
    /// the user hid afterwards or activate every app in an arbitrary order.
    func handleShake(shakenWindow: (pid: pid_t, windowId: CGWindowID)) {
        workQueue.async {
            guard !SettingsManager.shared.paused, SettingsManager.shared.shakeToFocusEnabled else { return }
            defer { self.service.invalidateWindowCache() }
            if !self.shakeSnapshot.isEmpty {
                var count = 0
                for item in self.shakeSnapshot where !item.app.isTerminated && !item.app.isHidden {
                    guard self.service.axGet(item.window.axElement, kAXMinimizedAttribute).1 as? Bool == true else { continue }
                    if AXUIElementSetAttributeValue(item.window.axElement, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success {
                        count += 1
                    }
                }
                self.shakeSnapshot.removeAll()
                DebugLogger.shared.log("摇窗聚焦：已恢复 \(count) 个窗口")
                return
            }
            for app in RunningAppsCache.shared.apps() where app.activationPolicy == .regular && !app.isHidden {
                let windows = self.service.windows(for: app)
                for window in self.service.visibleStandardWindows(windows) {
                    if app.processIdentifier == shakenWindow.pid && window.windowId == shakenWindow.windowId { continue }
                    if AXUIElementSetAttributeValue(window.axElement, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success {
                        self.shakeSnapshot.append((window: window, app: app))
                    }
                }
            }
            DebugLogger.shared.log("摇窗聚焦：已最小化 \(self.shakeSnapshot.count) 个其它窗口")
        }
    }

    // MARK: - 通用决策

    /// 注意：事件已被 DockEventMonitor 接管后才会走到这里（QuickAction != .none）。
    /// 这里的返回值仅用于日志/语义，事件消费已由调用方保证。
    @discardableResult
    private func decideGeneric(
        app: NSRunningApplication,
        quickAction: DockQuickAction?
    ) -> Bool {
        // 隐藏应用不做 AX 查询；Steam 等应用的 AX 服务不可用，查询只会增加延迟。
        let windows = app.isHidden ? [] : service.windows(for: app)
        let visible = service.visibleStandardWindows(windows)
        let minimized = service.minimizedWindows(windows)
        let cgVisibleCount = WindowStateTracker.shared.cgVisibleCount(for: app.processIdentifier)
        let action = DockDecision.executionAction(for: DockExecutionSnapshot(
            isActive: app.isActive,
            isHidden: app.isHidden,
            axVisibleCount: visible.count,
            axMinimizedCount: minimized.count,
            cgVisibleCount: cgVisibleCount
        ), recentlyMinimized: quickAction == .restore || wasRecentlyMinimized(app))
        DebugLogger.shared.log(
            "决策: \(app.localizedName ?? "?") isActive=\(app.isActive) hidden=\(app.isHidden) " +
            "AX窗口=\(windows.count) 可见=\(visible.count) 最小化=\(minimized.count) CG可见=\(cgVisibleCount) → \(action)"
        )

        // handleDockClick already runs on the window queue. Keep decision and AX
        // action together so that a subsequent click observes the completed state.
        switch action {
        case .unhideActivate:
            app.unhide()
            app.activate()
            WindowStateTracker.shared.refreshNow(for: app)
        case .minimize:
            minimize(windows: visible, app: app)
        case .restore:
            restoreAll(windows: windows, app: app)
        case .hideFallback:
            app.hide()
            WindowStateTracker.shared.refreshNow(for: app)
        case .activate:
            app.activate()
            WindowStateTracker.shared.refreshNow(for: app)
        }
        return true
    }

    // MARK: - 最小化 / 恢复

    /// 最小化（AX → 系统播放 genie/scale；全屏窗口先退全屏）
    func minimize(windows: [WindowThumbnailService.WindowInfo], app: NSRunningApplication, allowHideFallback: Bool = true) {
        // 全屏窗口：先退全屏，等动画结束后再最小化（否则请求被静默忽略）
        var hasFullscreen = false
        for w in windows {
            if service.axGet(w.axElement, kAXFullscreenAttribute).1 as? Bool == true {
                AXUIElementSetAttributeValue(w.axElement, kAXFullscreenAttribute as CFString, kCFBooleanFalse)
                hasFullscreen = true
            }
        }
        if hasFullscreen {
            Thread.sleep(forTimeInterval: 1.0)
        }

        var succeeded: [WindowThumbnailService.WindowInfo] = []
        for (index, w) in windows.enumerated() {
            let err = AXUIElementSetAttributeValue(w.axElement, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            if err == .success {
                succeeded.append(w)
            } else {
                DebugLogger.shared.log("AX 最小化失败: windowId=\(w.windowId) (\(err))")
            }
            // 给 Dock 的 genie/scale 动画留出启动间隔，避免多窗口连续请求互相打断。
            if err == .success && index < windows.count - 1 {
                Thread.sleep(forTimeInterval: 0.08)
            }
        }
        // Hiding an entire app after partial success strands the windows that
        // already minimized. Preserve them for the next click and leave failures visible.
        if allowHideFallback && DockDecision.canHideAfterFailure(bundleID: app.bundleIdentifier,
                                           attempted: windows.count, succeeded: succeeded.count) {
            fallbackMinimize(app: app)
        } else if !succeeded.isEmpty {
            rememberMinimized(succeeded, for: app)
        }
        DebugLogger.shared.log("最小化完成: \(app.localizedName ?? "?") 成功=\(succeeded.count)/\(windows.count)")
        // 等系统最小化动画结束后再采样，避免把过渡态写入快照。
        WindowThumbnailService.shared.invalidateWindowCache()
        WindowStateTracker.shared.refreshAfterWindowTransition(for: app)
    }

    /// 降级链：kAXHidden → hide() → 合成 ⌘M
    func fallbackMinimize(app: NSRunningApplication) {
        guard app.bundleIdentifier != "com.apple.finder", app.isActive else { return }
        defer {
            service.invalidateWindowCache()
            WindowStateTracker.shared.refreshAfterWindowTransition(for: app)
        }
        let appRef = AXUIElementCreateApplication(app.processIdentifier)
        let err = AXUIElementSetAttributeValue(appRef, kAXHiddenAttribute as CFString, kCFBooleanTrue)
        if err == .success {
            DebugLogger.shared.log("降级: kAXHidden 成功")
            return
        }
        if app.hide() {
            DebugLogger.shared.log("降级: NSRunningApplication.hide() 成功")
            return
        }
        // 合成 ⌘M 前确认目标应用仍是前台，避免误伤其它应用
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
            DebugLogger.shared.log("降级终止: 目标应用已不在前台，跳过 ⌘M")
            return
        }
        DebugLogger.shared.log("降级: 合成 ⌘M")
        synthesizeCommandM()
    }

    /// 恢复全部窗口：unhide + activate + 逐个反最小化 + raise
    func restoreAll(windows: [WindowThumbnailService.WindowInfo], app: NSRunningApplication) {
        if app.isHidden { app.unhide() }
        app.activate()

        let remembered = rememberedMinimizedWindows(for: app)
        let ids = DockDecision.restoreIDs(live: windows.map { ($0.windowId, $0.isMinimized && !$0.isFloating) },
                                         remembered: remembered.map(\.windowId))
        var candidates: [CGWindowID: WindowThumbnailService.WindowInfo] = [:]
        for w in remembered + windows { candidates[w.windowId] = w }
        let minimized = ids.compactMap { candidates[$0] }
        var failures: [WindowThumbnailService.WindowInfo] = []
        var restored = 0
        for (index, w) in minimized.enumerated() {
            let error = AXUIElementSetAttributeValue(w.axElement, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            if error == .success {
                restored += 1
                _ = AXUIElementPerformAction(w.axElement, kAXRaiseAction as CFString)
            } else {
                if error != .invalidUIElement { failures.append(w) }
                DebugLogger.shared.log("AX 恢复失败: windowId=\(w.windowId) (\(error))")
            }
            if index < minimized.count - 1 { Thread.sleep(forTimeInterval: 0.05) }
        }
        // Re-resolve transient failures by ID, never by index or matching title.
        // A closed window is not a candidate for another activate/raise.
        if !failures.isEmpty {
            Thread.sleep(forTimeInterval: 0.17)
            service.invalidateWindowCache()
            let current = service.windows(for: app)
            failures = failures.filter { failed in
                guard let live = current.first(where: { $0.windowId == failed.windowId }) else { return true }
                if live.isFloating { return false }
                if live.isMinimized {
                    guard AXUIElementSetAttributeValue(live.axElement, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success else { return true }
                    _ = AXUIElementPerformAction(live.axElement, kAXRaiseAction as CFString)
                }
                restored += 1
                return false
            }
        }
        retainRememberedMinimizations(failures.map(\.windowId), for: app)
        if !minimized.isEmpty {
            DebugLogger.shared.log("恢复完成: \(app.localizedName ?? "?") 成功=\(restored)/\(minimized.count)")
        }
        WindowThumbnailService.shared.invalidateWindowCache()
        WindowStateTracker.shared.refreshAfterWindowTransition(for: app)
    }

    /// 只在最近一次 AX 最小化成功后短暂覆盖可能滞后的 CG/AX 快照。
    func wasRecentlyMinimized(_ app: NSRunningApplication) -> Bool {
        let pid = app.processIdentifier
        guard pid > 0 else { return false }
        transitionLock.lock()
        defer { transitionLock.unlock() }
        guard let transition = recentMinimizations[pid] else { return false }
        return ProcessInfo.processInfo.systemUptime - transition.at <= recentClickInterval
    }

    private func rememberMinimized(
        _ windows: [WindowThumbnailService.WindowInfo],
        for app: NSRunningApplication
    ) {
        guard app.processIdentifier > 0, !windows.isEmpty else { return }
        let remembered = windows.map { window -> WindowThumbnailService.WindowInfo in
            var copy = window
            copy.isMinimized = true
            copy.isOnScreen = false
            return copy
        }
        transitionLock.lock()
        let oldestUseful = ProcessInfo.processInfo.systemUptime - rememberedWindowInterval
        recentMinimizations = recentMinimizations.filter { $0.value.at >= oldestUseful }
        recentMinimizations[app.processIdentifier] = (
            at: ProcessInfo.processInfo.systemUptime,
            windows: remembered
        )
        transitionLock.unlock()
    }

    fileprivate func rememberedMinimizedWindows(for app: NSRunningApplication) -> [WindowThumbnailService.WindowInfo] {
        transitionLock.lock()
        defer { transitionLock.unlock() }
        guard let transition = recentMinimizations[app.processIdentifier],
              ProcessInfo.processInfo.systemUptime - transition.at <= rememberedWindowInterval else {
            return []
        }
        return transition.windows
    }

    fileprivate func retainRememberedMinimizations(_ ids: [CGWindowID], for app: NSRunningApplication) {
        transitionLock.lock()
        defer { transitionLock.unlock() }
        let pid = app.processIdentifier
        guard let previous = recentMinimizations[pid] else { return }
        let retained = previous.windows.filter { ids.contains($0.windowId) }
        if retained.isEmpty {
            recentMinimizations.removeValue(forKey: pid)
        } else {
            recentMinimizations[pid] = (previous.at, retained)
        }
    }

    // MARK: - 自身应用

    private func handleSelfApp(app: NSRunningApplication) -> Bool {
        let windows = service.windows(for: app)
        let visible = service.visibleStandardWindows(windows)
        if !visible.isEmpty {
            // 自身窗口用 AppKit miniaturize（必须主线程），也走原生 genie
            DispatchQueue.main.async {
                for window in NSApp.windows where window.isVisible && !window.isMiniaturized {
                    window.miniaturize(nil)
                }
            }
            return true
        }
        return false
    }

    // MARK: - 工具

    private func openApplication(bundleID: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(
                at: url,
                configuration: NSWorkspace.OpenConfiguration()
            ) { _, error in
                if let error {
                    DebugLogger.shared.log("启动 \(bundleID) 失败: \(error.localizedDescription)")
                }
            }
        }
    }

    /// 合成 ⌘M（最后兜底，仍走系统最小化路径 → 保留 genie）
    func synthesizeCommandM() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let kVK_ANSI_M: CGKeyCode = 0x2E
        let down = CGEvent(keyboardEventSource: source, virtualKey: kVK_ANSI_M, keyDown: true)
        down?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        let up = CGEvent(keyboardEventSource: source, virtualKey: kVK_ANSI_M, keyDown: false)
        up?.flags = .maskCommand
        up?.post(tap: .cghidEventTap)
    }
}

// MARK: - Finder 特殊处理
//
// 不变量（来自 DockMinimize 的 FinderSpecialHandler 经验）：
//  I1. Finder 永不调 app.hide()/unhide()（桌面也是它的窗口，hide 会让桌面消失）
//  I2. Finder 多窗口反最小化在动画期间会冻结同进程 AX 写入 → 用 AppleScript 一次恢复
//  I3. Finder 不参与 reopenApplication（系统 reopen 会新开 Finder 窗口）

enum FinderHandler {
    static func handles(_ bundleID: String) -> Bool {
        bundleID == "com.apple.finder"
    }

    @discardableResult
    static func decide(app: NSRunningApplication) -> Bool {
        let service = WindowThumbnailService.shared
        let windows = service.windows(for: app)
        let visible = service.visibleStandardWindows(windows)
        let minimized = service.minimizedWindows(windows)

        if WindowManager.shared.wasRecentlyMinimized(app) && minimized.count < 2 {
            WindowManager.shared.restoreAll(windows: windows, app: app)
            return true
        }
        if app.isActive && !visible.isEmpty {
            WindowManager.shared.minimize(windows: visible, app: app)
            return true
        }
        if visible.isEmpty && !minimized.isEmpty {
            restoreAllFinder(minimized: minimized, app: app)
            return true
        }
        return false
    }

    static func restoreAllFinder(
        minimized: [WindowThumbnailService.WindowInfo],
        app: NSRunningApplication
    ) {
        defer { WindowManager.shared.retainRememberedMinimizations([], for: app) }
        // 单窗口：直接 AX 恢复（避免 AppleScript 首次授权弹窗卡顿）
        if minimized.count <= 1 {
            app.activate()
            for w in minimized.reversed() {
                _ = AXUIElementSetAttributeValue(w.axElement, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                _ = AXUIElementPerformAction(w.axElement, kAXRaiseAction as CFString)
            }
            WindowThumbnailService.shared.invalidateWindowCache()
            WindowStateTracker.shared.refreshAfterWindowTransition(for: app)
            return
        }
        // 多窗口：AppleScript 一次恢复全部（带超时防止授权弹窗阻塞挂死）
        let source = """
        tell application "Finder"
            with timeout of 4 seconds
                set collapsed of every window to false
            end timeout
        end tell
        """
        var errorDict: NSDictionary?
        let script = NSAppleScript(source: source)
        script?.executeAndReturnError(&errorDict)
        if errorDict == nil {
            app.activate()
            WindowThumbnailService.shared.invalidateWindowCache()
            WindowStateTracker.shared.refreshAfterWindowTransition(for: app)
            return
        }
        // 降级：AX 串行恢复
        app.activate()
        for w in minimized.reversed() {
            _ = AXUIElementSetAttributeValue(w.axElement, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            Thread.sleep(forTimeInterval: 0.12)
        }
        WindowThumbnailService.shared.invalidateWindowCache()
        WindowStateTracker.shared.refreshAfterWindowTransition(for: app)
    }
}

// MARK: - 微信特殊处理
//
// 经验（GetBackMyWindows + DockMinimize）：
//  W1. 微信有独立辅助进程 WeChatAppEx.app（文章/小程序窗口）
//  W2. 主聊天窗口标题为「微信/WeChat/Weixin」，文章/小程序窗口标题不同
//  W3. 手动 AX 恢复比 app.activate 更稳定（企业微信同理）
//  W4. 主窗口处于最小化动画时，保留最近一次成功操作的窗口，避免误收文章。

enum WeChatHandler {
    static let mainBundleID = "com.tencent.xinWeChat"

    static func handles(_ bundleID: String) -> Bool {
        bundleID == mainBundleID
    }

    static func isHelperURL(_ url: URL?) -> Bool {
        guard let url, url.isFileURL else { return false }
        return url.lastPathComponent == "WeChatAppEx.app"
    }

    static func isMainChatTitle(_ title: String) -> Bool {
        title == "微信" || title == "WeChat" || title == "Weixin"
    }

    static func chatAction(active: Bool, visible: Bool, minimized: Bool, focused: Bool?,
                           recentlyMinimized: Bool) -> DockQuickAction {
        if minimized || recentlyMinimized { return .restore }
        if active && visible && focused != false { return .minimize }
        return .activate
    }

    private static func focusedWindowID(_ app: NSRunningApplication) -> CGWindowID? {
        let ref = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ref, 0.15)
        guard let element = WindowThumbnailService.shared.axGet(ref, kAXFocusedWindowAttribute).1,
              CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(element as! AXUIElement, &id) == .success && id > 0 ? id : nil
    }

    // handleDockClick already serializes the full action. Re-enqueuing AX writes
    // would allow a second click to see the windows before the first write.
    @discardableResult
    static func decide(app: NSRunningApplication) -> Bool {
        let manager = WindowManager.shared
        let service = WindowThumbnailService.shared
        if app.isHidden {
            app.unhide()
            app.activate()
            WindowStateTracker.shared.refreshNow(for: app)
            return true
        }
        let windows = service.windows(for: app)
        let visible = service.visibleStandardWindows(windows)
        let recent = manager.wasRecentlyMinimized(app)
        let lastChat = recent ? manager.rememberedMinimizedWindows(for: app).first { isMainChatTitle($0.title) } : nil
        let chat = windows.first { !$0.isFloating && isMainChatTitle($0.title) } ?? lastChat
        if let chat {
            let active = app.isActive
            let focused = active && chat.isOnScreen ? focusedWindowID(app).map { $0 == chat.windowId } : nil
            let action = chatAction(active: active, visible: chat.isOnScreen, minimized: chat.isMinimized,
                                    focused: focused, recentlyMinimized: chat.windowId == lastChat?.windowId)
            if action == .minimize {
                manager.minimize(windows: [chat], app: app, allowHideFallback: false)
            } else {
                show(chat, in: app, restore: action == .restore)
            }
            return true
        }
        if recent || (visible.isEmpty && !service.minimizedWindows(windows).isEmpty) {
            manager.restoreAll(windows: windows, app: app)
            return true
        }
        if app.isActive && !visible.isEmpty {
            manager.minimize(windows: visible, app: app)
            return true
        }
        if app.isActive && windows.isEmpty && WindowStateTracker.shared.cgVisibleCount(for: app.processIdentifier) > 0 {
            app.hide()
            WindowStateTracker.shared.refreshNow(for: app)
            return true
        }
        return false
    }

    static func decideHelper(app: NSRunningApplication) {
        let service = WindowThumbnailService.shared
        let articles = service.windows(for: app).filter {
            !$0.isFloating && !$0.title.isEmpty && !isMainChatTitle($0.title)
        }
        let focused = app.isActive ? focusedWindowID(app) : nil
        let visible = service.visibleStandardWindows(articles)
        guard let target = visible.first(where: { $0.windowId == focused }) ?? visible.first
                ?? articles.first(where: { $0.isMinimized }) else {
            if app.isHidden { app.unhide() }
            app.activate()
            return
        }
        if app.isActive && !app.isHidden && !target.isMinimized && (focused == nil || focused == target.windowId) {
            minimizeArticle(target, in: app)
        } else {
            show(target, in: app, restore: target.isMinimized)
        }
    }

    private static func minimizeArticle(_ window: WindowThumbnailService.WindowInfo, in app: NSRunningApplication) {
        _ = AXUIElementSetAttributeValue(window.axElement, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        WindowThumbnailService.shared.invalidateWindowCache()
        WindowStateTracker.shared.refreshAfterWindowTransition(for: app)
    }

    private static func show(_ window: WindowThumbnailService.WindowInfo, in app: NSRunningApplication, restore: Bool) {
        if app.isHidden { app.unhide() }
        if restore {
            let result = AXUIElementSetAttributeValue(window.axElement, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            if isMainChatTitle(window.title) && (result == .success || result == .invalidUIElement) {
                WindowManager.shared.retainRememberedMinimizations([], for: app)
            }
        }
        app.activate()
        _ = AXUIElementPerformAction(window.axElement, kAXRaiseAction as CFString)
        WindowThumbnailService.shared.invalidateWindowCache()
        WindowStateTracker.shared.refreshAfterWindowTransition(for: app)
    }
}
