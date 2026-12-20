import CoreGraphics
import CoreText
import Foundation
import MapperCore

public enum MeasurementReport {
    private static let ink = CGColor(red: 0.08, green: 0.17, blue: 0.24, alpha: 1)
    private static let teal = CGColor(red: 0.02, green: 0.41, blue: 0.40, alpha: 1)
    private static let muted = CGColor(red: 0.31, green: 0.38, blue: 0.44, alpha: 1)
    private static let tint = CGColor(red: 0.94, green: 0.97, blue: 0.97, alpha: 1)

    private static func openings(_ rooms: [Room], _ kind: OpeningKind) -> Int {
        var seen = Set<UUID>()
        var count = 0
        for room in rooms {
            for wall in room.walls where !wall.isOpenEdge && wall.railing != true {
                for hole in wall.openings where hole.kind == kind && !hole.isNiche {
                    if seen.contains(hole.id) { continue }
                    seen.insert(hole.id)
                    if let link = hole.linkedOpeningID { seen.insert(link) }
                    count += 1
                }
            }
        }
        return count
    }

    private static func gross(_ room: Room) -> Double {
        room.walls.filter { !$0.isOpenEdge && $0.railing != true }.reduce(0) { $0 + $1.length * $1.height }
    }

    public static func pdf(project: HouseProject) -> Data? {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pages = project.floors.indices.flatMap { i in
            stride(from: 0, to: project.floors[i].rooms.count, by: 8).map { (i, $0) }
        }
        guard !pages.isEmpty, let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        func text(_ value: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ size: CGFloat,
                  _ bold: Bool = false, _ color: CGColor = ink) {
            let font = CTFontCreateWithName((bold ? "HelveticaNeue-Bold" : "HelveticaNeue") as CFString, size, nil)
            func line(_ string: String) -> CTLine {
                let attr = NSAttributedString(string: string, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color])
                return CTLineCreateWithAttributedString(attr)
            }
            let source = line(value)
            let fitted = CTLineCreateTruncatedLine(source, width, .end, line("…")) ?? source
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: x, y: 792 - y)
            CTLineDraw(fitted, ctx)
        }
        func rect(_ y: CGFloat, _ h: CGFloat, _ color: CGColor) {
            ctx.setFillColor(color)
            ctx.fill(CGRect(x: 36, y: 792-y-h, width: 540, height: h))
        }
        func area(_ m: Double) -> String { LengthFormatter.area(m, units: project.units) }
        func length(_ m: Double) -> String { LengthFormatter.string(m, units: project.units) }
        let approximate = project.allRooms.contains { !$0.hasClosedPerimeter }
        for (number, pair) in pages.enumerated() {
            let (index, start) = pair
            let floor = project.floors[index]
            ctx.beginPDFPage(nil)
            rect(30, 3, teal)
            text("MAPPER   /   MEASUREMENT REPORT", 36, 52, 300, 10, true, teal)
            text("PAGE  \(number + 1)  /  \(pages.count)", 499, 52, 78, 10, true, muted)
            text(project.name, 36, 84, 530, 24, true)
            text(floor.name, 36, 108, 320, 15, true, teal)
            text("House total   " + area(project.totalFloorArea) + (approximate ? "*" : ""), 366, 108, 210, 12, true)
            rect(124, 52, tint)
            let totals = floor.rooms.filter { !$0.isCloset }.map { project.floorArea(of: $0) }.reduce(0, +)
            let metrics = [("FLOOR AREA", area(totals) + (floor.rooms.contains { !$0.hasClosedPerimeter } ? "*" : "")),
                           ("GROSS WALLS", area(floor.rooms.map(gross).reduce(0, +))),
                           ("DOORS", String(openings(floor.rooms, .door))), ("WINDOWS", String(openings(floor.rooms, .window)))]
            for (i, metric) in metrics.enumerated() {
                let x = CGFloat([48, 211, 382, 478][i])
                text(metric.0, x, 142, 95, 9, true, muted)
                text(metric.1, x, 163, 154, 15, true)
            }
            let scope = project.scope(forFloor: index)
            if let b = floor.worldBounds {
                let frame = CGRect(x: 36, y: 184, width: 540, height: 235)
                let scale = min(frame.width / (b.width + 1), frame.height / (b.height + 1))
                let transform = PlanTransform(scale: scale, offset: CGPoint(x: frame.midX - scale*b.center.x,
                                                                           y: frame.midY - scale*b.center.y))
                var plan = PlanOptions()
                plan.units = project.units
                plan.scope = scope
                plan.showDevices = false
                plan.showAnnotations = false
                plan.showTraceImage = false
                plan.showFurniture = false
                plan.showGrid = false
                plan.showZones = false
                plan.showWallLengths = false
                ctx.saveGState()
                ctx.translateBy(x: 0, y: 792)
                ctx.scaleBy(x: 1, y: -1)
                ctx.clip(to: frame)
                PlanRenderer(project: project).draw(in: ctx, transform: transform, options: plan, visible: frame)
                ctx.restoreGState()
            }
            rect(430, 24, ink)
            let columns: [CGFloat] = [44, 175, 321, 401, 482, 525, 577]
            func row(_ values: [String], _ y: CGFloat, header: Bool = false) {
                for (i, value) in values.enumerated() {
                    text(value, columns[i], y, columns[i+1]-columns[i]-4, header ? 8 : 10, header || i == 0,
                         header ? CGColor(gray: 1, alpha: 1) : ink)
                }
            }
            row(["ROOM", "WIDTH × DEPTH", "FLOOR", "WALLS", "DOORS", "WINDOWS"], 445, header: true)
            for (i, room) in floor.rooms.dropFirst(start).prefix(8).enumerated() {
                let y = CGFloat(454 + i * 27)
                if i % 2 == 0 { rect(y, 27, tint) }
                let dimensions = room.rectangularSpans.map { length($0.width) + " × " + length($0.depth) }
                    ?? Bounds2(points: room.floorPolygon).map { length($0.width) + " × " + length($0.height) + " †" } ?? "—"
                row([room.name, dimensions, area(room.area) + (room.hasClosedPerimeter ? "" : "*"), area(gross(room)),
                     String(openings([room], .door)), String(openings([room], .window))], y + 17)
            }
            rect(684, 1, teal)
            text("MEASUREMENT NOTES", 36, 702, 400, 9, true, teal)
            text("† Bounding dimensions in room axes.  * Open outlines are estimates. Plans are for reference only.", 36, 720, 540, 10, false, muted)
            text("Gross walls include openings and count each room face. Linked openings count once per floor.", 36, 735, 540, 10, false, muted)
            text("Floor totals count interior closets once. Overlapping rooms can overstate the total.", 36, 750, 540, 10, false, muted)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }
}
