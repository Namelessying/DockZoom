//
//  MenuBarController.swift
//  DockZoom
//

import AppKit
import SwiftUI

final class MenuBarController: NSObject, NSMenuDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private weak var settingsProvider: SettingsProvider?
    /// 暂停/恢复回调（由 AppDelegate 注入）
    var onTogglePause: (() -> Void)?
    private var pauseMenuItem: NSMenuItem?
    private var paused = false

    init(settingsProvider: SettingsProvider) {
        self.settingsProvider = settingsProvider
    }

    func install() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = menuBarImage()
            button.toolTip = paused ? "DockZoom（已暂停）" : "DockZoom"
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        popover.behavior = .transient
        popover.delegate = self
        statusItem = item
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            let menu = buildMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.minY), in: sender)
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            let panelHeight = max(355, min(550, (sender.window?.screen?.visibleFrame.height ?? 640) - 36))
            let view = CompactPanel(model: .shared, height: panelHeight) { [weak self] tab in
                self?.popover.performClose(nil)
                SettingsWindowController.shared.show(tab)
            }
            popover.contentViewController = NSHostingController(rootView: view)
            popover.contentSize = NSSize(width: 356, height: panelHeight)
            popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            PanelModel.shared.setVisible(true, popover: true)
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            if !popover.isShown { PanelModel.shared.setVisible(false, popover: true) }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        PanelModel.shared.setVisible(false, popover: true)
    }

    func uninstall() {
        popover.performClose(nil)
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
        }
        statusItem = nil
    }

    /// 更新暂停状态显示（图标 + 菜单项标题）
    func setPausedState(_ paused: Bool) {
        self.paused = paused
        statusItem?.button?.image = menuBarImage()
        pauseMenuItem?.title = paused ? "恢复使用 DockZoom" : "暂停使用 DockZoom"
        statusItem?.button?.toolTip = paused ? "DockZoom（已暂停）" : "DockZoom"
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(
            title: "偏好设置…",
            action: #selector(openSettings),
            keyEquivalent: ","
        ))
        let pauseItem = NSMenuItem(
            title: paused ? "恢复使用 DockZoom" : "暂停使用 DockZoom",
            action: #selector(togglePause),
            keyEquivalent: ""
        )
        menu.addItem(pauseItem)
        pauseMenuItem = pauseItem
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: "开机自动启动",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        ))
        menu.addItem(NSMenuItem(
            title: "检查更新",
            action: #selector(checkUpdates),
            keyEquivalent: ""
        ))
        menu.addItem(NSMenuItem(
            title: "打开日志目录",
            action: #selector(openLogs),
            keyEquivalent: ""
        ))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: "退出 DockZoom",
            action: #selector(quit),
            keyEquivalent: "q"
        ))
        for item in menu.items {
            item.target = self
        }
        menu.delegate = self
        return menu
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        // 刷新开机自启动勾选状态
        let enabled = SettingsManager.shared.launchAtLoginEnabled
        for item in menu.items where item.action == #selector(toggleLaunchAtLogin) {
            item.state = enabled ? .on : .off
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let enable = !SettingsManager.shared.launchAtLoginEnabled
        PanelModel.shared.loginBinding.wrappedValue = enable
        if PanelModel.shared.loginError != nil { settingsProvider?.openSettings() }
    }

    @objc private func openSettings() {
        settingsProvider?.openSettings()
    }

    @objc private func togglePause() {
        onTogglePause?()
    }

    @objc private func checkUpdates() {
        settingsProvider?.checkUpdates()
    }

    @objc private func openLogs() {
        DebugLogger.shared.openLogDirectory()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func menuBarImage() -> NSImage {
        if !paused { return DockMark.statusImage }
        let symbol = "pause.circle.fill"
        if let image = NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: "DockZoom"
        ) {
            image.isTemplate = true
            return image
        }
        let fallback = NSImage(size: NSSize(width: 18, height: 18))
        fallback.isTemplate = true
        return fallback
    }
}

/// 菜单栏控制器与设置窗口/更新检查之间的解耦协议
protocol SettingsProvider: AnyObject {
    func openSettings()
    func checkUpdates()
}
