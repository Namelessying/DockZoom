//
//  WindowThumbnailService.swift
//  DockZoom
//
//  窗口枚举与过滤：AX 窗口 + CGWindowList 双通道合并，
//  过滤无标题的微小窗口，普通窗口操作排除 AX 浮动面板。
//

import Cocoa
import ApplicationServices

/// Both the preview and the action queue may sample while CG is still busy.
final class WindowListCache {
    typealias List = [[String: Any]]
    private let lock = NSLock()
    private var cached: (list: List, time: TimeInterval)?
    private var generation: UInt = 0

    func invalidate() {
        lock.lock()
        generation &+= 1
        cached = nil
        lock.unlock()
    }

    func value(load: () -> List) -> List {
        lock.lock()
        let start = ProcessInfo.processInfo.systemUptime
        if let cached, start - cached.time < 0.4 {
            lock.unlock()
            return cached.list
        }
        generation &+= 1
        let request = generation
        lock.unlock()
        let fresh = load()
        lock.lock()
        defer { lock.unlock() }
        // Never publish an in-flight sample after a click or a newer load.
        if request != generation {
            if let cached, cached.time >= start { return cached.list }
            return fresh
        }
        cached = (fresh, start)
        return fresh
    }
}

final class WindowThumbnailService {
    static let shared = WindowThumbnailService()
    private init() {}

    struct WindowInfo {
        let pid: pid_t
        let windowId: CGWindowID
        let title: String
        let axElement: AXUIElement
        let bounds: CGRect          // CG 全局坐标（左上原点）
        var isMinimized: Bool
        var isOnScreen: Bool
        var isFloating: Bool
        let layer: Int
        let sharingState: Int
    }

    // MARK: - AX 工具

    @discardableResult
    func axGet(_ element: AXUIElement, _ attr: String) -> (AXError, CFTypeRef?) {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
        return (err, value)
    }

    func axCGPoint(_ value: CFTypeRef?) -> CGPoint? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        guard AXValueGetValue(value as! AXValue, .cgPoint, &p) else { return nil }
        return p
    }

    func axCGSize(_ value: CFTypeRef?) -> CGSize? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &s) else { return nil }
        return s
    }

    // MARK: - 窗口列表缓存（短 TTL，避免每次点击/悬停全量拉取 CGWindowList）

    private let allWindows = WindowListCache()
    private let onScreenWindows = WindowListCache()

    func invalidateWindowCache() {
        allWindows.invalidate()
        onScreenWindows.invalidate()
    }

    private func allWindowList() -> [[String: Any]] {
        allWindows.value {
            CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        }
    }

    private func onScreenWindowList() -> [[String: Any]] {
        onScreenWindows.value {
            let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
            return CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        }
    }

    /// A small, read-only sample for the overview. No title, bounds or screenshot requests.
    func minimizedIDs(for pid: pid_t) -> Set<CGWindowID> {
        let appRef = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appRef, 0.15)
        guard let windows = axGet(appRef, kAXWindowsAttribute).1 as? [AXUIElement] else { return [] }
        var ids = Set<CGWindowID>()
        for window in windows {
            AXUIElementSetMessagingTimeout(window, 0.15)
            guard axGet(window, kAXMinimizedAttribute).1 as? Bool == true,
                  axGet(window, kAXSubroleAttribute).1 as? String != kAXFloatingWindowSubrole else { continue }
            var id = CGWindowID(0)
            if _AXUIElementGetWindow(window, &id) == .success && id > 0 { ids.insert(id) }
        }
        return ids
    }

    // MARK: - 窗口枚举

    /// 枚举指定应用的所有真实窗口（AX + CG 合并过滤）
    func windows(for app: NSRunningApplication) -> [WindowInfo] {
        let pid = app.processIdentifier
        let axWindows = axWindowsForApp(pid)
        let cgInfo = cgWindowInfo(pid: pid)
        let onScreenIDs = onScreenWindowIDs(pid: pid)

        var results: [WindowInfo] = []

        for ax in axWindows {
            var wid: CGWindowID = 0
            let err = _AXUIElementGetWindow(ax, &wid)
            guard err == .success, wid != 0 else { continue }

            let title = (axGet(ax, kAXTitleAttribute).1 as? String) ?? ""
            let bounds = windowBounds(ax: ax, cg: cgInfo[wid])

            // 幽灵窗口过滤：仅过滤 1×1 无标题窗口。
            // ⚠️ kCGWindowSharingState 在 macOS 27 上对所有窗口都返回 0，
            // 不能再当作「僵尸窗口」标记（旧版 DockMinimize 的做法会误杀全部窗口）。
            if title.isEmpty && bounds.width <= 2 && bounds.height <= 2 {
                continue
            }

            let isMinimized = (axGet(ax, kAXMinimizedAttribute).1 as? Bool) ?? false
            let subrole = (axGet(ax, kAXSubroleAttribute).1 as? String) ?? ""
            let isFloating = subrole == kAXFloatingWindowSubrole

            results.append(WindowInfo(
                pid: pid,
                windowId: wid,
                title: title,
                axElement: ax,
                bounds: bounds,
                isMinimized: isMinimized,
                isOnScreen: onScreenIDs.contains(wid),
                isFloating: isFloating,
                layer: cgInfo[wid]?.layer ?? 0,
                sharingState: cgInfo[wid]?.sharingState ?? 1
            ))
        }
        return results
    }

    /// 可见（在屏且未最小化）的普通窗口（排除浮窗）
    func visibleStandardWindows(_ windows: [WindowInfo]) -> [WindowInfo] {
        windows.filter { $0.isOnScreen && !$0.isMinimized && !$0.isFloating }
    }

    /// 已最小化到 Dock 的普通窗口。与点击快照、预览和可见窗口使用同一浮窗规则。
    func minimizedWindows(_ windows: [WindowInfo]) -> [WindowInfo] {
        windows.filter { $0.isMinimized && !$0.isFloating }
    }

    // MARK: - 私有

    private struct CGWindowEntry {
        var layer: Int = 0
        var bounds: CGRect = .zero
        var sharingState: Int = 1
    }

    private func axWindowsForApp(_ pid: pid_t) -> [AXUIElement] {
        let appRef = AXUIElementCreateApplication(pid)
        // 默认 AX 超时 6s，挂死的应用会拖垮线程；降到 0.5s
        AXUIElementSetMessagingTimeout(appRef, 0.5)
        let (err, value) = axGet(appRef, kAXWindowsAttribute)
        guard err == .success, let windows = value as? [AXUIElement] else { return [] }
        return windows
    }

    private func cgWindowInfo(pid: pid_t) -> [CGWindowID: CGWindowEntry] {
        var map: [CGWindowID: CGWindowEntry] = [:]
        let list = allWindowList()
        for entry in list {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? Int32,
                  ownerPID == pid,
                  let num = entry[kCGWindowNumber as String] as? Int else { continue }
            var info = CGWindowEntry()
            info.layer = entry[kCGWindowLayer as String] as? Int ?? 0
            if let dict = entry[kCGWindowBounds as String] as? [String: Any],
               let x = dict["X"] as? CGFloat, let y = dict["Y"] as? CGFloat,
               let w = dict["Width"] as? CGFloat, let h = dict["Height"] as? CGFloat {
                info.bounds = CGRect(x: x, y: y, width: w, height: h)
            }
            info.sharingState = entry[kCGWindowSharingState as String] as? Int ?? 1
            map[CGWindowID(num)] = info
        }
        return map
    }

    private func onScreenWindowIDs(pid: pid_t) -> Set<CGWindowID> {
        var set = Set<CGWindowID>()
        let list = onScreenWindowList()
        for entry in list {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? Int32,
                  ownerPID == pid,
                  let num = entry[kCGWindowNumber as String] as? Int else { continue }
            set.insert(CGWindowID(num))
        }
        return set
    }

    private func windowBounds(ax: AXUIElement, cg: CGWindowEntry?) -> CGRect {
        if let p = axCGPoint(axGet(ax, kAXPositionAttribute).1),
           let s = axCGSize(axGet(ax, kAXSizeAttribute).1) {
            return CGRect(origin: p, size: s)
        }
        return cg?.bounds ?? .zero
    }
}

// MARK: - 运行中应用列表缓存（短 TTL，供点击/悬停高频路径使用）

final class RunningAppsCache {
    static let shared = RunningAppsCache()

    private let lock = NSLock()
    private var cached: [NSRunningApplication] = []
    private var cachedAt: TimeInterval = 0
    private let ttl: TimeInterval = 2

    func apps() -> [NSRunningApplication] {
        lock.lock()
        defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        if cached.isEmpty || now - cachedAt > ttl {
            // ⚠️ 过滤僵尸条目：runningApplications 可能包含同 bundleID 的
            // 已终止对象（processIdentifier == -1），first(where:) 命中它会导致
            // 后续全部失效（Steam 等会重启进程的应用点击无反应的根因）
            cached = NSWorkspace.shared.runningApplications.filter {
                $0.processIdentifier > 0 && !$0.isTerminated
            }
            cachedAt = now
        }
        return cached
    }

    func invalidate() {
        lock.lock()
        cached = []
        cachedAt = 0
        lock.unlock()
    }
}

// MARK: - Dock 图标 → 应用解析（多进程同名 bundle 时选主进程）

extension RunningAppsCache {
    /// 代理/增强启动壳 Bundle ID → 目标真实应用 Bundle ID
    private static let wrapperTargetBundleIDs: [String: String] = [
        "local.antigravity.proxy": "com.google.antigravity",
        "com.whitebr1ck.agy-powertools.launcher": "com.google.antigravity",
        "local.gemini.proxy": "com.google.GeminiMacOS",
        "local.codex.discord-proxy": "com.hnc.Discord",
    ]

    /// 若 Dock 图标是代理启动壳（如 "Foo Proxy.app"），解析其指向的真实目标应用 Bundle ID
    private static func resolvedTargetBundleID(for iconURL: URL, iconBundleID: String) -> String? {
        if let mapped = wrapperTargetBundleIDs[iconBundleID] {
            return mapped
        }
        let fileName = iconURL.lastPathComponent
        if fileName.hasSuffix(" Proxy.app") {
            let baseName = String(fileName.dropLast(" Proxy.app".count))
            let targetURL = iconURL.deletingLastPathComponent().appendingPathComponent("\(baseName).app")
            if let targetBid = Bundle(url: targetURL)?.bundleIdentifier, !targetBid.isEmpty {
                return targetBid
            }
        }
        return nil
    }

    /// Resolve the foreground/window-owning member of a family without scanning
    /// every process on the event tap. An unopened app belongs to LaunchServices.
    static func bestMatch(for fileURL: URL?, title: String?) -> NSRunningApplication? {
        let apps = shared.apps()

        // 微信辅助进程图标 → 主微信
        if let url = fileURL, WeChatHandler.isHelperURL(url),
           let wechat = apps.first(where: { $0.bundleIdentifier == WeChatHandler.mainBundleID }) {
            return wechat
        }

        func prefer(_ pool: [NSRunningApplication]) -> NSRunningApplication? {
            guard !pool.isEmpty else { return nil }
            if let t = title, !t.isEmpty,
               let exact = pool.first(where: { $0.localizedName == t && $0.activationPolicy == .regular }) {
                return exact
            }
            if let t = title, !t.isEmpty,
               let exact = pool.first(where: { $0.localizedName == t }) {
                return exact
            }
            if let regular = pool.first(where: { $0.activationPolicy == .regular }) {
                return regular
            }
            return pool.first
        }

        if let url = fileURL, let iconID = Bundle(url: url)?.bundleIdentifier {
            if SteamHandler.handles(iconID) { return SteamHandler.windowOwner(in: apps) }
            if let target = resolvedTargetBundleID(for: url, iconBundleID: iconID), target != iconID {
                if SteamHandler.handles(target) { return SteamHandler.windowOwner(in: apps) }
                return prefer(apps.filter { $0.bundleIdentifier == target && !$0.isTerminated })
            }
            if let app = prefer(apps.filter({ $0.bundleIdentifier == iconID && !$0.isTerminated })) { return app }
        }

        // 2) bundleURL 严格匹配兜底
        if let url = fileURL, let match = prefer(apps.filter { $0.bundleURL == url }) {
            return match
        }

        // 3) 找不到目标：返回 nil（放行给系统），不做标题模糊匹配
        return nil
    }

    static func runningTarget(for bundleID: String) -> NSRunningApplication? {
        let apps = shared.apps()
        if SteamHandler.handles(bundleID) { return SteamHandler.windowOwner(in: apps) }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
           let target = resolvedTargetBundleID(for: url, iconBundleID: bundleID) {
            if SteamHandler.handles(target) { return SteamHandler.windowOwner(in: apps) }
            return apps.first { $0.bundleIdentifier == target && !$0.isTerminated }
        }
        return apps.first { $0.bundleIdentifier == bundleID && !$0.isTerminated }
    }
}
