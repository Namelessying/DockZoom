import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private init() {
        let size = NSSize(width: 814, height: 590)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "DockZoom"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: SettingsRootView(model: .shared))
        host.sizingOptions = []
        window.contentView = host
        window.setFrame(NSRect(origin: .zero, size: size), display: false)
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("No storyboard") }

    func show(_ tab: PanelTab = .overview) {
        PanelModel.shared.tab = tab
        PanelModel.shared.setVisible(true, popover: false)
        window?.deminiaturize(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        PanelModel.shared.setVisible(false, popover: false)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        PanelModel.shared.setVisible(false, popover: false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        PanelModel.shared.setVisible(true, popover: false)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        PanelModel.shared.refresh()
    }
}

struct SettingsRootView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                DockZoomBadge(size: 28)
                Text("DockZoom").font(.system(size: 14, weight: .semibold))
                Spacer()
                PanelIconButton("arrow.clockwise", "刷新窗口和权限") { model.refresh() }
                    .disabled(model.refreshing || (model.tab != .overview && model.tab != .general))
                PanelIconButton("gearshape", "通用设置") { model.tab = .general }
                    .keyboardShortcut(",", modifiers: .command)
            }
            .padding(.leading, 72)
            .frame(height: 33)
            .overlay { PanelSegments(selection: $model.tab) }
            Group {
                switch model.tab {
                case .overview: OverviewTab(model: model)
                case .general: GeneralTab(model: model)
                case .shortcuts: ShortcutTab(model: model)
                case .excluded: ExcludedTab(model: model)
                case .about: AboutTab(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.top, 10)
        .padding([.horizontal, .bottom], 18)
        .frame(width: 814, height: 590)
        .background(PanelSurface())
        .ignoresSafeArea()
        .preferredColorScheme(model.appearance.scheme)
    }
}

private struct GeneralTab: View {
    @ObservedObject var model: PanelModel
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            options
        }
    }

    private var options: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                PanelCard(fillHeight: true) {
                    VStack(alignment: .leading, spacing: 14) {
                        PanelHeading(title: "启动与外观")
                        PanelSwitch(icon: "power", title: "登录时启动", isOn: model.loginBinding)
                        if let error = model.loginError {
                            Text(error).font(.caption).foregroundStyle(.orange)
                        }
                        Divider()
                        PanelSwitch(icon: "menubar.rectangle", title: "显示菜单栏图标",
                                    hint: "隐藏后，双击 DockZoom 仍可打开总览。", isOn: model.binding(\.menuBarIconVisible))
                        Divider()
                        HStack(spacing: 9) {
                            Image(systemName: "circle.lefthalf.filled")
                                .foregroundStyle(.secondary).frame(width: 18)
                            Text("外观").font(.system(size: 13, weight: .medium))
                            Spacer()
                            PanelSegments(selection: $model.appearance)
                        }
                    }
                }
                PanelCard(fillHeight: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        PanelHeading(title: "系统权限")
                        access("辅助功能", detail: model.snapshot.trusted && !model.snapshot.working
                               ? "系统已授权，但暂时无法读取 Dock。请检查授权或重新勾选。"
                               : "用于识别 Dock 点击和操作窗口。", granted: model.snapshot.working,
                               request: { AccessibilityManager.shared.promptIfNeeded() },
                               open: { AccessibilityManager.shared.openSettings() })
                        Divider()
                        access("屏幕录制", detail: "仅在显示缩略图时需要。关闭后仍可使用窗口标题。",
                               granted: model.snapshot.screenAccess,
                               request: { ScreenCaptureManager.shared.requestPermission() },
                               open: { ScreenCaptureManager.shared.openPermissionSettings() })
                    }
                }.frame(width: 336)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                PanelCard(fillHeight: true) {
                    VStack(alignment: .leading, spacing: 9) {
                        PanelHeading(title: "窗口操作")
                        PanelSwitch(icon: "waveform.path", title: "摇窗聚焦",
                                    hint: "拖动窗口左右摇晃，收起其他窗口。再摇一次恢复。",
                                    isOn: model.binding(\.shakeToFocusEnabled))
                        Divider()
                        PanelSwitch(icon: "rectangle.stack", title: "悬停预览",
                                    hint: "在 Dock 图标上停留半秒后显示窗口。", isOn: model.binding(\.hoverPreviewEnabled))
                        Divider()
                        Group {
                            PanelSwitch(icon: "timer", title: "延长预览停留时间", isOn: model.binding(\.previewStaysVisible))
                            Divider()
                            PanelSwitch(icon: "macwindow", title: "单独控制窗口",
                                        hint: "开启后，点击预览可收起或恢复单个窗口。",
                                        isOn: model.binding(\.enableIndependentWindowControl))
                        }.disabled(!model.settings.hoverPreviewEnabled)
                    }
                }
                PanelCard(fillHeight: true) {
                    VStack(alignment: .leading, spacing: 16) {
                        UpdateControls()
                        Divider()
                        PanelSwitch(icon: "doc.text", title: "写入本地日志",
                                    hint: "记录应用名、操作和错误，便于排查问题。",
                                    isOn: model.binding(\.logEnabled))
                        Button("打开日志文件夹") { DebugLogger.shared.openLogDirectory() }
                            .buttonStyle(PanelButton())
                    }
                }.frame(width: 336)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func access(_ title: String, detail: String, granted: Bool,
                        request: @escaping () -> Void, open: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer()
                StatusDot(color: granted ? PanelInk.ok : .secondary)
                Text(granted ? "可用" : "未就绪").font(PanelInk.caption).foregroundStyle(.secondary)
            }
            Text(detail).font(PanelInk.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if !granted { Button("请求授权", action: request) }
                Button("打开系统设置", action: open)
            }.buttonStyle(PanelButton())
        }
    }
}

struct UpdateControls: View {
    @ObservedObject private var updater = UpdateChecker.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            PanelHeading(title: "更新与诊断", detail: "v\(kDockZoomVersion)")
            PanelSwitch(icon: "arrow.triangle.2.circlepath", title: "自动更新到最新正式版",
                        hint: "每天检查，验证通过后安装并重启 DockZoom。",
                        isOn: Binding(get: { updater.automatic }, set: updater.setAutomatic))
                .disabled(updater.installing)
            HStack(spacing: 6) {
                Button("检查更新") { updater.check(manual: true) }
                    .buttonStyle(PanelButton()).disabled(updater.busy)
                VStack(alignment: .leading, spacing: 2) {
                    if !updater.status.isEmpty {
                        Text(updater.status).lineLimit(2).help(updater.status)
                    }
                    if let date = updater.lastCheck {
                        Text("上次检查 \(date.formatted(.dateTime.month().day().hour().minute()))")
                    }
                }.font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}

struct NamedApplication: Identifiable {
    let id: String
    let name: String
    let url: URL?

    init(id: String) {
        self.id = id
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        url = app
        name = app.map { FileManager.default.displayName(atPath: $0.path) as NSString }?.deletingPathExtension ?? id
    }
}

private struct ExcludedTab: View {
    @ObservedObject var model: PanelModel
    @State private var entries: [NamedApplication] = []
    @State private var error: String?
    var body: some View {
        PanelCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("排除应用").font(PanelInk.title)
                        Text("保留系统的 Dock 点击行为，并关闭这些应用的悬停预览。")
                            .font(PanelInk.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(action: add) { Label("添加应用", systemImage: "plus") }.buttonStyle(PanelButton())
                }
                Divider()
                if let error { Text(error).foregroundStyle(.orange) }
                if entries.isEmpty {
                    VStack(spacing: 9) {
                        Image(systemName: "app.dashed").font(.system(size: 29))
                        Text("还没有排除的应用")
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(entries) { app in
                                HStack(spacing: 12) {
                                    AppBadge(url: app.url, size: 30)
                                    Text(app.name).lineLimit(1)
                                    Text(app.id).font(PanelInk.mono).foregroundStyle(.secondary).lineLimit(1)
                                    Spacer()
                                    Button("移除") {
                                        model.settings.removeBlacklist(app.id)
                                        reload()
                                    }.buttonStyle(PanelButton())
                                }
                                Divider()
                            }
                        }
                    }
                }
            }
        }.onAppear { reload() }
    }

    private func reload() {
        entries = model.settings.blacklistedBundleIDs.map(NamedApplication.init)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.prompt = "排除"
        guard panel.runModal() == .OK else { return }
        error = nil
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier else {
                error = "无法识别 \(url.lastPathComponent) 的应用标识。"
                continue
            }
            model.settings.addBlacklist(id)
        }
        reload()
    }
}

private struct AboutTab: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        PanelCard {
            VStack(spacing: 15) {
                Spacer()
                DockZoomBadge(size: 102)
                Text("DockZoom").font(.system(size: 25, weight: .semibold, design: .rounded))
                Text("v\(kDockZoomVersion)").font(PanelInk.mono).foregroundStyle(.secondary)
                Text("点击 Dock 图标收起窗口，再点一次恢复。")
                    .font(.system(size: 14))
                HStack(spacing: 10) {
                    Button("检查更新") { UpdateChecker.shared.check(manual: true) }
                    Button("项目主页 ↗") { NSWorkspace.shared.open(URL(string: "https://github.com/Namelessying/DockZoom")!) }
                    Button("退出 DockZoom") { NSApp.terminate(nil) }
                }.buttonStyle(PanelButton())
                Spacer()
                Text("© 2026 DockZoom   ·   MITNC-1.1").font(PanelInk.mono)
                Text("设计与功能参考   Token Monitor  ·  DockMinimize  ·  GetBackMyWindows  ·  DockMinimizer  ·  DockDoor  ·  alt-tab-macos")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity)
        }
    }
}
