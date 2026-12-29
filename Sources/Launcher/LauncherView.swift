import AppKit
import SwiftUI

final class LauncherState: ObservableObject {
    enum Mode {
        case stopped, starting, running, paused, unavailable

        var label: String {
            switch self {
            case .stopped: return "未运行"
            case .starting: return "正在连接"
            case .running: return "运行中"
            case .paused: return "已暂停"
            case .unavailable: return "未收到状态"
            }
        }

        var canToggle: Bool { self == .running || self == .paused }
    }

    @Published var mode: Mode = .starting
    @Published var shortcut: String?
    @Published var version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    var toggle: () -> Void = {}
    var open: () -> Void = {}
    var quit: () -> Void = {}
    var uninstall: () -> Void = {}
}

struct LauncherView: View {
    @ObservedObject var state: LauncherState

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 9) {
                DockZoomBadge(size: 26)
                Text("DockZoom").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("v\(state.version)").font(PanelInk.mono).foregroundStyle(.secondary)
            }
            PanelCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 9) {
                        StatusDot(color: state.mode == .running ? PanelInk.ok : .secondary)
                        Text(state.mode.label).font(.system(size: 22, weight: .semibold))
                        Spacer()
                        if state.mode.canToggle {
                            Button(action: state.toggle) {
                                Label(state.mode == .paused ? "恢复" : "暂停",
                                      systemImage: state.mode == .paused ? "play.fill" : "pause.fill")
                            }.buttonStyle(PanelButton(prominent: state.mode == .paused))
                        }
                    }
                    Divider()
                    HStack {
                        if state.mode.canToggle {
                            Text("暂停或恢复")
                            Spacer()
                            Text(state.shortcut ?? "未设置快捷键").font(PanelInk.mono)
                        } else {
                            Text(state.mode == .unavailable ? "主程序未响应，可尝试重新打开。" : "启动后可在这里控制 DockZoom。")
                        }
                    }.font(PanelInk.caption).foregroundStyle(.secondary)
                }
            }
            Button(action: state.open) {
                HStack {
                    Label(state.mode == .stopped ? "启动并打开总览" : "打开总览", systemImage: "macwindow")
                    Spacer()
                    Image(systemName: "arrow.up.right")
                }.frame(height: 35)
            }
            .buttonStyle(PanelButton(prominent: true))
            HStack {
                Button("退出 DockZoom", action: state.quit).disabled(state.mode == .stopped)
                Spacer()
                Button("卸载…", action: state.uninstall)
            }
            .buttonStyle(.plain).foregroundStyle(.secondary).font(PanelInk.caption)
        }
        .padding(20)
        .frame(width: 356, height: 284)
        .background(PanelSurface())
    }
}
