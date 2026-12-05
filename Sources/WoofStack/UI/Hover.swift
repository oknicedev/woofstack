import SwiftUI

// Hover states for everything clickable. Native macOS push buttons don't react to the
// pointer; these styles do: a soft fill under the pointer, a firmer one when pressed.

/// A text-and-icon button: quiet fill, brighter under the pointer.
/// `prominent` is the cobalt call to action; `selected` is a toggle that's on.
struct SoftButtonStyle: ButtonStyle {
    var prominent = false
    var selected = false
    var compact = false
    var destructive = false
    /// Stretch to the available width (for buttons laid out in a grid).
    var fill = false

    func makeBody(configuration: Configuration) -> some View {
        SoftButton(configuration: configuration, style: self)
    }

    private struct SoftButton: View {
        let configuration: ButtonStyleConfiguration
        let style: SoftButtonStyle
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let pressed = configuration.isPressed
            configuration.label
                .font(style.compact ? .callout : .body)
                .lineLimit(1)
                .fixedSize(horizontal: !style.fill, vertical: false)
                .frame(maxWidth: style.fill ? .infinity : nil)
                .padding(.horizontal, style.compact ? 9 : 12).padding(.vertical, style.compact ? 3 : 6)
                .foregroundStyle(foreground)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill(pressed)))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(style.prominent ? .clear : Color.primary.opacity(hover && enabled ? 0.14 : 0.06), lineWidth: 0.5))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .scaleEffect(pressed ? 0.97 : 1)
                .opacity(enabled ? 1 : 0.45)
                .onHover { hover = $0 }
                .animation(.easeOut(duration: 0.12), value: hover)
                .animation(.spring(response: 0.2, dampingFraction: 0.6), value: pressed)
        }

        private var destructive: Bool { style.destructive || configuration.role == .destructive }

        private var foreground: Color {
            if style.prominent { return .white }
            if destructive && hover { return .red }
            if style.selected { return Brand.cobalt }
            return .primary
        }

        private func fill(_ pressed: Bool) -> AnyShapeStyle {
            let on = hover && enabled
            if style.prominent {
                return AnyShapeStyle(Brand.cobalt.opacity(pressed ? 0.8 : on ? 0.92 : 1).shadow(.inner(color: .white.opacity(on ? 0.25 : 0), radius: 0, y: 1)))
            }
            if style.selected { return AnyShapeStyle(Brand.cobalt.opacity(pressed ? 0.3 : on ? 0.24 : 0.16)) }
            if destructive && on { return AnyShapeStyle(Color.red.opacity(pressed ? 0.2 : 0.12)) }
            return AnyShapeStyle(Color.primary.opacity(pressed ? 0.16 : on ? 0.11 : 0.06))
        }
    }
}

/// An icon-only button: a round or rounded highlight appears under the pointer.
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 26
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        IconButton(configuration: configuration, size: size, tint: tint)
    }

    private struct IconButton: View {
        let configuration: ButtonStyleConfiguration
        let size: CGFloat
        let tint: Color?
        @State private var hover = false

        var body: some View {
            configuration.label
                .foregroundStyle(hover ? (tint ?? .primary) : .secondary)
                .frame(minWidth: size, minHeight: size)
                .background(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.16 : hover ? 0.09 : 0)))
                .contentShape(Rectangle())
                .scaleEffect(configuration.isPressed ? 0.92 : 1)
                .onHover { hover = $0 }
                .animation(.easeOut(duration: 0.12), value: hover)
        }
    }
}

/// A text link: cobalt, underlined under the pointer.
struct LinkTextStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { LinkText(configuration: configuration) }

    private struct LinkText: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        var body: some View {
            configuration.label
                .foregroundStyle(Brand.cobalt.opacity(configuration.isPressed ? 0.6 : 1))
                .underline(hover, color: Brand.cobalt.opacity(0.6))
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// Hover feedback for things that aren't buttons (chips, tiles, menus): a soft fill
/// behind the view, or a ring when `ring` is set.
private struct HoverHighlight: ViewModifier {
    var corner: CGFloat
    var inset: CGFloat
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color.primary.opacity(hover ? 0.08 : 0))
                .padding(-inset))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
    }
}

extension View {
    func hoverHighlight(corner: CGFloat = 6, inset: CGFloat = 3) -> some View { modifier(HoverHighlight(corner: corner, inset: inset)) }
}
