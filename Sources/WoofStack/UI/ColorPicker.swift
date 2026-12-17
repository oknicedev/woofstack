import AppKit
import SwiftUI

/// Pick a color from anywhere on screen with the system loupe (the same magnifier
/// as the macOS color panel's eyedropper) and copy its sRGB hex, `#RRGGBB`.
/// NSColorSampler is drawn by the system, so it needs no Screen Recording permission.
@MainActor
enum ColorPicker {
    private static var sampler: NSColorSampler?

    /// - Parameter window: a window to close first, so you can sample what's under it
    ///   (the menu bar window, when the pick starts there).
    static func pick(dismissing window: NSWindow? = nil) {
        guard sampler == nil else { return }   // already sampling
        window?.close()
        let s = NSColorSampler()
        sampler = s
        // A beat for the menu bar window to fade out before the loupe appears.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            s.show { color in
                DispatchQueue.main.async {
                    sampler = nil
                    guard let color, let hex = hex(color) else { return }   // nil: Esc
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(hex, forType: .string)
                    Toaster.shared.show(.color(hex))
                }
            }
        }
    }

    /// `#RRGGBB` in sRGB, the space web and design tools expect.
    static func hex(_ color: NSColor) -> String? {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }
}

/// The eyedropper button, for the menu bar window and the main toolbar.
struct ColorPickerButton: View {
    var body: some View {
        Button { ColorPicker.pick() } label: {
            Label("Pick Color", systemImage: "eyedropper")
        }
        .help("Pick a color from the screen and copy its hex (⌥⌘C)")
    }
}
