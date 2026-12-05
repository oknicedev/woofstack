import AppKit
import SwiftUI

/// Finder-style colours for your tags. Stored per tag name; tags without one use lime.
enum TagColor: String, CaseIterable, Identifiable {
    case none, red, orange, yellow, green, teal, blue, purple, pink, gray
    var id: String { rawValue }
    var title: String { self == .none ? "No Color" : rawValue.capitalized }
    var nsColor: NSColor {
        switch self {
        case .none: return NSColor(Brand.lime)
        case .red: return .systemRed
        case .orange: return .systemOrange
        case .yellow: return .systemYellow
        case .green: return .systemGreen
        case .teal: return .systemTeal
        case .blue: return .systemBlue
        case .purple: return .systemPurple
        case .pink: return .systemPink
        case .gray: return .systemGray
        }
    }
    var color: Color { Color(nsColor: nsColor) }
    /// Readable text on a filled chip of this colour.
    var ink: Color {
        switch self {
        case .none: return Brand.limeInk
        case .yellow, .teal: return .black.opacity(0.8)
        default: return .white
        }
    }
    /// A round swatch for menus.
    var swatch: NSImage {
        let img = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            if self == .none {
                NSColor.secondaryLabelColor.setStroke()
                let p = NSBezierPath(ovalIn: r.insetBy(dx: 1.5, dy: 1.5)); p.lineWidth = 1; p.stroke()
            } else {
                self.nsColor.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill()
            }
            return true
        }
        return img
    }
}

@MainActor
final class TagColors: ObservableObject {
    static let shared = TagColors()
    private static let key = "tagColors"
    @Published private(set) var map: [String: TagColor] = [:]

    private init() {
        let raw = Prefs.defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        map = raw.compactMapValues { TagColor(rawValue: $0) }
    }

    func color(_ tag: String) -> TagColor { map[tag.lowercased()] ?? .none }

    func set(_ c: TagColor, for tag: String) {
        map[tag.lowercased()] = c == .none ? nil : c
        Prefs.defaults.set(map.mapValues(\.rawValue), forKey: Self.key)
        NotificationCenter.default.post(name: .woofStackTagColorsChanged, object: nil)
    }
}

extension Notification.Name {
    static let woofStackTagColorsChanged = Notification.Name("WoofStackTagColorsChanged")
}
