import AppKit
import SwiftUI
import XCTest
@testable import DockZoom

/// Opt-in native renders with fixture data. No screenshots, AX queries or changes
/// to the running DockZoom preferences. Outputs stay in the requested directory.
final class PanelRenderTests: XCTestCase {
    @MainActor
    func testRenderPanels() throws {
        guard let path = ProcessInfo.processInfo.environment["DOCKZOOM_RENDER_DIR"] else {
            throw XCTSkip("Set DOCKZOOM_RENDER_DIR to export native UI previews")
        }
        _ = NSApplication.shared
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "PanelRenderTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsManager(defaults: defaults)
        let groups: [AppWindowCount] = [
            ("com.apple.finder", "访达", 4, 2),
            ("com.apple.Safari", "Safari", 3, 1),
            ("com.apple.Preview", "预览", 2, 1),
            ("com.apple.Notes", "备忘录", 2, 0),
            ("com.apple.Terminal", "终端", 0, 1),
            ("com.apple.TextEdit", "文本编辑", 1, 0),
            ("com.apple.calculator", "计算器", 1, 0)
        ].map { id, name, visible, minimized in
            AppWindowCount(id: id, name: name, visible: visible, minimized: minimized,
                        url: NSWorkspace.shared.urlForApplication(withBundleIdentifier: id))
        }

        let model = PanelModel(settings: settings, snapshot: PanelSnapshot(
            groups: groups, trusted: true, working: true, screenAccess: true, sampledAt: Date()
        ))
        let iconURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Support/AppIcon.icns")
        let icon = try XCTUnwrap(NSImage(contentsOf: iconURL))
        func export<V: View>(_ view: V, _ name: String, _ scheme: ColorScheme, width: Int, height: Int) throws {
            let frame = CGRect(x: 0, y: 0, width: width, height: height)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: view.environment(\.dockZoomArtwork, icon).environment(\.colorScheme, scheme))
            window.contentView = host
            host.frame = frame
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.09))
            host.displayIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: frame))
            host.cacheDisplay(in: frame, to: rep)
            XCTAssertEqual(host.bounds.width, CGFloat(width), name)
            XCTAssertEqual(host.bounds.height, CGFloat(height), name)
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            window.close()
            try data.write(to: directory.appendingPathComponent(name + ".png"))
        }
        for scheme in [ColorScheme.dark, .light] {
            let suffix = scheme == .dark ? "" : "-light"
            model.tab = .overview
            try export(CompactPanel(model: model, height: 550, open: { _ in }), "menu-bar" + suffix, scheme, width: 356, height: 550)
            try export(SettingsRootView(model: model), "settings" + suffix, scheme, width: 814, height: 590)
            model.tab = .about
            try export(SettingsRootView(model: model), "about" + suffix, scheme, width: 814, height: 590)
            model.tab = .general
            try export(SettingsRootView(model: model), "general" + suffix, scheme, width: 814, height: 590)
        }
        model.filter = .minimized
        try export(CompactPanel(model: model, height: 360, open: { _ in }), "short", .dark, width: 356, height: 360)
        let empty = PanelModel(settings: settings)
        try export(CompactPanel(model: empty, height: 550, open: { _ in }), "empty", .dark, width: 356, height: 550)
    }
}
