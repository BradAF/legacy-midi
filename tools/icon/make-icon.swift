// make-icon.swift: draws the Legacy MIDI app icon as a 1024x1024 PNG.
//
//   swift tools/icon/make-icon.swift tools/icon/icon-1024.png
//   tools/icon/update-app-icon.sh          # regenerate every size in the asset catalog
//
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon grid: 824x824 rounded tile centred in 1024, with a soft shadow.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
ctx.addPath(tilePath); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
ctx.restoreGState()

// Background: deep indigo to teal.
ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
let colors = [NSColor(srgbRed: 0.16, green: 0.12, blue: 0.42, alpha: 1).cgColor,
              NSColor(srgbRed: 0.05, green: 0.45, blue: 0.58, alpha: 1).cgColor] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 1024, y: 100), options: [])

// Piano keys along the bottom of the tile.
let keysTop: CGFloat = 330
let whiteCount = 7
let keyW = tile.width / CGFloat(whiteCount)
for i in 0..<whiteCount {
    let r = CGRect(x: tile.minX + CGFloat(i) * keyW + 4, y: tile.minY - 20, width: keyW - 8, height: keysTop - tile.minY + 20)
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: 14, cornerHeight: 14, transform: nil))
    ctx.setFillColor(NSColor(white: 0.97, alpha: 1).cgColor); ctx.fillPath()
}
for i in [0, 1, 3, 4, 5] {   // black keys sit between white keys C-D, D-E, F-G, G-A, A-B
    let cx = tile.minX + CGFloat(i + 1) * keyW
    let r = CGRect(x: cx - keyW * 0.3, y: keysTop - 125, width: keyW * 0.6, height: 125 + 10)
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: 10, cornerHeight: 10, transform: nil))
    ctx.setFillColor(NSColor(srgbRed: 0.10, green: 0.09, blue: 0.20, alpha: 1).cgColor); ctx.fillPath()
}
ctx.restoreGState()

// MIDI (5-pin DIN) connector, centred in the space above the keys.
let center = CGPoint(x: 512, y: 640)
let ringR: CGFloat = 215
let white = NSColor.white.cgColor
ctx.setStrokeColor(white); ctx.setLineWidth(38)
ctx.addArc(center: center, radius: ringR, startAngle: 0, endAngle: .pi * 2, clockwise: false); ctx.strokePath()
// Key notch at the top of the ring.
ctx.setFillColor(white)
ctx.fill(CGRect(x: center.x - 34, y: center.y + ringR - 70, width: 68, height: 70))
// Five pins on a 180° arc (MIDI pin layout), in the lower half of the connector.
let pinArc: CGFloat = 128
for k in 0..<5 {
    let a = CGFloat.pi + CGFloat(k) * (.pi / 4)          // 180°, 225°, 270°, 315°, 360°
    let p = CGPoint(x: center.x + cos(a) * pinArc, y: center.y + sin(a) * pinArc)
    ctx.fillEllipse(in: CGRect(x: p.x - 30, y: p.y - 30, width: 60, height: 60))
}
// "LM" in the upper part of the connector.
let font = NSFont.systemFont(ofSize: 120, weight: .heavy)
let rounded = NSFont(descriptor: font.fontDescriptor.withDesign(.rounded) ?? font.fontDescriptor, size: 120) ?? font
let text = NSAttributedString(string: "LM", attributes: [.font: rounded, .foregroundColor: NSColor.white, .kern: 4])
let ts = text.size()
text.draw(at: CGPoint(x: center.x - ts.width / 2, y: center.y - 8))

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
