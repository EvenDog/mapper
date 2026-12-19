// TextureFactory.swift
// Makes the floor pictures (wood planks, tiles, carpet, concrete/flake coating) by drawing them
// in code, and loads imported floor images. One picture is one "repeat" of the pattern; the
// renderers tile it across the floor. Nothing here needs image files shipped with the app.

import CoreGraphics
import Foundation
import ImageIO
import MapperCore

public extension RGBA {
    /// This colour as a CoreGraphics colour (CoreGraphics is Apple's 2D drawing framework).
    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
}

/// A tiny repeatable random-number generator, so a texture looks the same every time it is drawn.
struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    /// Returns a number from 0 up to (not including) 1.
    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double((state >> 33) % 100_000) / 100_000
    }
}

public enum TextureFactory {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: CGImage] = [:]

    /// The picture for a room's floor finish. `textures` holds the project's imported image files by file name.
    public static func floorImage(for flooring: Flooring, project: HouseProject, textures: [String: Data]) -> CGImage? {
        if flooring.type == .image {
            guard let asset = project.textures.first(where: { $0.id == flooring.textureID }),
                  let data = textures[asset.fileName] else {
                return procedural(.concrete, color: flooring.color)   // image missing: show something sensible
            }
            return cached("file:\(asset.fileName):\(data.count)") {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                // Imported photos can be huge; a 1024-pixel thumbnail is plenty for a floor.
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                kCGImageSourceThumbnailMaxPixelSize: 1024,
                                                kCGImageSourceCreateThumbnailWithTransform: true]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }
        }
        return procedural(flooring.type, color: flooring.color)
    }

    /// Decodes an image file (used for the tracing picture), shrunk to at most 3000 pixels across so a
    /// huge scan stays quick to draw. Decoded pictures are remembered under `cacheKey`.
    public static func image(from data: Data, cacheKey: String) -> CGImage? {
        cached("trace:\(cacheKey):\(data.count)") {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 3000,
                                            kCGImageSourceCreateThumbnailWithTransform: true]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }

    /// A drawn-in-code floor picture of the given type and colour.
    public static func procedural(_ type: FlooringType, color: RGBA) -> CGImage? {
        let key = "\(type.rawValue):\(Int(color.r * 255)):\(Int(color.g * 255)):\(Int(color.b * 255))"
        return cached(key) { draw(type, color: color) }
    }

    private static func cached(_ key: String, make: () -> CGImage?) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        if let hit = cache[key] { return hit }
        let image = make()
        cache[key] = image
        return image
    }

    private static func draw(_ type: FlooringType, color: RGBA) -> CGImage? {
        let size = 256
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let s = CGFloat(size)
        var random = SeededRandom(seed: 42)
        ctx.setFillColor(color.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))

        switch type {
        case .wood:
            // Four rows of planks. Each row has one end-joint at a different place, and each plank a slightly different shade.
            let rowHeight = s / 4
            for row in 0..<4 {
                let seam = CGFloat(random.next()) * s
                for (x0, x1) in [(seam - s, seam), (seam, seam + s)] {
                    ctx.setFillColor(color.adjusted((random.next() - 0.5) * 0.09).cgColor)
                    ctx.fill(CGRect(x: x0, y: CGFloat(row) * rowHeight, width: x1 - x0, height: rowHeight))
                }
                ctx.setStrokeColor(color.adjusted(-0.06).cgColor)
                ctx.setLineWidth(0.6)
                for _ in 0..<5 {                                    // faint grain lines
                    let y = CGFloat(row) * rowHeight + CGFloat(random.next()) * rowHeight
                    ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: s, y: y + CGFloat(random.next() - 0.5) * 3))
                    ctx.strokePath()
                }
                ctx.setFillColor(color.adjusted(-0.2).cgColor)
                ctx.fill(CGRect(x: 0, y: CGFloat(row) * rowHeight, width: s, height: 1.5))   // gap between rows
                ctx.fill(CGRect(x: seam, y: CGFloat(row) * rowHeight, width: 1.5, height: rowHeight))
            }
        case .tile:
            let tile = s / 2
            for i in 0..<2 { for j in 0..<2 {
                ctx.setFillColor(color.adjusted((random.next() - 0.5) * 0.04).cgColor)
                ctx.fill(CGRect(x: CGFloat(i) * tile, y: CGFloat(j) * tile, width: tile, height: tile))
            } }
            ctx.setFillColor(color.adjusted(-0.2).cgColor)       // grout lines
            for k in 0..<2 {
                ctx.fill(CGRect(x: CGFloat(k) * tile - 1.5, y: 0, width: 3, height: s))
                ctx.fill(CGRect(x: 0, y: CGFloat(k) * tile - 1.5, width: s, height: 3))
            }
            ctx.fill(CGRect(x: s - 1.5, y: 0, width: 1.5, height: s))
            ctx.fill(CGRect(x: 0, y: s - 1.5, width: s, height: 1.5))
        case .carpet:
            for _ in 0..<5000 {                                  // lots of tiny flecks = a soft pile look
                ctx.setFillColor(color.adjusted((random.next() - 0.5) * 0.12).cgColor)
                ctx.fill(CGRect(x: random.next() * 256, y: random.next() * 256, width: 2, height: 2))
            }
        case .concrete, .image:
            for _ in 0..<40 {                                    // soft cloudy blotches
                ctx.setFillColor(color.adjusted((random.next() - 0.5) * 0.06).cgColor.copy(alpha: 0.35)!)
                let r = 20 + random.next() * 50
                ctx.fillEllipse(in: CGRect(x: random.next() * 256 - r, y: random.next() * 256 - r, width: r * 2, height: r * 2))
            }
            for _ in 0..<900 {                                   // small flakes, as in a garage-floor coating
                ctx.setFillColor(color.adjusted(random.next() > 0.5 ? 0.16 : -0.2).cgColor.copy(alpha: 0.7)!)
                let r = 0.8 + random.next() * 1.6
                ctx.fillEllipse(in: CGRect(x: random.next() * 256, y: random.next() * 256, width: r * 2, height: r * 1.4))
            }
        }
        return ctx.makeImage()
    }
}

/// Writes a picture as JPEG data (small files; fine because dashboard backgrounds need no transparency).
public func jpegData(from image: CGImage, quality: Double = 0.86) -> Data? {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    return CGImageDestinationFinalize(dest) ? data as Data : nil
}

/// Encodes an image as PNG, a format that keeps see-through areas (JPEG can't).
public func pngData(from image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest) ? data as Data : nil
}
