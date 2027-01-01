import SwiftUI

enum PanelInk {
    static let line = Color.primary.opacity(0.13)
    static let accent = Color(red: 0.29, green: 0.57, blue: 0.97)
    static let folded = Color(red: 0.49, green: 0.68, blue: 0.71)
    static let ok = Color(red: 0.27, green: 0.74, blue: 0.57)
    static let mono = Font.system(size: 11, weight: .medium, design: .monospaced)
    static let title = Font.system(size: 13, weight: .semibold)
    static let caption = Font.system(size: 12)
}

struct PanelSurface: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body: some View {
        let dark = scheme == .dark
        ZStack {
            if !solid { Rectangle().fill(.ultraThinMaterial) }
            (dark ? Color(red: 0.063, green: 0.066, blue: 0.075)
                  : Color(red: 0.955, green: 0.963, blue: 0.977)).opacity(solid ? 1 : 0.93)
            if !solid {
                RadialGradient(colors: [PanelInk.accent.opacity(dark ? 0.085 : 0.065), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 310)
                RadialGradient(colors: [PanelInk.folded.opacity(0.047), .clear],
                               center: .bottomTrailing, startRadius: 4, endRadius: 230)
            }
        }.ignoresSafeArea().accessibilityHidden(true)
    }
}

struct PanelCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    let content: Content
    let fillHeight: Bool
    init(fillHeight: Bool = false, @ViewBuilder content: () -> Content) {
        self.content = content()
        self.fillHeight = fillHeight
    }
    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil,
                   alignment: fillHeight ? .topLeading : .leading)
            .padding(17)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(scheme == .dark ? Color.white.opacity(0.043) : Color.white.opacity(0.86)))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.37 : 0.135), lineWidth: 1))
    }
}

struct PanelButton: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    var prominent = false
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration, dark: scheme == .dark, prominent: prominent, compact: compact)
    }

    struct Content: View {
        var configuration: ButtonStyle.Configuration
        let dark: Bool
        let prominent: Bool
        let compact: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            let active = hovered && enabled
            let bg = Color.primary.opacity(configuration.isPressed ? 0.17 : active ? 0.11 : 0.058)
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(prominent ? (dark ? Color.black : Color.white) : Color.primary)
                .padding(.horizontal, compact ? 0 : 11)
                .frame(minWidth: 29, minHeight: 29)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(prominent ? Color.primary.opacity(active ? 0.85 : 1) : bg))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(PanelInk.line))
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.45)
                .onHover { hovered = $0 }
        }
    }
}

struct PanelIconButton: View {
    let icon: String
    let title: String
    let action: () -> Void
    init(_ icon: String, _ title: String, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.action = action
    }
    var body: some View {
        Button(action: action) { Image(systemName: icon).frame(width: 18, height: 16) }
            .buttonStyle(PanelButton(compact: true))
            .accessibilityLabel(title).help(title)
    }
}

struct PanelSegments<Value: CaseIterable & Identifiable & RawRepresentable & Hashable>: View where Value.RawValue == String {
    @Binding var selection: Value
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var hover: Value?
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(Value.allCases)) { item in
                let active = item == selection
                Button {
                    withAnimation(reduce ? nil : .easeOut(duration: 0.14)) { selection = item }
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 12, weight: active ? .semibold : .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(active ? Color.primary : Color.secondary)
                        .padding(.horizontal, 11)
                        .frame(height: 25)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(active ? (scheme == .dark ? Color.white.opacity(0.185) : Color.white)
                                  : Color.primary.opacity(hover == item ? 0.07 : 0)))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(active ? PanelInk.line : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 ? item : nil }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.058)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(PanelInk.line))
        .fixedSize()
    }
}

struct PanelHeading: View {
    let title: String
    var detail: String?
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(PanelInk.title)
            Spacer(minLength: 0)
            if let detail { Text(detail).font(PanelInk.mono).foregroundStyle(.secondary) }
        }
    }
}

struct StatusDot: View {
    let color: Color
    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .shadow(color: color.opacity(0.48), radius: 4)
            .accessibilityHidden(true)
    }
}

struct PanelSwitch: View {
    let icon: String
    let title: String
    var hint: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary).frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    if let hint {
                        Text(hint).font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 5)
            }
        }
        .toggleStyle(.switch).controlSize(.small).tint(PanelInk.accent)
        .accessibilityLabel(title).accessibilityHint(hint ?? "")
        .frame(minHeight: hint == nil ? 31 : 41)
    }
}
