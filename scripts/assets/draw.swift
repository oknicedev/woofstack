// Draws WoofStack's artwork with Core Graphics.
//   swift draw.swift icon <out.png>             1024×1024 app icon master
//   swift draw.swift og   <out.png>             social preview (1200×630)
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
default: print("usage: draw.swift icon|og <out.png>"); exit(1)
}
