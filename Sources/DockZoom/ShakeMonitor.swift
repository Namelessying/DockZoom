//
//  ShakeMonitor.swift
//  DockZoom
//
//  摇窗聚焦：按住窗口快速横向摇晃 → 最小化其它窗口；再次摇晃 → 恢复。
//  检测阈值（来自 DockMinimize 经验）：≥3 次方向变化、每段位移 ≥34px、1.05s 内、冷却 1s。
//

import Cocoa

struct WindowShake {
    private var anchor: CGRect?
    private var peakTime: TimeInterval = 0
    private var reversals: [TimeInterval] = []
    private var direction = 0
    private var triggered = false

    mutating func moved(_ frame: CGRect, at now: TimeInterval) -> Bool {
        guard !triggered else { return false }
        guard let previous = anchor, previous.size == frame.size else {
            anchor = frame
            reversals.removeAll(keepingCapacity: true)
            direction = 0
            return false
        }
        let dx = frame.minX - previous.minX
        // Follow the extreme point of a stroke, including the last few pixels
        // before the user reverses. Ignore small jitters on the way back.
        if (direction > 0 && dx > 0) || (direction < 0 && dx < 0) {
            anchor = frame
            peakTime = now
            return false
        }
        guard abs(dx) >= 34 else { return false }
        let next = dx > 0 ? 1 : -1
        if direction != 0 && direction != next {
            // Count all three return strokes, including the duration of the
            // first one. A slow, deliberate drag must not focus the desktop.
            reversals.append(peakTime)
            reversals.removeAll { now - $0 > 1.05 }
        }
        direction = next
        anchor = frame
        peakTime = now
        triggered = reversals.count >= 3
        return triggered
    }
}

func shakeEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    ShakeMonitor.shared.handleEvent(type: type, event: event)
    return Unmanaged.passUnretained(event)
}

final class ShakeMonitor {
    static let shared = ShakeMonitor()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private var targetID: CGWindowID?
    private var gesture = WindowShake()
    private var lastSample: TimeInterval = 0
    private var lastShake: TimeInterval = -.infinity
    private var startX: CGFloat = 0

    func start() {
        guard eventTap == nil else { return }
        let mask = CGEventMask(
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue)
        )
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,    // 只监听，不拦截
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: shakeEventTapCallback,
            userInfo: nil
        ) else {
            DebugLogger.shared.log("摇窗监听 EventTap 创建失败")
            return
        }
        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let source = runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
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
        targetID = nil
    }

    func handleEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            targetID = nil
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        switch type {
        case .leftMouseDown:
            targetID = nil
            guard now - lastShake > 1 else { return }
            // The window number is already part of a mouse event. No AX query
            // or full WindowServer listing is needed for ordinary clicks.
            let value = event.getIntegerValueField(.mouseEventWindowUnderMousePointer)
            guard let id = CGWindowID(exactly: value), id > 0 else { return }
            targetID = id
            gesture = WindowShake()
            startX = event.location.x
            lastSample = 0
        case .leftMouseDragged:
            guard let id = targetID, now - lastSample >= 0.025,
                  lastSample > 0 || abs(event.location.x - startX) > 3 else { return }
            lastSample = now
            guard let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
                  let window = list.first, WindowStateTracker.isLikelyVisibleWindow(window),
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  gesture.moved(rect, at: now) else { return }
            targetID = nil
            lastShake = now
            DebugLogger.shared.log("摇窗聚焦触发 (pid=\(pid))")
            WindowManager.shared.handleShake(shakenWindow: (pid, id))
        case .leftMouseUp:
            targetID = nil
        default:
            break
        }
    }
}
