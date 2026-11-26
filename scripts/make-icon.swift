// Draws the Boot Chime app icon.
//   swift scripts/make-icon.swift [design]   writes App/Resources/AppIcon.icns
//   swift scripts/make-icon.swift --sheet [prefix...]   writes build/icon-options.png (all designs, or matching ones)
// Designs: aurora (chip on Leopard sky), crt (retro monitor), blueprint (chip + wrench),
//          aqua (gel pill on pinstripes), neon (glowing chip on graphite),
//          crt-aqua (retro monitor showing an Aqua screen),
//          crt-chip (aurora monitor with a glowing chip badge),
//          g3-* (translucent all-in-one in five colours), g4-lamp (dome base + flat panel; the app icon).
import AppKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let canvas: CGFloat = 1024
/// macOS icon grid: 824pt body centred on the 1024 canvas.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyRadius: CGFloat = 185

// MARK: - Helpers

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func gradient(_ hexes: [UInt32]) -> NSGradient { NSGradient(colors: hexes.map { color($0) })! }

func withShadow(_ hex: UInt32, alpha: CGFloat, blur: CGFloat, dy: CGFloat, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(hex, alpha)
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = NSSize(width: 0, height: dy)
    shadow.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

/// Draws the standard rounded-square body with a drop shadow, then runs
/// `fill` clipped to it, then adds a faint rim.
func iconBody(rim: CGFloat = 0.18, _ fill: () -> Void) {
    let squircle = NSBezierPath(roundedRect: body, xRadius: bodyRadius, yRadius: bodyRadius)
    withShadow(0x000000, alpha: 0.35, blur: 28, dy: -12) {
        color(0x202020).setFill()
        squircle.fill()
    }
    NSGraphicsContext.saveGraphicsState()
    squircle.addClip()
    fill()
    color(0xFFFFFF, rim).setStroke()
    let edge = NSBezierPath(roundedRect: body.insetBy(dx: 2, dy: 2), xRadius: bodyRadius - 2, yRadius: bodyRadius - 2)
    edge.lineWidth = 3
    edge.stroke()
    NSGraphicsContext.restoreGraphicsState()
}

/// Deterministic star field so rebuilds produce identical icons.
func stars(in rect: CGRect, count: Int, maxRadius: CGFloat = 5) {
    var seed: UInt64 = 0x5EED
    func random() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(seed >> 33) / CGFloat(UInt32.max >> 1)
    }
    for _ in 0..<count {
        let p = CGPoint(x: rect.minX + random() * rect.width, y: rect.minY + random() * rect.height)
        let r = 1.5 + random() * (maxRadius - 1.5)
        color(0xFFFFFF, 0.35 + random() * 0.6).setFill()
        NSBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).fill()
    }
}

func aurora(in rect: CGRect, glows: [(CGPoint, CGFloat, UInt32, CGFloat)]) {
    gradient([0x2A1B66, 0x140F3A, 0x07071A]).draw(in: rect, angle: -90)
    for (center, radius, hex, alpha) in glows {
        NSGradient(colors: [color(hex, alpha), color(hex, 0)])!
            .draw(fromCenter: center, radius: 0, toCenter: center, radius: radius, options: [])
    }
}

/// Pin rectangles around a chip, `count` per side.
func chipPins(_ chip: CGRect, count: Int, length: CGFloat, width: CGFloat, inset: CGFloat) -> [(CGRect, Bool)] {
    var pins: [(CGRect, Bool)] = []
    for i in 0..<count {
        let offset = inset + CGFloat(i) * (chip.height - 2 * inset - width) / CGFloat(count - 1)
        pins.append((CGRect(x: chip.minX - length + 14, y: chip.minY + offset, width: length, height: width), true))
        pins.append((CGRect(x: chip.maxX - 14, y: chip.minY + offset, width: length, height: width), true))
        pins.append((CGRect(x: chip.minX + offset, y: chip.minY - length + 14, width: width, height: length), false))
        pins.append((CGRect(x: chip.minX + offset, y: chip.maxY - 14, width: width, height: length), false))
    }
    return pins
}

func roundedFont(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
}

func label(_ text: String, font: NSFont, color fill: NSColor, center: CGPoint, kern: CGFloat = 4,
           shadow: NSShadow? = nil) {
    var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fill, .kern: kern]
    if let shadow { attributes[.shadow] = shadow }
    let string = NSAttributedString(string: text, attributes: attributes)
    let size = string.size()
    string.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
}

func shadow(_ hex: UInt32, _ alpha: CGFloat, blur: CGFloat, dy: CGFloat) -> NSShadow {
    let s = NSShadow()
    s.shadowColor = color(hex, alpha)
    s.shadowBlurRadius = blur
    s.shadowOffset = NSSize(width: 0, height: dy)
    return s
}

/// Fills `text` with a gradient by masking it inside a transparency layer.
func gradientLabel(_ text: String, font: NSFont, gradient fill: NSGradient, center: CGPoint, angle: CGFloat) {
    let ctx = NSGraphicsContext.current!.cgContext
    let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white, .kern: 4])
    let size = string.size()
    let origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    string.draw(at: origin)
    ctx.setBlendMode(.sourceIn)
    fill.draw(in: CGRect(origin: origin, size: size), angle: angle)
    ctx.endTransparencyLayer()
}

// MARK: - Designs

/// Glossy Aqua chip on Leopard's aurora sky (the original icon).
func drawAurora() {
    iconBody {
        aurora(in: body, glows: [
            (CGPoint(x: 300, y: 760), 420, 0x8E3FE8, 0.75),
            (CGPoint(x: 760, y: 640), 380, 0xE34BB8, 0.65),
            (CGPoint(x: 520, y: 300), 360, 0x3B5BE8, 0.45),
        ])
        stars(in: body.insetBy(dx: 10, dy: 10), count: 70)
    }
    aquaChip(CGRect(x: 282, y: 282, width: 460, height: 460), pins: 6)
    label("PPC", font: roundedFont(172, .heavy), color: .white, center: CGPoint(x: 512, y: 506),
          shadow: shadow(0x02225E, 0.7, blur: 10, dy: -5))
}

/// Glossy Aqua-blue chip with silver pins; everything scales with `chip`.
func aquaChip(_ chip: CGRect, pins: Int, shadowHex: UInt32 = 0x000010, shadowAlpha: CGFloat = 0.55) {
    let k = chip.width / 460
    let pinGradient = gradient([0xF4F6FA, 0xA9B1BE, 0xDDE2EA])
    for (pin, horizontal) in chipPins(chip, count: pins, length: 62 * k, width: 30 * k, inset: 62 * k) {
        pinGradient.draw(in: NSBezierPath(roundedRect: pin, xRadius: 7 * k, yRadius: 7 * k),
                         angle: horizontal ? 90 : 0)
    }

    let chipPath = NSBezierPath(roundedRect: chip, xRadius: 64 * k, yRadius: 64 * k)
    withShadow(shadowHex, alpha: shadowAlpha, blur: 30 * k, dy: -14 * k) {
        color(0x0B58D0).setFill()
        chipPath.fill()
    }
    gradient([0x063FA8, 0x1E7BF0, 0x7FD0FF]).draw(in: chipPath, angle: 90)

    NSGraphicsContext.saveGraphicsState()
    chipPath.addClip()
    let gloss = NSBezierPath(roundedRect: CGRect(x: chip.minX + 22 * k, y: chip.midY + 10 * k,
                                                 width: chip.width - 44 * k, height: chip.height / 2 - 30 * k),
                             xRadius: 48 * k, yRadius: 48 * k)
    NSGradient(colors: [color(0xFFFFFF, 0.08), color(0xFFFFFF, 0.6)])!.draw(in: gloss, angle: 90)
    NSGraphicsContext.restoreGraphicsState()

    color(0x032E7A, 0.9).setStroke()
    chipPath.lineWidth = 5 * k
    chipPath.stroke()
}

/// Polygon with every corner rounded by `radius`.
func roundedPolygon(_ points: [CGPoint], radius: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    let n = points.count
    let start = CGPoint(x: (points[n - 1].x + points[0].x) / 2, y: (points[n - 1].y + points[0].y) / 2)
    path.move(to: start)
    for i in 0..<n {
        path.appendArc(from: points[i], to: points[(i + 1) % n], radius: radius)
    }
    path.close()
    return path
}

/// Late-90s translucent all-in-one: tinted see-through shell, frosted face,
/// aurora screen, speaker grilles. `tint` is (light, mid, deep) shell colours.
func drawTranslucent(_ tint: (UInt32, UInt32, UInt32)) {
    iconBody(rim: 0.6) { pinstripes(in: body, pitch: 8) }

    let shell = roundedPolygon([
        CGPoint(x: 170, y: 862), CGPoint(x: 854, y: 862),
        CGPoint(x: 790, y: 196), CGPoint(x: 234, y: 196),
    ], radius: 180)

    // Coloured shadow: translucent plastic tints the light passing through it.
    withShadow(tint.2, alpha: 0.55, blur: 40, dy: -18) {
        color(tint.1, 0.9).setFill()
        shell.fill()
    }
    NSGraphicsContext.saveGraphicsState()
    shell.addClip()
    NSGradient(colors: [color(tint.0, 0.95), color(tint.1, 0.92), color(tint.2, 0.95)])!
        .draw(in: shell, angle: -90)
    // The tube and electronics showing through the plastic.
    color(tint.2, 0.35).setFill()
    NSBezierPath(ovalIn: CGRect(x: 230, y: 250, width: 564, height: 560)).fill()
    color(0x000000, 0.10).setFill()
    NSBezierPath(roundedRect: CGRect(x: 330, y: 214, width: 364, height: 120), xRadius: 30, yRadius: 30).fill()
    // Vertical moulding lines, like the ribbed inner shell.
    color(0xFFFFFF, 0.10).setFill()
    for x in stride(from: CGFloat(190), to: 840, by: 22) {
        CGRect(x: x, y: 196, width: 7, height: 674).fill()
    }
    // Glossy highlights on the curved shell.
    NSGradient(colors: [color(0xFFFFFF, 0.55), color(0xFFFFFF, 0)])!
        .draw(in: CGRect(x: 150, y: 640, width: 724, height: 230), angle: -90)
    NSGradient(colors: [color(0xFFFFFF, 0.45), color(0xFFFFFF, 0)])!
        .draw(in: CGRect(x: 150, y: 196, width: 120, height: 674), angle: 0)
    NSGraphicsContext.restoreGraphicsState()
    color(tint.2, 0.9).setStroke()
    shell.lineWidth = 5
    shell.stroke()

    // Frosted face around the screen.
    let face = NSBezierPath(roundedRect: CGRect(x: 226, y: 388, width: 572, height: 432), xRadius: 64, yRadius: 64)
    withShadow(tint.2, alpha: 0.5, blur: 16, dy: -6) {
        NSGradient(colors: [color(0xFFFFFF, 0.92), color(0xE8EEF2, 0.86)])!.draw(in: face, angle: -90)
    }
    color(0xFFFFFF, 0.9).setStroke()
    face.lineWidth = 4
    face.stroke()

    // Screen
    let glass = CGRect(x: 268, y: 434, width: 488, height: 344)
    let glassPath = NSBezierPath(roundedRect: glass, xRadius: 34, yRadius: 34)
    gradient([0x2C2A33, 0x3D3B46]).draw(in: NSBezierPath(roundedRect: glass.insetBy(dx: -8, dy: -8),
                                                           xRadius: 40, yRadius: 40), angle: -90)
    NSGraphicsContext.saveGraphicsState()
    glassPath.addClip()
    aurora(in: glass, glows: [
        (CGPoint(x: 360, y: 700), 280, 0x8E3FE8, 0.8),
        (CGPoint(x: 680, y: 620), 260, 0xE34BB8, 0.7),
        (CGPoint(x: 500, y: 470), 240, 0x3B5BE8, 0.5),
    ])
    stars(in: glass, count: 30, maxRadius: 3.5)
    label("PPC", font: roundedFont(132, .heavy), color: .white, center: CGPoint(x: glass.midX, y: glass.midY - 4),
          shadow: shadow(0xC77DFF, 0.9, blur: 24, dy: 0))
    NSGradient(colors: [color(0xFFFFFF, 0.2), color(0xFFFFFF, 0)])!
        .draw(in: CGRect(x: glass.minX, y: glass.midY, width: glass.width, height: glass.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Speaker grilles in the chin.
    color(tint.2, 0.75).setFill()
    for cx in [CGFloat(318), 706] {
        for row in 0..<3 {
            for col in 0..<5 {
                let x = cx - 52 + CGFloat(col) * 26, y = 262 + CGFloat(row) * 26
                NSBezierPath(ovalIn: CGRect(x: x - 7, y: y - 7, width: 14, height: 14)).fill()
            }
        }
    }
}

/// iMac G4 "lamp" in three-quarter view: white hemisphere base, chrome arm
/// curving up and forward, and a slightly turned flat panel with a clear
/// acrylic rim showing Leopard's aurora. Sits on a Jaguar-blue background.
func drawLamp() {
    iconBody(rim: 0.3) {
        gradient([0x6DB8FF, 0x2F7FE6, 0x1A55B8]).draw(in: body, angle: -90)
        let light = CGPoint(x: 260, y: 900)
        NSGradient(colors: [color(0xFFFFFF, 0.35), color(0xFFFFFF, 0)])!
            .draw(fromCenter: light, radius: 0, toCenter: light, radius: 620, options: [])
    }
    let ctx = NSGraphicsContext.current!.cgContext

    let domeCenter = CGPoint(x: 440, y: 176)
    let radius: CGFloat = 236

    // Contact shadow, kept inside the icon body.
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: body, xRadius: bodyRadius, yRadius: bodyRadius).addClip()
    NSGradient(colors: [color(0x061C4A, 0.6), color(0x061C4A, 0)])!
        .draw(fromCenter: domeCenter, radius: 0, toCenter: domeCenter, radius: 300, options: [])
    NSGraphicsContext.restoreGraphicsState()

    // Hemisphere
    let dome = NSBezierPath()
    dome.move(to: CGPoint(x: domeCenter.x - radius, y: domeCenter.y))
    dome.appendArc(withCenter: domeCenter, radius: radius, startAngle: 180, endAngle: 0, clockwise: true)
    dome.close()
    withShadow(0x061C4A, alpha: 0.45, blur: 24, dy: -8) {
        color(0xF4F6F8).setFill()
        dome.fill()
    }
    NSGraphicsContext.saveGraphicsState()
    dome.addClip()
    let domeBox = CGRect(x: domeCenter.x - radius, y: domeCenter.y, width: radius * 2, height: radius)
    gradient([0xFFFFFF, 0xF1F3F5, 0xD3D8DE, 0xB4BBC4]).draw(in: domeBox, angle: -90)
    NSGradient(colors: [color(0x2F7FE6, 0), color(0x2F7FE6, 0.3)])!
        .draw(fromCenter: domeCenter, radius: radius * 0.72, toCenter: domeCenter, radius: radius, options: [])
    let sheen = CGPoint(x: domeCenter.x - 80, y: domeCenter.y + 160)
    NSGradient(colors: [color(0xFFFFFF, 1), color(0xFFFFFF, 0)])!
        .draw(fromCenter: sheen, radius: 0, toCenter: sheen, radius: 120, options: [])
    gradient([0x9AA2AC, 0xC4CAD1]).draw(in: CGRect(x: domeBox.minX, y: domeBox.minY, width: domeBox.width, height: 22), angle: 90)
    color(0x8C949E, 0.8).setFill()
    CGRect(x: domeBox.minX, y: domeBox.minY + 22, width: domeBox.width, height: 2.5).fill()
    NSGraphicsContext.restoreGraphicsState()

    // Chrome arm: rises from the crown, then curves forward to the panel's back.
    let crown = CGPoint(x: domeCenter.x, y: domeCenter.y + radius - 8)
    let arm = NSBezierPath()
    arm.move(to: crown)
    arm.curve(to: CGPoint(x: 590, y: 640), controlPoint1: CGPoint(x: crown.x, y: 560),
              controlPoint2: CGPoint(x: 500, y: 630))
    arm.lineWidth = 50
    arm.lineCapStyle = .round
    withShadow(0x061C4A, alpha: 0.4, blur: 14, dy: -6) {
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        NSColor.white.setStroke()
        arm.stroke()
        ctx.setBlendMode(.sourceIn)
        // Shaded across the arm's mostly vertical run so it reads as a chrome tube.
        gradient([0x454B53, 0x8E959E, 0xF5F7FA, 0x9AA1AA, 0x40464E])
            .draw(in: CGRect(x: crown.x - 30, y: crown.y, width: 110, height: 300), angle: 0)
        ctx.endTransparencyLayer()
    }
    // Specular streak along the arm.
    NSGraphicsContext.saveGraphicsState()
    let streak = arm.copy() as! NSBezierPath
    streak.lineWidth = 9
    let shift = NSAffineTransform()
    shift.translateX(by: -11, yBy: 4)
    streak.transform(using: shift as AffineTransform)
    color(0xFFFFFF, 0.75).setStroke()
    streak.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // Collar where the arm enters the dome.
    let collar = NSBezierPath(roundedRect: CGRect(x: crown.x - 44, y: crown.y - 10, width: 88, height: 34),
                              xRadius: 17, yRadius: 17)
    gradient([0x5F656D, 0xD5DADF, 0xFFFFFF, 0x9DA3AB, 0x5A6068]).draw(in: collar, angle: 0)

    // Panel, turned slightly towards the viewer: squeezed horizontally and sheared.
    NSGraphicsContext.saveGraphicsState()
    (AffineTransform(m11: 0.9, m12: -0.07, m21: 0, m22: 1, tX: 560, tY: 696) as NSAffineTransform).concat()
    let panel = CGRect(x: -240, y: -184, width: 480, height: 368)

    // Panel thickness, visible on the far (left) edge.
    let edge = NSBezierPath(roundedRect: panel.offsetBy(dx: -18, dy: 0), xRadius: 34, yRadius: 34)
    withShadow(0x061C4A, alpha: 0.5, blur: 30, dy: -14) {
        gradient([0xC9D0D8, 0xE9EDF1]).draw(in: edge, angle: 0)
    }
    color(0xB0B8C2).setStroke()
    edge.lineWidth = 2
    edge.stroke()

    let rim = NSBezierPath(roundedRect: panel, xRadius: 34, yRadius: 34)
    color(0xEAF2FA).setFill()
    rim.fill()
    NSGradient(colors: [color(0xFFFFFF, 0.9), color(0xCFE0F2, 0.7)])!.draw(in: rim, angle: -90)
    color(0xFFFFFF).setStroke()
    rim.lineWidth = 3
    rim.stroke()

    let bezel = panel.insetBy(dx: 14, dy: 14)
    let bezelPath = NSBezierPath(roundedRect: bezel, xRadius: 24, yRadius: 24)
    gradient([0xFFFFFF, 0xF2F4F6, 0xE2E6EB]).draw(in: bezelPath, angle: -90)
    color(0xC3CAD2).setStroke()
    bezelPath.lineWidth = 2
    bezelPath.stroke()

    let glass = bezel.insetBy(dx: 26, dy: 26)
    let glassPath = NSBezierPath(roundedRect: glass, xRadius: 8, yRadius: 8)
    NSGraphicsContext.saveGraphicsState()
    glassPath.addClip()
    aurora(in: glass, glows: [
        (CGPoint(x: -140, y: 110), 260, 0x8E3FE8, 0.8),
        (CGPoint(x: 150, y: 50), 240, 0xE34BB8, 0.7),
        (CGPoint(x: 0, y: -100), 230, 0x3B5BE8, 0.5),
    ])
    stars(in: glass, count: 30, maxRadius: 3.5)
    smiley(center: CGPoint(x: 0, y: -4))
    let glare = NSBezierPath()
    glare.move(to: CGPoint(x: glass.minX, y: glass.maxY))
    glare.line(to: CGPoint(x: glass.minX + 250, y: glass.maxY))
    glare.line(to: CGPoint(x: glass.minX + 90, y: glass.minY))
    glare.line(to: CGPoint(x: glass.minX, y: glass.minY))
    glare.close()
    color(0xFFFFFF, 0.10).setFill()
    glare.fill()
    NSGraphicsContext.restoreGraphicsState()
    color(0x000000, 0.35).setStroke()
    glassPath.lineWidth = 2
    glassPath.stroke()
    NSGraphicsContext.restoreGraphicsState()
}

/// A glowing smiley face: the Mac is happy it booted.
func smiley(center c: CGPoint, scale k: CGFloat = 1) {
    withShadow(0xC77DFF, alpha: 0.95, blur: 24 * k, dy: 0) {
        NSColor.white.setFill()
        for dx in [CGFloat(-58), 58] {
            NSBezierPath(roundedRect: CGRect(x: c.x + dx * k - 17 * k, y: c.y + 18 * k, width: 34 * k, height: 62 * k),
                         xRadius: 17 * k, yRadius: 17 * k).fill()
        }
        let smile = NSBezierPath()
        smile.appendArc(withCenter: CGPoint(x: c.x, y: c.y + 30 * k), radius: 104 * k, startAngle: 218, endAngle: 322)
        smile.lineWidth = 24 * k
        smile.lineCapStyle = .round
        NSColor.white.setStroke()
        smile.stroke()
    }
}

/// The boot chime: a bright dot with sound waves spreading out on both sides,
/// fading as they go.
func chimeWaves(center: CGPoint, scale k: CGFloat = 1) {
    withShadow(0xC77DFF, alpha: 0.95, blur: 24 * k, dy: 0) {
        NSColor.white.setFill()
        NSBezierPath(ovalIn: CGRect(x: center.x - 26 * k, y: center.y - 26 * k, width: 52 * k, height: 52 * k)).fill()
        for (i, radius) in [CGFloat(72), 114, 156].enumerated() {
            color(0xFFFFFF, 1 - CGFloat(i) * 0.22).setStroke()
            for (start, end) in [(CGFloat(-42), CGFloat(42)), (138, 222)] {
                let wave = NSBezierPath()
                wave.appendArc(withCenter: center, radius: radius * k, startAngle: start, endAngle: end)
                wave.lineWidth = 20 * k
                wave.lineCapStyle = .round
                wave.stroke()
            }
        }
    }
}

func drawBondi() { drawTranslucent((0x7FE0EE, 0x1FA9C2, 0x07697E)) }
func drawBlueberry() { drawTranslucent((0x8CC4FF, 0x2F7FE6, 0x1446A8)) }
func drawTangerine() { drawTranslucent((0xFFC27A, 0xFF8A1F, 0xC4520A)) }
func drawGrape() { drawTranslucent((0xC9A0F0, 0x8A4FCF, 0x55248F)) }
func drawLime() { drawTranslucent((0xC8F27A, 0x7CC72A, 0x4A8A12)) }

/// The aurora CRT with a small glowing chip badge in the corner: old Mac + build tool.
func drawCRTChip() {
    drawCRT()
    let chip = CGRect(x: 596, y: 150, width: 280, height: 280)
    // Halo so the badge glows against both the platinum case and the background.
    let center = CGPoint(x: chip.midX, y: chip.midY)
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: body, xRadius: bodyRadius, yRadius: bodyRadius).addClip()
    NSGradient(colors: [color(0x6FC4FF, 0.9), color(0x8E3FE8, 0.45), color(0x8E3FE8, 0)])!
        .draw(fromCenter: center, radius: 0, toCenter: center, radius: 250, options: [])
    NSGraphicsContext.restoreGraphicsState()
    // Pins are scaled up relative to the chip so they survive small sizes.
    let pinGradient = gradient([0xF4F6FA, 0xA9B1BE, 0xDDE2EA])
    for (pin, horizontal) in chipPins(chip, count: 4, length: 58, width: 30, inset: 50) {
        pinGradient.draw(in: NSBezierPath(roundedRect: pin, xRadius: 8, yRadius: 8), angle: horizontal ? 90 : 0)
    }
    withShadow(0x4FB3FF, alpha: 1, blur: 50, dy: 0) {
        aquaChip(chip, pins: 0, shadowHex: 0x2E8BF0, shadowAlpha: 0.9)
    }
    // Processor core: dark die in a silver frame, lit from inside.
    let frame = chip.insetBy(dx: 62, dy: 62)
    gradient([0xF4F6FA, 0x9AA3B2]).draw(in: NSBezierPath(roundedRect: frame, xRadius: 18, yRadius: 18), angle: -90)
    let die = frame.insetBy(dx: 12, dy: 12)
    let diePath = NSBezierPath(roundedRect: die, xRadius: 10, yRadius: 10)
    gradient([0x0A2A6E, 0x123F9E]).draw(in: diePath, angle: 90)
    NSGraphicsContext.saveGraphicsState()
    diePath.addClip()
    let core = CGPoint(x: die.midX, y: die.midY)
    NSGradient(colors: [color(0x9FE3FF, 0.9), color(0x9FE3FF, 0)])!
        .draw(fromCenter: core, radius: 0, toCenter: core, radius: die.width * 0.6, options: [])
    NSGraphicsContext.restoreGraphicsState()
}

/// Retro platinum CRT whose screen glows with Leopard's aurora.
func drawCRT() {
    iconBody(rim: 0.5) {
        gradient([0xF3F0E7, 0xDCD7C8, 0xC9C3B0]).draw(in: body, angle: -90)
    }
    monitor(vignette: 0.45) { glass in
        aurora(in: glass, glows: [
            (CGPoint(x: 360, y: 700), 300, 0x8E3FE8, 0.8),
            (CGPoint(x: 690, y: 620), 280, 0xE34BB8, 0.7),
            (CGPoint(x: 500, y: 450), 260, 0x3B5BE8, 0.5),
        ])
        stars(in: glass, count: 34, maxRadius: 3.5)
        label("PPC", font: roundedFont(150, .heavy), color: .white, center: CGPoint(x: 512, y: 600),
              shadow: shadow(0xC77DFF, 0.9, blur: 26, dy: 0))
    }
}

/// The platinum CRT showing an Aqua screen: pinstripes, traffic lights and
/// the gel "PPC" button, on a Jaguar-blue background.
func drawCRTAqua() {
    iconBody(rim: 0.3) {
        gradient([0x6DB8FF, 0x2F7FE6, 0x1A55B8]).draw(in: body, angle: -90)
        let light = CGPoint(x: 260, y: 900)
        NSGradient(colors: [color(0xFFFFFF, 0.35), color(0xFFFFFF, 0)])!
            .draw(fromCenter: light, radius: 0, toCenter: light, radius: 620, options: [])
    }
    monitor(vignette: 0.18) { glass in
        pinstripes(in: glass, pitch: 6)
        // Title bar with traffic lights
        let bar = CGRect(x: glass.minX, y: glass.maxY - 52, width: glass.width, height: 52)
        gradient([0xD9D9D9, 0xF2F2F2]).draw(in: bar, angle: 90)
        color(0x000000, 0.18).setFill()
        CGRect(x: bar.minX, y: bar.minY, width: bar.width, height: 2).fill()
        for (i, hex) in [UInt32(0xFF5F57), 0xFEBC2E, 0x28C840].enumerated() {
            let dot = CGRect(x: bar.minX + 26 + CGFloat(i) * 40, y: bar.midY - 13, width: 26, height: 26)
            NSGradient(colors: [color(hex), color(hex).blended(withFraction: 0.45, of: .white)!])!
                .draw(in: NSBezierPath(ovalIn: dot), angle: 90)
        }
        // Centred in the content area below the title bar.
        let content = CGRect(x: glass.minX, y: glass.minY, width: glass.width, height: bar.minY - glass.minY)
        gelPill(CGRect(x: content.midX - 225, y: content.midY - 86, width: 450, height: 172), fontSize: 118)
    }
}

/// Platinum monitor with recessed glass; `screen` draws the glass contents
/// (clipped), then a curved-glass sheen and vignette go on top.
func monitor(vignette: CGFloat, screen: (CGRect) -> Void) {
    // Monitor case
    let monitor = CGRect(x: 168, y: 258, width: 688, height: 600)
    let casePath = NSBezierPath(roundedRect: monitor, xRadius: 70, yRadius: 70)
    withShadow(0x5A5242, alpha: 0.45, blur: 26, dy: -12) {
        color(0xE6E1D3).setFill()
        casePath.fill()
    }
    gradient([0xF7F4EC, 0xE4DFD0, 0xCFC9B7]).draw(in: casePath, angle: -90)
    color(0xA79F89, 0.8).setStroke()
    casePath.lineWidth = 4
    casePath.stroke()

    // Recessed bezel and glass
    let bezel = CGRect(x: 224, y: 400, width: 576, height: 404)
    let bezelPath = NSBezierPath(roundedRect: bezel, xRadius: 46, yRadius: 46)
    gradient([0x8F8875, 0xB9B29E]).draw(in: bezelPath, angle: -90)
    let glass = bezel.insetBy(dx: 26, dy: 24)
    let glassPath = NSBezierPath(roundedRect: glass, xRadius: 38, yRadius: 38)
    NSGraphicsContext.saveGraphicsState()
    glassPath.addClip()
    screen(glass)
    // Curved-glass sheen and vignette
    NSGradient(colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0)])!
        .draw(in: CGRect(x: glass.minX, y: glass.midY, width: glass.width, height: glass.height / 2), angle: -90)
    NSGradient(colors: [color(0x000000, 0), color(0x000000, vignette)])!
        .draw(fromCenter: CGPoint(x: glass.midX, y: glass.midY), radius: 180,
              toCenter: CGPoint(x: glass.midX, y: glass.midY), radius: 400, options: [])
    NSGraphicsContext.restoreGraphicsState()

    // Chin: floppy slot and power light
    let slot = NSBezierPath(roundedRect: CGRect(x: 520, y: 318, width: 230, height: 22), xRadius: 11, yRadius: 11)
    gradient([0x6E6756, 0x948C77]).draw(in: slot, angle: -90)
    withShadow(0x52E36A, alpha: 0.9, blur: 14, dy: 0) {
        color(0x5BEA73).setFill()
        NSBezierPath(ovalIn: CGRect(x: 282, y: 318, width: 22, height: 22)).fill()
    }
}

/// White chip schematic and wrench on blueprint paper.
func drawBlueprint() {
    iconBody(rim: 0.25) {
        gradient([0x2C63C7, 0x1D4CA6, 0x143A85]).draw(in: body, angle: -90)
        for i in 0...32 {
            let v = body.minX + CGFloat(i) * body.width / 32
            let major = i % 4 == 0
            color(0xFFFFFF, major ? 0.16 : 0.07).setFill()
            CGRect(x: v - (major ? 1.5 : 0.75), y: body.minY, width: major ? 3 : 1.5, height: body.height).fill()
            CGRect(x: body.minX, y: v - (major ? 1.5 : 0.75), width: body.width, height: major ? 3 : 1.5).fill()
        }
    }

    let white = color(0xF4F8FF)
    let chip = CGRect(x: 262, y: 322, width: 420, height: 420)
    white.setStroke()
    for (pin, horizontal) in chipPins(chip, count: 5, length: 70, width: 0, inset: 70) {
        let line = NSBezierPath()
        line.lineWidth = 16
        line.lineCapStyle = .round
        if horizontal {
            line.move(to: CGPoint(x: pin.minX + 4, y: pin.minY + 22))
            line.line(to: CGPoint(x: pin.maxX - 4, y: pin.minY + 22))
        } else {
            line.move(to: CGPoint(x: pin.minX + 22, y: pin.minY + 4))
            line.line(to: CGPoint(x: pin.minX + 22, y: pin.maxY - 4))
        }
        line.stroke()
    }
    let chipPath = NSBezierPath(roundedRect: chip, xRadius: 50, yRadius: 50)
    color(0x1D4CA6).setFill()
    chipPath.fill()
    chipPath.lineWidth = 18
    chipPath.stroke()
    let notch = NSBezierPath(ovalIn: CGRect(x: chip.minX + 44, y: chip.maxY - 88, width: 40, height: 40))
    notch.lineWidth = 10
    notch.stroke()
    label("PPC", font: roundedFont(140, .bold), color: white, center: CGPoint(x: chip.midX, y: chip.midY - 4))

    // Wrench across the chip's lower-right corner, head up-left, handle down-right.
    // Drawn in a transparency layer so the jaw can be punched out of it.
    let ctx = NSGraphicsContext.current!.cgContext
    withShadow(0x0A1F4D, alpha: 0.6, blur: 24, dy: -10) {
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        let transform = NSAffineTransform()
        transform.translateX(by: 655, yBy: 360)
        transform.rotate(byDegrees: -40)
        transform.concat()
        white.setFill()
        NSBezierPath(roundedRect: CGRect(x: 0, y: -34, width: 250, height: 68), xRadius: 34, yRadius: 34).fill()
        NSBezierPath(ovalIn: CGRect(x: -80, y: -86, width: 172, height: 172)).fill()
        ctx.setBlendMode(.clear)
        NSBezierPath(rect: CGRect(x: -110, y: -32, width: 100, height: 64)).fill()
        ctx.endTransparencyLayer()
    }
}

/// Classic Aqua gel pill on pinstripes.
func drawAqua() {
    iconBody(rim: 0.6) { pinstripes(in: body, pitch: 8) }
    gelPill(CGRect(x: 172, y: 382, width: 680, height: 260), fontSize: 176)
}

/// Early Mac OS X window background: light grey with horizontal pinstripes.
func pinstripes(in rect: CGRect, pitch: CGFloat) {
    gradient([0xF6F6F6, 0xE6E6E6]).draw(in: rect, angle: -90)
    color(0x000000, 0.045).setFill()
    var y = rect.minY
    while y < rect.maxY {
        CGRect(x: rect.minX, y: y, width: rect.width, height: pitch / 2).fill()
        y += pitch
    }
}

/// Glossy Aqua capsule button with a "PPC" label; everything scales with `pill`.
func gelPill(_ pill: CGRect, fontSize: CGFloat) {
    let k = pill.height / 260
    let pillPath = NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2)
    withShadow(0x00205A, alpha: 0.45, blur: 30 * k, dy: -16 * k) {
        color(0x1C6FE0).setFill()
        pillPath.fill()
    }
    // Gel body: dark at the top, glowing towards the bottom.
    gradient([0x6FC4FF, 0x2E8BF0, 0x0A54C8, 0x0B4DB8]).draw(in: pillPath, angle: 90)
    NSGraphicsContext.saveGraphicsState()
    pillPath.addClip()
    let glow = CGPoint(x: pill.midX, y: pill.minY - 40 * k)
    NSGradient(colors: [color(0x9FE3FF, 0.85), color(0x9FE3FF, 0)])!
        .draw(fromCenter: glow, radius: 0, toCenter: glow, radius: 300 * k, options: [])
    let highlight = NSBezierPath(roundedRect: CGRect(x: pill.minX + 50 * k, y: pill.midY + 18 * k,
                                                     width: pill.width - 100 * k, height: pill.height / 2 - 32 * k),
                                 xRadius: 70 * k, yRadius: 70 * k)
    NSGradient(colors: [color(0xFFFFFF, 0.1), color(0xFFFFFF, 0.85)])!.draw(in: highlight, angle: 90)
    NSGraphicsContext.restoreGraphicsState()
    color(0x063A8F, 0.85).setStroke()
    pillPath.lineWidth = 6 * k
    pillPath.stroke()

    label("PPC", font: roundedFont(fontSize, .heavy), color: .white,
          center: CGPoint(x: pill.midX, y: pill.midY - 6 * k), kern: 10 * k,
          shadow: shadow(0x03306F, 0.75, blur: 8 * k, dy: -5 * k))
}

/// Neon chip outline in Leopard colours on dark graphite.
func drawNeon() {
    iconBody(rim: 0.12) {
        gradient([0x2E3038, 0x1B1C21, 0x101114]).draw(in: body, angle: -90)
        NSGradient(colors: [color(0x8E3FE8, 0.28), color(0x8E3FE8, 0)])!
            .draw(fromCenter: CGPoint(x: 512, y: 512), radius: 0,
                  toCenter: CGPoint(x: 512, y: 512), radius: 420, options: [])
    }

    let chip = CGRect(x: 287, y: 287, width: 450, height: 450)
    let outline = NSBezierPath(roundedRect: chip, xRadius: 70, yRadius: 70)
    outline.lineWidth = 22
    for (pin, horizontal) in chipPins(chip, count: 5, length: 74, width: 0, inset: 80) {
        if horizontal {
            outline.move(to: CGPoint(x: pin.minX + 6, y: pin.minY + 20))
            outline.line(to: CGPoint(x: pin.maxX - 6, y: pin.minY + 20))
        } else {
            outline.move(to: CGPoint(x: pin.minX + 20, y: pin.minY + 6))
            outline.line(to: CGPoint(x: pin.minX + 20, y: pin.maxY - 6))
        }
    }
    outline.lineCapStyle = .round

    let neon = gradient([0x5B7CFF, 0xA24BF0, 0xFF5CC8])
    let ctx = NSGraphicsContext.current!.cgContext
    for (blur, alpha) in [(46.0, 0.9), (16.0, 1.0)] {
        withShadow(0xC34DF0, alpha: alpha, blur: blur, dy: 0) {
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            NSColor.white.setStroke()
            outline.stroke()
            ctx.setBlendMode(.sourceIn)
            neon.draw(in: chip.insetBy(dx: -90, dy: -90), angle: -45)
            ctx.endTransparencyLayer()
        }
    }

    withShadow(0xFF5CC8, alpha: 0.85, blur: 30, dy: 0) {
        gradientLabel("PPC", font: roundedFont(160, .heavy), gradient: gradient([0xFFFFFF, 0xF2D9FF]),
                      center: CGPoint(x: 512, y: 506), angle: -90)
    }
}

let designs: [(name: String, draw: () -> Void)] = [
    ("aurora", drawAurora), ("crt", drawCRT), ("blueprint", drawBlueprint), ("aqua", drawAqua), ("neon", drawNeon),
    ("crt-aqua", drawCRTAqua), ("crt-chip", drawCRTChip),
    ("g3-bondi", drawBondi), ("g3-blueberry", drawBlueberry), ("g3-tangerine", drawTangerine),
    ("g3-grape", drawGrape), ("g3-lime", drawLime), ("g4-lamp", drawLamp),
]

// MARK: - Output

func render(_ pixels: Int, _ draw: () -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let scale = CGFloat(pixels) / canvas
    context.cgContext.scaleBy(x: scale, y: scale)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func png(_ rep: NSBitmapImageRep) -> Data { rep.representation(using: .png, properties: [:])! }

/// All designs side by side at large and small sizes, for choosing.
/// `prefixes` limits the sheet to designs whose names start with one of them.
func writeSheet(prefixes: [String]) throws {
    let designs = prefixes.isEmpty ? designs : designs.filter { d in prefixes.contains { d.name.hasPrefix($0) } }
    let cell: CGFloat = 340, small: [CGFloat] = [64, 32, 16]
    let width = cell * CGFloat(designs.count), height = cell + 150
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width) * 2, pixelsHigh: Int(height) * 2,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    let images = designs.map { NSImage(data: png(render(1024, $0.draw)))! }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    color(0xEDEDED).setFill()
    CGRect(x: 0, y: 0, width: width, height: height).fill()
    for (i, design) in designs.enumerated() {
        let x = CGFloat(i) * cell
        images[i].draw(in: CGRect(x: x + 20, y: 150, width: cell - 40, height: cell - 40))
        var sx = x + 60
        for size in small {
            images[i].draw(in: CGRect(x: sx, y: 70 - size / 2 + 8, width: size, height: size))
            sx += size + 24
        }
        label("\(i + 1). \(design.name)", font: .systemFont(ofSize: 22, weight: .semibold),
              color: color(0x333333), center: CGPoint(x: x + cell / 2, y: 22), kern: 0)
    }
    NSGraphicsContext.restoreGraphicsState()
    let out = root.appending(path: "build/icon-options.png")
    try png(rep).write(to: out)
    print(out.path)
}

func writeIcon(_ name: String) throws {
    guard let design = designs.first(where: { $0.name == name }) else {
        throw NSError(domain: "make-icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "unknown design \(name)"])
    }
    let iconset = root.appending(path: "build/AppIcon.iconset")
    try? FileManager.default.removeItem(at: iconset)
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        try png(render(points, design.draw)).write(to: iconset.appending(path: "icon_\(points)x\(points).png"))
        try png(render(points * 2, design.draw)).write(to: iconset.appending(path: "icon_\(points)x\(points)@2x.png"))
    }
    try png(render(1024, design.draw)).write(to: root.appending(path: "build/AppIcon-preview.png"))

    let resources = root.appending(path: "App/Resources")
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    let iconutil = Process()
    iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    iconutil.arguments = ["-c", "icns", iconset.path, "-o", resources.appending(path: "AppIcon.icns").path]
    try iconutil.run()
    iconutil.waitUntilExit()
    print(resources.appending(path: "AppIcon.icns").path)
}

try FileManager.default.createDirectory(at: root.appending(path: "build"), withIntermediateDirectories: true)
let argument = CommandLine.arguments.dropFirst().first ?? "g4-lamp"
if argument == "--sheet" {
    try writeSheet(prefixes: Array(CommandLine.arguments.dropFirst(2)))
} else {
    try writeIcon(argument)
}
