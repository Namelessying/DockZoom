//
//  DockEventMonitor.swift
//  DockZoom
//
//  Dock 图标点击监听：CGEventTap（会话级 + headInsert，先于系统处理）
//  + Dock 图标 AX 缓存命中 + AXUIElementCopyElementAtPosition 实时兜底。
//  点击回调只读取后台快照，以 O(1) 完成接管/放行决策，绝不卡死输入链路。
//

import Cocoa
import ApplicationServices

func dockEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    return DockEventMonitor.shared.handleTapEvent(proxy: proxy, type: type, event: event)
}

final class DockEventMonitor {
    static let shared = DockEventMonitor()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let iconCache = DockIconCache()

    // 连击防抖（防抖期间静默吞掉，绝不放行给系统）
    private var lastClickPID: pid_t = -1
    private var lastClickTime: TimeInterval = 0
    private let clickDebounce: TimeInterval = 0.25

    // MARK: - 生命周期

    func start() {
        guard eventTap == nil else { return }
        iconCache.start()
        let mask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: dockEventTapCallback,
            userInfo: nil
        ) else {
            DebugLogger.shared.log("EventTap 创建失败（需辅助功能权限）")
            return
        }
        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let source = runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        DebugLogger.shared.log("DockEventMonitor 已启动")
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
        }
        runLoopSource = nil
        eventTap = nil
        lastClickPID = -1
        iconCache.stop()
    }

    /// 健康检查：tap 被系统禁用后重建
    func ensureEnabled() {
        guard AccessibilityManager.shared.isActuallyWorking() else { return }
        if let tap = eventTap, !CGEvent.tapIsEnabled(tap: tap) {
            DebugLogger.shared.log("EventTap 被系统禁用，正在重建")
            stop()
            start()
        } else if eventTap == nil {
            start()
        }
    }

    // MARK: - 事件处理

    func handleTapEvent(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
                DebugLogger.shared.log("EventTap 被系统临时禁用，已立即恢复")
            }
            return nil
        }
        guard type == .leftMouseDown, DockDecision.handlesClick(flags: event.flags) else { return Unmanaged.passUnretained(event) }

        let location = event.location

        // 1. Dock 区域几何预检
        guard isInDockZone(location) else { return Unmanaged.passUnretained(event) }

        // 2. 反查被点击的 Dock 图标 → 目标应用（未命中 = 文件夹/废纸篓/未运行 → 放行）
        guard let (app, isHelper, iconID) = resolveClickedApp(at: location) else {
            return Unmanaged.passUnretained(event)
        }

        // 黑名单必须在消费事件之前判断。WindowManager 的二次防线返回 false 时，
        // EventTap 已无法把异步结果交还给系统。
        if SettingsManager.shared.shouldSkipDockHandling(bundleID: app.bundleIdentifier, iconBundleID: iconID) {
            return Unmanaged.passUnretained(event)
        }

        // 3. O(1) 意图决策（后台快照，无耗时调用）
        let action = WindowStateTracker.shared.quickAction(for: app)
        if action == .none {
            // 无窗口可操作：放行交系统默认（例如 Reopen 打开新窗口）
            return Unmanaged.passUnretained(event)
        }

        // 4. 已解析到运行中的应用图标 → 事件由本工具完全接管，绝不放行给系统，
        //    杜绝"系统也执行一步"的双重行为（超时放行/防抖放行都会触发系统 Reopen）
        let now = ProcessInfo.processInfo.systemUptime
        if app.processIdentifier == lastClickPID && now - lastClickTime < clickDebounce {
            return nil   // 快速连击：静默丢弃（第一击的动作正在执行）
        }
        lastClickPID = app.processIdentifier
        lastClickTime = now

        DebugLogger.shared.log("点击接管: app=\(app.localizedName ?? "?") helper=\(isHelper) 意图=\(action)")

        WindowManager.shared.async {
            WindowManager.shared.handleDockClick(app: app, isWeChatHelper: isHelper, quickAction: action)
        }
        return nil
    }

    // MARK: - Dock 区域判定

    private func isInDockZone(_ cgPoint: CGPoint) -> Bool {
        let akPoint = ScreenLocator.appKitPoint(fromCGGlobal: cgPoint)
        guard let screen = ScreenLocator.screenContainingCG(point: cgPoint) else { return false }
        let frame = screen.frame
        let visible = screen.visibleFrame
        let pos = DockPositionManager.shared.position(for: screen)
        let thickness = max(DockPositionManager.shared.realDockThickness(for: screen), 0)
        // 检测带宽：真实厚度 + 100px 余量（兼容图标放大溢出）；自动隐藏时厚度为 0，用固定带
        let band = max(thickness, 1) + 100

        switch pos {
        case .bottom:
            return akPoint.y >= frame.minY - 2 && akPoint.y <= frame.minY + band
                && akPoint.x >= frame.minX - 2 && akPoint.x <= frame.maxX + 2
        case .left:
            return akPoint.x >= frame.minX - 2 && akPoint.x <= frame.minX + band
                && akPoint.y >= frame.minY && akPoint.y <= visible.maxY   // 排除顶部菜单栏
        case .right:
            return akPoint.x <= frame.maxX + 2 && akPoint.x >= frame.maxX - band
                && akPoint.y >= frame.minY && akPoint.y <= visible.maxY
        }
    }

    // MARK: - 图标反查

    /// 对外暴露：缓存图标命中（供悬停预览使用）
    func hitTestIcon(at cgPoint: CGPoint, liveFallback: Bool = false) -> DockIconCache.DockIcon? {
        if liveFallback && DockPositionManager.shared.needsLiveHitTest { return liveIcon(at: cgPoint) }
        if let cached = iconCache.hitTest(cgPoint) { return cached }
        return liveFallback ? liveIcon(at: cgPoint) : nil
    }

    /// 对外暴露：是否在 Dock 区域（供悬停预览的保持显示判断）
    func isInDockRegion(_ cgPoint: CGPoint) -> Bool {
        isInDockZone(cgPoint)
    }

    /// 对外暴露：强制刷新图标缓存（Dock 布局变化时）
    func refreshIconCache() {
        iconCache.refreshNow()
    }

    private func resolveClickedApp(at point: CGPoint) -> (NSRunningApplication, Bool, String?)? {
        guard let icon = hitTestIcon(at: point, liveFallback: true),
              let app = RunningAppsCache.bestMatch(for: icon.fileURL, title: icon.title) else { return nil }
        return (app, WeChatHandler.isHelperURL(icon.fileURL), icon.bundleID)
    }

    private func liveIcon(at point: CGPoint) -> DockIconCache.DockIcon? {
        let service = WindowThumbnailService.shared
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.08)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              var element = hit else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.08)
        if service.axGet(element, kAXRoleAttribute).1 as? String != "AXDockItem" {
            guard let parent = service.axGet(element, kAXParentAttribute).1,
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            element = parent as! AXUIElement
            AXUIElementSetMessagingTimeout(element, 0.08)
            guard service.axGet(element, kAXRoleAttribute).1 as? String == "AXDockItem" else { return nil }
        }
        return DockIconCache.icon(from: element)
    }
}

// MARK: - Dock 图标缓存

final class DockIconCache {
    struct DockIcon {
        var rect: CGRect       // CG 全局坐标（左上原点）
        var title: String
        var fileURL: URL?
        var isApp: Bool
        var bundleID: String? { fileURL.flatMap { Bundle(url: $0)?.bundleIdentifier } }
    }

    private var icons: [DockIcon] = []
    private let lock = NSLock()
    private var timer: Timer?
    private let refreshQueue = DispatchQueue(label: "com.dockzoom.dockicons", qos: .utility)

    func start() {
        guard timer == nil else { return }
        refreshQueue.async { [weak self] in self?.refresh() }
        let t = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.refreshQueue.async { self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        lock.lock()
        icons = []
        lock.unlock()
    }

    static func hit(at point: CGPoint, in icons: [DockIcon]) -> DockIcon? {
        // Adjacent tiles must never steal a click within the actual bounds.
        icons.first { $0.isApp && $0.rect.contains(point) }
    }

    func hitTest(_ point: CGPoint) -> DockIcon? {
        lock.lock()
        defer { lock.unlock() }
        return Self.hit(at: point, in: icons)
    }

    func refreshNow() {
        refreshQueue.async { [weak self] in self?.refresh() }
    }

    static func icon(from item: AXUIElement) -> DockIcon? {
        let service = WindowThumbnailService.shared
        let subrole = service.axGet(item, kAXSubroleAttribute).1 as? String ?? ""
        guard let url = service.axGet(item, kAXURLAttribute).1 as? URL, url.isFileURL,
              subrole == "AXApplicationDockItem" || (subrole.isEmpty && url.pathExtension == "app"),
              let p = service.axCGPoint(service.axGet(item, kAXPositionAttribute).1),
              let s = service.axCGSize(service.axGet(item, kAXSizeAttribute).1), s.width > 0, s.height > 0 else { return nil }
        let title = service.axGet(item, kAXTitleAttribute).1 as? String ?? ""
        return DockIcon(rect: CGRect(origin: p, size: s), title: title, fileURL: url, isApp: true)
    }

    private func refresh() {
        guard AccessibilityManager.shared.isTrusted,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return
        }
        let service = WindowThumbnailService.shared
        let dockRef = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(dockRef, 1.0)

        guard let children = service.axGet(dockRef, kAXChildrenAttribute).1 as? [AXUIElement] else { return }

        var newIcons: [DockIcon] = []
        for child in children {
            guard let role = service.axGet(child, kAXRoleAttribute).1 as? String,
                  role == kAXListRole else { continue }
            guard let items = service.axGet(child, kAXChildrenAttribute).1 as? [AXUIElement] else { continue }
            for item in items {
                if let icon = Self.icon(from: item) { newIcons.append(icon) }
            }
        }
        lock.lock()
        icons = newIcons
        lock.unlock()
    }
}
