// Draws WoofStack's artwork with Core Graphics.
//   swift draw.swift icon <out.png>             1024×1024 app icon master
//   swift draw.swift og   <out.png>             social preview (1200×630)
//   swift draw.swift dmg  <out.png> <scale>     DMG window background (660×500 pt)
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
}

// WoofStack palette: cobalt + leash lime on deep navy, with the OK, nice! pink/teal ghosts.
let night: UInt32 = 0x070B22, deep: UInt32 = 0x03051A, cobalt: UInt32 = 0x3D6BFF
let lime: UInt32 = 0xC6FF3D, pink: UInt32 = 0xFF2FB9, teal: UInt32 = 0x12C9B6, ink: UInt32 = 0xF2F6FF

/// The hound is your library: a cobalt folder with lime floppy ears and a face on
/// the front ("Fetch Folder"). Paths are written in a 100×100 space, y down, like the
/// SVG in design/logos.html; `drawHound` maps that onto a square centred on `center`.
func folderBack() -> CGPath {
    let p = CGMutablePath()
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
}

func folderFront() -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 18, y: 41)); p.addLine(to: CGPoint(x: 82, y: 41)); p.addLine(to: CGPoint(x: 82, y: 72))
    p.addArc(tangent1End: CGPoint(x: 82, y: 78), tangent2End: CGPoint(x: 76, y: 78), radius: 6)
    p.addLine(to: CGPoint(x: 24, y: 78))
    p.addArc(tangent1End: CGPoint(x: 18, y: 78), tangent2End: CGPoint(x: 18, y: 72), radius: 6)
    p.closeSubpath()
    return p
}

func folderEar(left: Bool) -> CGPath {
    let p = CGMutablePath()
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: left ? x : 100 - x, y: y) }
    p.move(to: pt(22, 30))
    p.addCurve(to: pt(12, 58), control1: pt(12, 32), control2: pt(9, 46))
    p.addCurve(to: pt(21, 58), control1: pt(13.5, 64), control2: pt(19, 64))
    p.addCurve(to: pt(22, 30), control1: pt(23, 50), control2: pt(24, 40))
    p.closeSubpath()
    return p
}

func folderNose() -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 44.5, y: 62)); p.addLine(to: CGPoint(x: 55.5, y: 62)); p.addLine(to: CGPoint(x: 50, y: 68.5)); p.closeSubpath()
    return p
}

func drawHound(_ c: CGContext, center: CGPoint, size s: CGFloat, ghosts: Bool) {
    c.saveGState()
    // 100-unit SVG space, y down.
    c.translateBy(x: center.x - s / 2, y: center.y + s / 2)
    c.scaleBy(x: s / 100, y: -s / 100)

    let back = folderBack(), front = folderFront()
    if ghosts {
        for (dx, col) in [(-0.9, pink), (0.9, teal)] as [(CGFloat, UInt32)] {
            c.saveGState(); c.translateBy(x: dx, y: 0)
            c.addPath(back); c.setStrokeColor(color(col, 0.5)); c.setLineWidth(0.9); c.strokePath()
            c.restoreGState()
        }
    }
    // Folder: back with its tab, then the lighter front pocket.
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -s * 0.02), blur: s * 0.05, color: color(0, 0.5))
    c.addPath(back); c.setFillColor(color(0x2A4FE0)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(back); c.clip()
    c.drawLinearGradient(gradient([color(0x5A82FF), color(0x2A4FE0)]), start: CGPoint(x: 50, y: 28), end: CGPoint(x: 50, y: 78), options: [])
    c.restoreGState()
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: s * 0.006), blur: s * 0.012, color: color(night, 0.35))
    c.addPath(front); c.clip()
    c.drawLinearGradient(gradient([color(0x6A8DFF), color(0x3D6BFF)]), start: CGPoint(x: 50, y: 41), end: CGPoint(x: 50, y: 78), options: [])
    c.restoreGState()
    c.addPath(front); c.setStrokeColor(color(ink, 0.35)); c.setLineWidth(0.6); c.strokePath()

    // Ears, lime, hanging off the top corners.
    for left in [true, false] {
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -s * 0.008), blur: s * 0.02, color: color(0, 0.35))
        c.addPath(folderEar(left: left)); c.setFillColor(color(lime)); c.fillPath()
        c.restoreGState()
    }
    // Face
    for x in [39.0, 61.0] as [CGFloat] {
        c.setFillColor(color(night)); c.fillEllipse(in: CGRect(x: x - 4, y: 50, width: 8, height: 8))
        c.setFillColor(color(ink)); c.fillEllipse(in: CGRect(x: x + 0.1, y: 51.4, width: 2.4, height: 2.4))
    }
    c.addPath(folderNose()); c.setLineJoin(.round); c.setLineWidth(2.2)
    c.setFillColor(color(night)); c.setStrokeColor(color(night)); c.drawPath(using: .fillStroke)
    c.setLineCap(.round); c.setLineWidth(1.8)
    c.move(to: CGPoint(x: 50, y: 68.5)); c.addLine(to: CGPoint(x: 50, y: 71.5))
    c.move(to: CGPoint(x: 50, y: 71.5)); c.addCurve(to: CGPoint(x: 44, y: 71.5), control1: CGPoint(x: 48, y: 73.5), control2: CGPoint(x: 45, y: 73.5))
    c.move(to: CGPoint(x: 50, y: 71.5)); c.addCurve(to: CGPoint(x: 56, y: 71.5), control1: CGPoint(x: 52, y: 73.5), control2: CGPoint(x: 55, y: 73.5))
    c.strokePath()
    c.restoreGState()
}

func drawIcon(_ c: CGContext, _ s: CGFloat) {
    let k = s / 1024
    let tile = CGRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185 * k, cornerHeight: 185 * k, transform: nil)

    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 28 * k, color: color(0, 0.4))
    c.addPath(tilePath); c.setFillColor(color(night)); c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(tilePath); c.clip()
    c.drawLinearGradient(gradient([color(0x16236B), color(night), color(deep)]),
                         start: CGPoint(x: tile.minX, y: tile.maxY), end: CGPoint(x: tile.maxX, y: tile.minY), options: [])

    // Halftone field (the family texture), cobalt on the left fading to lime.
    let center = CGPoint(x: tile.midX, y: tile.midY - 10 * k)
    let spacing = 34 * k
    var row = 0
    var y = tile.minY
    while y < tile.maxY + spacing {
        var x = tile.minX + (row % 2 == 0 ? 0 : spacing / 2)
        while x < tile.maxX + spacing {
            let d = hypot(x - center.x, y - center.y) / (tile.width * 0.75)
            let r = spacing * 0.40 * max(0, 1 - d) * (0.5 + 0.5 * sin(Double(d) * 16).magnitude)
            if r > 0.8 * k {
                let mix = (x - tile.minX) / tile.width
                c.setFillColor(color(mix < 0.55 ? cobalt : lime, (mix < 0.55 ? 0.42 : 0.24) + 0.2 * (1 - d)))
                c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            x += spacing
        }
        y += spacing; row += 1
    }
    c.drawRadialGradient(gradient([color(0xFFFFFF, 0.14), color(0xFFFFFF, 0)]),
                         startCenter: CGPoint(x: tile.midX, y: tile.maxY), startRadius: 0,
                         endCenter: CGPoint(x: tile.midX, y: tile.maxY), endRadius: 600 * k, options: [])
    c.restoreGState()

    drawHound(c, center: CGPoint(x: tile.midX, y: tile.midY + 24 * k), size: 820 * k, ghosts: true)
}

func drawOG(_ c: CGContext) {
    let w: CGFloat = 1200, h: CGFloat = 630
    c.drawLinearGradient(gradient([color(0x111A52), color(night), color(deep)]),
                         start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
    let spacing: CGFloat = 22
    var row = 0
    var y: CGFloat = 0
    while y < h + spacing {
        var x = row % 2 == 0 ? 0 : spacing / 2
        while x < w + spacing {
            let d = hypot(x - 300, y - 315) / 900
            let wave = 0.5 + 0.5 * sin(Double(d) * 40)
            let r = spacing * 0.3 * max(0, 1 - d) * (0.4 + 0.6 * wave)
            if r > 0.5 {
                c.setFillColor(color(x < w / 2 ? cobalt : lime, 0.12 + 0.22 * (1 - d)))
                c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            x += spacing
        }
        y += spacing; row += 1
    }
    c.saveGState(); c.translateBy(x: 70, y: 105); drawIcon(c, 420); c.restoreGState()
    func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ hex: UInt32, _ a: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                   .foregroundColor: NSColor(cgColor: color(hex, a))!]).draw(at: CGPoint(x: x, y: y))
    }
    text("Sit. Stay.", 82, .heavy, pink, 0.7, 547, 340); text("Sit. Stay.", 82, .heavy, teal, 0.7, 553, 340)
    text("Sit. Stay.", 82, .heavy, ink, 1, 550, 340)
    text("Sorted.", 82, .heavy, lime, 1, 550, 245)
    text("WoofStack · every screenshot, fetched", 26, .medium, ink, 0.65, 553, 180)
}

// DMG window: light, airy, on brand. Icons (100 pt) sit at x=170 and x=490, y=180
// from the top; the read-me sits at x=330, y=390. Coordinates below are in points
// from the top-left, like Finder's.
func drawDMG(_ c: CGContext, scale k: CGFloat) {
    let w = 660 * k, h = 500 * k
    func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: h - y * k) }
    c.drawLinearGradient(gradient([color(0xF9FAFF), color(0xEEF2FF), color(0xF4FBE6)]),
                         start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])

    // Halftone field rising from the bottom edge, cobalt on the left fading to lime.
    let spacing = 15 * k
    var row = 0
    var y: CGFloat = 0
    while y < h * 0.55 {
        var x = row % 2 == 0 ? 0 : spacing / 2
        while x < w + spacing {
            let fall = 1 - y / (h * 0.55)
            let wave = 0.5 + 0.5 * sin(Double(x / k) * 0.035 + Double(y / k) * 0.05)
            let r = spacing * 0.36 * fall * (0.45 + 0.55 * wave)
            if r > 0.5 * k {
                let t = min(1, max(0, x / w))
                c.setFillColor(color(blend(cobalt, 0x8FD400, t), 0.08 + 0.13 * fall))
                c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            x += spacing
        }
        y += spacing; row += 1
    }
    // Soft glow behind each icon.
    for (cx, hex) in [(170 as CGFloat, cobalt), (490, 0x9BE000 as UInt32)] {
        let p = P(cx, 180)
        c.drawRadialGradient(gradient([color(hex, 0.18), color(hex, 0)]), startCenter: p, startRadius: 0,
                             endCenter: p, endRadius: 110 * k, options: [])
    }

    // The fetch: paw prints trotting from the app to Applications along a little hop,
    // cobalt turning lime-green, ending in a chevron.
    let from = P(244, 190), to = P(398, 186), ctrl = P(318, 152)
    func bez(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * from.x + 2 * u * t * ctrl.x + t * t * to.x,
                       y: u * u * from.y + 2 * u * t * ctrl.y + t * t * to.y)
    }
    let steps = 6
    for i in 0..<steps {
        let t = CGFloat(i) / CGFloat(steps - 1) * 0.92
        let p = bez(t), q = bez(t + 0.01)
        let angle = atan2(q.y - p.y, q.x - p.x)
        let side: CGFloat = i % 2 == 0 ? 1 : -1
        let col = blend(cobalt, 0x6FAE00, CGFloat(i) / CGFloat(steps - 1))
        c.saveGState()
        c.translateBy(x: p.x, y: p.y)
        c.rotate(by: angle - .pi / 2)        // paw "up" = direction of travel
        c.translateBy(x: side * 6 * k, y: 0)
        let s = 1.0 * k
        c.setFillColor(color(col, 0.55 + 0.4 * CGFloat(i) / CGFloat(steps - 1)))
        c.fillEllipse(in: CGRect(x: -6.5 * s, y: -6 * s, width: 13 * s, height: 11 * s))      // pad
        for (tx, ty) in [(-7.5, 6.5), (-2.6, 10.0), (2.6, 10.0), (7.5, 6.5)] as [(CGFloat, CGFloat)] {
            c.fillEllipse(in: CGRect(x: (tx - 2.6) * s, y: (ty - 2.9) * s, width: 5.2 * s, height: 5.8 * s))
        }
        c.restoreGState()
    }
    // Chevron pointing straight at Applications.
    let tip = P(428, 180)
    c.setLineCap(.round); c.setLineJoin(.round)
    c.setStrokeColor(color(0x6FAE00)); c.setLineWidth(4.5 * k)
    c.move(to: CGPoint(x: tip.x - 11 * k, y: tip.y + 13 * k))
    c.addLine(to: tip)
    c.addLine(to: CGPoint(x: tip.x - 11 * k, y: tip.y - 13 * k))
    c.strokePath()

    func text(_ s: String, size: CGFloat, weight: NSFont.Weight, hex: UInt32, alpha: CGFloat, y: CGFloat, x: CGFloat? = nil) {
        let attr = NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size * k, weight: weight),
            .foregroundColor: NSColor(cgColor: color(hex, alpha))!,
        ])
        let sz = attr.size()
        attr.draw(at: CGPoint(x: x.map { $0 * k - sz.width / 2 } ?? (w - sz.width) / 2, y: h - y * k - sz.height / 2))
    }
    // Title with the family's off-register pink/teal ghosts.
    text("Install WoofStack", size: 24, weight: .bold, hex: pink, alpha: 0.5, y: 51.5)
    c.saveGState(); c.translateBy(x: 2.4 * k, y: 0)
    text("Install WoofStack", size: 24, weight: .bold, hex: teal, alpha: 0.5, y: 52)
    c.restoreGState()
    c.saveGState(); c.translateBy(x: 1.2 * k, y: 0)
    text("Install WoofStack", size: 24, weight: .bold, hex: night, alpha: 0.92, y: 52)
    c.restoreGState()
    text("Drag the app onto the Applications folder", size: 13, weight: .regular, hex: night, alpha: 0.55, y: 84)

    // Step 2, as a chip: what to do once it's installed.
    let line = NSAttributedString(string: "Then take a screenshot with ⇧⌘4. WoofStack fetches it. OK, nice!", attributes: [
        .font: NSFont.systemFont(ofSize: 12 * k, weight: .medium),
        .foregroundColor: NSColor(cgColor: color(0x2547C9))!,
    ])
    let ls = line.size()
    let chip = CGRect(x: (w - ls.width) / 2 - 14 * k, y: h - 292 * k - 13 * k, width: ls.width + 28 * k, height: 26 * k)
    c.addPath(CGPath(roundedRect: chip, cornerWidth: 13 * k, cornerHeight: 13 * k, transform: nil))
    c.setFillColor(color(cobalt, 0.09)); c.fillPath()
    c.addPath(CGPath(roundedRect: chip.insetBy(dx: 0.5 * k, dy: 0.5 * k), cornerWidth: 12.5 * k, cornerHeight: 12.5 * k, transform: nil))
    c.setStrokeColor(color(cobalt, 0.22)); c.setLineWidth(1 * k); c.strokePath()
    line.draw(at: CGPoint(x: (w - ls.width) / 2, y: chip.midY - ls.height / 2))

    // Divider above the "Blocked by macOS?" read-me.
    c.setStrokeColor(color(night, 0.10)); c.setLineWidth(1 * k)
    c.move(to: P(230, 330)); c.addLine(to: P(430, 330)); c.strokePath()
}

func blend(_ a: UInt32, _ b: UInt32, _ t: CGFloat) -> UInt32 {
    func ch(_ v: UInt32, _ s: UInt32) -> CGFloat { CGFloat((v >> s) & 0xff) }
    func mix(_ s: UInt32) -> UInt32 { UInt32(ch(a, s) + (ch(b, s) - ch(a, s)) * t) << s }
    return mix(16) | mix(8) | mix(0)
}

func render(_ pw: Int, _ ph: Int, _ out: String, _ draw: (CGContext) -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pw, pixelsHigh: ph, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    draw(ctx.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
}

let args = CommandLine.arguments
switch args.count >= 3 ? args[1] : "" {
case "icon": render(1024, 1024, args[2]) { drawIcon($0, 1024) }
case "og": render(1200, 630, args[2]) { drawOG($0) }
case "dmg":
    let k = CGFloat(Double(args.count > 3 ? args[3] : "1") ?? 1)
    render(Int(660 * k), Int(500 * k), args[2]) { drawDMG($0, scale: k) }
default: print("usage: draw.swift icon|og|dmg <out.png> [scale]"); exit(1)
}
