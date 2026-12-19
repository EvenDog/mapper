// Annotations.swift
// Notes and measurements drawn on a floor plan to stay there: text labels ("Reading nook",
// "Fuse box") and dimension lines (a measured distance shown with a line and its length).
// They belong to a floor, are positioned in house coordinates, and appear in the editor and
// in printed plans, never in Home Assistant dashboard pictures.

import Foundation

/// A piece of text placed on the plan.
public struct PlanLabel: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var text: String
    /// The middle of the text, in house coordinates.
    public var position: Point2
    /// How tall the letters are, in METRES on the plan (so the text zooms and prints with the drawing).
    public var textHeight = 0.25
    public var color = RGBA(hex: 0x1F2937)
    public var isBold = false
    /// A pale backing so the text stays readable over flooring and furniture.
    public var hasBackground = true

    public init(text: String, position: Point2) { self.text = text; self.position = position }

    /// Half the label's width and height in metres. Letter widths vary, so this is an estimate
    /// (a little over half a letter-height per letter) used for clicking on the label and fitting pages.
    public var halfSize: Point2 {
        Point2(max(1, Double(text.count)) * textHeight * 0.3 + textHeight * 0.4, textHeight * 0.75)
    }
    public var bounds: Bounds2 { Bounds2(min: position - halfSize, max: position + halfSize) }
    public func contains(_ world: Point2) -> Bool {
        abs(world.x - position.x) <= halfSize.x && abs(world.y - position.y) <= halfSize.y
    }
}

/// A measurement that stays on the plan: the distance between two points, drawn as a line set off to one side.
public struct DimensionLine: Codable, Equatable, Identifiable, Sendable {
    public var measurementLocked: Bool?
    public var id = UUID()
    /// The two measured points, in house coordinates.
    public var start: Point2
    public var end: Point2
    /// How far the drawn line sits from the measured points, in metres. Positive is to one side of
    /// start→end, negative the other, so the line can be pulled clear of walls and furniture.
    public var offset: Double

    public init(start: Point2, end: Point2, offset: Double = 0.75) { self.start = start; self.end = end; self.offset = offset }

    public var length: Double { start.distance(to: end) }
    /// The direction the line is set off in: at right angles to start→end.
    public var normal: Point2 { (end - start).normalized.perpendicular }
    /// The two ends of the drawn line.
    public var lineStart: Point2 { start + normal * offset }
    public var lineEnd: Point2 { end + normal * offset }
    public var bounds: Bounds2 {
        let points = [start, end, lineStart, lineEnd]
        return Bounds2(min: Point2(points.map(\.x).min()!, points.map(\.y).min()!), max: Point2(points.map(\.x).max()!, points.map(\.y).max()!))
    }

    /// How far a point is from the drawn line (used to click on it).
    public func distance(to world: Point2) -> Double {
        let along = lineEnd - lineStart
        let lengthSquared = along.dot(along)
        guard lengthSquared > 1e-12 else { return world.distance(to: lineStart) }
        // `fraction` is how far along the line the nearest spot is: 0 at one end, 1 at the other.
        let fraction = min(1, max(0, (world - lineStart).dot(along) / lengthSquared))
        return world.distance(to: lineStart + along * fraction)
    }
}

public extension HouseProject {

    // MARK: Labels

    /// Adds a text label to a floor and returns its id.
    @discardableResult
    mutating func addLabel(_ text: String, at position: Point2, onFloor floor: Int = 0) -> UUID? {
        guard floors.indices.contains(floor) else { return nil }
        let label = PlanLabel(text: text, position: position)
        floors[floor].labels = floors[floor].labelList + [label]
        return label.id
    }

    func label(_ id: UUID) -> PlanLabel? {
        floors.lazy.flatMap(\.labelList).first { $0.id == id }
    }

    mutating func updateLabel(_ id: UUID, _ change: (inout PlanLabel) -> Void) {
        for f in floors.indices {
            if let i = floors[f].labelList.firstIndex(where: { $0.id == id }) { change(&floors[f].labels![i]); return }
        }
    }

    mutating func deleteLabel(_ id: UUID) {
        for f in floors.indices where floors[f].labels != nil { floors[f].labels!.removeAll { $0.id == id } }
    }

    /// A copy of a label, placed just below the original. Returns the copy's id.
    @discardableResult
    mutating func duplicateLabel(_ id: UUID) -> UUID? {
        for f in floors.indices {
            guard var copy = floors[f].labelList.first(where: { $0.id == id }) else { continue }
            copy.id = UUID()
            copy.position = copy.position + Point2(0, copy.textHeight * 2)
            floors[f].labels!.append(copy)
            return copy.id
        }
        return nil
    }

    /// The topmost label on a floor under a point.
    func labelID(at world: Point2, onFloor floor: Int) -> UUID? {
        guard floors.indices.contains(floor) else { return nil }
        return floors[floor].labelList.last { $0.contains(world) }?.id
    }

    // MARK: Dimension lines

    /// Adds a dimension line between two points on a floor. The line is set off to whichever side is
    /// outside the rooms, so a measurement along a wall sits clear of the room. Returns nil for two
    /// points that are (nearly) the same.
    @discardableResult
    mutating func addDimension(from start: Point2, to end: Point2, onFloor floor: Int = 0) -> UUID? {
        guard floors.indices.contains(floor), start.distance(to: end) > 0.05 else { return nil }
        var dimension = DimensionLine(start: start, end: end)
        let middle = (dimension.lineStart + dimension.lineEnd) * 0.5
        if roomID(at: middle, onFloor: floor) != nil {
            let otherSide = (dimension.start + dimension.end) * 0.5 - dimension.normal * dimension.offset
            if roomID(at: otherSide, onFloor: floor) == nil { dimension.offset = -dimension.offset }
        }
        floors[floor].dimensions = floors[floor].dimensionList + [dimension]
        return dimension.id
    }

    func dimension(_ id: UUID) -> DimensionLine? {
        floors.lazy.flatMap(\.dimensionList).first { $0.id == id }
    }

    mutating func updateDimension(_ id: UUID, _ change: (inout DimensionLine) -> Void) {
        for f in floors.indices {
            if let i = floors[f].dimensionList.firstIndex(where: { $0.id == id }) {
                let old = floors[f].dimensionList[i]
                var new = old
                change(&new)
                if old.measurementLocked == true { new.start = old.start; new.end = old.end }
                floors[f].dimensions![i] = new
                return
            }
        }
    }

    mutating func deleteDimension(_ id: UUID) {
        for f in floors.indices where floors[f].dimensions != nil { floors[f].dimensions!.removeAll { $0.id == id } }
    }

    /// The dimension line on a floor whose drawn line passes within `tolerance` metres of a point.
    func dimensionID(at world: Point2, onFloor floor: Int, tolerance: Double) -> UUID? {
        guard floors.indices.contains(floor) else { return nil }
        return floors[floor].dimensionList.last { $0.distance(to: world) <= tolerance }?.id
    }

    // MARK: What a printed plan has to fit

    /// The rectangle (house coordinates) that holds everything a drawing of this scope shows:
    /// the rooms, plus the floor's labels and dimension lines when they are included.
    func drawingBounds(of scope: ViewScope, includingAnnotations: Bool) -> Bounds2? {
        var result = bounds(of: scope)?.bounds
        if includingAnnotations, let floor = floor(for: scope) {
            for box in floor.labelList.map(\.bounds) + floor.dimensionList.map(\.bounds) { result = result?.union(box) ?? box }
        }
        return result
    }
}
