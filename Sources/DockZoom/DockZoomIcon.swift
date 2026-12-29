import AppKit

/// Read the shipped asset, not the icon cached by Launch Services for an older build.
enum DockZoomIcon {
    static let image = load(from: Bundle.main.bundleURL)

    static func load(from app: URL) -> NSImage? {
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        guard let info = NSDictionary(contentsOf: contents.appendingPathComponent("Info.plist")),
              let name = info["CFBundleIconFile"] as? String,
              !name.isEmpty, !name.contains("/") else { return nil }
        let file = name.hasSuffix(".icns") ? name : name + ".icns"
        let url = contents.appendingPathComponent("Resources").appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url), let icon = NSImage(data: data), icon.isValid else { return nil }
        return icon
    }

    static func install() {
        if let image { NSApp.applicationIconImage = image }
    }

    static func alert() -> NSAlert {
        let panel = NSAlert()
        if let image { panel.icon = image }
        return panel
    }
}
