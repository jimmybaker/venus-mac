// Renders the Venus Mac app icon: an MMO gaming mouse in side profile,
// showing its 12-button thumb keypad and an RGB accent strip.
//
//   swift scripts/make-icon.swift Resources/AppIcon.png
//
// scripts/make-icns.sh turns the PNG into Resources/AppIcon.icns.
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locations)!
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Work in top-left-origin coordinates.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

// MARK: Background tile (macOS icon grid: 824 pt tile inset 100 pt)

let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 28, color: rgb(0x000000, 0.35))
ctx.addPath(tilePath)
ctx.setFillColor(rgb(0x14162A))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0x2E3358), rgb(0x161932), rgb(0x0B0C1A)], [0, 0.55, 1]),
                       start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
// Soft colored glow behind the mouse.
ctx.drawRadialGradient(gradient([rgb(0x7B5CFF, 0.45), rgb(0x7B5CFF, 0)]),
                       startCenter: CGPoint(x: 500, y: 560), startRadius: 0,
                       endCenter: CGPoint(x: 500, y: 560), endRadius: 420, options: [])
ctx.drawRadialGradient(gradient([rgb(0x00D1FF, 0.25), rgb(0x00D1FF, 0)]),
                       startCenter: CGPoint(x: 264, y: 760), startRadius: 0,
                       endCenter: CGPoint(x: 264, y: 760), endRadius: 300, options: [])
ctx.restoreGState()

// MARK: Mouse body (side profile)
//
// The shapes below are laid out with the nose to the right, then mirrored so
// the icon shows the left side of a right-handed mouse: nose pointing left,
// thumb keypad facing the viewer.
ctx.saveGState()
ctx.translateBy(x: size, y: 0)
ctx.scaleBy(x: -1, y: 1)

let body = CGMutablePath()
body.move(to: CGPoint(x: 262, y: 712))
body.addLine(to: CGPoint(x: 772, y: 712))
body.addCurve(to: CGPoint(x: 834, y: 618), control1: CGPoint(x: 816, y: 712), control2: CGPoint(x: 838, y: 668))
body.addCurve(to: CGPoint(x: 452, y: 318), control1: CGPoint(x: 826, y: 500), control2: CGPoint(x: 610, y: 318))
body.addCurve(to: CGPoint(x: 196, y: 606), control1: CGPoint(x: 300, y: 318), control2: CGPoint(x: 196, y: 448))
body.addCurve(to: CGPoint(x: 262, y: 712), control1: CGPoint(x: 196, y: 672), control2: CGPoint(x: 218, y: 712))
body.closeSubpath()

// Scroll wheel, drawn first so the body covers its lower half and it sits in
// the top shell. (699, 424) is the top curve's midpoint; 0.678 rad its slope.
let wheelCenter = CGPoint(x: 706, y: 414)
var wheelTransform = CGAffineTransform(translationX: wheelCenter.x, y: wheelCenter.y).rotated(by: 0.678)
let wheel = CGPath(roundedRect: CGRect(x: -46, y: -26, width: 92, height: 52), cornerWidth: 26, cornerHeight: 26,
                   transform: &wheelTransform)
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 26, color: rgb(0x00E0FF, 0.8))
ctx.addPath(wheel)
ctx.setFillColor(rgb(0x00E0FF))
ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(wheel)
ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0x6FF0FF), rgb(0x00B8FF), rgb(0x7B5CFF)], [0, 0.5, 1]),
                       start: CGPoint(x: wheelCenter.x - 30, y: wheelCenter.y - 30),
                       end: CGPoint(x: wheelCenter.x + 30, y: wheelCenter.y + 30), options: [])
ctx.restoreGState()

// Drop shadow and RGB underglow.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 26), blur: 40, color: rgb(0x000000, 0.55))
ctx.addPath(body)
ctx.setFillColor(rgb(0x1A1C2C))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(body)
ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0x4A5070), rgb(0x2A2E45), rgb(0x171928)], [0, 0.45, 1]),
                       start: CGPoint(x: 450, y: 318), end: CGPoint(x: 480, y: 712), options: [])
// Glossy highlight along the top curve.
ctx.drawRadialGradient(gradient([rgb(0xFFFFFF, 0.22), rgb(0xFFFFFF, 0)]),
                       startCenter: CGPoint(x: 470, y: 360), startRadius: 0,
                       endCenter: CGPoint(x: 470, y: 360), endRadius: 260, options: [])
ctx.restoreGState()

// Rim light on the outline.
ctx.saveGState()
ctx.addPath(body)
ctx.setStrokeColor(rgb(0xFFFFFF, 0.12))
ctx.setLineWidth(4)
ctx.strokePath()
ctx.restoreGState()

// Seam between the main buttons and the body, following the top curve.
let seam = CGMutablePath()
seam.move(to: CGPoint(x: 826, y: 596))
seam.addCurve(to: CGPoint(x: 560, y: 410), control1: CGPoint(x: 800, y: 520), control2: CGPoint(x: 680, y: 430))
ctx.saveGState()
ctx.addPath(seam)
ctx.setStrokeColor(rgb(0x0A0B14, 0.8))
ctx.setLineWidth(6)
ctx.setLineCap(.round)
ctx.strokePath()
ctx.restoreGState()

// MARK: RGB strip along the base

let strip = CGPath(roundedRect: CGRect(x: 268, y: 680, width: 520, height: 14), cornerWidth: 7, cornerHeight: 7, transform: nil)
let rgbGradient = gradient([rgb(0x00E0FF), rgb(0x7B5CFF), rgb(0xFF3DB8)], [0, 0.5, 1])
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 30, color: rgb(0x9A6BFF, 0.95))
ctx.addPath(strip)
ctx.setFillColor(rgb(0x9A6BFF))
ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(strip)
ctx.clip()
ctx.drawLinearGradient(rgbGradient, start: CGPoint(x: 268, y: 0), end: CGPoint(x: 788, y: 0), options: [])
ctx.restoreGState()

// MARK: 12-button thumb keypad (3 rows × 4 columns)

let panel = CGRect(x: 318, y: 446, width: 324, height: 206)
let panelPath = CGPath(roundedRect: panel, cornerWidth: 34, cornerHeight: 34, transform: nil)
ctx.saveGState()
ctx.addPath(panelPath)
ctx.setFillColor(rgb(0x0C0D18, 0.85))
ctx.fillPath()
ctx.addPath(panelPath)
ctx.setStrokeColor(rgb(0xFFFFFF, 0.08))
ctx.setLineWidth(3)
ctx.strokePath()
ctx.restoreGState()

let cols = 4, rows = 3
let gap: CGFloat = 12
let inner = panel.insetBy(dx: 18, dy: 18)
let keyW = (inner.width - gap * CGFloat(cols - 1)) / CGFloat(cols)
let keyH = (inner.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
for r in 0..<rows {
    for c in 0..<cols {
        let rect = CGRect(x: inner.minX + CGFloat(c) * (keyW + gap), y: inner.minY + CGFloat(r) * (keyH + gap),
                          width: keyW, height: keyH)
        let key = CGPath(roundedRect: rect, cornerWidth: 14, cornerHeight: 14, transform: nil)
        // Each key's glow shifts from cyan (front) to pink (back) like the strip.
        let t = CGFloat(c) / CGFloat(cols - 1)
        let glow = t < 0.5 ? blend(0xFF3DB8, 0x7B5CFF, t * 2) : blend(0x7B5CFF, 0x00E0FF, (t - 0.5) * 2)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 14, color: rgb(glow, 0.7))
        ctx.addPath(key)
        ctx.setFillColor(rgb(0x2C3048))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(key)
        ctx.clip()
        ctx.drawLinearGradient(gradient([rgb(0x3D4263), rgb(0x23263A)]),
                               start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(key)
        ctx.setStrokeColor(rgb(glow, 0.9))
        ctx.setLineWidth(3)
        ctx.strokePath()
        ctx.restoreGState()
    }
}

func blend(_ a: UInt32, _ b: UInt32, _ t: CGFloat) -> UInt32 {
    func ch(_ v: UInt32, _ s: UInt32) -> CGFloat { CGFloat(v >> s & 0xFF) }
    func mix(_ s: UInt32) -> UInt32 { UInt32((ch(a, s) * (1 - t) + ch(b, s) * t).rounded()) << s }
    return mix(16) | mix(8) | mix(0)
}

ctx.restoreGState() // end of mirrored mouse

// MARK: Write PNG

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
