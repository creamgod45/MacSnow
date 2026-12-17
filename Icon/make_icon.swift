// Draws the MacSnow app icon (1024x1024 PNG) with CoreGraphics.
// Usage: xcrun swift Icon/make_icon.swift Icon/AppIcon-1024.png

import AppKit
import CoreGraphics

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
let size = 1024
let S = CGFloat(size)

let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r/255, g/255, b/255, a])!
}

// macOS icon grid: 824x824 rounded square centred in 1024
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0, 0, 0, 0.35))
ctx.addPath(tilePath)
ctx.setFillColor(rgb(30, 90, 180))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()

// Night-sky gradient (top light, bottom deep blue). CG origin is bottom-left.
let sky = CGGradient(colorsSpace: cs,
                     colors: [rgb(14, 52, 128), rgb(40, 110, 210), rgb(120, 190, 255)] as CFArray,
                     locations: [0, 0.55, 1])!
ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: tile.minY), end: CGPoint(x: 0, y: tile.maxY), options: [])

// Soft glow behind the big flake
let glow = CGGradient(colorsSpace: cs,
                      colors: [rgb(255, 255, 255, 0.35), rgb(255, 255, 255, 0)] as CFArray,
                      locations: [0, 1])!
let centre = CGPoint(x: S / 2, y: 560)
ctx.drawRadialGradient(glow, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: 330, options: [])

// Falling snow dots (fixed pseudo-random pattern so the icon is reproducible)
var seed: UInt64 = 0x5EED
func rnd() -> CGFloat {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return CGFloat((seed >> 33) % 10_000) / 10_000
}
for _ in 0..<70 {
    let x = tile.minX + rnd() * tile.width
    let y = tile.minY + 120 + rnd() * (tile.height - 120)
    let r = 4 + rnd() * 10
    if hypot(x - centre.x, y - centre.y) < 270 { continue }
    ctx.setFillColor(rgb(255, 255, 255, 0.45 + rnd() * 0.5))
    ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
}

// Draws a six-armed snowflake with side branches
func snowflake(at c: CGPoint, radius R: CGFloat, width w: CGFloat, alpha: CGFloat) {
    ctx.saveGState()
    ctx.translateBy(x: c.x, y: c.y)
    ctx.setStrokeColor(rgb(255, 255, 255, alpha))
    ctx.setLineWidth(w)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    for i in 0..<6 {
        ctx.saveGState()
        ctx.rotate(by: CGFloat(i) * .pi / 3 + .pi / 2)
        ctx.move(to: .zero)
        ctx.addLine(to: CGPoint(x: R, y: 0))
        for (pos, len) in [(0.38, 0.30), (0.66, 0.24)] as [(CGFloat, CGFloat)] {
            let p = CGPoint(x: R * pos, y: 0)
            for s in [CGFloat(1), -1] {
                ctx.move(to: p)
                ctx.addLine(to: CGPoint(x: p.x + R * len * cos(.pi / 4), y: s * R * len * sin(.pi / 4)))
            }
        }
        ctx.strokePath()
        ctx.restoreGState()
    }
    ctx.setFillColor(rgb(255, 255, 255, alpha))
    ctx.fillEllipse(in: CGRect(x: -w * 1.1, y: -w * 1.1, width: w * 2.2, height: w * 2.2))
    ctx.restoreGState()
}

// Big centre flake with subtle shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: rgb(10, 40, 100, 0.45))
snowflake(at: centre, radius: 250, width: 34, alpha: 1)
ctx.restoreGState()

// Small accent flakes
snowflake(at: CGPoint(x: 250, y: 800), radius: 62, width: 11, alpha: 0.85)
snowflake(at: CGPoint(x: 800, y: 760), radius: 46, width: 9, alpha: 0.75)
snowflake(at: CGPoint(x: 790, y: 380), radius: 38, width: 8, alpha: 0.7)

// Snow drift along the bottom
let drift = CGMutablePath()
drift.move(to: CGPoint(x: tile.minX - 10, y: tile.minY - 10))
drift.addLine(to: CGPoint(x: tile.minX - 10, y: 260))
drift.addCurve(to: CGPoint(x: 470, y: 250),
               control1: CGPoint(x: 220, y: 330), control2: CGPoint(x: 360, y: 300))
drift.addCurve(to: CGPoint(x: tile.maxX + 10, y: 285),
               control1: CGPoint(x: 600, y: 195), control2: CGPoint(x: 780, y: 340))
drift.addLine(to: CGPoint(x: tile.maxX + 10, y: tile.minY - 10))
drift.closeSubpath()
ctx.addPath(drift)
ctx.clip()
let snowFill = CGGradient(colorsSpace: cs,
                          colors: [rgb(200, 225, 250), rgb(255, 255, 255)] as CFArray,
                          locations: [0, 1])!
ctx.drawLinearGradient(snowFill, start: CGPoint(x: 0, y: tile.minY), end: CGPoint(x: 0, y: 330), options: [])
ctx.restoreGState()

// Thin top highlight on the tile edge
ctx.saveGState()
ctx.addPath(tilePath)
ctx.setStrokeColor(rgb(255, 255, 255, 0.25))
ctx.setLineWidth(3)
ctx.strokePath()
ctx.restoreGState()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outPath))
print("wrote \(outPath)")
