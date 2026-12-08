// Draws Tally's logo and iOS app icon: four white tally strokes crossed by a lime slash, on black.
//
//   swift scripts/make_icon.swift
//
// Writes the app icon (light, dark and tinted) into Tally/Assets.xcassets/AppIcon.appiconset,
// and the logo files into Design/.
import AppKit
import CoreGraphics
import CoreText
import Foundation
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconDir = root.appendingPathComponent("Tally/Assets.xcassets/AppIcon.appiconset")
let designDir = root.appendingPathComponent("Design")

// MARK: Palette (matches Theme.swift)

let lime = CGColor(srgbRed: 0.78, green: 0.96, blue: 0.29, alpha: 1)
let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
let top = CGColor(srgbRed: 0.10, green: 0.10, blue: 0.10, alpha: 1)
let bottom = CGColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 1)

// MARK: The mark, on a 1024 square

enum Background { case black, clear }

/// Four strokes and a slash. `strokes` and `slash` are their colors; the slash is cut out of the strokes
/// with a gap, so it reads on any background.
func drawMark(_ ctx: CGContext, size: CGFloat, background: Background, strokes: CGColor, slash: CGColor) {
    let s = size / 1024
    ctx.saveGState()
    ctx.scaleBy(x: s, y: s)

    if background == .black {
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: [top, bottom] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 1024), end: CGPoint(x: 512, y: 0), options: [])
    }

    let width: CGFloat = 76
    ctx.setLineCap(.round)

    // Four upright strokes, centered (y runs up in Core Graphics).
    ctx.setStrokeColor(strokes)
    ctx.setLineWidth(width)
    for i in 0..<4 {
        let x = 326 + CGFloat(i) * 124
        ctx.move(to: CGPoint(x: x, y: 290 + width / 2))
        ctx.addLine(to: CGPoint(x: x, y: 734 - width / 2))
    }
    ctx.strokePath()

    // The slash, rising left to right, with a gap around it: painted with the background on black,
    // cut out (transparent) otherwise.
    let from = CGPoint(x: 236, y: 336), to = CGPoint(x: 788, y: 688)
    if background == .clear {
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        ctx.setLineWidth(width + 2 * 26)
        ctx.move(to: from); ctx.addLine(to: to)
        ctx.strokePath()
        ctx.restoreGState()
    } else {
        ctx.saveGState()
        ctx.setLineWidth(width + 2 * 26)
        ctx.move(to: from); ctx.addLine(to: to)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: [top, bottom] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 1024), end: CGPoint(x: 512, y: 0), options: [])
        ctx.restoreGState()
    }
    ctx.setStrokeColor(slash)
    ctx.setLineWidth(width)
    ctx.move(to: from); ctx.addLine(to: to)
    ctx.strokePath()

    ctx.restoreGState()
}

// MARK: Bitmaps

func bitmap(width: Int, height: Int, opaque: Bool) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: opaque ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func write(_ ctx: CGContext, to url: URL) {
    let image = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    precondition(CGImageDestinationFinalize(dest), "couldn't write \(url.path)")
    print("wrote", url.path.replacingOccurrences(of: root.path + "/", with: ""))
}

/// A rounded square the way iOS masks the icon, for previews and the logo.
func squircle(_ rect: CGRect) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: rect.width * 0.2237, cornerHeight: rect.height * 0.2237, transform: nil)
}

// MARK: App icon

do {
    // Light (any): opaque, black background.
    let light = bitmap(width: 1024, height: 1024, opaque: true)
    drawMark(light, size: 1024, background: .black, strokes: white, slash: lime)
    write(light, to: iconDir.appendingPathComponent("AppIcon.png"))

    // Dark: transparent, so iOS puts its own dark background behind it.
    let dark = bitmap(width: 1024, height: 1024, opaque: false)
    drawMark(dark, size: 1024, background: .clear, strokes: white, slash: lime)
    write(dark, to: iconDir.appendingPathComponent("AppIcon-Dark.png"))

    // Tinted: grayscale; iOS colors it. The slash is brightest so it still stands out.
    let tinted = bitmap(width: 1024, height: 1024, opaque: false)
    drawMark(tinted, size: 1024, background: .clear,
             strokes: CGColor(srgbRed: 0.62, green: 0.62, blue: 0.62, alpha: 1), slash: white)
    write(tinted, to: iconDir.appendingPathComponent("AppIcon-Tinted.png"))
}

// MARK: Logo

/// The mark in its rounded square, then "tally" in SF Pro Rounded.
func drawLogo(_ ctx: CGContext, height: CGFloat, text: CGColor) {
    let mark = CGRect(x: 0, y: 0, width: height, height: height)
    ctx.saveGState()
    ctx.addPath(squircle(mark)); ctx.clip()
    drawMark(ctx, size: height, background: .black, strokes: white, slash: lime)
    ctx.restoreGState()

    let base = NSFont.systemFont(ofSize: height * 0.62, weight: .bold)
    let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: base.pointSize) } ?? base
    let attributed = NSAttributedString(string: "tally", attributes: [
        .font: font, .foregroundColor: NSColor(cgColor: text)!, .kern: -height * 0.012,
    ])
    let line = CTLineCreateWithAttributedString(attributed)
    let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    ctx.textPosition = CGPoint(x: height * 1.28, y: (height - bounds.height) / 2 - bounds.minY)
    CTLineDraw(line, ctx)
}

func logoWidth(height: CGFloat) -> CGFloat {
    let base = NSFont.systemFont(ofSize: height * 0.62, weight: .bold)
    let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: base.pointSize) } ?? base
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: "tally", attributes: [.font: font, .kern: -height * 0.012]))
    return height * 1.28 + CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).maxX
}

do {
    let h: CGFloat = 512, pad: CGFloat = 96
    let w = Int((logoWidth(height: h) + pad * 2).rounded(.up)), fullH = Int(h + pad * 2)

    // On black, for dark backgrounds and previews.
    let onBlack = bitmap(width: w, height: fullH, opaque: true)
    onBlack.setFillColor(bottom); onBlack.fill(CGRect(x: 0, y: 0, width: w, height: fullH))
    onBlack.translateBy(x: pad, y: pad)
    drawLogo(onBlack, height: h, text: white)
    write(onBlack, to: designDir.appendingPathComponent("logo-dark.png"))

    // Transparent with black text, for light backgrounds.
    let onLight = bitmap(width: w, height: fullH, opaque: false)
    onLight.translateBy(x: pad, y: pad)
    drawLogo(onLight, height: h, text: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
    write(onLight, to: designDir.appendingPathComponent("logo-light.png"))

    // The mark alone, masked like the home screen.
    let mark = bitmap(width: 1024, height: 1024, opaque: false)
    mark.addPath(squircle(CGRect(x: 0, y: 0, width: 1024, height: 1024))); mark.clip()
    drawMark(mark, size: 1024, background: .black, strokes: white, slash: lime)
    write(mark, to: designDir.appendingPathComponent("mark.png"))
}
