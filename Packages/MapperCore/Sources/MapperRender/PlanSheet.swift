// PlanSheet.swift
// Turns a floor plan into a printable drawing: a PDF (one page, or tiled over several pages
// at a fixed scale) or a PNG picture. It works out the scale ("1/4 inch = 1 foot", "1:50"),
// places the plan on the paper, and draws a title strip with the house name, the scale and
// a scale bar.

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import MapperCore

/// A paper size. `points` is its size held upright (portrait); 72 points make one inch.
public enum PaperSize: String, CaseIterable, Sendable {
    case letter, legal, tabloid, a4, a3

    public var label: String {
        switch self {
        case .letter: "US Letter (8.5 × 11 in)"
        case .legal: "US Legal (8.5 × 14 in)"
        case .tabloid: "Tabloid (11 × 17 in)"
        case .a4: "A4 (210 × 297 mm)"
        case .a3: "A3 (297 × 420 mm)"
        }
    }
    public var points: CGSize {
        switch self {
        case .letter: CGSize(width: 612, height: 792)
        case .legal: CGSize(width: 612, height: 1008)
        case .tabloid: CGSize(width: 792, height: 1224)
        case .a4: CGSize(width: 595.28, height: 841.89)
        case .a3: CGSize(width: 841.89, height: 1190.55)
        }
    }
}

public enum SheetOrientation: String, CaseIterable, Sendable {
    /// Whichever way round fits the plan best.
    case automatic, portrait, landscape
    public var label: String { rawValue.capitalized }
}

/// A drawing scale. `ratio` is how many times smaller the drawing is than the house:
/// 48 means 1/4 inch on paper is 1 foot in the house; 50 means 1:50.
public struct PlanScale: Equatable, Hashable, Sendable {
    public var ratio: Double
    public var label: String

    /// The scales found on an architect's ruler, largest drawing first.
    public static func standard(for units: UnitSystem) -> [PlanScale] {
        switch units {
        case .imperial:
            return [("1\" = 1'", 12), ("3/4\" = 1'", 16), ("1/2\" = 1'", 24), ("3/8\" = 1'", 32), ("1/4\" = 1'", 48),
                    ("3/16\" = 1'", 64), ("1/8\" = 1'", 96), ("3/32\" = 1'", 128), ("1/16\" = 1'", 192)]
                .map { PlanScale(ratio: $0.1, label: $0.0) }
        case .metric:
            return [20, 25, 50, 75, 100, 125, 150, 200, 250, 500].map { PlanScale(ratio: $0, label: "1:\(Int($0))") }
        }
    }

    /// A readable name for any ratio, e.g. one worked out by "fit to page".
    public static func describing(ratio: Double, units: UnitSystem) -> PlanScale {
        if let standard = standard(for: units).first(where: { abs($0.ratio - ratio) < 1e-6 }) { return standard }
        switch units {
        case .imperial:
            // How much house one inch of paper shows.
            return PlanScale(ratio: ratio, label: "1\" = \(LengthFormatter.string(ratio * LengthFormatter.metresPerInch, units: .imperial))")
        case .metric:
            return PlanScale(ratio: ratio, label: "1:\(Int(ratio.rounded()))")
        }
    }
}

/// How the scale of a printed plan is chosen.
public enum SheetScaleMode: Equatable, Sendable {
    /// One page, at the largest ruler-friendly scale that fits.
    case bestStandard
    /// Exactly this scale, spread over as many pages as it takes (to tape together).
    case fixed(Double)
    /// One page, filled as far as possible; the scale is whatever that comes to.
    case fitToPage
}

/// Everything the user chooses for a printed plan.
public struct SheetOptions: Sendable {
    public var scope: ViewScope = .wholeHouse
    public var paper: PaperSize = .letter
    public var orientation: SheetOrientation = .automatic
    public var scaleMode: SheetScaleMode = .bestStandard
    /// The strip along the bottom with the house name, scale and scale bar.
    public var showTitleStrip = true
    // Which layers are drawn.
    public var plainFloors = false
    public var showFurniture = true
    public var showDevices = false
    public var showZones = false
    public var showRoomLabels = true
    public var showWallLengths = true
    public var showAnnotations = true
    public var showGrid = false
    public init() {}
}

/// Where the plan lands on the paper, worked out from the options.
public struct SheetLayout: Equatable, Sendable {
    /// The page, in points, the right way round.
    public var pageSize: CGSize
    /// The part of each page the plan may use (inside the margins, above the title strip).
    public var drawable: CGRect
    public var scale: PlanScale
    /// Points of paper per metre of house.
    public var pointsPerMetre: Double
    /// The part of the house being drawn, in house coordinates.
    public var content: Bounds2
    /// How many pages across and down (both 1 unless a fixed scale needs more).
    public var columns = 1
    public var rows = 1
    public var pageCount: Int { columns * rows }
}

public enum PlanSheet {
    static let pointsPerMetreAtFullSize = 72 / LengthFormatter.metresPerInch
    static let margin: CGFloat = 36          // half an inch
    static let titleStripHeight: CGFloat = 46

    /// Works out the page, scale and number of pages for a set of options.
    /// Returns nil when there is nothing to draw (a floor with no rooms).
    public static func layout(project: HouseProject, options: SheetOptions) -> SheetLayout? {
        guard let bounds = project.drawingBounds(of: options.scope, includingAnnotations: options.showAnnotations) else { return nil }
        // Room for the wall-length labels, which sit just outside the walls.
        let content = bounds.expanded(by: 0.6)
        let fullWidth = content.width * pointsPerMetreAtFullSize, fullHeight = content.height * pointsPerMetreAtFullSize

        // The usable part of a page held a given way round.
        func page(landscape: Bool) -> (size: CGSize, drawable: CGRect) {
            let upright = options.paper.points
            let size = landscape ? CGSize(width: upright.height, height: upright.width) : upright
            let strip = options.showTitleStrip ? titleStripHeight : 0
            return (size, CGRect(x: margin, y: margin, width: size.width - margin * 2, height: size.height - margin * 2 - strip))
        }
        // How many times the house must be shrunk to fit on one page.
        func ratioToFit(_ drawable: CGRect) -> Double { max(fullWidth / drawable.width, fullHeight / drawable.height) }

        let landscape: Bool
        switch options.orientation {
        case .portrait: landscape = false
        case .landscape: landscape = true
        case .automatic: landscape = ratioToFit(page(landscape: true).drawable) < ratioToFit(page(landscape: false).drawable)
        }
        let (size, drawable) = page(landscape: landscape)
        let fit = ratioToFit(drawable)

        var ratio = fit
        switch options.scaleMode {
        case .fitToPage: break
        case .bestStandard:
            // The first ruler scale that shrinks the house enough. A house too big for even the smallest falls back to "fit".
            if let standard = PlanScale.standard(for: project.units).first(where: { $0.ratio >= fit - 1e-9 }) { ratio = standard.ratio }
        case .fixed(let chosen): ratio = max(1, chosen)
        }
        var layout = SheetLayout(pageSize: size, drawable: drawable, scale: PlanScale.describing(ratio: ratio, units: project.units),
                                 pointsPerMetre: pointsPerMetreAtFullSize / ratio, content: content)
        if case .fixed = options.scaleMode {
            // ceil rounds up: 2.1 pages wide means 3 pages. (The tiny subtraction stops an exact fit becoming one page too many.)
            layout.columns = max(1, Int(ceil(fullWidth / ratio / drawable.width - 1e-6)))
            layout.rows = max(1, Int(ceil(fullHeight / ratio / drawable.height - 1e-6)))
        }
        return layout
    }

    /// The same drawing as one single sheet just big enough for the whole plan (used for PNG pictures,
    /// and it keeps the scale that `layout` chose).
    public static func poster(of layout: SheetLayout, options: SheetOptions) -> SheetLayout {
        var poster = layout
        let width = layout.content.width * layout.pointsPerMetre, height = layout.content.height * layout.pointsPerMetre
        poster.drawable = CGRect(x: margin, y: margin, width: max(width, 300), height: height)
        poster.pageSize = CGSize(width: poster.drawable.width + margin * 2,
                                 height: height + margin * 2 + (options.showTitleStrip ? titleStripHeight : 0))
        poster.columns = 1; poster.rows = 1
        return poster
    }

    /// Draws one page onto a y-down surface the size of the page (page 0 is top-left; pages run left to right, then down).
    public static func drawPage(_ pageIndex: Int, in ctx: CGContext, layout: SheetLayout, project: HouseProject,
                                textures: [String: Data], options: SheetOptions) {
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: layout.pageSize))
        let column = pageIndex % layout.columns, row = pageIndex / layout.columns
        let scale = layout.pointsPerMetre
        // The whole plan's size on paper, and where its top-left corner goes on THIS page.
        let planWidth = layout.content.width * scale, planHeight = layout.content.height * scale
        var origin = CGPoint(x: layout.drawable.minX - CGFloat(column) * layout.drawable.width,
                             y: layout.drawable.minY - CGFloat(row) * layout.drawable.height)
        if layout.pageCount == 1 {      // a single page: centre the plan in the space
            origin.x += (layout.drawable.width - planWidth) / 2
            origin.y += (layout.drawable.height - planHeight) / 2
        }
        let transform = PlanTransform(scale: scale, offset: CGPoint(x: origin.x - layout.content.min.x * scale,
                                                                    y: origin.y - layout.content.min.y * scale))
        var plan = PlanOptions()
        plan.units = project.units
        plan.scope = options.scope
        plan.showTraceImage = false
        plan.plainFloors = options.plainFloors
        plan.showFurniture = options.showFurniture
        plan.showDevices = options.showDevices
        plan.showZones = options.showZones
        plan.showRoomLabels = options.showRoomLabels
        plan.showWallLengths = options.showWallLengths
        plan.showAnnotations = options.showAnnotations
        plan.showGrid = options.showGrid

        ctx.saveGState()
        ctx.clip(to: layout.drawable)        // nothing spills into the margins (matters on tiled pages)
        PlanRenderer(project: project, textures: textures).draw(in: ctx, transform: transform, options: plan, visible: layout.drawable)
        ctx.restoreGState()

        if options.showTitleStrip { drawTitleStrip(ctx, layout: layout, project: project, options: options, pageIndex: pageIndex) }
    }

    /// The strip along the bottom: house and floor name on the left, the scale and a scale bar on the right.
    private static func drawTitleStrip(_ ctx: CGContext, layout: SheetLayout, project: HouseProject, options: SheetOptions, pageIndex: Int) {
        let ink = CGColor(gray: 0.1, alpha: 1), grey = CGColor(gray: 0.4, alpha: 1)
        let top = layout.drawable.maxY + 8, left = layout.drawable.minX, right = layout.drawable.maxX
        ctx.setStrokeColor(ink); ctx.setLineWidth(0.75)
        ctx.move(to: CGPoint(x: left, y: top)); ctx.addLine(to: CGPoint(x: right, y: top)); ctx.strokePath()

        // Left: names. (drawText centres its text, so the centre is placed half a text-width in.)
        func leftText(_ text: String, y: CGFloat, size: CGFloat, color: CGColor, bold: Bool) {
            drawText(ctx, text, center: CGPoint(x: left + textWidth(text, size: size, bold: bold) / 2, y: y), size: size, color: color, bold: bold, background: nil)
        }
        leftText(project.name, y: top + 13, size: 13, color: ink, bold: true)
        var subtitle = project.name(of: options.scope)
        if options.scope.isRoom, project.floors.count > 1, let floor = project.floor(for: options.scope) { subtitle += ", \(floor.name)" }
        if layout.pageCount > 1 {
            subtitle += "  ·  Page \(pageIndex + 1) of \(layout.pageCount) (row \(pageIndex / layout.columns + 1), column \(pageIndex % layout.columns + 1))"
        }
        leftText(subtitle, y: top + 29, size: 9.5, color: grey, bold: false)

        // Right: a scale bar showing a round length, with the scale written above it.
        let bar = scaleBar(pointsPerMetre: layout.pointsPerMetre, units: project.units)
        let barLeft = right - bar.points, barY = top + 24
        let segment = bar.points / 4
        for i in 0..<4 {        // four blocks, alternately filled, like the bar on a map
            let rect = CGRect(x: barLeft + CGFloat(i) * segment, y: barY, width: segment, height: 4)
            ctx.setFillColor(i % 2 == 0 ? ink : CGColor(gray: 1, alpha: 1)); ctx.fill(rect)
            ctx.setStrokeColor(ink); ctx.setLineWidth(0.5); ctx.stroke(rect)
        }
        drawText(ctx, "0", center: CGPoint(x: barLeft, y: barY + 11), size: 7.5, color: grey, bold: false, background: nil)
        drawText(ctx, bar.label, center: CGPoint(x: right - textWidth(bar.label, size: 7.5, bold: false) / 2, y: barY + 11), size: 7.5, color: grey, bold: false, background: nil)
        let scaleText = "Scale \(layout.scale.label)"
        drawText(ctx, scaleText, center: CGPoint(x: right - textWidth(scaleText, size: 9.5, bold: true) / 2, y: top + 13), size: 9.5, color: ink, bold: true, background: nil)
    }

    /// A round real-world length whose bar is between about 1 and 2.5 inches of paper, with its label.
    static func scaleBar(pointsPerMetre: Double, units: UnitSystem) -> (points: CGFloat, label: String) {
        let unit = units == .imperial ? LengthFormatter.metresPerFoot : 1.0
        let choices: [Double] = [0.5, 1, 2, 4, 5, 8, 10, 20, 40, 50, 80, 100, 200, 400]
        // The longest round length that still fits in 2.5 inches (180 points); the shortest if none does.
        let length = choices.last { $0 * unit * pointsPerMetre <= 180 } ?? choices[0]
        let number = length == length.rounded() ? "\(Int(length))" : "\(length)"
        return (CGFloat(length * unit * pointsPerMetre), units == .imperial ? "\(number) ft" : "\(number) m")
    }

    private static func textWidth(_ text: String, size: CGFloat, bold: Bool) -> CGFloat {
        let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    // MARK: Files

    /// The plan as a PDF file's contents, one PDF page per sheet. Nil if there is nothing to draw.
    public static func pdfData(project: HouseProject, textures: [String: Data], options: SheetOptions) -> Data? {
        guard let layout = layout(project: project, options: options) else { return nil }
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: layout.pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        for page in 0..<layout.pageCount {
            ctx.beginPDFPage(nil)
            // A PDF page's y axis points up; flip it so the page is drawn top-down like the screen.
            ctx.translateBy(x: 0, y: layout.pageSize.height); ctx.scaleBy(x: 1, y: -1)
            drawPage(page, in: ctx, layout: layout, project: project, textures: textures, options: options)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    /// One page as a picture, `pixelsPerPoint` pixels for every point of paper (used for the on-screen preview and PNG).
    public static func image(page: Int, layout: SheetLayout, project: HouseProject, textures: [String: Data],
                             options: SheetOptions, pixelsPerPoint: CGFloat) -> CGImage? {
        let width = Int((layout.pageSize.width * pixelsPerPoint).rounded()), height = Int((layout.pageSize.height * pixelsPerPoint).rounded())
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height)); ctx.scaleBy(x: pixelsPerPoint, y: -pixelsPerPoint)
        drawPage(page, in: ctx, layout: layout, project: project, textures: textures, options: options)
        return ctx.makeImage()
    }

    /// The whole plan as one PNG picture at `dotsPerInch`, keeping the chosen scale: printed at that
    /// resolution it measures true. Very large pictures are capped at 12,000 pixels a side.
    public static func pngData(project: HouseProject, textures: [String: Data], options: SheetOptions, dotsPerInch: Double) -> Data? {
        guard let paged = layout(project: project, options: options) else { return nil }
        let sheet = poster(of: paged, options: options)
        let longest = max(sheet.pageSize.width, sheet.pageSize.height)
        let pixelsPerPoint = min(dotsPerInch / 72, 12_000 / longest)
        guard let picture = image(page: 0, layout: sheet, project: project, textures: textures, options: options, pixelsPerPoint: pixelsPerPoint) else { return nil }
        // Record the resolution in the file so apps that honour it print the picture at the right size.
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil) else { return nil }
        let dpi = pixelsPerPoint * 72
        CGImageDestinationAddImage(destination, picture, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
