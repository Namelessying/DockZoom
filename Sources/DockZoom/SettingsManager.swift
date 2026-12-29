//
//  SettingsManager.swift
//  DockZoom
//

import Foundation
import AppKit
import ServiceManagement

/// 全局快捷键定义（可 Codable 持久化）
struct KeyboardShortcut: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt32   // CGEventFlags.rawValue
    var keyName: String = ""

    private static let functionKeys: [UInt16] = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90
    ]
    private static let symbols: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "空格", 51: "⌫", 117: "⌦", 115: "↖", 119: "↘",
        116: "⇞", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑"
    ]

    static func recorded(code: UInt16, flags: NSEvent.ModifierFlags, characters: String?) -> Self? {
        let mods = flags.intersection([.command, .option, .control, .shift])
        guard code != 53, !mods.isEmpty || functionKeys.contains(code) else { return nil }
        return Self(keyCode: code, modifiers: UInt32(mods.rawValue), keyName: characters?.uppercased() ?? "")
    }

    func matches(_ other: Self) -> Bool {
        keyCode == other.keyCode &&
        HotkeyManager.carbonModifiers(from: modifiers) == HotkeyManager.carbonModifiers(from: other.modifiers)
    }

    /// 显示字符串，如 ⌃A
    var displayString: String {
        var s = ""
        let flags = CGEventFlags(rawValue: UInt64(modifiers))
        if flags.contains(.maskControl) { s += "⌃" }
        if flags.contains(.maskAlternate) { s += "⌥" }
        if flags.contains(.maskShift) { s += "⇧" }
        if flags.contains(.maskCommand) { s += "⌘" }
        if let i = Self.functionKeys.firstIndex(of: keyCode) { return s + "F\(i + 1)" }
        if let symbol = Self.symbols[keyCode] { return s + symbol }
        if !keyName.isEmpty { return s + keyName }
        return s + "键\(keyCode)"
    }
}

final class SettingsManager {
    static let shared = SettingsManager()

    private let defaults: UserDefaults

    private enum Keys {
        static let blacklist = "blacklistedBundleIDs"
        static let hotkeys = "hotkeyBindings"
        static let hoverPreview = "hoverPreviewEnabled"
        static let independentWindowControl = "enableIndependentWindowControl"
        static let originalPreview = "enableOriginalPreview"
        static let focusPreview = "enableFocusPreview"
        static let previewStaysVisible = "previewStaysVisible"
        static let shakeToFocus = "shakeToFocusEnabled"
        static let menuBarIconVisible = "menuBarIconVisible"
        static let logEnabled = "logEnabled"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.hoverPreview: true,
            Keys.independentWindowControl: true,
            Keys.originalPreview: true,
            Keys.focusPreview: false,
            Keys.previewStaysVisible: false,
            Keys.shakeToFocus: true,
            Keys.menuBarIconVisible: true,
            Keys.logEnabled: true,
        ])
        // 默认老板键 ⌃A（只初始化一次，之后尊重用户设置）
        if !defaults.bool(forKey: "bossKeyInitialized") {
            defaults.set(true, forKey: "bossKeyInitialized")
            if hotkeyBindings[Self.bossKeyBundleID] == nil {
                setHotkey(KeyboardShortcut(keyCode: 0x00,
                                           modifiers: UInt32(CGEventFlags.maskControl.rawValue),
                                           keyName: "A"),
                          for: Self.bossKeyBundleID)
            }
        }
        // 默认暂停键 ⌃⌥⇧⌘F13（四修饰键组合，无任何软件/系统使用，几乎不可能误触）
        if !defaults.bool(forKey: "pauseKeyInitialized") {
            defaults.set(true, forKey: "pauseKeyInitialized")
            if hotkeyBindings[Self.pauseBundleID] == nil {
                // ⚠️ 修饰键位值必须用 SDK 枚举动态取（不同 SDK 位值不同，硬编码会坏）
                let allFour = CGEventFlags([.maskCommand, .maskAlternate, .maskControl, .maskShift]).rawValue
                setHotkey(KeyboardShortcut(keyCode: 0x69,
                                           modifiers: UInt32(allFour),
                                           keyName: "F13"),
                          for: Self.pauseBundleID)
            }
        }
    }

    /// 老板键（最小化所有窗口）的虚拟 bundleID
    static let bossKeyBundleID = "com.dockzoom.allapps"
    /// 暂停/恢复键的虚拟 bundleID
    static let pauseBundleID = "com.dockzoom.pause"

    static let monitorOptionsChangedNotification = Notification.Name("DockZoomMonitorOptionsChanged")
    static let menuBarIconChangedNotification = Notification.Name("DockZoomMenuBarIconChanged")
    /// 暂停/恢复通知（菜单栏与全局快捷键触发）
    static let togglePauseNotification = Notification.Name("DockZoomTogglePause")

    // MARK: - 暂停状态

    /// 是否暂停使用（点击拦截/悬停预览/摇窗全部失效，行为恢复系统默认）
    var paused: Bool {
        get { defaults.bool(forKey: "paused") }
        set { defaults.set(newValue, forKey: "paused") }
    }

    /// 是否已弹过辅助功能授权请求（终身只弹一次系统授权框）
    var hasPromptedAXPermission: Bool {
        get { defaults.bool(forKey: "hasPromptedAXPermission") }
        set { defaults.set(newValue, forKey: "hasPromptedAXPermission") }
    }

    // MARK: - 黑名单

    var blacklistedBundleIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: Keys.blacklist) ?? []) }
        set {
            defaults.set(Array(newValue).sorted(), forKey: Keys.blacklist)
            NotificationCenter.default.post(name: Self.monitorOptionsChangedNotification, object: nil)
        }
    }

    func isBlacklisted(_ bundleID: String) -> Bool {
        blacklistedBundleIDs.contains(bundleID)
    }

    func addBlacklist(_ bundleID: String) {
        var set = blacklistedBundleIDs
        set.insert(bundleID)
        blacklistedBundleIDs = set
    }

    func removeBlacklist(_ bundleID: String) {
        var set = blacklistedBundleIDs
        set.remove(bundleID)
        blacklistedBundleIDs = set
    }

    /// 图标可能来自启动壳或辅助进程。点击与悬停始终使用同一套排除规则。
    func shouldSkipDockHandling(bundleID: String?, iconBundleID: String? = nil) -> Bool {
        guard let bundleID else { return true }
        let excluded = blacklistedBundleIDs
        if let iconBundleID, excluded.contains(iconBundleID) { return true }
        if SteamHandler.handles(bundleID) {
            return excluded.contains(SteamHandler.mainBundleID) || excluded.contains(SteamHandler.helperBundleID)
        }
        return excluded.contains(bundleID)
    }

    // MARK: - 快捷键

    var hotkeyBindings: [String: KeyboardShortcut] {
        get {
            guard let data = defaults.data(forKey: Keys.hotkeys),
                  let dict = try? JSONDecoder().decode([String: KeyboardShortcut].self, from: data) else {
                return [:]
            }
            return dict
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.hotkeys)
            }
        }
    }

    func hotkey(for bundleID: String) -> KeyboardShortcut? {
        hotkeyBindings[bundleID]
    }

    func setHotkey(_ shortcut: KeyboardShortcut?, for bundleID: String) {
        var bindings = hotkeyBindings
        bindings[bundleID] = shortcut
        hotkeyBindings = bindings
    }

    var automaticUpdates: Bool {
        get { defaults.bool(forKey: "automaticUpdates") }
        set { defaults.set(newValue, forKey: "automaticUpdates") }
    }

    var panelAppearance: PanelAppearance {
        get { PanelAppearance(rawValue: defaults.string(forKey: "panelAppearance") ?? "") ?? .system }
        set { defaults.set(newValue.rawValue, forKey: "panelAppearance") }
    }

    // MARK: - 功能开关

    var hoverPreviewEnabled: Bool {
        get { defaults.bool(forKey: Keys.hoverPreview) }
        set {
            defaults.set(newValue, forKey: Keys.hoverPreview)
            NotificationCenter.default.post(name: Self.monitorOptionsChangedNotification, object: nil)
        }
    }
    var enableIndependentWindowControl: Bool {
        get { defaults.bool(forKey: Keys.independentWindowControl) }
        set { defaults.set(newValue, forKey: Keys.independentWindowControl) }
    }
    var enableOriginalPreview: Bool {
        get { defaults.bool(forKey: Keys.originalPreview) }
        set { defaults.set(newValue, forKey: Keys.originalPreview) }
    }
    var enableFocusPreview: Bool {
        get { defaults.bool(forKey: Keys.focusPreview) }
        set { defaults.set(newValue, forKey: Keys.focusPreview) }
    }
    var previewStaysVisible: Bool {
        get { defaults.bool(forKey: Keys.previewStaysVisible) }
        set { defaults.set(newValue, forKey: Keys.previewStaysVisible) }
    }
    var shakeToFocusEnabled: Bool {
        get { defaults.bool(forKey: Keys.shakeToFocus) }
        set {
            defaults.set(newValue, forKey: Keys.shakeToFocus)
            NotificationCenter.default.post(name: Self.monitorOptionsChangedNotification, object: nil)
        }
    }
    var menuBarIconVisible: Bool {
        get { defaults.bool(forKey: Keys.menuBarIconVisible) }
        set {
            defaults.set(newValue, forKey: Keys.menuBarIconVisible)
            NotificationCenter.default.post(name: Self.menuBarIconChangedNotification, object: nil)
        }
    }
    var logEnabled: Bool {
        get { defaults.bool(forKey: Keys.logEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.logEnabled)
            DebugLogger.shared.enabled = newValue
        }
    }

    // MARK: - 开机启动

    var launchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
    }

    /// 首次运行自动开启开机自启（只自动一次，之后尊重用户设置）
    var launchAtLoginAutoTried: Bool {
        get { defaults.bool(forKey: "launchAtLoginAutoTried") }
        set { defaults.set(newValue, forKey: "launchAtLoginAutoTried") }
    }

    @discardableResult
    func setLaunchAtLogin(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                if SMAppService.mainApp.status == .enabled { return true }
                try SMAppService.mainApp.register()
            } else {
                if SMAppService.mainApp.status == .notRegistered { return true }
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            DebugLogger.shared.log("开机启动设置失败: \(error.localizedDescription)")
            return false
        }
    }
}
