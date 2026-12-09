// Renders the README banner: swift Scripts/make-banner.swift <AppIcon 512 png> <out.png>
import AppKit

let W: CGFloat = 1600, H: CGFloat = 480
let icon = NSImage(contentsOfFile: CommandLine.arguments[1])!
let img = NSImage(size: NSSize(width: W, height: H))
img.lockFocus()
let bg = NSGradient(colors: [NSColor(srgbRed: 0.09, green: 0.10, blue: 0.16, alpha: 1), NSColor(srgbRed: 0.04, green: 0.05, blue: 0.08, alpha: 1)])!
bg.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)
// Accent glows (Claude orange → Antigravity blue).
for (x, c) in [(CGFloat(260), NSColor(srgbRed: 1, green: 0.54, blue: 0.30, alpha: 0.16)), (CGFloat(1350), NSColor(srgbRed: 0.43, green: 0.55, blue: 1, alpha: 0.16))] {
    let center = NSPoint(x: x, y: 240)
    NSGradient(colors: [c, c.withAlphaComponent(0)])!.draw(fromCenter: center, radius: 0, toCenter: center, radius: 460, options: [])
}
icon.draw(in: NSRect(x: 150, y: 90, width: 300, height: 300))
let title = NSAttributedString(string: "UmayWorks", attributes: [.font: NSFont.systemFont(ofSize: 112, weight: .bold), .foregroundColor: NSColor.white, .kern: -2])
title.draw(at: NSPoint(x: 500, y: 228))
let sub = NSAttributedString(string: "Projelerin, yapay zekâ ajanların ve kotaların tek bir terminalde.", attributes: [.font: NSFont.systemFont(ofSize: 34, weight: .regular), .foregroundColor: NSColor(white: 0.78, alpha: 1)])
sub.draw(at: NSPoint(x: 504, y: 160))
let tag = NSAttributedString(string: "macOS  ·  SwiftUI  ·  SwiftTerm", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 24, weight: .medium), .foregroundColor: NSColor(srgbRed: 0.43, green: 0.55, blue: 1, alpha: 1)])
tag.draw(at: NSPoint(x: 506, y: 108))
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
