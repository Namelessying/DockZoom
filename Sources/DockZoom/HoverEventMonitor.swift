//
//  HoverEventMonitor.swift
//  DockZoom
//
//  Dock 图标悬停监听：只读系统事件，鼠标静止后也能按时显示预览。
//

import Cocoa

func hoverEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    HoverEventMonitor.shared.handleEvent(type: type, event: event)
    return Unmanaged.passUnretained(event)
}

/// All calls happen on the main run loop. Same-icon movement does not reset the timer.
final class HoverDelay {
    private(set) var pid: pid_t?
    private var work: DispatchWorkItem?
    private let interval: TimeInterval

    init(interval: TimeInterval = 0.5) { self.interval = interval }

    func enter(pid: pid_t, show: @escaping () -> Void) {
        guard pid != self.pid else { return }
        leave()
        self.pid = pid
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.pid == pid else { return }
            self.work = nil
            show()
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: item)
    }

    func leave() {
        work?.cancel()
        work = nil
        pid = nil
    }
}

final class HoverEventMonitor {
    static let shared = HoverEventMonitor()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var isHandling = false
    private let delay = HoverDelay()
    private var liveCheck: DispatchWorkItem?

    func start() {
        guard SettingsManager.shared.hoverPreviewEnabled, eventTap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.mouseMoved.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: hoverEventTapCallback,
            userInfo: nil
        ) else {
            DebugLogger.shared.log("悬停监听 EventTap 创建失败")
            return
        }
        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let source = runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        DebugLogger.shared.log("HoverEventMonitor 已启动")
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
        cancel()
    }

    func cancel() {
        delay.leave()
        liveCheck?.cancel()
        liveCheck = nil
        PreviewBarController.shared.hide()
    }

    func handleEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard type == .mouseMoved, !isHandling, SettingsManager.shared.hoverPreviewEnabled else { return }
        let location = event.location
        let dock = DockEventMonitor.shared
        if DockPositionManager.shared.needsLiveHitTest && dock.isInDockRegion(location) {
            // Let magnification settle. Never block a mouse event with a synchronous AX read.
            liveCheck?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.track(at: Self.currentPoint, live: true) }
            liveCheck = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.055, execute: item)
        } else {
            liveCheck?.cancel()
            track(at: location, live: false)
        }
    }

    private static var currentPoint: CGPoint {
        ScreenLocator.cgPoint(fromAppKitGlobal: NSEvent.mouseLocation)
    }

    private func track(at point: CGPoint, live: Bool) {
        guard eventTap != nil, !isHandling else { return }
        isHandling = true
        defer { isHandling = false }
        let preview = PreviewBarController.shared
        guard let icon = DockEventMonitor.shared.hitTestIcon(at: point, liveFallback: live),
              let app = RunningAppsCache.bestMatch(for: icon.fileURL, title: icon.title) else {
            delay.leave()
            preview.mouseMovedOutside(point: point)
            return
        }
        if SettingsManager.shared.shouldSkipDockHandling(bundleID: app.bundleIdentifier, iconBundleID: icon.bundleID) {
            cancel()
            return
        }
        let pid = app.processIdentifier
        guard pid != delay.pid else { return }
        if preview.keepVisible(for: pid) {
            delay.enter(pid: pid) {}
            return
        }
        preview.hide()
        delay.enter(pid: pid) { [weak self] in
            guard let self, self.eventTap != nil, !app.isTerminated,
                  SettingsManager.shared.hoverPreviewEnabled, !SettingsManager.shared.paused,
                  let current = DockEventMonitor.shared.hitTestIcon(at: Self.currentPoint, liveFallback: true),
                  current.fileURL == icon.fileURL,
                  !SettingsManager.shared.shouldSkipDockHandling(bundleID: app.bundleIdentifier, iconBundleID: current.bundleID)
            else { self?.delay.leave(); return }
            preview.show(for: app, iconRect: current.rect)
        }
    }
}
