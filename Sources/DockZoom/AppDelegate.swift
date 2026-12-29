//
//  AppDelegate.swift
//  DockZoom
//

import Cocoa
import ServiceManagement
import Carbon.HIToolbox

enum LaunchPolicy {
    static func showOverview(arguments: [String], isLoginItem: Bool) -> Bool {
        let silent = ["--background", "--uninstall-cleanup", "--fix-login-item", "--after-update"]
        return !isLoginItem && !arguments.contains(where: silent.contains)
    }

    static func isLoginOrService(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == AEEventID(kAEOpenApplication) else { return false }
        let reason = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
        return [AEKeyword(keyAELaunchedAsLogInItem), AEKeyword(keyAELaunchedAsServiceItem)].contains {
            reason == $0 || event.paramDescriptor(forKeyword: $0) != nil
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, SettingsProvider {
    private lazy var menuBar = MenuBarController(settingsProvider: self)
    private var healthTimer: Timer?
    private var delayedStart: Timer?
    private var permissionTimer: Timer?
    private var hasShownStuckAlert = false
    private var permissionFailCycles = 0
    private(set) var isPaused = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        DockZoomIcon.install()
        // The incoming app signals readiness to LaunchServices before registering
        // any taps or shortcuts. Wait until the old process actually exits.
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--after-update"), args.indices.contains(index + 1),
           let pid = pid_t(args[index + 1]), pid != ProcessInfo.processInfo.processIdentifier,
           let outgoing = NSRunningApplication(processIdentifier: pid), outgoing.bundleIdentifier == Bundle.main.bundleIdentifier {
            let deadline = Date().addingTimeInterval(20)
            delayedStart = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] timer in
                if outgoing.isTerminated {
                    timer.invalidate()
                    self?.delayedStart = nil
                    self?.startApplication(showOverview: false)
                } else if Date() > deadline {
                    timer.invalidate()
                    NSApp.terminate(nil)
                }
            }
            return
        }
        let background = LaunchPolicy.isLoginOrService(NSAppleEventManager.shared().currentAppleEvent)
        startApplication(showOverview: LaunchPolicy.showOverview(arguments: args, isLoginItem: background))
    }

    private func startApplication(showOverview: Bool) {
        DebugLogger.shared.enabled = SettingsManager.shared.logEnabled
        DebugLogger.shared.log("DockZoom 启动 (v\(kDockZoomVersion))")
        installCrashHandlers()

        // 支持 --fix-login-item 启动参数：重注册登录项（刷新系统设置里显示的版本信息）
        if CommandLine.arguments.contains("--fix-login-item") {
            SettingsManager.shared.setLaunchAtLogin(false)
            SettingsManager.shared.setLaunchAtLogin(true)
            DebugLogger.shared.log("登录项已重新注册")
        }

        // 正式版首次启动时，从开发实例（裸二进制，defaults 域为进程名 DockZoom）迁移用户设置
        if Bundle.main.bundleIdentifier == "com.dockzoom.app" {
            let std = UserDefaults.standard
            if !std.bool(forKey: "settingsMigratedFromDevDomain"),
               let dev = UserDefaults(suiteName: "DockZoom") {
                std.set(true, forKey: "settingsMigratedFromDevDomain")
                for key in ["blacklistedBundleIDs", "hotkeyBindings", "paused",
                            "hoverPreviewEnabled", "enableIndependentWindowControl",
                            "enableOriginalPreview", "enableFocusPreview",
                            "previewStaysVisible", "shakeToFocusEnabled",
                            "logEnabled", "menuBarIconVisible"] {
                    if let value = dev.object(forKey: key) {
                        std.set(value, forKey: key)
                    }
                }
                DebugLogger.shared.log("已从开发实例迁移设置到正式版")
            }
        }

        // 卸载器在回收 App 前借主程序身份注销 SMAppService，避免系统设置残留失效登录项。
        if CommandLine.arguments.contains("--uninstall-cleanup") {
            prepareForUninstall()
            return
        }

        // 防 App Nap：事件监听需要常驻
        _ = ProcessInfo.processInfo.beginActivity(
            options: .userInitiated,
            reason: "Dock 点击事件监听"
        )

        if SettingsManager.shared.menuBarIconVisible {
            menuBar.install()
        }

        // 暂停/恢复：菜单栏点击回调
        menuBar.onTogglePause = { [weak self] in
            self?.setPaused(!(self?.isPaused ?? true))
        }

        // 菜单栏图标开关联动
        NotificationCenter.default.addObserver(
            forName: SettingsManager.menuBarIconChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if SettingsManager.shared.menuBarIconVisible {
                self.menuBar.install()
            } else {
                self.menuBar.uninstall()
            }
        }

        NotificationCenter.default.addObserver(
            forName: SettingsManager.monitorOptionsChangedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, !self.isPaused, self.permissionTimer == nil else { return }
            HoverEventMonitor.shared.cancel()
            self.syncOptionalMonitors()
        }

        // 暂停快捷键（⌃⌥⇧⌘F13）触发
        NotificationCenter.default.addObserver(
            forName: SettingsManager.togglePauseNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.setPaused(!(self?.isPaused ?? true))
        }

        // 配套开关 App 的跨进程指令
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: Notification.Name("com.dockzoom.requestStatus"), object: nil, queue: .main) { [weak self] _ in
            self?.publishStatus()
        }
        dnc.addObserver(forName: Notification.Name("com.dockzoom.openSettings"), object: nil, queue: .main) { _ in
            SettingsWindowController.shared.show(.overview)
        }
        dnc.addObserver(forName: Notification.Name("com.dockzoom.togglePause"), object: nil, queue: .main) { [weak self] _ in
            self?.setPaused(!(self?.isPaused ?? true))
        }
        dnc.addObserver(forName: Notification.Name("com.dockzoom.quit"), object: nil, queue: .main) { _ in
            NSApp.terminate(nil)
        }
        dnc.addObserver(forName: Notification.Name("com.dockzoom.prepareUninstall"), object: nil, queue: .main) { [weak self] _ in
            self?.prepareForUninstall()
        }

        // 首次运行自动开启开机自启（可在菜单栏或设置里关闭）
        if !SettingsManager.shared.launchAtLoginAutoTried {
            SettingsManager.shared.launchAtLoginAutoTried = true
            if !SettingsManager.shared.launchAtLoginEnabled {
                if SettingsManager.shared.setLaunchAtLogin(true) {
                    DebugLogger.shared.log("首次运行：已申请开机自启动")
                }
            }
        }

        // 权限引导：
        //  - 先静默检测"实际可用"（不弹任何窗）
        //  - 不可用才弹一次系统授权框（终身一次，之后只显示设置窗口等待用户处理）
        //  - 避免每次打开都打扰用户
        if SettingsManager.shared.paused {
            isPaused = true
            menuBar.setPausedState(true)
            HotkeyManager.shared.start()   // 暂停键与老板键保持可用
            DebugLogger.shared.log("上次会话处于暂停状态，保持暂停")
        } else if AccessibilityManager.shared.isActuallyWorking() {
            startMonitors()
        } else {
            if !SettingsManager.shared.hasPromptedAXPermission {
                SettingsManager.shared.hasPromptedAXPermission = true
                AccessibilityManager.shared.promptIfNeeded()
            }
            startPermissionWatch()
            SettingsWindowController.shared.show(.general)
        }

        if showOverview && permissionTimer == nil {
            SettingsWindowController.shared.show(.overview)
        }
        publishStatus()
        UpdateChecker.shared.start()
        // 健康检查：每 30s 检查 EventTap
        healthTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self, !self.isPaused else { return }
            if AccessibilityManager.shared.isActuallyWorking() {
                DockEventMonitor.shared.ensureEnabled()
                if self.permissionTimer == nil {
                    self.startMonitors()
                }
            } else if self.permissionTimer == nil {
                self.stopMonitors()
                self.startPermissionWatch()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard delayedStart == nil else { return false }
        SettingsWindowController.shared.show(.overview)
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        UpdateChecker.shared.protectingFiles ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        delayedStart?.invalidate()
        healthTimer?.invalidate()
        stopMonitors()
        DebugLogger.shared.log("DockZoom 退出")
        DebugLogger.shared.flush()
    }

    private func publishStatus() {
        var info: [String: Any] = ["paused": isPaused, "version": kDockZoomVersion]
        if let shortcut = SettingsManager.shared.hotkey(for: SettingsManager.pauseBundleID) {
            info["shortcut"] = shortcut.displayString
        }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.dockzoom.status"), object: nil, userInfo: info, deliverImmediately: true
        )
    }

    // MARK: - 暂停 / 恢复

    /// 暂停使用：点击拦截/悬停预览/摇窗全部失效，Dock 恢复系统默认行为
    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        SettingsManager.shared.paused = paused
        publishStatus()
        PanelModel.shared.objectWillChange.send()
        if paused {
            stopMonitors()
            menuBar.setPausedState(true)
            DebugLogger.shared.log("已暂停使用（点击/预览/摇窗恢复系统默认）")
        } else {
            menuBar.setPausedState(false)
            if AccessibilityManager.shared.isActuallyWorking() { startMonitors() }
            else { startPermissionWatch() }
            DebugLogger.shared.log("已恢复使用")
        }
    }

    // MARK: - 监听启动

    private func startMonitors() {
        guard !isPaused else { return }
        // 预热单例：在启动路径（而非事件回调内）完成 NSWindow 创建，
        // 避免 dispatch_once 在事件泵中重入崩溃
        _ = PreviewBarController.shared
        WindowStateTracker.shared.start()
        DockEventMonitor.shared.start()
        HotkeyManager.shared.start()
        syncOptionalMonitors()
    }

    private func stopMonitors() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        DockEventMonitor.shared.stop()
        HoverEventMonitor.shared.stop()
        ShakeMonitor.shared.stop()
        WindowStateTracker.shared.stop()
    }

    private func syncOptionalMonitors() {
        let settings = SettingsManager.shared
        if settings.hoverPreviewEnabled { HoverEventMonitor.shared.start() }
        else { HoverEventMonitor.shared.stop() }
        if settings.shakeToFocusEnabled { ShakeMonitor.shared.start() }
        else { ShakeMonitor.shared.stop() }
    }

    /// 权限状态自适应轮询（借鉴 DockMinimizer：未授权 1s、已授权 5s）
    private func startPermissionWatch() {
        permissionTimer?.invalidate()
        permissionFailCycles = 0
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if AccessibilityManager.shared.isActuallyWorking() {
                self.permissionTimer?.invalidate()
                self.permissionTimer = nil
                DebugLogger.shared.log("辅助功能权限已授予")
                self.startMonitors()
                return
            }
            // 连续 3 秒无权限 → 弹一次明确的操作指引（每次运行最多一次）
            self.permissionFailCycles += 1
            if self.permissionFailCycles >= 3 && !self.hasShownStuckAlert {
                self.hasShownStuckAlert = true
                self.showPermissionHelp()
            }
        }
    }

    /// 无权限时的明确指引弹窗
    private func showPermissionHelp() {
        DispatchQueue.main.async {
            guard !self.isPaused, self.permissionTimer != nil else { return }
            let alert = DockZoomIcon.alert()
            alert.messageText = "DockZoom 需要「辅助功能」权限"
            alert.informativeText = """
            没有该权限 DockZoom 无法工作（点击拦截/悬停预览都会失效）。

            请在「系统设置 → 隐私与安全性 → 辅助功能」中：
            1. 若列表里有 DockZoom 且已勾选 → 先取消勾选，再重新勾选
               （或选中它点「-」移除，再点「+」重新添加）
            2. 若列表里没有 DockZoom → 点「+」，选择 /Applications/DockZoom.app

            授权后无需重启，功能会自动生效。
            """
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "稍后")
            if alert.runModal() == .alertFirstButtonReturn {
                AccessibilityManager.shared.openSettings()
            }
        }
    }

    // MARK: - SettingsProvider

    func openSettings() {
        SettingsWindowController.shared.show(.general)
    }

    func checkUpdates() {
        UpdateChecker.shared.check(manual: true)
    }

    // MARK: - 卸载准备

    private func prepareForUninstall() {
        if UpdateChecker.shared.protectingFiles {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("com.dockzoom.uninstallPrepared"), object: nil,
                userInfo: ["updating": true], deliverImmediately: true
            )
            return
        }
        let success = SettingsManager.shared.setLaunchAtLogin(false)
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.dockzoom.uninstallPrepared"),
            object: nil,
            userInfo: ["success": success],
            deliverImmediately: true
        )
        DebugLogger.shared.log("卸载准备完成: 登录项注销=\(success)")
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    // MARK: - 崩溃保护

    private func installCrashHandlers() {
        NSSetUncaughtExceptionHandler { exception in
            DebugLogger.shared.log("未捕获异常: \(exception.name) \(exception.reason ?? "")")
        }
        // 不安装 POSIX signal handler：Swift 字符串、锁与文件日志均不是
        // async-signal-safe，崩溃现场调用会死锁或二次崩溃。让 macOS 直接生成 Crash Report。
    }
}
