// make-dmg-background.swift
// Draws the picture shown behind the icons when someone opens Mapper.dmg: the Mapper name,
// an arrow from the app to the Applications folder, and a one-line instruction.
// Usage:   swift Tools/make-dmg-background.swift <output.png> <scale>
// The window is 660 × 400 points; scale 2 makes the sharper version for Retina screens.

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let scale = CGFloat(Double(CommandLine.arguments[2])!)
let width: CGFloat = 660, height: CGFloat = 400

let ctx = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.scaleBy(x: scale, y: scale)        // from here on, draw in points; y = 0 is the BOTTOM edge

// Background: a soft blue-white fade, with a band of the icon's blue across the top.
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let fade = CGGradient(colorsSpace: sRGB, colors: [CGColor(srgbRed: 0.97, green: 0.98, blue: 1, alpha: 1),
                                                  CGColor(srgbRed: 0.88, green: 0.93, blue: 1, alpha: 1)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(fade, start: CGPoint(x: 0, y: height), end: .zero, options: [])
let band = CGRect(x: 0, y: height - 84, width: width, height: 84)
ctx.saveGState()
ctx.clip(to: band)
let blue = CGGradient(colorsSpace: sRGB, colors: [CGColor(srgbRed: 0.20, green: 0.62, blue: 1, alpha: 1),
                                                  CGColor(srgbRed: 0.04, green: 0.30, blue: 0.80, alpha: 1)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(blue, start: CGPoint(x: 0, y: height), end: CGPoint(x: width, y: height - 84), options: [])
ctx.restoreGState()

/// Draws one line of text centred on x, with its baseline at y.
func text(_ string: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool, color: CGColor) {
    let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)!
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
    let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    ctx.textPosition = CGPoint(x: x - lineWidth / 2, y: y)
    CTLineDraw(line, ctx)
}
text("Mapper", x: width / 2, y: height - 50, size: 30, bold: true, color: CGColor(gray: 1, alpha: 1))
text("Scan your home. Map it. Control it.", x: width / 2, y: height - 72, size: 12, bold: false, color: CGColor(gray: 1, alpha: 0.85))

// The arrow between the two icons (the icons themselves are placed by Finder at x = 165 and x = 495).
let arrowY: CGFloat = 185, arrowColor = CGColor(srgbRed: 0.04, green: 0.30, blue: 0.80, alpha: 0.75)
ctx.setStrokeColor(arrowColor); ctx.setLineWidth(6); ctx.setLineCap(.round); ctx.setLineJoin(.round)
ctx.move(to: CGPoint(x: 275, y: arrowY)); ctx.addLine(to: CGPoint(x: 385, y: arrowY)); ctx.strokePath()
ctx.move(to: CGPoint(x: 365, y: arrowY + 20)); ctx.addLine(to: CGPoint(x: 387, y: arrowY)); ctx.addLine(to: CGPoint(x: 365, y: arrowY - 20))
ctx.strokePath()

text("Drag Mapper onto the Applications folder to install", x: width / 2, y: 48, size: 13, bold: false,
     color: CGColor(srgbRed: 0.15, green: 0.2, blue: 0.3, alpha: 1))

let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
precondition(CGImageDestinationFinalize(destination), "could not write \(output.path)")
