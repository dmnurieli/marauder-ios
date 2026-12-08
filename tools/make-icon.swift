// Renders the 1024pt app icon: a scope reticle with a sweep and a contact.
// Run: swift ios/tools/make-icon.swift ios/MarauderMobile/Assets.xcassets/AppIcon.appiconset/icon-1024.png
import AppKit
import CoreGraphics

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let size = 1024
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                          bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
    fatalError("no context")
}

func hex(_ v: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [CGFloat((v >> 16) & 0xFF) / 255,
                                         CGFloat((v >> 8) & 0xFF) / 255,
                                         CGFloat(v & 0xFF) / 255, a])!
}

let ink = hex(0x070A0B)
let surface = hex(0x0E1416)
let hair = hex(0x24333A)
let hairBright = hex(0x39505A)
let signal = hex(0x35E08B)
let danger = hex(0xFF5A4E)

// Background
ctx.setFillColor(ink)
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

// Soft dish glow
if let glow = CGGradient(colorsSpace: cs,
                         colors: [hex(0x35E08B, 0.22), hex(0x35E08B, 0.05), hex(0x35E08B, 0)] as CFArray,
                         locations: [0, 0.45, 1]) {
    ctx.drawRadialGradient(glow,
                           startCenter: CGPoint(x: 512, y: 512), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 512), endRadius: 520,
                           options: [])
}

let c = CGPoint(x: 512, y: 512)
let R: CGFloat = 372

// Dish fill
ctx.setFillColor(surface)
ctx.fillEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2))

// Rings
for (i, r) in [R, R * 0.72, R * 0.46, R * 0.22].enumerated() {
    ctx.setStrokeColor(i == 0 ? hairBright : hair)
    ctx.setLineWidth(i == 0 ? 10 : 5)
    ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
}

// Crosshair
ctx.setStrokeColor(hair)
ctx.setLineWidth(4)
ctx.move(to: CGPoint(x: c.x - R, y: c.y)); ctx.addLine(to: CGPoint(x: c.x + R, y: c.y))
ctx.move(to: CGPoint(x: c.x, y: c.y - R)); ctx.addLine(to: CGPoint(x: c.x, y: c.y + R))
ctx.strokePath()

// Bearing ticks
for deg in stride(from: 0, to: 360, by: 15) {
    let a = CGFloat(deg) * CGFloat(Double.pi) / 180
    let inner = deg % 90 == 0 ? R * 0.88 : R * 0.93
    ctx.setStrokeColor(deg % 45 == 0 ? hairBright : hair)
    ctx.setLineWidth(deg % 90 == 0 ? 7 : 4)
    ctx.move(to: CGPoint(x: c.x + cos(a) * inner, y: c.y + sin(a) * inner))
    ctx.addLine(to: CGPoint(x: c.x + cos(a) * R, y: c.y + sin(a) * R))
    ctx.strokePath()
}

// Sweep: filled slices with an alpha decay read as a smooth radar trail.
let leadAngle = CGFloat(-22.0 * Double.pi / 180.0)
let span: CGFloat = 0.95
let slices = 72
for i in 0..<slices {
    let t = CGFloat(i) / CGFloat(slices)
    let a1 = leadAngle + t * span
    let a2 = leadAngle + (t + 1.0 / CGFloat(slices)) * span
    let wedge = CGMutablePath()
    wedge.move(to: c)
    wedge.addArc(center: c, radius: R, startAngle: a1, endAngle: a2, clockwise: false)
    wedge.closeSubpath()
    ctx.setFillColor(hex(0x35E08B, 0.42 * pow(1 - t, 1.7)))
    ctx.addPath(wedge)
    ctx.fillPath()
}

// Leading edge
ctx.setStrokeColor(signal)
ctx.setLineWidth(9)
ctx.move(to: c)
ctx.addLine(to: CGPoint(x: c.x + cos(leadAngle) * R, y: c.y + sin(leadAngle) * R))
ctx.strokePath()

// Contact: glow + core
let contact = CGPoint(x: c.x + 158, y: c.y + 118)
if let glow = CGGradient(colorsSpace: cs,
                         colors: [hex(0xFF5A4E, 0.95), hex(0xFF5A4E, 0.35), hex(0xFF5A4E, 0)] as CFArray,
                         locations: [0, 0.4, 1]) {
    ctx.drawRadialGradient(glow, startCenter: contact, startRadius: 0,
                           endCenter: contact, endRadius: 150, options: [])
}
ctx.setFillColor(danger)
ctx.fillEllipse(in: CGRect(x: contact.x - 40, y: contact.y - 40, width: 80, height: 80))
ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1, 1, 1, 0.55])!)
ctx.setLineWidth(6)
ctx.strokeEllipse(in: CGRect(x: contact.x - 24, y: contact.y - 24, width: 48, height: 48))

// Center dot
ctx.setFillColor(signal)
ctx.fillEllipse(in: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18))

guard let image = ctx.makeImage() else { fatalError("no image") }
let rep = NSBitmapImageRep(cgImage: image)
guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("no png") }
try! data.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
