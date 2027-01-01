import SwiftUI
import AppKit

/// Full-colour app identity in the main window, the popover and both utilities.
/// The status item keeps a separate monochrome template for macOS tinting.
struct DockZoomBadge: View {
    let size: CGFloat
    @Environment(\.dockZoomArtwork) private var artwork
    var body: some View {
        Group {
            if let icon = artwork ?? DockZoomIcon.image {
                Image(nsImage: icon).resizable().interpolation(.high)
                    // At toolbar sizes the system icon shadow ends in a visible square.
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.21, style: .continuous)
                        .inset(by: size <= 32 ? size * 0.09 : 0))
            } else {
                DockMark().padding(size * 0.1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct DockZoomArtworkKey: EnvironmentKey {
    static var defaultValue: NSImage? { nil }
}

extension EnvironmentValues {
    var dockZoomArtwork: NSImage? {
        get { self[DockZoomArtworkKey.self] }
        set { self[DockZoomArtworkKey.self] = newValue }
    }
}

/// One outline in top-left coordinates for the iconset and status item.
struct DockMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let small = rect.width < 26 || rect.width > 630
        let radius: CGFloat = small ? 14 : 13
        let border: CGFloat = small ? 10.5 : 7
        let box = CGRect(x: 4, y: 8, width: 92, height: 65)
        let frame = Path(roundedRect: box, cornerRadius: radius, style: .continuous)
        p.addPath(frame.strokedPath(StrokeStyle(lineWidth: border)))
        if !small {
            for x: CGFloat in [17, 27, 37] {
                p.addEllipse(in: CGRect(x: x - 3, y: 18, width: 6, height: 6))
            }
        }
        p.addRect(CGRect(x: 4 + border / 2, y: small ? 26 : 29, width: 92 - border, height: small ? 9 : 4))
        p.addRoundedRect(in: CGRect(x: 27, y: 87, width: 46, height: 9), cornerSize: CGSize(width: 4.5, height: 4.5))
        let side = min(rect.width, rect.height)
        return p.applying(CGAffineTransform(translationX: rect.midX - 0.50 * side, y: rect.midY - 0.50 * side)
            .scaledBy(x: side / 100, y: side / 100))
    }

    static var statusImage: NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(NSColor.black.cgColor)
            context.addPath(DockMark().path(in: rect).cgPath)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "DockZoom"
        return image
    }
}
