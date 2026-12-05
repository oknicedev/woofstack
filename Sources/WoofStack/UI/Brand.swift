import AppKit
import SwiftUI

/// OK, nice! accents on a native Mac UI. Surfaces, text and controls are the system's
/// own; WoofStack's own colours are cobalt and leash lime, with the family's pink/teal
/// glitch ghosts for the big moments.
enum Brand {
    static let cobalt = Color(hex: 0x3D6BFF)
    static let lime = Color(hex: 0xC6FF3D)
    static let limeInk = Color(hex: 0x1C2A00)       // text on lime
    static let pink = Color(hex: 0xFF2FB9)
    static let teal = Color(hex: 0x12C9B6)
    static let night = Color(hex: 0x070B22)
    static let ink = Color(hex: 0xF2F6FF)

    /// Lime is too light for text on white; this deeper olive-lime reads in both modes.
    static let limeText = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0xC6 / 255, green: 1, blue: 0x3D / 255, alpha: 1)
            : NSColor(srgbRed: 0x4F / 255, green: 0x7A / 255, blue: 0x00, alpha: 1)
    })

    static let beam = LinearGradient(colors: [cobalt, lime], startPoint: .leading, endPoint: .trailing)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

// MARK: - The hound

/// WoofStack's mark, "Fetch Folder": the hound is your library, a cobalt folder with
/// lime floppy ears and a face. `mood` drives the animation: ears swing and the eyes
/// blink while sniffing, the whole folder hops on a fetch. Same geometry as
/// scripts/assets/draw.swift (a 100×100 space, y down).
struct HoundGlyph: View {
    enum Mood { case idle, sniffing, happy }
    var size: CGFloat = 64
    var mood: Mood = .idle
    var mono = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: mood == .idle)) { tl in
            let t = mood == .idle ? 0 : tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, sz in draw(ctx, sz, t) }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("WoofStack")
    }

    private func draw(_ ctx: GraphicsContext, _ sz: CGSize, _ t: Double) {
        let s = min(sz.width, sz.height)
        var g = ctx
        let hop: CGFloat = mood == .happy ? CGFloat(abs(sin(t * 7))) * -4 : 0
        g.translateBy(x: (sz.width - s) / 2, y: (sz.height - s) / 2)
        g.scaleBy(x: s / 100, y: s / 100)
        g.translateBy(x: 0, y: hop - 3)          // the folder sits a touch low in its box

        let swing: Double = mood == .sniffing ? sin(t * 9) * 0.16 : mood == .happy ? sin(t * 16) * 0.28 : 0
        let sniff: CGFloat = mood == .sniffing ? CGFloat(max(0, sin(t * 16))) * 1.2 : 0
        let blink = mood != .idle && t.truncatingRemainder(dividingBy: 3.2) < 0.12

        let body: Color = mono ? .primary.opacity(0.85) : Brand.cobalt
        g.fill(HoundPaths.back, with: mono ? .color(body) : .linearGradient(Gradient(colors: [Color(hex: 0x5A82FF), Color(hex: 0x2A4FE0)]),
                                                                         startPoint: CGPoint(x: 50, y: 28), endPoint: CGPoint(x: 50, y: 78)))
        if !mono {
            g.fill(HoundPaths.front, with: .linearGradient(Gradient(colors: [Color(hex: 0x6A8DFF), Brand.cobalt]),
                                                          startPoint: CGPoint(x: 50, y: 41), endPoint: CGPoint(x: 50, y: 78)))
        }
        // Ears swing from where they hang on the folder's corners.
        for left in [true, false] {
            var e = g
            let pivot = CGPoint(x: left ? 22 : 78, y: 31)
            e.translateBy(x: pivot.x, y: pivot.y)
            e.rotate(by: .radians(left ? swing : -swing))
            e.translateBy(x: -pivot.x, y: -pivot.y)
            e.fill(HoundPaths.ear(left: left), with: .color(mono ? .primary : Brand.lime))
        }
        // Face: cut out of the folder in mono, drawn in night ink otherwise.
        let ink: Color = mono ? Color(nsColor: .windowBackgroundColor) : Brand.night
        for x in [39.0, 61.0] as [CGFloat] {
            if blink {
                var lid = Path(); lid.move(to: CGPoint(x: x - 4, y: 54)); lid.addLine(to: CGPoint(x: x + 4, y: 54))
                g.stroke(lid, with: .color(ink), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            } else {
                g.fill(Path(ellipseIn: CGRect(x: x - 4, y: 50, width: 8, height: 8)), with: .color(ink))
                if !mono && s >= 24 { g.fill(Path(ellipseIn: CGRect(x: x + 0.1, y: 51.4, width: 2.4, height: 2.4)), with: .color(Brand.ink)) }
            }
        }
        var nose = g
        nose.translateBy(x: 0, y: -sniff)
        nose.fill(HoundPaths.nose, with: .color(ink))
        nose.stroke(HoundPaths.nose, with: .color(ink), style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
        if s >= 24 {
            g.stroke(HoundPaths.mouth, with: .color(ink), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
    }
}

/// The Fetch Folder's shapes, in a 100×100 space with y down.
enum HoundPaths {
    static let back: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 18, y: 34))
        p.addArc(tangent1End: CGPoint(x: 18, y: 28), tangent2End: CGPoint(x: 24, y: 28), radius: 6)
        p.addLine(to: CGPoint(x: 40, y: 28)); p.addLine(to: CGPoint(x: 46, y: 34)); p.addLine(to: CGPoint(x: 76, y: 34))
        p.addArc(tangent1End: CGPoint(x: 82, y: 34), tangent2End: CGPoint(x: 82, y: 40), radius: 6)
        p.addLine(to: CGPoint(x: 82, y: 72))
        p.addArc(tangent1End: CGPoint(x: 82, y: 78), tangent2End: CGPoint(x: 76, y: 78), radius: 6)
        p.addLine(to: CGPoint(x: 24, y: 78))
        p.addArc(tangent1End: CGPoint(x: 18, y: 78), tangent2End: CGPoint(x: 18, y: 72), radius: 6)
        p.closeSubpath()
        return p
    }()

    static let front: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 18, y: 41)); p.addLine(to: CGPoint(x: 82, y: 41)); p.addLine(to: CGPoint(x: 82, y: 72))
        p.addArc(tangent1End: CGPoint(x: 82, y: 78), tangent2End: CGPoint(x: 76, y: 78), radius: 6)
        p.addLine(to: CGPoint(x: 24, y: 78))
        p.addArc(tangent1End: CGPoint(x: 18, y: 78), tangent2End: CGPoint(x: 18, y: 72), radius: 6)
        p.closeSubpath()
        return p
    }()

    static func ear(left: Bool) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: left ? x : 100 - x, y: y) }
        var p = Path()
        p.move(to: pt(22, 30))
        p.addCurve(to: pt(12, 58), control1: pt(12, 32), control2: pt(9, 46))
        p.addCurve(to: pt(21, 58), control1: pt(13.5, 64), control2: pt(19, 64))
        p.addCurve(to: pt(22, 30), control1: pt(23, 50), control2: pt(24, 40))
        p.closeSubpath()
        return p
    }

    static let nose: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 44.5, y: 62)); p.addLine(to: CGPoint(x: 55.5, y: 62)); p.addLine(to: CGPoint(x: 50, y: 68.5)); p.closeSubpath()
        return p
    }()

    static let mouth: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 50, y: 68.5)); p.addLine(to: CGPoint(x: 50, y: 71.5))
        p.addCurve(to: CGPoint(x: 44, y: 71.5), control1: CGPoint(x: 48, y: 73.5), control2: CGPoint(x: 45, y: 73.5))
        p.move(to: CGPoint(x: 50, y: 71.5))
        p.addCurve(to: CGPoint(x: 56, y: 71.5), control1: CGPoint(x: 52, y: 73.5), control2: CGPoint(x: 55, y: 73.5))
        return p
    }()
}

/// Template image of the Fetch Folder for the menu bar: folder and ears in black,
/// eyes and nose cut out.
enum MenuBarIcon {
    static let image: NSImage = {
        let size = NSSize(width: 22, height: 18)
        let img = NSImage(size: size, flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            // Folder spans x 9…91, y 28…78 in the 100-space: fit 82×50 units into 22×18 pt.
            let k: CGFloat = 0.255
            c.translateBy(x: 11 - 50 * k, y: 9 - 53.5 * k)
            c.scaleBy(x: k, y: k)
            c.setFillColor(NSColor.black.cgColor)
            c.addPath(HoundPaths.back.cgPath)
            c.addPath(Path(ellipseIn: CGRect(x: 34, y: 49, width: 10, height: 10)).cgPath)
            c.addPath(Path(ellipseIn: CGRect(x: 56, y: 49, width: 10, height: 10)).cgPath)
            var nose = Path()
            nose.move(to: CGPoint(x: 43, y: 62)); nose.addLine(to: CGPoint(x: 57, y: 62)); nose.addLine(to: CGPoint(x: 50, y: 70)); nose.closeSubpath()
            c.addPath(nose.cgPath)
            c.fillPath(using: .evenOdd)
            for left in [true, false] {
                // A thin gap between ear and folder keeps them readable at 18 pt.
                c.saveGState()
                c.setBlendMode(.clear); c.setLineWidth(5)
                c.addPath(HoundPaths.ear(left: left).cgPath); c.strokePath()
                c.restoreGState()
                c.addPath(HoundPaths.ear(left: left).cgPath); c.fillPath()
            }
            return true
        }
        img.isTemplate = true
        return img
    }()
}

// MARK: - Family flourishes

/// Text with pink and teal ghosts slightly off register (the OK, nice! signature).
struct GlitchText: View {
    let text: String
    var size: CGFloat = 24
    var weight: Font.Weight = .heavy
    var offset: CGFloat = 1.2
    var jitter: Double = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: jitter == 0)) { t in
            let phase = t.date.timeIntervalSinceReferenceDate
            let j = jitter == 0 ? 0 : CGFloat(sin(phase * 31) * sin(phase * 7.3)) * CGFloat(jitter) * 2
            ZStack {
                label.foregroundStyle(Brand.pink.opacity(0.75)).offset(x: -offset - j, y: j * 0.3)
                label.foregroundStyle(Brand.teal.opacity(0.75)).offset(x: offset + j, y: -j * 0.3)
                label.foregroundStyle(.primary)
            }
            .compositingGroup()
        }
    }

    private var label: some View { Text(text).font(.system(size: size, weight: weight)).fixedSize() }
}

/// Animated halftone dot field, the family's hero texture. Cobalt fading to lime.
struct Halftone: View {
    var spacing: CGFloat = 12
    var origin: UnitPoint = .top
    var energy: Double = 0
    var paused = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: paused)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in draw(ctx, size, t) }
        }
        .allowsHitTesting(false)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ t: Double) {
        let ox = Double(size.width * origin.x), oy = Double(size.height * origin.y)
        let sp = Double(spacing), maxR = sp * 0.34
        let speed = 1.2 + energy * 3
        let cols = Int(Double(size.width) / sp) + 2, rows = Int(Double(size.height) / sp) + 2
        let width = max(1, Double(size.width)), diag = hypot(Double(size.width), Double(size.height))
        for row in 0..<rows {
            let y = Double(row) * sp
            let shift = row % 2 == 0 ? 0 : sp / 2
            for col in 0..<cols {
                let x = Double(col) * sp + shift
                let d = hypot(x - ox, y - oy)
                let wave = 0.5 + 0.5 * sin(d * 0.045 - t * speed)
                let falloff = max(0, 1 - d / diag * 1.25)
                let r = maxR * (0.25 + 0.75 * wave) * (0.35 + 0.65 * falloff) * (0.75 + 0.45 * energy)
                if r <= 0.35 { continue }
                let base: Color = x / width < 0.55 ? Brand.cobalt : Brand.lime
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .color(base.opacity(0.12 + 0.4 * falloff * wave)))
            }
        }
    }
}

// MARK: - Native helpers

struct Blur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material; v.blendingMode = blending; v.state = .active
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

extension View {
    func glass(corner: CGFloat = 16, material: NSVisualEffectView.Material = .popover) -> some View {
        background(Blur(material: material))
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }

    func pressable() -> some View { buttonStyle(PressStyle()) }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// A small coloured capsule for a kind.
struct KindChip: View {
    let kind: ShotCategory
    var compact = false
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: kind.symbol).font(.system(size: compact ? 9 : 10, weight: .bold))
            if !compact { Text(kind.singular).font(.system(size: 11, weight: .semibold)) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 5 : 7).padding(.vertical, 3)
        .background(Capsule().fill(kind.color.gradient))
    }
}

struct AppIconView: View {
    let bundleID: String
    var size: CGFloat = 16
    var body: some View {
        if let icon = AppCatalog.shared.icon(forBundle: bundleID) {
            Image(nsImage: icon).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: "app.dashed").font(.system(size: size * 0.8)).foregroundStyle(.secondary).frame(width: size, height: size)
        }
    }
}

/// Wrapping row of views (tags).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, width: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxW, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); width = max(width, x - spacing)
        }
        return CGSize(width: width, height: y + rowH)
    }

    /// Items in a row share a centre line, so a text field lines up with the chips.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var rows: [[(LayoutSubview, CGSize)]] = [[]]
        var x = bounds.minX
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { rows.append([]); x = bounds.minX }
            rows[rows.count - 1].append((v, s))
            x += s.width + spacing
        }
        var y = bounds.minY
        for row in rows {
            let rowH = row.map(\.1.height).max() ?? 0
            var x = bounds.minX
            for (v, s) in row {
                v.place(at: CGPoint(x: x, y: y + (rowH - s.height) / 2), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += rowH + spacing
        }
    }
}
