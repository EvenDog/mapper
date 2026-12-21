// PlanRenderer.swift
// Draws the 2D floor plan with CoreGraphics. The same code draws the Mac editor's canvas,
// the iPhone's scan preview, and the exported "2D Floor Plan" dashboard image, so they always agree.
//
// The drawing surface is assumed to have its origin at the TOP-left with y growing downward
// (the same way the floor plan's y axis runs).

import CoreGraphics
import CoreText
import Foundation
import MapperCore

/// Converts house coordinates (metres) to drawing coordinates (pixels/points): view = world × scale + offset.
public struct PlanTransform: Equatable, Sendable {
    public var scale: Double
    public var offset: CGPoint
    public init(scale: Double, offset: CGPoint) { self.scale = scale; self.offset = offset }
    /// Uses the exact same numbers as an export projection, so on-screen and exported plans match.
    public init(_ p: ViewProjection) {
        scale = p.pixelsPerMetre
        offset = CGPoint(x: p.planImageCenter.x - p.planCenter.x * p.pixelsPerMetre,
                         y: p.planImageCenter.y - p.planCenter.y * p.pixelsPerMetre)
    }
    public func toView(_ p: Point2) -> CGPoint { CGPoint(x: p.x * scale + offset.x, y: p.y * scale + offset.y) }
    public func toWorld(_ p: CGPoint) -> Point2 { Point2((p.x - offset.x) / scale, (p.y - offset.y) / scale) }
}

public struct PlanOptions: Sendable {
    public var units: UnitSystem = .imperial
    public var scope: ViewScope = .wholeHouse
    /// Ids of selected rooms/walls/openings/furniture/devices; they get a blue highlight.
    public var selection: Set<UUID> = []
    public var showWallLengths = true
    public var showDevices = true
    public var showRoomLabels = true
    public var showGrid = true
    /// Draw the floor's tracing picture (a floor plan to draw over) underneath everything. Off for exported pictures.
    public var showTraceImage = true
    /// Another floor to draw very faintly underneath (the editor shows the floor below as a guide), by its index.
    public var underlayFloor: Int?
    /// Draw the zones (glow areas) as tinted shapes with their names. Off for exported pictures.
    public var showZones = true
    public var showFurniture = true
    /// Draw the text labels and dimension lines added to the plan. Off for dashboard pictures.
    public var showAnnotations = true
    /// Rooms outside the scope are drawn faintly instead of being left out (used by the editor's single-room view).
    public var ghostOtherRooms = false
    /// Lay each room type's colour faintly over its floor (kitchen orange, bedroom purple…). Off for exported pictures.
    public var showRoomTints = false
    public var plainFloors = false
    public init() {}
}

public struct PlanRenderer {
    public var project: HouseProject
    public var textures: [String: Data]

    public init(project: HouseProject, textures: [String: Data] = [:]) {
        self.project = project; self.textures = textures
    }

    static let wallCore = CGColor(srgbRed: 0.27, green: 0.29, blue: 0.32, alpha: 1)
    public static let highlight = CGColor(srgbRed: 0.05, green: 0.48, blue: 1, alpha: 1)

    /// Draws the plan. `visible` is the part of the drawing surface that needs painting (used for the grid).
    public func draw(in ctx: CGContext, transform t: PlanTransform, options: PlanOptions, visible: CGRect) {
        guard let floor = project.floor(for: options.scope) else { return }
        if options.showTraceImage, let trace = floor.traceImage, !trace.isHidden { drawTraceImage(ctx, t, trace) }
        if options.showGrid { drawGrid(ctx, t, options, visible) }
        // The floor below, as a pale outline to line walls up with.
        if let index = options.underlayFloor, project.floors.indices.contains(index) {
            ctx.saveGState()
            ctx.setAlpha(0.16)
            var plain = options; plain.selection = []; plain.showWallLengths = false
            for room in project.floors[index].rooms {
                for wall in room.walls { drawWall(ctx, t, room, wall, sharedGap: nil, options: plain) }
            }
            ctx.restoreGState()
        }

        let shared = floor.sharedWalls()
        var sharedGap: [UUID: Double] = [:]      // wall id → distance to its partner
        for pair in shared { sharedGap[pair.a.wallID] = pair.gap; sharedGap[pair.b.wallID] = pair.gap }

        // (A single-room view shows the room and its closets.)
        func inScope(_ room: Room) -> Bool { project.scopeShows(options.scope, room) }
        let rooms = floor.rooms.filter { inScope($0) || options.ghostOtherRooms }
        // Where each device marker will be drawn, so room and zone names can be kept out from under them.
        let markers: [CGRect] = !options.showDevices ? [] : project.devices(in: options.scope).compactMap { device in
            guard let world = project.worldPosition(of: device) else { return nil }
            let p = t.toView(Point2(world.x, world.z)), r = Self.markerRadius
            return CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        }

        for room in rooms {
            ctx.saveGState()
            if !inScope(room) { ctx.setAlpha(0.25) }
            if options.plainFloors {
                fillPolygon(ctx, room.floorPolygon.map { t.toView(room.toWorld($0)) }, CGColor(gray: 1, alpha: 1))
            } else {
                drawFloor(ctx, t, room)
            }
            if options.showRoomTints, let type = room.resolvedType {
                fillPolygon(ctx, room.floorPolygon.map { t.toView(room.toWorld($0)) }, type.tint.cgColor.copy(alpha: 0.16) ?? type.tint.cgColor)
            }
            if options.showZones {
                for zone in room.zoneList { drawZone(ctx, t, room, zone, selected: options.selection.contains(zone.id)) }
            }
            for item in room.furniture.sorted(by: { $0.elevation + $0.size.height < $1.elevation + $1.size.height }) where options.showFurniture {
                drawFurniture(ctx, t, room, item, selected: options.selection.contains(item.id))
            }
            // Zone names go on after the furniture, so a chair or table never hides one.
            if options.showZones {
                for zone in room.zoneList { drawZoneName(ctx, t, room, zone, selected: options.selection.contains(zone.id), avoiding: markers) }
            }
            ctx.restoreGState()
        }
        // Stairs on the floor below come up through this one: show where, so rooms can be drawn round the opening.
        let floorIndex = project.floorIndex(for: options.scope)
        if floorIndex > 0, options.showFurniture {
            for stairs in project.stairsReachingUp(fromFloor: floorIndex - 1) { drawStairwell(ctx, t, stairs.room, stairs.item) }
        }
        for room in rooms {
            ctx.saveGState()
            if !inScope(room) { ctx.setAlpha(0.25) }
            for original in room.walls {
                let wall = project.wallForRendering(original, scope: options.scope, pairs: shared)
                drawWall(ctx, t, room, wall, sharedGap: sharedGap[wall.id], options: options)
            }
            if options.selection.contains(room.id) {
                strokePolygon(ctx, room.floorPolygon.map { t.toView(room.toWorld($0)) }, Self.highlight, width: 2.5, dash: [6, 4])
            }
            ctx.restoreGState()
        }
        if options.showRoomLabels {
            for room in rooms where inScope(room) { drawRoomLabel(ctx, t, room, options, avoiding: markers) }
        }
        if options.showDevices {
            // Only devices in the rooms being shown: this floor's, or the one room in a single-room view.
            for device in project.devices(in: options.scope) {
                guard let world = project.worldPosition(of: device) else { continue }
                drawDevice(ctx, at: t.toView(Point2(world.x, world.z)), device: device,
                           selected: options.selection.contains(device.id))
            }
        }
        // Notes and measurements go on top of everything. They belong to the floor, so a single-room view shows them too.
        if options.showAnnotations {
            for dimension in floor.dimensionList {
                drawDimensionLine(ctx, t, dimension, units: options.units, selected: options.selection.contains(dimension.id))
            }
            for label in floor.labelList { drawLabel(ctx, t, label, selected: options.selection.contains(label.id)) }
        }
    }

    /// Draws a text label. Its size is in metres, so it grows and shrinks with the plan and prints to scale.
    private func drawLabel(_ ctx: CGContext, _ t: PlanTransform, _ label: PlanLabel, selected: Bool) {
        let size = max(4, CGFloat(label.textHeight * t.scale))
        let center = t.toView(label.position)
        drawText(ctx, label.text.isEmpty ? " " : label.text, center: center, size: size, color: label.color.cgColor, bold: label.isBold,
                 background: label.hasBackground ? CGColor(gray: 1, alpha: 0.85) : nil)
        if selected {
            let half = label.halfSize
            let rect = CGRect(x: center.x - half.x * t.scale, y: center.y - half.y * t.scale, width: half.x * 2 * t.scale, height: half.y * 2 * t.scale)
            ctx.setStrokeColor(Self.highlight); ctx.setLineWidth(1.5); ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.stroke(rect); ctx.setLineDash(phase: 0, lengths: [])
        }
    }

    /// Draws a dimension line the way a builder's drawing does: two thin "witness" lines out from the
    /// measured points, a line between them with a slash at each end, and the length in the middle.
    private func drawDimensionLine(_ ctx: CGContext, _ t: PlanTransform, _ dimension: DimensionLine, units: UnitSystem, selected: Bool) {
        let color = selected ? Self.highlight : CGColor(srgbRed: 0.16, green: 0.18, blue: 0.22, alpha: 1)
        let a = t.toView(dimension.start), b = t.toView(dimension.end)
        let p = t.toView(dimension.lineStart), q = t.toView(dimension.lineEnd)
        let length = hypot(q.x - p.x, q.y - p.y)
        guard length > 0.5 else { return }
        let along = CGPoint(x: (q.x - p.x) / length, y: (q.y - p.y) / length)
        // Which way the witness lines run (from the measured point towards the dimension line).
        let side: CGFloat = dimension.offset < 0 ? -1 : 1
        let out = CGPoint(x: -along.y * side, y: along.x * side)
        ctx.setStrokeColor(color); ctx.setLineWidth(selected ? 1.5 : 1)
        // Witness lines stop a little short of the measured point and run a little past the dimension line.
        for (from, to) in [(a, p), (b, q)] {
            ctx.move(to: CGPoint(x: from.x + out.x * 3, y: from.y + out.y * 3))
            ctx.addLine(to: CGPoint(x: to.x + out.x * 5, y: to.y + out.y * 5))
        }
        ctx.move(to: p); ctx.addLine(to: q)
        ctx.strokePath()
        // The slashes at each end (at 45° to the line).
        ctx.setLineWidth(selected ? 2.5 : 2)
        let slash = CGPoint(x: (along.x + out.x) * 4.5, y: (along.y + out.y) * 4.5)
        for end in [p, q] {
            ctx.move(to: CGPoint(x: end.x - slash.x, y: end.y - slash.y)); ctx.addLine(to: CGPoint(x: end.x + slash.x, y: end.y + slash.y))
        }
        ctx.strokePath()
        drawText(ctx, LengthFormatter.string(dimension.length, units: units), center: CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2),
                 size: 11, color: color, bold: true, background: CGColor(gray: 1, alpha: 0.92))
    }

    // MARK: Pieces

    /// The size of one grid square in metres: 1 foot (imperial) or 0.5 m (metric).
    /// The editor's "Snap to Grid" uses the same number, so things land exactly on the drawn lines.
    public static func gridStep(units: UnitSystem) -> Double {
        units == .imperial ? LengthFormatter.metresPerFoot : 0.5
    }

    private func drawGrid(_ ctx: CGContext, _ t: PlanTransform, _ options: PlanOptions, _ visible: CGRect) {
        // Every 5th line (imperial) or 2nd line (metric) is a little darker.
        let step = Self.gridStep(units: options.units)
        let major = options.units == .imperial ? 5 : 2
        guard step * t.scale > 6 else { return }      // too zoomed out: lines would be a grey smear
        let a = t.toWorld(CGPoint(x: visible.minX, y: visible.minY)), b = t.toWorld(CGPoint(x: visible.maxX, y: visible.maxY))
        ctx.setLineWidth(1)
        for i in Int((a.x / step).rounded(.down))...Int((b.x / step).rounded(.up)) {
            ctx.setStrokeColor(CGColor(gray: 0, alpha: i % major == 0 ? 0.10 : 0.045))
            let x = (Double(i) * step * t.scale + t.offset.x).rounded() + 0.5
            ctx.move(to: CGPoint(x: x, y: visible.minY)); ctx.addLine(to: CGPoint(x: x, y: visible.maxY)); ctx.strokePath()
        }
        for j in Int((a.y / step).rounded(.down))...Int((b.y / step).rounded(.up)) {
            ctx.setStrokeColor(CGColor(gray: 0, alpha: j % major == 0 ? 0.10 : 0.045))
            let y = (Double(j) * step * t.scale + t.offset.y).rounded() + 0.5
            ctx.move(to: CGPoint(x: visible.minX, y: y)); ctx.addLine(to: CGPoint(x: visible.maxX, y: y)); ctx.strokePath()
        }
    }

    /// The transform from a room's local metres to drawing coordinates.
    private func roomTransform(_ t: PlanTransform, _ room: Room) -> CGAffineTransform {
        // Read bottom-up: rotate by the room's angle, move to its origin, scale to pixels, shift to the view.
        CGAffineTransform(translationX: t.offset.x, y: t.offset.y)
            .scaledBy(x: t.scale, y: t.scale)
            .translatedBy(x: room.origin.x, y: room.origin.y)
            .rotated(by: room.rotation)
    }

    private func drawFloor(_ ctx: CGContext, _ t: PlanTransform, _ room: Room) {
        let poly = room.floorPolygon
        guard poly.count >= 3 else { return }
        let path = CGMutablePath()
        path.addLines(between: poly.map { t.toView(room.toWorld($0)) })
        path.closeSubpath()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.setFillColor(room.flooring.color.cgColor)
        ctx.fill(path.boundingBox)
        if let image = TextureFactory.floorImage(for: room.flooring, project: project, textures: textures) {
            // Tile the picture across the floor, in the room's own (possibly rotated) coordinates.
            let angle = room.flooring.rotationDegrees * .pi / 180
            ctx.concatenate(roomTransform(t, room).rotated(by: angle))
            ctx.interpolationQuality = .low
            let size = max(0.05, room.flooring.scale)
            // Core Graphics tiles within the clip, independent of the full floor area.
            if size * t.scale >= 1 {
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size), byTiling: true)
            }
        }
        ctx.restoreGState()
    }

    /// The colour of one furniture part, shared with the 3D view so both look alike.
    public static func color(for role: PartRole, base: RGBA) -> RGBA {
        switch role {
        case .primary: base
        case .secondary: base.adjusted(-0.09)
        case .dark: RGBA(0.22, 0.23, 0.25)
        case .light: RGBA(0.96, 0.96, 0.94)
        case .metal: RGBA(0.72, 0.74, 0.77)
        case .glow: RGBA(1.0, 0.95, 0.8)
        case .water: RGBA(0.42, 0.72, 0.9)
        case .foliage: RGBA(0.37, 0.56, 0.35)
        case .timber: RGBA(0.52, 0.4, 0.29)
        case .glass: RGBA(0.76, 0.88, 0.93)
        }
    }

    /// Draws a piece of furniture as seen from above. `m` converts the piece's own metres (centre at 0,0)
    /// into drawing coordinates. Shared by the plan and by the picture gallery in the Mac editor's tool rail.
    public static func drawFurnitureParts(_ ctx: CGContext, _ item: Furniture, transform m: CGAffineTransform) {
        let catalog = FurnitureCatalog.item(item.kind)
        // A mesh piece (see KenneyLibrary.swift): fill in each of its faces as seen from above, lowest first.
        if !catalog.meshTop.isEmpty {
            func trace(_ face: MeshTopFace) {
                let c = face.corners
                func point(_ i: Int) -> CGPoint {
                    CGPoint(x: Double(c[i]) * item.size.width, y: Double(c[i + 1]) * item.size.depth).applying(m)
                }
                ctx.move(to: point(0)); ctx.addLine(to: point(2)); ctx.addLine(to: point(4)); ctx.closePath()
            }
            // First the whole shape in a darker colour with a fat edge. Everything after is painted on top,
            // so all that stays visible is a thin dark rim round the outside: the piece's outline.
            for face in catalog.meshTop { trace(face) }
            let rim = item.color.adjusted(-0.3).cgColor
            ctx.setFillColor(rim); ctx.setStrokeColor(rim); ctx.setLineWidth(2); ctx.setLineJoin(.round)
            ctx.drawPath(using: .fillStroke)
            for face in catalog.meshTop {
                let group = catalog.mesh[face.group]
                let color = (group.color ?? item.color).adjusted(face.shade).cgColor
                trace(face)
                // Filling and also outlining in the same colour hides the hairline gaps between neighbouring triangles.
                ctx.setFillColor(color); ctx.setStrokeColor(color); ctx.setLineWidth(0.5)
                ctx.setAlpha(group.isGlass ? 0.55 : 1)
                ctx.drawPath(using: .fillStroke)
            }
            ctx.setAlpha(1)
        }
        // Draw low parts first so taller parts (cushions, lamp shades) end up on top, as seen from above.
        for part in catalog.parts(for: item).sorted(by: { $0.center.y + $0.size.y / 2 < $1.center.y + $1.size.y / 2 }) {
            var rect = CGRect(x: (part.center.x - part.size.x / 2) * item.size.width,
                              y: (part.center.z - part.size.z / 2) * item.size.depth,
                              width: part.size.x * item.size.width, height: part.size.z * item.size.depth)
            var partTransform = m
            if part.turn != 0 {
                // A turned part (a spiral stair tread): move to its centre, turn, and draw it centred there.
                partTransform = m.translatedBy(x: rect.midX, y: rect.midY).rotated(by: part.turn)
                rect = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
            }
            let path = CGMutablePath()
            if part.shape == .cylinder { path.addEllipse(in: rect, transform: partTransform) } else { path.addRect(rect, transform: partTransform) }
            let color = Self.color(for: part.role, base: item.color)
            ctx.addPath(path); ctx.setFillColor(color.cgColor); ctx.fillPath()
            ctx.addPath(path); ctx.setStrokeColor(color.adjusted(-0.25).cgColor); ctx.setLineWidth(0.8); ctx.strokePath()
        }
        // Stairs get the usual arrow pointing up the climb.
        drawClimbArrow(ctx, catalog.climbPath(for: item), transform: m, color: CGColor(gray: 0.15, alpha: 0.85), dashed: false)
    }

    /// Draws the arrow along a staircase: a line following the climb with an arrowhead at the top end.
    static func drawClimbArrow(_ ctx: CGContext, _ climb: [Point2], transform m: CGAffineTransform, color: CGColor, dashed: Bool) {
        let points = climb.map { CGPoint(x: $0.x, y: $0.y).applying(m) }
        guard points.count >= 2, let tip = points.last else { return }
        // Stop a little short of each end so the arrow sits inside the stairs.
        let path = CGMutablePath()
        path.addLines(between: points)
        ctx.addPath(path); ctx.setStrokeColor(color); ctx.setLineWidth(1.2)
        ctx.setLineDash(phase: 0, lengths: dashed ? [4, 3] : [])
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        // The arrowhead: two short lines back from the tip, either side of the direction of travel.
        let before = points[points.count - 2]
        let length = hypot(tip.x - before.x, tip.y - before.y)
        guard length > 2 else { return }
        let back = CGPoint(x: (before.x - tip.x) / length, y: (before.y - tip.y) / length)
        let head = min(9, length * 0.6)
        for turn in [0.45, -0.45] {
            let x = back.x * cos(turn) - back.y * sin(turn), y = back.x * sin(turn) + back.y * cos(turn)
            ctx.move(to: tip); ctx.addLine(to: CGPoint(x: tip.x + x * head, y: tip.y + y * head))
        }
        ctx.setStrokeColor(color); ctx.strokePath()
    }

    /// Something above head height (upper cabinets, a beam, a skylight): a dashed outline, so the
    /// floor-level things underneath stay visible.
    private func drawOverhead(_ ctx: CGContext, _ item: Furniture, transform m: CGAffineTransform) {
        let path = CGMutablePath()
        path.addRect(CGRect(x: -item.size.width / 2, y: -item.size.depth / 2, width: item.size.width, height: item.size.depth), transform: m)
        ctx.addPath(path); ctx.setFillColor(item.color.cgColor.copy(alpha: 0.18) ?? item.color.cgColor); ctx.fillPath()
        ctx.addPath(path); ctx.setStrokeColor(item.color.adjusted(-0.45).cgColor); ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [5, 3]); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
    }

    /// On an upper floor: the opening where stairs come up from the floor below, as a dashed outline
    /// with an arrow pointing back down them and the word "DN".
    private func drawStairwell(_ ctx: CGContext, _ t: PlanTransform, _ room: Room, _ item: Furniture) {
        let m = roomTransform(t, room).translatedBy(x: item.position.x, y: item.position.y).rotated(by: item.rotation)
        let path = CGMutablePath()
        path.addRect(CGRect(x: -item.size.width / 2, y: -item.size.depth / 2, width: item.size.width, height: item.size.depth), transform: m)
        ctx.addPath(path); ctx.setFillColor(CGColor(gray: 1, alpha: 0.75)); ctx.fillPath()
        ctx.addPath(path); ctx.setStrokeColor(CGColor(gray: 0.3, alpha: 1)); ctx.setLineWidth(1.2)
        ctx.setLineDash(phase: 0, lengths: [6, 4]); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
        // Coming down, you walk the climb line backwards.
        let climb = FurnitureCatalog.item(item.kind).climbPath(for: item)
        Self.drawClimbArrow(ctx, climb.reversed(), transform: m, color: CGColor(gray: 0.3, alpha: 1), dashed: false)
        if let top = climb.last, item.size.width * t.scale > 30 {
            drawText(ctx, "DN", center: CGPoint(x: top.x, y: top.y).applying(m), size: 9, color: CGColor(gray: 0.2, alpha: 1), bold: true,
                     background: CGColor(gray: 1, alpha: 0.9))
        }
    }

    private func drawFurniture(_ ctx: CGContext, _ t: PlanTransform, _ room: Room, _ item: Furniture, selected: Bool) {
        let m = roomTransform(t, room).translatedBy(x: item.position.x, y: item.position.y).rotated(by: item.rotation)
        let catalog = FurnitureCatalog.item(item.kind)
        if catalog.isOverhead { drawOverhead(ctx, item, transform: m) } else { Self.drawFurnitureParts(ctx, item, transform: m) }
        // "UP" at the foot of a staircase, when there is room for it.
        if let foot = catalog.climbPath(for: item).first, item.size.width * t.scale > 30 {
            drawText(ctx, "UP", center: CGPoint(x: foot.x, y: foot.y).applying(m), size: 9, color: CGColor(gray: 0.15, alpha: 1), bold: true,
                     background: CGColor(gray: 1, alpha: 0.85))
        }
        if selected {
            let outline = CGMutablePath()
            outline.addRect(CGRect(x: -item.size.width / 2, y: -item.size.depth / 2, width: item.size.width, height: item.size.depth), transform: m)
            // A white keyline keeps the blue edge legible over dark or blue upholstery.
            ctx.addPath(outline); ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.92)); ctx.setLineWidth(5); ctx.strokePath()
            ctx.addPath(outline); ctx.setStrokeColor(Self.highlight); ctx.setLineWidth(2.5); ctx.strokePath()
            // A short tick shows which way the furniture faces (its front).
            let front = CGPoint(x: 0, y: item.size.depth / 2).applying(m), tip = CGPoint(x: 0, y: item.size.depth / 2 + 0.25).applying(m)
            ctx.move(to: front); ctx.addLine(to: tip); ctx.strokePath()
        }
    }

    /// Draws one wall. A curved wall is drawn as its row of short straight pieces (see `Wall.facets`).
    private func drawWall(_ ctx: CGContext, _ t: PlanTransform, _ room: Room, _ wall: Wall, sharedGap: Double?, options: PlanOptions) {
        if wall.isOpenEdge {
            // No wall is built on an open edge, so there is nothing to draw: only a dashed line while it is selected.
            if options.selection.contains(wall.id) {
                ctx.saveGState()
                ctx.setStrokeColor(Self.highlight); ctx.setLineWidth(2.5); ctx.setLineDash(phase: 0, lengths: [6, 4])
                ctx.move(to: t.toView(room.toWorld(wall.start))); ctx.addLine(to: t.toView(room.toWorld(wall.end)))
                ctx.strokePath()
                ctx.restoreGState()
            }
            return
        }
        guard wall.isCurved else {
            drawStraightWall(ctx, t, room, wall, sharedGap: sharedGap, options: options, lengthLabel: true)
            return
        }
        let faceted = room.faceted
        for facet in wall.facets() {
            drawStraightWall(ctx, t, faceted, facet, sharedGap: nil, options: options, lengthLabel: false)
        }
        // One length label for the whole curve, beside its middle.
        if options.showWallLengths, wall.length * t.scale > 60 {
            let selected = options.selection.contains(wall.id)
            let outside = max(room.outwardBulge(of: wall), 0) > 0 ? wall.thickness + 0.26 : -0.3
            drawText(ctx, LengthFormatter.string(wall.length, units: options.units),
                     center: t.toView(room.toWorld(wall.apex + room.outwardNormal(of: wall) * outside)), size: 10.5,
                     color: selected ? Self.highlight : CGColor(gray: 0.25, alpha: 1), bold: selected,
                     background: CGColor(gray: 1, alpha: 0.75))
        }
    }

    private func drawStraightWall(_ ctx: CGContext, _ t: PlanTransform, _ room: Room, _ wall: Wall, sharedGap: Double?, options: PlanOptions,
                                  lengthLabel: Bool) {
        // A shared wall is drawn by both rooms, each covering its own half of the thickness.
        let thickness = sharedGap.map { max(0.02, $0 / 2) } ?? wall.thickness
        let out = room.outwardNormal(of: wall)
        func view(_ p: Point2) -> CGPoint { t.toView(room.toWorld(p)) }
        let footprint = room.footprint(of: wall, thickness: thickness).map(view)
        let selected = options.selection.contains(wall.id)

        ctx.saveGState()
        if wall.isHidden { ctx.setAlpha(0.35) }
        if wall.railing == true { ctx.setLineDash(phase: 0, lengths: [5, 3]); ctx.setAlpha(0.65) }
        fillPolygon(ctx, footprint, Self.wallCore)
        // Paint strips: a band of the interior colour on the room side, the exterior colour on the far side.
        let band = thickness * 0.3
        fillPolygon(ctx, [wall.start, wall.end, wall.end + out * band, wall.start + out * band].map(view), wall.interiorColor.cgColor)
        if sharedGap == nil {
            let far = out * thickness, near = out * (thickness - band)
            fillPolygon(ctx, [wall.start + near, wall.end + near, wall.end + far, wall.start + far].map(view), wall.exteriorColor.cgColor)
        }
        strokePolygon(ctx, footprint, selected ? Self.highlight : Self.wallCore, width: selected ? 2.5 : 1)
        ctx.restoreGState()

        // A shared wall is two halves. When the neighbour's half is on the picture too, a door that opens
        // away from this room hangs on the neighbour's face: the far side of BOTH halves, not of this one.
        let neighbourIsDrawn = !options.scope.isRoom || options.ghostOtherRooms
        let farFace = neighbourIsDrawn ? max(thickness, sharedGap ?? thickness) : thickness
        for opening in wall.openings {
            // Keep both wall cutouts, but give the active room the swing symbol.
            let ghostTwin: Bool
            if case .room(let selected) = options.scope, selected != room.id,
               let twin = opening.linkedOpeningID, let loc = project.openingLocation(twin) {
                ghostTwin = project.floors[loc.path.floor].rooms[loc.path.room].id == selected
            } else { ghostTwin = false }
            drawOpening(ctx, opening, wall: wall, out: out, thickness: thickness, farFace: farFace, view: view,
                        selected: options.selection.contains(opening.id), ghostTwin: ghostTwin)
        }

        if lengthLabel, options.showWallLengths, wall.length * t.scale > 60 {
            // Length label: outside the room where there is space, inside for a wall shared with a neighbour.
            // (On a small-scale print 0.26 m is only a few points, so a shared wall's two labels are kept at least
            // 26 points off the wall to stop them printing on top of each other.)
            let outside = options.plainFloors ? max(0.26, 11 / t.scale) : 0.26
            let mid = view(wall.midpoint + out * (sharedGap == nil ? thickness + outside : -max(0.26, 26 / t.scale)))
            ctx.saveGState()
            ctx.translateBy(x: mid.x, y: mid.y)
            if options.plainFloors {
                let axis = wall.direction.rotated(by: room.rotation)
                let angle = atan2(axis.y, axis.x)
                ctx.rotate(by: angle >= .pi/2 ? angle - .pi : angle < -.pi/2 ? angle + .pi : angle)
            }
            drawText(ctx, LengthFormatter.string(wall.length, units: options.units), center: .zero, size: 10.5,
                     color: selected ? Self.highlight : CGColor(gray: 0.25, alpha: 1), bold: selected,
                     background: CGColor(gray: 1, alpha: 0.75))
            ctx.restoreGState()
        }
    }

    /// Draws one door, window or plain opening using the usual floor-plan symbol for its style.
    /// `view` converts a point in the room's own coordinates to a point on screen.
    /// `thickness` is how much wall this room draws; `farFace` is how far out the wall's other face is
    /// (the same, except for a wall shared with a neighbour that is also drawn).
    private func drawOpening(_ ctx: CGContext, _ opening: Opening, wall: Wall, out: Point2, thickness: Double, farFace: Double,
                             view: (Point2) -> CGPoint, selected: Bool, ghostTwin: Bool) {
        // The whole hole in the wall, from `holeA` to `holeB`.
        let holeA = wall.point(at: opening.offset - opening.width / 2), holeB = wall.point(at: opening.offset + opening.width / 2)
        let gap = [holeA, holeB, holeB + out * thickness, holeA + out * thickness].map(view)
        // The door itself, from `a` to `b`: the hole less any sidelights (narrow windows) at its two ends.
        let lights = opening.sidelightWidths
        let a = holeA + wall.direction * lights.start, b = holeB - wall.direction * lights.end
        let width = opening.width - lights.start - lights.end
        let lineColor = selected ? Self.highlight : Self.wallCore
        let glass = CGColor(srgbRed: 0.78, green: 0.89, blue: 0.96, alpha: 1)

        // Small drawing helpers so the symbols below read like a description.
        func line(_ from: Point2, _ to: Point2, width lineWidth: CGFloat? = nil, dashed: Bool = false) {
            ctx.setStrokeColor(lineColor); ctx.setLineWidth(lineWidth ?? (selected ? 2.5 : 1.2))
            ctx.setLineDash(phase: 0, lengths: dashed ? [4, 3] : [])
            ctx.move(to: view(from)); ctx.addLine(to: view(to)); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        /// A line across the opening inside the wall; `depth` is 0 at the room face and 1 at the far face.
        func across(_ depth: Double, from: Double = 0, to: Double = 1, width lineWidth: CGFloat? = nil) {
            let offset = out * (thickness * depth)
            line(a + wall.direction * (width * from) + offset, a + wall.direction * (width * to) + offset, width: lineWidth)
        }
        /// A door leaf standing open at a right angle, plus the quarter-circle its edge sweeps through.
        func swing(hinge: Point2, along: Point2, side: Point2, length: Double) {
            line(hinge, hinge + side * length)
            let path = CGMutablePath()
            for i in 0...12 {
                let angle = Double(i) / 12 * .pi / 2
                let p = hinge + side * (cos(angle) * length) + along * (sin(angle) * length)
                if i == 0 { path.move(to: view(p)) } else { path.addLine(to: view(p)) }
            }
            ctx.addPath(path); ctx.setStrokeColor(lineColor); ctx.setLineWidth(selected ? 2 : 0.8); ctx.strokePath()
        }

        /// Marks for things overhead, drawn dashed just outside the wall the way builders' drawings show them:
        /// a curve for an arched or round top, a straight line for a transom window above a door.
        func overheadMarks() {
            let base = out * (farFace + 0.05)
            if opening.resolvedTopShape != .square {
                let rise = opening.resolvedTopShape == .round ? min(0.4, opening.width * 0.25) : min(0.2, opening.width * 0.12)
                let path = CGMutablePath()
                for i in 0...16 {
                    let along = Double(i) / 16
                    let p = holeA + (holeB - holeA) * along + base + out * (rise * sin(along * .pi))
                    if i == 0 { path.move(to: view(p)) } else { path.addLine(to: view(p)) }
                }
                ctx.addPath(path); ctx.setStrokeColor(lineColor); ctx.setLineWidth(0.9)
                ctx.setLineDash(phase: 0, lengths: [3, 2.5]); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
            }
            if opening.transom > 0 { line(holeA + base, holeB + base, width: 0.9, dashed: true) }
        }

        if opening.isNiche {
            // A niche: a notch in this room's side of the wall, half the wall deep. The wall behind it stays.
            let notch = [holeA, holeB, holeB + out * (thickness / 2), holeA + out * (thickness / 2)].map(view)
            fillPolygon(ctx, notch, CGColor(gray: 1, alpha: 1))
            strokePolygon(ctx, notch, lineColor, width: selected ? 2.5 : 1)
            overheadMarks()
            return
        }
        fillPolygon(ctx, gap, CGColor(gray: 1, alpha: 1))            // the hole in the wall
        guard let style = opening.resolvedStyle else {
            // A plain opening: just dashed lines where the wall faces would be.
            line(holeA, holeB, dashed: true); line(holeA + out * thickness, holeB + out * thickness, dashed: true)
            if !ghostTwin, opening.drawsItsDoorOrWindow { overheadMarks() }
            return
        }
        if style.kind == .window || style.isGlazed {
            fillPolygon(ctx, gap, glass)
            strokePolygon(ctx, gap, lineColor, width: selected ? 2.5 : 1.2)
        }
        // Sidelights: a strip of glass at one or both ends of the hole.
        for (from, to) in [(holeA, a), (b, holeB)] where from.distance(to: to) > 0.01 {
            let strip = [from, to, to + out * thickness, from + out * thickness].map(view)
            fillPolygon(ctx, strip, glass)
            strokePolygon(ctx, strip, lineColor, width: selected ? 2 : 1)
            line(from + out * (thickness / 2), to + out * (thickness / 2), width: 0.8)
        }
        guard !ghostTwin, opening.drawsItsDoorOrWindow else { return }           // the twin in the next room draws it
        overheadMarks()
        // Glass bars: short ticks across the glass, one for each upright bar (a prairie pattern has one near each end).
        if style.isGlazed, let grille = opening.grille, grille == .grid || grille == .prairie {
            let bars = grille == .prairie ? [0.14, width - 0.14] : (1..<max(2, Int((width / 0.3).rounded()))).map { width * Double($0) / Double(max(2, Int((width / 0.3).rounded()))) }
            for bar in bars where bar > 0.05 && bar < width - 0.05 {
                let foot = a + wall.direction * bar + out * (thickness * 0.25)
                line(foot, foot + out * (thickness * 0.5), width: 0.7)
            }
        }

        // Where the hinge is, which way along the wall the door closes, and which side it opens to.
        let hingeAtEnd = opening.hingeAtEnd ?? false, swingsOut = opening.swingsOut ?? false
        let along = hingeAtEnd ? wall.direction * -1 : wall.direction
        let side = swingsOut ? out : out * -1
        let face = swingsOut ? out * farFace : Point2.zero          // the wall face the door opens from
        let hinge = (hingeAtEnd ? b : a) + face, farJamb = (hingeAtEnd ? a : b) + face
        let middle = out * (thickness / 2)
        let heavy: CGFloat = selected ? 3 : 2.2                     // the line weight for a door leaf seen edge-on
        /// Short lines across the wall's thickness every `spacing` metres or so: the posts between panes.
        func mullions(every spacing: Double) {
            let count = max(1, Int((width / spacing).rounded()))
            guard count > 1 else { return }
            for i in 1..<count {
                let foot = a + wall.direction * (width * Double(i) / Double(count))
                line(foot, foot + out * thickness, width: 0.8)
            }
        }

        switch style {
        case .hinged, .entry:
            swing(hinge: hinge, along: along, side: side, length: width)
        case .dutch:
            swing(hinge: hinge, along: along, side: side, length: width)
            // A tick across the open leaf: the mark for a door split into a top and a bottom half.
            let split = hinge + side * (width / 2)
            line(split - along * 0.07, split + along * 0.07)
        case .pivot:
            // Turns on a pin a fifth of the way in from the jamb, so a short tail swings the other way.
            let pin = hinge + along * (width * 0.2)
            swing(hinge: pin, along: along, side: side, length: width * 0.8)
            line(pin, pin - side * (width * 0.2))
        case .double:
            swing(hinge: hinge, along: along, side: side, length: width / 2)
            swing(hinge: farJamb, along: along * -1, side: side, length: width / 2)
        case .cafe:
            // Two short doors that swing both ways, so each gets an arc on both sides of the wall.
            for (jamb, direction) in [(a + middle, wall.direction), (b + middle, wall.direction * -1)] {
                swing(hinge: jamb, along: direction, side: out, length: width / 2)
                swing(hinge: jamb, along: direction, side: out * -1, length: width / 2)
            }
        case .sliding:
            across(0.35, from: 0, to: 0.54, width: selected ? 3 : 2)          // two panels that overlap in the middle
            across(0.65, from: 0.46, to: 1, width: selected ? 3 : 2)
        case .pocket:
            // Half open: half the door in the doorway, the rest inside the wall (dashed).
            line(hinge - face + middle, hinge - face + middle + along * (width / 2), width: heavy)
            line(hinge - face + middle, hinge - face + middle - along * (width / 2), dashed: true)
        case .doublePocket:
            // One door sliding into the wall on each side, both shown half open.
            for (jamb, direction) in [(a + middle, wall.direction), (b + middle, wall.direction * -1)] {
                line(jamb, jamb + direction * (width / 4), width: heavy)
                line(jamb, jamb - direction * (width / 4), dashed: true)
            }
        case .bifold:
            // Each pair of panels folds into a "V" against its jamb. Wide openings get a pair on both sides.
            let pairs: [(Point2, Point2)] = width > 1.2 ? [(hinge, along), (farJamb, along * -1)] : [(hinge, along)]
            let panel = width / Double(pairs.count * 2)
            for (jamb, direction) in pairs {
                let fold = jamb + direction * (panel * 0.45) + side * (panel * 0.9)
                line(jamb, fold); line(fold, jamb + direction * (panel * 0.9))
            }
        case .folding:
            // A row of glass panels folding up like a concertina towards the hinge side, shown half open.
            let count = max(2, Int((width / 0.8).rounded()))
            let panel = width / Double(count)
            var previous = hinge
            for i in 1...count {
                let next = hinge + along * (panel * 0.5 * Double(i)) + (i % 2 == 1 ? side * (panel * 0.85) : Point2.zero)
                line(previous, next, width: selected ? 2.5 : 1.8)
                previous = next
            }
        case .barn:
            // Hangs on a rail on the room side of the wall and slides past the hinge-side jamb. Shown half open.
            let rail = (hingeAtEnd ? b : a) + (swingsOut ? out * (farFace + 0.05) : out * -0.05)
            line(rail - along * width, rail + along * width, width: 0.8)
            line(rail - along * (width / 2), rail + along * (width / 2), width: selected ? 3.5 : 2.8)
        case .doubleBarn:
            // Two doors on one rail, each sliding away from the middle. Shown half open.
            let lift = swingsOut ? out * (farFace + 0.05) : out * -0.05
            line(a + lift - wall.direction * (width / 2), b + lift + wall.direction * (width / 2), width: 0.8)
            for jamb in [a + lift, b + lift] {
                line(jamb - wall.direction * (width / 4), jamb + wall.direction * (width / 4), width: selected ? 3.5 : 2.8)
            }
        case .garage, .garageDouble:
            across(0.5, width: selected ? 3.5 : 2.8)                           // the closed door
            // Dashed outline of where the door sits overhead when it is open.
            let reach = out * -min(2.1, opening.height)
            line(a, a + reach, width: 0.8, dashed: true); line(b, b + reach, width: 0.8, dashed: true)
            line(a + reach, b + reach, width: 0.8, dashed: true)
        case .rollUp:
            // Rolls up into a drum above the opening, so there is nothing overhead to show: just the curtain.
            across(0.5, width: selected ? 3.5 : 2.8)
            across(0.2, width: 0.8); across(0.8, width: 0.8)
        case .fixed, .round, .halfRound:
            across(0.5)
        case .hung:
            across(0.35); across(0.65)
        case .slider:
            across(0.35, from: 0, to: 0.54); across(0.65, from: 0.46, to: 1)
        case .casement:
            across(0.5)
            // The sash, shown cranked open to the outside.
            let outerHinge = (hingeAtEnd ? b : a) + out * thickness
            line(outerHinge, outerHinge + along * (width * 0.82) + out * (width * 0.5), width: 0.8)
        case .awning, .hopper:
            across(0.5)
            // A dashed "V": pointing outside for an awning (hinged at the top, opens out),
            // inside for a hopper (hinged at the bottom, tips in).
            let tip = a + wall.direction * (width / 2) + (style == .awning ? out * (thickness + min(0.3, width * 0.3)) : out * -min(0.3, width * 0.3))
            let base = style == .awning ? out * thickness : Point2.zero
            line(a + base, tip, width: 0.8, dashed: true); line(b + base, tip, width: 0.8, dashed: true)
        case .pictureFlanked:
            across(0.5)
            // A fixed middle with a narrow opening window each side, shown cranked open.
            for (corner, direction) in [(a, wall.direction), (b, wall.direction * -1)] {
                let post = corner + direction * (width * 0.25)
                line(post, post + out * thickness, width: 0.8)
                line(corner + out * thickness, corner + out * thickness + direction * (width * 0.2) + out * (width * 0.12), width: 0.8)
            }
        case .windowWall:
            across(0.5)
            mullions(every: 1.0)
        case .glassBlock:
            across(0.5, width: 0.8)
            mullions(every: 0.2)
        case .louvre:
            // Slanted ticks: the tilted glass slats seen from above.
            let count = max(3, Int((width / 0.12).rounded()))
            let step = width / Double(count)
            for i in 0..<count {
                let foot = a + wall.direction * (step * Double(i))
                line(foot, foot + wall.direction * (step * 0.7) + out * thickness, width: 0.8)
            }
        case .bay, .bow:
            // The glass stands out from the outside of the wall. (In a wall shared with another room
            // there is no outside, so it is drawn flat.)
            let outline = opening.projectionOutline.map { a + wall.direction * $0.x + out * (thickness + $0.y) }
            guard thickness >= farFace - 1e-9, outline.count >= 2 else { across(0.5); break }
            fillPolygon(ctx, outline.map(view), glass)
            let path = CGMutablePath()
            path.addLines(between: outline.map(view))
            ctx.addPath(path); ctx.setStrokeColor(lineColor); ctx.setLineWidth(selected ? 3 : 2); ctx.strokePath()
            // The room now runs on into the bay, so the wall's outside face is only a dashed sill line.
            line(a + out * thickness, b + out * thickness, width: 0.8, dashed: true)
            for corner in outline.dropFirst().dropLast() { line(corner, corner - out * 0.07, width: 0.8) }
        case .archway, .niche:
            break       // never reached: arched openings and niches are handled above
        }
    }

    /// The radius of a device marker on the plan, in screen points. It stays the same size at every zoom.
    static let markerRadius: CGFloat = 9

    /// Finds where to put a name so that no device marker covers it.
    /// `size` is the space the name takes up, `preferred` is where it would normally go, `outline` is the room
    /// or zone it belongs to, and `markers` are the device markers to keep clear of (all in screen points).
    /// Returns `preferred` if nothing is in the way. Otherwise it returns the nearest spot that is clear of
    /// every marker and still wholly inside the outline, or `preferred` again if there is no such spot.
    static func clearLabelCenter(size: CGSize, preferred: CGPoint, inside outline: [CGPoint], avoiding markers: [CGRect]) -> CGPoint {
        func box(at center: CGPoint) -> CGRect {
            CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        }
        // A little breathing room around each marker, so a name never quite touches one.
        let obstacles = markers.map { $0.insetBy(dx: -3, dy: -3) }
        func isClear(_ center: CGPoint) -> Bool { !obstacles.contains { $0.intersects(box(at: center)) } }
        if isClear(preferred) { return preferred }

        // The standard "is this point inside this shape" test: count how many edges a line going right
        // from the point crosses. An odd count means inside.
        func isInside(_ p: CGPoint) -> Bool {
            var inside = false
            var previous = outline[outline.count - 1]
            for corner in outline {
                if (corner.y > p.y) != (previous.y > p.y),
                   p.x < (previous.x - corner.x) * (p.y - corner.y) / (previous.y - corner.y) + corner.x { inside.toggle() }
                previous = corner
            }
            return inside
        }
        func fits(_ center: CGPoint) -> Bool {
            let b = box(at: center)
            return [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.maxY)]
                .allSatisfy(isInside)
        }
        guard outline.count >= 3 else { return preferred }
        // Try spots on a grid around the preferred place, nearest first.
        let step: CGFloat = 8, reach = 12
        var best: (distance: CGFloat, center: CGPoint)?
        for column in -reach...reach {
            for row in -reach...reach where column != 0 || row != 0 {
                let center = CGPoint(x: preferred.x + CGFloat(column) * step, y: preferred.y + CGFloat(row) * step)
                let distance = hypot(center.x - preferred.x, center.y - preferred.y)
                if distance < (best?.distance ?? .infinity), isClear(center), fits(center) { best = (distance, center) }
            }
        }
        return best?.center ?? preferred
    }

    private func drawRoomLabel(_ ctx: CGContext, _ t: PlanTransform, _ room: Room, _ options: PlanOptions, avoiding markers: [CGRect]) {
        let poly = room.floorPolygon
        guard !poly.isEmpty else { return }
        let outline = poly.map { t.toView(room.toWorld($0)) }
        let c = t.toView(room.toWorld(poly.reduce(.zero, +) * (1 / Double(poly.count))))
        if room.isCloset {
            // A closet is part of its room: just a small name, and its area is counted in the room's.
            let size = pillSize(room.name, size: 10, bold: false)
            drawText(ctx, room.name, center: Self.clearLabelCenter(size: size, preferred: c, inside: outline, avoiding: markers),
                     size: 10, color: CGColor(gray: 0.3, alpha: 1), bold: false, background: CGColor(gray: 1, alpha: 0.7))
            return
        }
        // The name and the area under it move together, as one block 18 points apart.
        let area = LengthFormatter.area(project.floorArea(of: room), units: options.units)
        let name = pillSize(room.name, size: 14, bold: true), areaPill = pillSize(area, size: 10.5, bold: false)
        let block = CGSize(width: max(name.width, areaPill.width), height: 18 + (name.height + areaPill.height) / 2)
        // How far the name sits above the middle of the block. With nothing in the way the name is 34 points
        // above the room's centre and the area 16 above, exactly where they have always been drawn.
        let nameOffset = -9 + (name.height - areaPill.height) / 4
        let middle = Self.clearLabelCenter(size: block, preferred: CGPoint(x: c.x, y: c.y - 34 - nameOffset), inside: outline, avoiding: markers)
        drawText(ctx, room.name, center: CGPoint(x: middle.x, y: middle.y + nameOffset), size: 14, color: CGColor(gray: 0.12, alpha: 1),
                 bold: true, background: CGColor(gray: 1, alpha: 0.7))
        drawText(ctx, area, center: CGPoint(x: middle.x, y: middle.y + nameOffset + 18), size: 10.5,
                 color: CGColor(gray: 0.3, alpha: 1), bold: false, background: CGColor(gray: 1, alpha: 0.7))
    }

    /// The tracing picture, stretched over the rectangle it covers on the plan and faded by its opacity.
    private func drawTraceImage(_ ctx: CGContext, _ t: PlanTransform, _ trace: TraceImage) {
        guard let data = textures[trace.fileName], let image = TextureFactory.image(from: data, cacheKey: trace.fileName) else { return }
        let a = t.toView(trace.bounds.min), b = t.toView(trace.bounds.max)
        let rect = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        ctx.saveGState()
        ctx.setAlpha(trace.opacity)
        // The drawing surface has y pointing down, which would draw a picture upside-down, so flip it back within its own rectangle.
        ctx.translateBy(x: rect.minX, y: rect.maxY); ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    /// A zone on the plan: its shape tinted in its colour with a dashed edge. Its name is drawn by `drawZoneName`.
    private func drawZone(_ ctx: CGContext, _ t: PlanTransform, _ room: Room, _ zone: Zone, selected: Bool) {
        let points = zone.points.map { t.toView(room.toWorld($0)) }
        guard points.count >= 3 else { return }
        var tint = zone.color; tint.a = 0.28
        fillPolygon(ctx, points, tint.cgColor)
        strokePolygon(ctx, points, selected ? Self.highlight : zone.color.adjusted(-0.25).cgColor, width: selected ? 2.5 : 1.5, dash: [5, 4])
    }

    /// A zone's name, in the middle of its shape unless a device marker is there.
    private func drawZoneName(_ ctx: CGContext, _ t: PlanTransform, _ room: Room, _ zone: Zone, selected: Bool, avoiding markers: [CGRect]) {
        let points = zone.points.map { t.toView(room.toWorld($0)) }
        guard points.count >= 3 else { return }
        let middle = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        let center = Self.clearLabelCenter(size: pillSize(zone.name, size: 10, bold: selected),
                                           preferred: CGPoint(x: middle.x / CGFloat(points.count), y: middle.y / CGFloat(points.count)),
                                           inside: points, avoiding: markers)
        drawText(ctx, zone.name, center: center, size: 10,
                 color: selected ? Self.highlight : CGColor(gray: 0.2, alpha: 1), bold: selected, background: CGColor(gray: 1, alpha: 0.6))
    }

    private func drawDevice(_ ctx: CGContext, at p: CGPoint, device: Device, selected: Bool) {
        let r = Self.markerRadius
        let circle = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        ctx.setFillColor(device.kind.group.color.cgColor)       // each family of device has its own colour
        ctx.fillEllipse(in: circle)
        ctx.setStrokeColor(selected ? Self.highlight : CGColor(gray: 0.15, alpha: 1))
        ctx.setLineWidth(selected ? 3 : 1.2)
        ctx.strokeEllipse(in: circle)
        // A short hint of the device type: C(eiling), L(amp/light), P(lug), S(witch), Mo(tion), Lo(ck)…
        let letters = device.kind.planLetter
        drawText(ctx, letters, center: p, size: letters.count > 1 ? 8 : 10, color: CGColor(gray: 0.1, alpha: 1), bold: true, background: nil)
    }

    // MARK: Drawing helpers

    private func fillPolygon(_ ctx: CGContext, _ pts: [CGPoint], _ color: CGColor) {
        guard pts.count >= 3 else { return }
        ctx.beginPath(); ctx.addLines(between: pts); ctx.closePath()
        ctx.setFillColor(color); ctx.fillPath()
    }

    private func strokePolygon(_ ctx: CGContext, _ pts: [CGPoint], _ color: CGColor, width: CGFloat, dash: [CGFloat] = []) {
        guard pts.count >= 2 else { return }
        ctx.beginPath(); ctx.addLines(between: pts); ctx.closePath()
        ctx.setStrokeColor(color); ctx.setLineWidth(width); ctx.setLineDash(phase: 0, lengths: dash)
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
    }
}

/// The size of the rounded background "pill" that `drawText` draws behind a piece of text.
/// The padding numbers here match the ones in `drawText`.
func pillSize(_ text: String, size: CGFloat, bold: Bool) -> CGSize {
    let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
        ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
    var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
    return CGSize(width: width + size * 0.8, height: ascent + descent + size * 0.24)
}

/// Draws one line of text centred on a point, optionally on a rounded background "pill".
/// Works on a y-down drawing surface (text would otherwise come out upside-down there).
public func drawText(_ ctx: CGContext, _ text: String, center: CGPoint, size: CGFloat, color: CGColor, bold: Bool, background: CGColor?) {
    let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
        ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
    let height = ascent + descent
    if let background {
        let pill = CGRect(x: center.x - width / 2 - size * 0.4, y: center.y - height / 2 - size * 0.12,
                          width: width + size * 0.8, height: height + size * 0.24)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: min(pill.height / 2, size * 0.5), cornerHeight: min(pill.height / 2, size * 0.5), transform: nil))
        ctx.setFillColor(background)
        ctx.fillPath()
    }
    ctx.saveGState()
    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)       // flip glyphs for the y-down surface
    ctx.textPosition = CGPoint(x: center.x - width / 2, y: center.y + height / 2 - descent)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}
