//
//  HotkeyManager.swift
//  DockZoom
//
//  全局快捷键：为任意应用绑定快捷键，按一次唤出、再按一次隐藏（跳过黑名单）。
//  使用 Carbon RegisterEventHotKey；绑定变更时整体重注册。
//  暂停键另有独立的事件监听备用通道（不依赖 Carbon，合成/真实按键均生效）。
//

import Cocoa
import Carbon.HIToolbox

func keyWatchTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    _ = HotkeyManager.shared.handleKeyWatch(type: type, event: event)
    return Unmanaged.passUnretained(event)
}

/// 同一次按键会从 EventTap 和 Carbon 先后送达，顺序不固定。
struct PauseKeyGate {
    private var last: TimeInterval = -.infinity
    mutating func accept(at now: TimeInterval) -> Bool {
        guard now - last > 0.35 else { return false }
        last = now
        return true
    }
}

final class HotkeyManager {
    static let shared = HotkeyManager()

    private var handlerRef: EventHandlerRef?
    private var refs: [EventHotKeyRef] = []
    private var idToBundle: [UInt32: String] = [:]
    private var started = false

    // 暂停键备用通道：session 事件监听（不依赖 Carbon）
    private var keyTap: CFMachPort?
    private var keyTapSource: CFRunLoopSource?
    private var pauseGate = PauseKeyGate()
    private(set) var failedRegistrations = Set<String>()
    private var pauseShortcut: KeyboardShortcut?
    private var recording = false

    private static let signature: OSType = 0x444B_5A4D   // 'DKZM'

    func start() {
        if !started {
            started = true
            installHandler()
            reapply()
        }
        startKeyWatcher()
    }

    func setRecording(_ active: Bool) {
        guard recording != active else { return }
        recording = active
        reapply()
    }

    /// 录入时先释放全局绑定，让本地控件能收到已绑定的组合键。
    func reapply() {
        for ref in refs {
            UnregisterEventHotKey(ref)
        }
        refs.removeAll()
        idToBundle.removeAll()

        failedRegistrations.removeAll()
        pauseShortcut = nil
        guard !recording, started else { return }
        let bindings = SettingsManager.shared.hotkeyBindings
        pauseShortcut = bindings[SettingsManager.pauseBundleID]
        var index: UInt32 = 1
        for (bundleID, shortcut) in bindings.sorted(by: { $0.key < $1.key }) {
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: index)
            var hotKeyRef: EventHotKeyRef?
            // ⚠️ CGEventFlags 与 Carbon 修饰键掩码是两套位值，必须转换
            //（否则 ⌘/⌥ 组合永远无法触发，只有 ⌃/⇧ 恰好同值能用）
            let status = RegisterEventHotKey(
                UInt32(shortcut.keyCode),
                Self.carbonModifiers(from: shortcut.modifiers),
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &hotKeyRef
            )
            if status == noErr, let ref = hotKeyRef {
                refs.append(ref)
                idToBundle[index] = bundleID
            } else {
                failedRegistrations.insert(bundleID)
                DebugLogger.shared.log("快捷键注册失败: \(bundleID) (\(status))")
            }
            index += 1
        }
        DebugLogger.shared.log("快捷键已重注册：\(idToBundle.count) 个")
    }

    /// 只使用与键盘左右侧无关的系统修饰键位。低位含设备信息，不能混作 Carbon 掩码。
    static func carbonModifiers(from cg: UInt32) -> UInt32 {
        let flags = CGEventFlags(rawValue: UInt64(cg))
        var m: UInt32 = 0
        if flags.contains(.maskCommand) { m |= UInt32(cmdKey) }
        if flags.contains(.maskAlternate) { m |= UInt32(optionKey) }
        if flags.contains(.maskControl) { m |= UInt32(controlKey) }
        if flags.contains(.maskShift) { m |= UInt32(shiftKey) }
        return m
    }

    // MARK: - 暂停键备用监听（不依赖 Carbon 热键投递）

    private func startKeyWatcher() {
        guard keyTap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: keyWatchTapCallback,
            userInfo: nil
        ) else {
            DebugLogger.shared.log("暂停键备用监听创建失败（无辅助功能权限，依赖 Carbon 通道）")
            return
        }
        keyTap = tap
        keyTapSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let source = keyTapSource {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// 事件监听路径：匹配用户设置的暂停键（默认 ⌃⌥⇧⌘F13）
    func handleKeyWatch(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = keyTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type == .keyDown, !recording,
              event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
              let shortcut = pauseShortcut else { return false }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let normGot = Self.normalizedMods(event.flags)
        let normWant = Self.normalizedMods(CGEventFlags(rawValue: UInt64(shortcut.modifiers)))
        guard code == Int64(shortcut.keyCode) else { return false }
        guard normGot == normWant else {
            return false
        }
        return firePause()
    }

    @discardableResult
    private func firePause() -> Bool {
        guard !recording, pauseGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return false }
        NotificationCenter.default.post(name: SettingsManager.togglePauseNotification, object: nil)
        return true
    }

    static func normalizedMods(_ flags: CGEventFlags) -> Set<Int> {
        let modifiers: [CGEventFlags] = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        return Set(modifiers.indices.filter { flags.contains(modifiers[$0]) })
    }

    // MARK: - Carbon 热键

    private func installHandler() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let userData else { return noErr }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard !manager.recording, err == noErr, hotKeyID.signature == HotkeyManager.signature,
                      let bundleID = manager.idToBundle[hotKeyID.id] else {
                    DebugLogger.shared.log("热键触发但映射失败: id=\(hotKeyID.id) err=\(err)")
                    return noErr
                }
                DebugLogger.shared.log("热键触发: id=\(hotKeyID.id) bundle=\(bundleID)")
                if bundleID == SettingsManager.bossKeyBundleID {
                    WindowManager.shared.minimizeAllWindows()
                } else if bundleID == SettingsManager.pauseBundleID {
                    manager.firePause()
                } else {
                    WindowManager.shared.toggleViaHotkey(bundleID: bundleID)
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &handlerRef
        )
        if status != noErr {
            DebugLogger.shared.log("Carbon 热键事件处理器安装失败: \(status)")
        }
    }
}
