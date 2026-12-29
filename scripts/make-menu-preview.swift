// 仅使用固定示例状态渲染真正的开关界面。主窗口和菜单面板由 PanelRenderTests 渲染。
// 在仓库根目录执行 bash scripts/render-previews.sh 可一次生成全部预览图。
import AppKit
import SwiftUI

@main
struct LauncherPreview {
    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        let state = LauncherState()
        state.version = kDockZoomVersion
        state.mode = .running
        state.shortcut = "⌃⌥⇧⌘F13"
        let rect = NSRect(x: 0, y: 0, width: 356, height: 284)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        guard let icon = NSImage(contentsOfFile: "Support/AppIcon.icns") else { exit(1) }
        let host = NSHostingView(rootView: LauncherView(state: state)
            .environment(\.dockZoomArtwork, icon).environment(\.colorScheme, .dark))
        window.contentView = host
        host.frame = rect
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        host.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: rect) else { exit(1) }
        host.cacheDisplay(in: rect, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
        try data.write(to: URL(fileURLWithPath: ".build/ui/launcher.png"))
    }
}
