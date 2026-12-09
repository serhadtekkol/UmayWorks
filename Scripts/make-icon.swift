// Renders the SerTerm app icon: swift Scripts/make-icon.swift <out.iconset dir>
import AppKit

func render(_ px: Int) -> Data {
    let s = CGFloat(px) / 1024
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: s, y: s)
    func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
    }

    // macOS icon grid: 824pt body inside 1024 canvas.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0x000000, 0.35))
    ctx.addPath(shape); ctx.setFillColor(rgb(0x0E1119)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    let bg = CGGradient(colorsSpace: cs, colors: [rgb(0x232A3D), rgb(0x0C0E16)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // Soft glow behind the prompt.
    let glow = CGGradient(colorsSpace: cs, colors: [rgb(0x6E8BFF, 0.22), rgb(0x6E8BFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 420, y: 520), startRadius: 0,
                           endCenter: CGPoint(x: 420, y: 520), endRadius: 420, options: [])
    ctx.restoreGState()

    // Hairline edge highlight.
    ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 2, dy: 2), cornerWidth: 184, cornerHeight: 184, transform: nil))
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.10)); ctx.setLineWidth(4); ctx.strokePath()

    // Chevron "›" with orange → blue gradient.
    let chevron = CGMutablePath()
    chevron.move(to: CGPoint(x: 300, y: 690))
    chevron.addLine(to: CGPoint(x: 500, y: 512))
    chevron.addLine(to: CGPoint(x: 300, y: 334))
    let stroked = chevron.copy(strokingWithWidth: 92, lineCap: .round, lineJoin: .round, miterLimit: 10)
    ctx.saveGState()
    ctx.addPath(stroked); ctx.clip()
    let accent = CGGradient(colorsSpace: cs, colors: [rgb(0xFF8A4C), rgb(0x6E8BFF)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(accent, start: CGPoint(x: 260, y: 720), end: CGPoint(x: 540, y: 300), options: [])
    ctx.restoreGState()

    // Cursor "_".
    let cursor = CGPath(roundedRect: CGRect(x: 560, y: 300, width: 200, height: 76), cornerWidth: 38, cornerHeight: 38, transform: nil)
    ctx.addPath(cursor); ctx.setFillColor(rgb(0xF2F4F8, 0.92)); ctx.fillPath()

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
