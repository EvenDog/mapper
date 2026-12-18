// make-icons.swift
// Draws the Mapper app icon in code and writes every size the Mac and iPhone apps need
// into their asset catalogs (the Assets.xcassets folders Xcode reads icons from).
// Run from the project folder with:   swift Tools/make-icons.swift
//
// The picture: a white floor plan of two rooms with a door swing, on a blue background,
// with one amber dot standing for a smart-home device.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Draws the icon artwork into a square of `size` pixels. `rounded` adds the Mac style:
/// a rounded square with a margin and soft shadow. iPhone icons must fill the whole square
/// (iOS rounds the corners itself) and may not be see-through.
func drawIcon(size: Int, rounded: Bool) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // All drawing below is written for a 1024-point canvas, then scaled to the requested size.
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    // Background shape.
    let plate = rounded ? CGRect(x: 100, y: 100, width: 824, height: 824) : CGRect(x: 0, y: 0, width: 1024, height: 1024)
    let platePath = rounded ? CGPath(roundedRect: plate, cornerWidth: 185, cornerHeight: 185, transform: nil)
                            : CGPath(rect: plate, transform: nil)
    if rounded {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.3))
        ctx.addPath(platePath); ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.4, blue: 0.9, alpha: 1)); ctx.fillPath()
        ctx.restoreGState()
    }
    ctx.saveGState()
    ctx.addPath(platePath); ctx.clip()
    let colors = [CGColor(srgbRed: 0.20, green: 0.62, blue: 1.0, alpha: 1), CGColor(srgbRed: 0.04, green: 0.30, blue: 0.80, alpha: 1)] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: plate.maxY), end: CGPoint(x: 512, y: plate.minY), options: [])

    // The floor plan, drawn in a 10 × 10 grid of "plan units" placed inside the plate.
    let unit = plate.width * 0.062
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: plate.midX + (x - 5) * unit, y: plate.midY + (y - 5) * unit)
    }
    let white = CGColor(gray: 1, alpha: 1)
    ctx.setStrokeColor(white); ctx.setLineWidth(unit * 0.62); ctx.setLineCap(.square); ctx.setLineJoin(.miter)

    // Faint floor fill so the rooms read as a shape, not just lines.
    ctx.setFillColor(CGColor(gray: 1, alpha: 0.16))
    ctx.fill(CGRect(origin: p(0, 0), size: CGSize(width: unit * 10, height: unit * 10)))

    // Outer walls, with a gap at the bottom for the front door.
    ctx.move(to: p(3.2, 0)); ctx.addLine(to: p(0, 0)); ctx.addLine(to: p(0, 10)); ctx.addLine(to: p(10, 10))
    ctx.addLine(to: p(10, 0)); ctx.addLine(to: p(5.4, 0))
    ctx.strokePath()
    // Inside wall splitting the house into two rooms, with a doorway gap.
    ctx.move(to: p(0, 5.6)); ctx.addLine(to: p(3.6, 5.6))
    ctx.move(to: p(5.8, 5.6)); ctx.addLine(to: p(10, 5.6))
    ctx.strokePath()

    // Front door: the open leaf and the quarter-circle it sweeps.
    ctx.setLineWidth(unit * 0.26); ctx.setLineCap(.round)
    ctx.move(to: p(3.2, 0)); ctx.addLine(to: p(3.2, 2.2)); ctx.strokePath()
    ctx.setLineWidth(unit * 0.16)
    ctx.addArc(center: p(3.2, 0), radius: unit * 2.2, startAngle: .pi / 2, endAngle: 0, clockwise: true)
    ctx.strokePath()

    // The device: an amber dot with a soft glow, in the upper room.
    let dot = p(7.2, 7.9)
    ctx.setFillColor(CGColor(srgbRed: 1, green: 0.78, blue: 0.1, alpha: 0.35))
    ctx.fillEllipse(in: CGRect(x: dot.x - unit * 1.5, y: dot.y - unit * 1.5, width: unit * 3, height: unit * 3))
    ctx.setFillColor(CGColor(srgbRed: 1, green: 0.78, blue: 0.1, alpha: 1))
    ctx.fillEllipse(in: CGRect(x: dot.x - unit * 0.85, y: dot.y - unit * 0.85, width: unit * 1.7, height: unit * 1.7))
    ctx.restoreGState()
    return ctx.makeImage()!
}

/// Saves a picture as a PNG file.
func writePNG(_ image: CGImage, to url: URL) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    precondition(CGImageDestinationFinalize(destination), "could not write \(url.path)")
}

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)

// --- Mac: ten files (five sizes, each at 1x and 2x "Retina" resolution) ---
let macFolder = root.appendingPathComponent("MacApp/Assets.xcassets/AppIcon.appiconset")
try fm.createDirectory(at: macFolder, withIntermediateDirectories: true)
var macEntries: [String] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        writePNG(drawIcon(size: points * scale, rounded: true), to: macFolder.appendingPathComponent(name))
        macEntries.append("    { \"filename\" : \"\(name)\", \"idiom\" : \"mac\", \"scale\" : \"\(scale)x\", \"size\" : \"\(points)x\(points)\" }")
    }
}
let info = "  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 }"
try "{\n  \"images\" : [\n\(macEntries.joined(separator: ",\n"))\n  ],\n\(info)\n}\n"
    .write(to: macFolder.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

// --- iPhone / iPad: one 1024-pixel file; Xcode makes the smaller sizes from it ---
let iosFolder = root.appendingPathComponent("ScanApp/Assets.xcassets/AppIcon.appiconset")
try fm.createDirectory(at: iosFolder, withIntermediateDirectories: true)
writePNG(drawIcon(size: 1024, rounded: false), to: iosFolder.appendingPathComponent("icon-1024.png"))
try "{\n  \"images\" : [\n    { \"filename\" : \"icon-1024.png\", \"idiom\" : \"universal\", \"platform\" : \"ios\", \"size\" : \"1024x1024\" }\n  ],\n\(info)\n}\n"
    .write(to: iosFolder.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

// Each asset catalog also needs a small top-level Contents.json.
for catalog in ["MacApp/Assets.xcassets", "ScanApp/Assets.xcassets"] {
    try "{\n\(info)\n}\n".write(to: root.appendingPathComponent(catalog).appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}
print("Icons written to MacApp/Assets.xcassets and ScanApp/Assets.xcassets")
