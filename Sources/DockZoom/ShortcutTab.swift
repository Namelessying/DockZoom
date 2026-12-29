import AppKit
import SwiftUI

/// A single local monitor per tab. Release registered global keys only for the
/// active recording, and always restore registrations when leaving the window.
final class ShortcutRecording: ObservableObject {
    @Published var target: String?
    @Published var message: String?
    private var monitor: Any?

    func begin(_ id: String, settings: SettingsManager) {
        let cancel = target == id
        stop()
        message = nil
        if cancel { return }
        target = id
        HotkeyManager.shared.setRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let id = self.target else { return event }
            if event.keyCode == 53 {
                self.stop()
            } else if let shortcut = KeyboardShortcut.recorded(code: event.keyCode, flags: event.modifierFlags,
                                                                characters: event.charactersIgnoringModifiers) {
                if settings.hotkeyBindings.contains(where: { $0.key != id && $0.value.matches(shortcut) }) {
                    self.message = "DockZoom 已使用这个组合键，请换一个。"
                    return nil
                }
                self.message = nil
                let previous = settings.hotkey(for: id)
                settings.setHotkey(shortcut, for: id)
                self.stop()
                if HotkeyManager.shared.failedRegistrations.contains(id) {
                    settings.setHotkey(previous, for: id)
                    HotkeyManager.shared.reapply()
                    self.message = "系统无法注册这个组合键，已保留原来的设置。"
                }
            } else {
                self.message = "请同时按住 ⌘、⌥、⌃ 或 ⇧，也可以单独使用 F1 到 F20。"
            }
            return nil
        }
    }

    func stop() {
        guard target != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        target = nil
        message = nil
        HotkeyManager.shared.setRecording(false)
    }
}

struct ShortcutTab: View {
    @ObservedObject var model: PanelModel
    @StateObject private var recording = ShortcutRecording()
    @State private var apps: [NamedApplication] = []
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PanelCard {
                VStack(alignment: .leading, spacing: 10) {
                    PanelHeading(title: "全局操作", detail: recording.target == nil ? "点击组合键即可修改" : "按 Esc 取消录入")
                    row(SettingsManager.bossKeyBundleID, title: "全部收起（老板键）", symbol: "rectangle.compress.vertical")
                    Divider()
                    row(SettingsManager.pauseBundleID, title: "暂停或恢复 DockZoom", symbol: "pause.circle")
                    if let message = recording.message {
                        Text(message).font(PanelInk.caption).foregroundStyle(.orange)
                    }
                }
            }
            PanelCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("应用快捷键").font(PanelInk.title)
                        Text("按一次唤出，再按一次收起").font(PanelInk.caption).foregroundStyle(.secondary)
                        Spacer()
                        TextField("搜索应用", text: $query)
                            .textFieldStyle(.roundedBorder).frame(width: 148)
                        PanelIconButton("arrow.clockwise", "刷新应用列表", action: reload)
                    }
                    Divider()
                    ScrollView {
                        LazyVStack(spacing: 7) {
                            let matches = apps.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
                            if matches.isEmpty {
                                Text("没有匹配的应用").foregroundStyle(.secondary).padding()
                            }
                            ForEach(matches) { app in
                                row(app.id, title: app.name, url: app.url)
                                Divider()
                            }
                        }
                    }
                }
            }
        }
        .onAppear { reload() }
        .onDisappear { recording.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in recording.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in recording.stop() }
    }

    private func row(_ id: String, title: String, symbol: String? = nil, url: URL? = nil) -> some View {
        let shortcut = model.settings.hotkey(for: id)
        let selected = recording.target == id
        return HStack(spacing: 10) {
            if let symbol { Image(systemName: symbol).frame(width: 22).foregroundStyle(.secondary) }
            else { AppBadge(url: url, size: 22) }
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer()
            if HotkeyManager.shared.failedRegistrations.contains(id) {
                Text("注册失败").font(PanelInk.caption).foregroundStyle(.orange)
            }
            Button { recording.begin(id, settings: model.settings) } label: {
                Text(selected ? "请按组合键…" : shortcut?.displayString ?? "未设置")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .frame(minWidth: 103)
            }.buttonStyle(PanelButton(prominent: selected)).accessibilityLabel("录入\(title)快捷键")
            PanelIconButton("xmark", "清除\(title)快捷键") {
                recording.stop()
                model.settings.setHotkey(nil, for: id)
                HotkeyManager.shared.reapply()
                model.objectWillChange.send()
            }.disabled(shortcut == nil).opacity(shortcut == nil ? 0 : 1)
        }
    }

    private func reload() {
        recording.stop()
        RunningAppsCache.shared.invalidate()
        let ids = RunningAppsCache.shared.apps().filter { $0.activationPolicy == .regular }
            .compactMap { SteamHandler.settingsBundleID(for: $0.bundleIdentifier) }
        let bound = Set(model.settings.hotkeyBindings.keys)
            .subtracting([SettingsManager.bossKeyBundleID, SettingsManager.pauseBundleID])
        apps = Set(ids).union(bound).map(NamedApplication.init).sorted {
            if bound.contains($0.id) != bound.contains($1.id) { return bound.contains($0.id) }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}
