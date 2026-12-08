// Draws Tally's logo and iOS app icon: a tally of five chalk strokes on blackboard black.
//
//   swift scripts/make_icon.swift
//
// Writes the app icon (light, dark and tinted) into Tally/Assets.xcassets/AppIcon.appiconset,
// and the logo files into Design/. The chalk grain comes from a seeded generator, so every run
// draws the same picture.
import AppKit
import CoreGraphics
import CoreText
import Foundation
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconDir = root.appendingPathComponent("Tally/Assets.xcassets/AppIcon.appiconset")
let designDir = root.appendingPathComponent("Design")
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func gray(_ w: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: w, green: w, blue: w, alpha: a) }

/// SplitMix64: small, seeded, the same on every Mac.
struct Random {
    var state: UInt64
    mutating func unit() -> CGFloat {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return CGFloat(z >> 11) / CGFloat(1 << 53)
    }
    mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * unit() }
}

// MARK: Bitmaps

func bitmap(width: Int, height: Int, opaque: Bool) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
              bitmapInfo: opaque ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func write(_ ctx: CGContext, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(dest), "couldn't write \(url.path)")
    print("wrote", url.path.replacingOccurrences(of: root.path + "/", with: ""))
}

/// A rounded square the way iOS masks the icon, for the logo and previews.
func squircle(_ rect: CGRect) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: rect.width * 0.2237, cornerHeight: rect.height * 0.2237, transform: nil)
}

// MARK: Blackboard

/// Near-black with a few faint smudges of old chalk dust. Drawn on a 1024 square.
func drawBoard(_ ctx: CGContext) {
    let base = CGGradient(colorsSpace: sRGB, colors: [gray(0.085), gray(0.035)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(base, start: CGPoint(x: 300, y: 1024), end: CGPoint(x: 700, y: 0),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    var rng = Random(state: 7)
    let smudge = CGGradient(colorsSpace: sRGB, colors: [gray(1, 0.045), gray(1, 0)] as CFArray, locations: [0, 1])!
    for _ in 0..<7 {
        let c = CGPoint(x: rng.range(80, 944), y: rng.range(80, 944))
        ctx.saveGState()
        // Squashed, tilted smudges, like an eraser swipe.
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: rng.range(-0.6, 0.6))
        ctx.scaleBy(x: rng.range(1.6, 2.8), y: 1)
        ctx.drawRadialGradient(smudge, startCenter: .zero, startRadius: 0, endCenter: .zero,
                               endRadius: rng.range(110, 190), options: [])
        ctx.restoreGState()
    }
}

// MARK: Chalk

/// One chalk line from `a` to `b`: built from many small grains, denser in the middle and ragged at the
/// edges, with a slight bow and rounded ends.
func chalkLine(_ ctx: CGContext, from a: CGPoint, to b: CGPoint, width: CGFloat, rng: inout Random) {
    let dx = b.x - a.x, dy = b.y - a.y
    let length = hypot(dx, dy)
    let dir = CGPoint(x: dx / length, y: dy / length)
    let normal = CGPoint(x: -dir.y, y: dir.x)
    let bow = rng.range(-7, 7)
    let half = width / 2
    let step: CGFloat = 1.6
    var s = -half
    while s <= length + half {
        let t = max(0, min(1, s / length))
        // Rounded ends: narrower past the endpoints.
        let past = s < 0 ? -s : (s > length ? s - length : 0)
        let w = half * sqrt(max(0, 1 - (past / half) * (past / half))) * (0.94 + 0.06 * sin(.pi * t))
        let center = CGPoint(x: a.x + dir.x * s + normal.x * bow * 4 * t * (1 - t),
                             y: a.y + dir.y * s + normal.y * bow * 4 * t * (1 - t))
        let grains = Int(w * 1.3)
        for _ in 0..<max(1, grains) {
            let o = rng.range(-w, w)
            let edge = abs(o) / max(w, 1)
            // Thinner, patchier grains toward the edges.
            if edge > 0.82 && rng.unit() < 0.55 { continue }
            let r = rng.range(0.8, edge > 0.8 ? 1.8 : 2.6)
            let alpha = rng.range(0.18, 0.46) * (edge > 0.85 ? 0.65 : 1)
            ctx.setFillColor(gray(1, alpha))
            let p = CGPoint(x: center.x + normal.x * o + rng.range(-1, 1), y: center.y + normal.y * o + rng.range(-1, 1))
            ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }
        s += step
    }
    // Drag marks: thin gaps running along the line, where the board's grain skipped the chalk.
    ctx.saveGState()
    ctx.setBlendMode(.destinationOut)
    ctx.setLineCap(.round)
    for _ in 0..<44 {
        let o = rng.range(-half * 0.95, half * 0.95)
        let start = rng.range(-half, length * 0.7), run = rng.range(40, length * 0.75)
        let p0 = CGPoint(x: a.x + dir.x * start + normal.x * o, y: a.y + dir.y * start + normal.y * o)
        let p1 = CGPoint(x: p0.x + dir.x * run, y: p0.y + dir.y * run)
        ctx.setStrokeColor(gray(1, rng.range(0.15, 0.45)))
        ctx.setLineWidth(rng.range(0.7, 2.0))
        ctx.move(to: p0); ctx.addLine(to: p1); ctx.strokePath()
    }
    ctx.restoreGState()
}

/// Pits all over the chalk in `rect`, so it never looks like solid paint.
func pit(_ ctx: CGContext, in rect: CGRect, count: Int, rng: inout Random) {
    ctx.saveGState()
    ctx.setBlendMode(.destinationOut)
    for _ in 0..<count {
        let r = rng.range(0.5, 1.4)
        ctx.setFillColor(gray(1, rng.range(0.2, 0.6)))
        ctx.fillEllipse(in: CGRect(x: rng.range(rect.minX, rect.maxX) - r, y: rng.range(rect.minY, rect.maxY) - r,
                                   width: r * 2, height: r * 2))
    }
    ctx.restoreGState()
}

/// The tally in chalk on a clear layer the size of `size`: four uprights, then the slash across them.
func chalkMark(size: CGFloat) -> CGImage {
    let layer = bitmap(width: Int(size), height: Int(size), opaque: false)
    layer.scaleBy(x: size / 1024, y: size / 1024)
    var rng = Random(state: 2026)
    let width: CGFloat = 66
    for i in 0..<4 {
        // Hand-drawn: each upright a little off in height and lean.
        let x = 330 + CGFloat(i) * 120 + rng.range(-6, 6)
        let lean = rng.range(-10, 10)
        chalkLine(layer, from: CGPoint(x: x - lean / 2, y: 300 + rng.range(-12, 10)),
                  to: CGPoint(x: x + lean / 2, y: 724 + rng.range(-10, 14)), width: width, rng: &rng)
    }
    chalkLine(layer, from: CGPoint(x: 236, y: 352), to: CGPoint(x: 792, y: 664), width: width * 1.02, rng: &rng)
    pit(layer, in: CGRect(x: 160, y: 230, width: 700, height: 560), count: 6000, rng: &rng)
    return layer.makeImage()!
}

// MARK: App icon

do {
    let mark = chalkMark(size: 1024)
    let full = CGRect(x: 0, y: 0, width: 1024, height: 1024)

    // Light (any): opaque blackboard.
    let light = bitmap(width: 1024, height: 1024, opaque: true)
    drawBoard(light)
    light.draw(mark, in: full)
    write(light, to: iconDir.appendingPathComponent("AppIcon.png"))

    // Dark and tinted: chalk on clear; iOS supplies the background (and the tint).
    for name in ["AppIcon-Dark.png", "AppIcon-Tinted.png"] {
        let ctx = bitmap(width: 1024, height: 1024, opaque: false)
        ctx.draw(mark, in: full)
        write(ctx, to: iconDir.appendingPathComponent(name))
    }
}

// MARK: Logo

func wordmarkFont(height: CGFloat) -> NSFont {
    let base = NSFont.systemFont(ofSize: height * 0.62, weight: .bold)
    return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: base.pointSize) } ?? base
}

func wordmarkLine(height: CGFloat, color: CGColor) -> CTLine {
    CTLineCreateWithAttributedString(NSAttributedString(string: "tally", attributes: [
        .font: wordmarkFont(height: height), .foregroundColor: NSColor(cgColor: color)!, .kern: -height * 0.012,
    ]))
}

func logoWidth(height: CGFloat) -> CGFloat {
    height * 1.28 + CTLineGetBoundsWithOptions(wordmarkLine(height: height, color: gray(1)), .useGlyphPathBounds).maxX
}

/// The chalk "tally" wordmark on a clear layer: the letters filled with chalk grains, streaked and pitted
/// like the mark.
func chalkWordmark(height: CGFloat, width: Int, color: CGColor) -> CGImage {
    let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: height)
    // The letters as a gray mask.
    let maskCtx = CGContext(data: nil, width: width, height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    let line = wordmarkLine(height: height, color: gray(1))
    let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    maskCtx.textPosition = CGPoint(x: 0, y: (height - bounds.height) / 2 - bounds.minY)
    CTLineDraw(line, maskCtx)

    let layer = bitmap(width: width, height: Int(height), opaque: false)
    layer.saveGState()
    layer.clip(to: rect, mask: maskCtx.makeImage()!)
    var rng = Random(state: 11)
    let rgb = color.components ?? [1, 1, 1, 1]
    for _ in 0..<Int(rect.width * rect.height * 0.9) {
        let r = rng.range(0.8, 2.4)
        layer.setFillColor(CGColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: rng.range(0.22, 0.5)))
        layer.fillEllipse(in: CGRect(x: rng.range(0, rect.width) - r, y: rng.range(0, height) - r, width: r * 2, height: r * 2))
    }
    layer.restoreGState()
    // Drag marks, mostly upright like the letters' strokes, then pits.
    layer.saveGState()
    layer.setBlendMode(.destinationOut)
    layer.setLineCap(.round)
    for _ in 0..<220 {
        let x = rng.range(0, rect.width), y = rng.range(0, height), run = rng.range(30, height * 0.4)
        layer.setStrokeColor(gray(1, rng.range(0.15, 0.4)))
        layer.setLineWidth(rng.range(0.7, 2.0))
        layer.move(to: CGPoint(x: x, y: y)); layer.addLine(to: CGPoint(x: x + rng.range(-5, 5), y: y + run))
        layer.strokePath()
    }
    layer.restoreGState()
    pit(layer, in: rect, count: Int(rect.width * height / 110), rng: &rng)
    return layer.makeImage()!
}

/// The icon in its rounded square, then the chalk wordmark.
func drawLogo(_ ctx: CGContext, height: CGFloat, text: CGColor) {
    let square = CGRect(x: 0, y: 0, width: height, height: height)
    ctx.saveGState()
    ctx.addPath(squircle(square)); ctx.clip()
    ctx.scaleBy(x: height / 1024, y: height / 1024)
    drawBoard(ctx)
    ctx.restoreGState()
    ctx.draw(chalkMark(size: height), in: square)

    let wordWidth = Int((logoWidth(height: height) - height * 1.28).rounded(.up)) + 8
    ctx.draw(chalkWordmark(height: height, width: wordWidth, color: text),
             in: CGRect(x: height * 1.28, y: 0, width: CGFloat(wordWidth), height: height))
}

do {
    let h: CGFloat = 512, pad: CGFloat = 96
    let w = Int((logoWidth(height: h) + pad * 2).rounded(.up)) + 8, fullH = Int(h + pad * 2)

    // On black, for dark backgrounds and previews.
    let onBlack = bitmap(width: w, height: fullH, opaque: true)
    onBlack.setFillColor(gray(0)); onBlack.fill(CGRect(x: 0, y: 0, width: w, height: fullH))
    onBlack.translateBy(x: pad, y: pad)
    drawLogo(onBlack, height: h, text: gray(1, 0.94))
    write(onBlack, to: designDir.appendingPathComponent("logo-dark.png"))

    // Transparent with near-black text, for light backgrounds.
    let onLight = bitmap(width: w, height: fullH, opaque: false)
    onLight.translateBy(x: pad, y: pad)
    drawLogo(onLight, height: h, text: gray(0.06))
    write(onLight, to: designDir.appendingPathComponent("logo-light.png"))

    // The icon alone, masked like the home screen.
    let mark = bitmap(width: 1024, height: 1024, opaque: false)
    mark.addPath(squircle(CGRect(x: 0, y: 0, width: 1024, height: 1024))); mark.clip()
    drawBoard(mark)
    mark.draw(chalkMark(size: 1024), in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    write(mark, to: designDir.appendingPathComponent("mark.png"))
}
