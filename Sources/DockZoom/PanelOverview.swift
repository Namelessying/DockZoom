import SwiftUI
import AppKit

struct DockStatus: View {
    @ObservedObject var model: PanelModel
    var body: some View {
        let paused = model.settings.paused
        let ready = model.snapshot.working
        HStack(spacing: 6) {
            StatusDot(color: paused ? .secondary : ready ? PanelInk.ok : .orange)
            Text(paused ? "已暂停" : ready ? "运行中" : model.refreshing ? "检查中" : "待授权")
                .font(.system(size: 12, weight: .medium))
        }
    }
}

struct WindowTotals: View {
    @ObservedObject var model: PanelModel
    var compact: Bool
    var body: some View {
        let info = model.overview
        let loaded = model.snapshot.sampledAt != nil
        VStack(alignment: .leading, spacing: compact ? 9 : 12) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(info.filter.heading).font(PanelInk.mono).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text(loaded ? String(info.total) : "—")
                            .font(.system(size: compact ? 42 : 48, weight: .semibold, design: .rounded))
                            .monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
                        if loaded {
                            Text("来自 \(info.rows.count) 个应用").font(PanelInk.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
                if !compact { PanelSegments(selection: $model.filter).padding(.bottom, 6) }
            }
            let visible = info.filter == .minimized ? 0 : info.visible
            let minimized = info.filter == .visible ? 0 : info.minimized
            WindowMeter(visible: visible, minimized: minimized, limit: max(1, info.total))
                .frame(height: compact ? 5 : 6)
            HStack(spacing: 17) {
                legend("可见", value: info.visible, color: PanelInk.accent, filter: .visible)
                legend("已收起", value: info.minimized, color: PanelInk.folded, filter: .minimized)
                Spacer(minLength: 0)
                if let date = model.snapshot.sampledAt {
                    Text(date, style: .time).font(PanelInk.mono).foregroundStyle(.secondary)
                        .help("上次刷新时间")
                }
            }
        }
        .help("统计当前桌面的可见窗口和未隐藏应用中可识别的最小化窗口。")
    }

    private func legend(_ text: String, value: Int, color: Color, filter: WindowFilter) -> some View {
        Button {
            model.filter = model.filter == filter ? .all : filter
        } label: {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                Text(text).foregroundStyle(.secondary).font(PanelInk.caption)
                Text(model.snapshot.sampledAt == nil ? "—" : "\(value)").font(PanelInk.mono.bold())
            }
        }
        .buttonStyle(.plain).accessibilityLabel("\(text) \(value) 个窗口")
        .accessibilityAddTraits(model.filter == filter ? .isSelected : [])
    }
}

private struct WindowMeter: View {
    let visible: Int
    let minimized: Int
    let limit: Int

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width / CGFloat(max(1, limit))
            let gap: CGFloat = visible > 0 && minimized > 0 ? 2 : 0
            HStack(spacing: gap) {
                if visible > 0 {
                    RoundedRectangle(cornerRadius: 2).fill(PanelInk.accent)
                        .frame(width: max(0, width * CGFloat(visible) - gap / 2))
                }
                if minimized > 0 {
                    RoundedRectangle(cornerRadius: 2).fill(PanelInk.folded)
                        .frame(width: max(0, width * CGFloat(minimized) - gap / 2))
                }
            }
        }
        .background(Color.primary.opacity(0.105), in: RoundedRectangle(cornerRadius: 2))
        .accessibilityHidden(true)
    }
}

struct AppBadge: View {
    let url: URL?
    var size: CGFloat = 20
    var body: some View {
        Group {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().interpolation(.high)
            } else {
                Image(systemName: "macwindow").foregroundStyle(.secondary)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct WindowBreakdown: View {
    @ObservedObject var model: PanelModel
    var compact: Bool
    var openPermissions: () -> Void
    var body: some View {
        let info = model.overview
        let maxCount = info.rows.first?.count(info.filter) ?? 1
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("应用分布").font(PanelInk.title)
                if !info.rows.isEmpty { Text("\(info.rows.count)").font(PanelInk.mono) }
                Spacer()
                if !compact {
                    Text("可见").frame(width: 38)
                    Text("已收起").frame(width: 50)
                }
                Text(info.filter == .all ? "合计" : "数量").frame(width: 30)
            }.foregroundStyle(.secondary).font(PanelInk.mono)
            if !info.rows.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(info.rows) { app in
                            VStack(spacing: 0) {
                                HStack(spacing: 8) {
                                    AppBadge(url: app.url, size: compact ? 20 : 23)
                                    Text(app.name).lineLimit(1).truncationMode(.middle)
                                        .font(.system(size: 12, weight: .medium))
                                        .frame(width: compact ? 96 : 115, alignment: .leading)
                                        .help(app.name)
                                    WindowMeter(visible: info.filter == .minimized ? 0 : app.visible,
                                                minimized: info.filter == .visible ? 0 : app.minimized, limit: maxCount)
                                        .frame(height: 4)
                                    if !compact {
                                        Text("\(app.visible)").foregroundStyle(.secondary).frame(width: 38)
                                        Text("\(app.minimized)").foregroundStyle(.secondary).frame(width: 50)
                                    }
                                    Text("\(app.count(info.filter))").fontWeight(.semibold).frame(width: 30)
                                }
                                .font(PanelInk.mono).frame(height: compact ? 37 : 42)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(app.name)，可见 \(app.visible)，已收起 \(app.minimized)")
                                if app.id != info.rows.last?.id { Divider() }
                            }
                        }
                    }
                }
                .id(info.filter)
            } else {
                VStack(spacing: 10) {
                    if model.refreshing && model.snapshot.sampledAt == nil {
                        ProgressView().controlSize(.small)
                        Text("正在读取窗口")
                    } else if !model.snapshot.working {
                        Image(systemName: "hand.raised").font(.system(size: 21))
                        Text("允许辅助功能后即可查看窗口")
                        Button("查看权限", action: openPermissions).buttonStyle(PanelButton())
                    } else {
                        Image(systemName: "macwindow").font(.system(size: 23))
                        Text(info.filter == .minimized ? "暂时没有收起的窗口" : "当前范围没有窗口")
                        if info.filter != .all {
                            Button("显示全部") { model.filter = .all }.buttonStyle(PanelButton())
                        }
                    }
                }
                .font(PanelInk.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct QuickControls: View {
    @ObservedObject var model: PanelModel
    var body: some View {
        VStack(spacing: 3) {
            PanelSwitch(icon: "rectangle.stack", title: "悬停预览", isOn: model.binding(\.hoverPreviewEnabled))
            Divider()
            PanelSwitch(icon: "waveform.path", title: "摇窗聚焦", isOn: model.binding(\.shakeToFocusEnabled))
        }
    }
}

struct PauseButton: View {
    @ObservedObject var model: PanelModel
    var body: some View {
        let paused = model.settings.paused
        Button(action: model.togglePause) {
            Label(paused ? "恢复" : "暂停", systemImage: paused ? "play.fill" : "pause.fill")
        }.buttonStyle(PanelButton(prominent: paused))
    }
}

struct OverviewTab: View {
    @ObservedObject var model: PanelModel
    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                PanelCard(fillHeight: true) { WindowTotals(model: model, compact: false) }
                PanelCard(fillHeight: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            DockStatus(model: model)
                            Spacer()
                            PauseButton(model: model)
                        }
                        Divider()
                        QuickControls(model: model)
                    }
                }.frame(width: 224)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                PanelCard { WindowBreakdown(model: model, compact: false) { model.tab = .general } }
                sidebar.frame(width: 224)
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 12) {
            PanelCard {
                VStack(alignment: .leading, spacing: 0) {
                    PanelHeading(title: "系统权限")
                    Spacer(minLength: 8)
                    permission("辅助功能", model.snapshot.working)
                    Spacer(minLength: 8)
                    permission("屏幕录制", model.snapshot.screenAccess, optional: true)
                    Spacer(minLength: 8)
                    Button { model.tab = .general } label: {
                        HStack {
                            Text("管理权限")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption2)
                        }
                    }.buttonStyle(PanelButton())
                }
            }
            PanelCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("快捷键").font(PanelInk.title)
                        Spacer()
                        PanelIconButton("slider.horizontal.3", "编辑快捷键") { model.tab = .shortcuts }
                    }
                    Spacer(minLength: 8)
                    shortcut("暂停或恢复", SettingsManager.pauseBundleID)
                    Spacer(minLength: 8)
                    Divider()
                    Spacer(minLength: 8)
                    shortcut("全部收起", SettingsManager.bossKeyBundleID)
                }
            }
        }
    }

    private func permission(_ title: String, _ granted: Bool, optional: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(granted ? PanelInk.ok : Color.secondary)
            Text(granted ? "可用" : optional ? "可选" : "待授权").foregroundStyle(.secondary)
        }.font(PanelInk.caption)
    }

    private func shortcut(_ title: String, _ id: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 5)
            Text(model.settings.hotkey(for: id)?.displayString ?? "未设置")
                .font(PanelInk.mono).lineLimit(1).foregroundStyle(.secondary)
        }.font(PanelInk.caption)
    }
}

struct CompactPanel: View {
    @ObservedObject var model: PanelModel
    let height: CGFloat
    let open: (PanelTab) -> Void

    var body: some View {
        VStack(spacing: 15) {
            HStack(spacing: 9) {
                DockZoomBadge(size: 26)
                Text("DockZoom").font(PanelInk.title)
                Spacer(minLength: 0)
                PanelSegments(selection: $model.filter)
            }
            WindowTotals(model: model, compact: true)
            Divider()
            WindowBreakdown(model: model, compact: true) { open(.general) }
            if height > 465 {
                Divider()
                QuickControls(model: model)
            }
            Divider()
            HStack(spacing: 8) {
                Button { open(.overview) } label: { Label("总览", systemImage: "house") }
                    .buttonStyle(PanelButton())
                Spacer()
                DockStatus(model: model)
                Spacer()
                PauseButton(model: model)
                PanelIconButton("gearshape", "打开设置") { open(.general) }
            }
        }
        .padding(16)
        .frame(width: 356, height: height)
        .background(PanelSurface())
        .preferredColorScheme(model.appearance.scheme)
    }
}
