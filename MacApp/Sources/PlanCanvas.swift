// PlanCanvas.swift
// The 2D floor-plan canvas. It is an AppKit view (NSView) rather than pure SwiftUI because it
// needs precise mouse, scroll-wheel and trackpad-pinch handling. Drawing is done by the shared
// PlanRenderer; this file adds the mouse tools on top: select, move, draw rooms and walls,
// place doors, furniture and devices, outline zones, the tape measure, and the clickable dimensions
// (measurements you can type into).

import AppKit
import MapperCore
import MapperRender
import SwiftUI

/// The bridge that lets SwiftUI host the AppKit canvas view.
struct PlanCanvas: NSViewRepresentable {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument
    /// How much of each edge is covered by the window's floating panels (see ContentView.swift).
    var clearInsets = EdgeInsets()

    func makeNSView(context: Context) -> PlanCanvasView {
        PlanCanvasView(model: model)
    }

    func updateNSView(_ view: PlanCanvasView, context: Context) {
        view.clearInsets = clearInsets
        view.updatePlacementTool()
        if model.tool != .drawWall || view.drawingScope != model.scope {
            view.cancelWallDrawing()
            view.drawingScope = model.scope
        }
        if model.tool != .measure && model.tool != .setTraceScale && model.tool != .drawDimension { view.clearMeasurement() }
        if model.tool != .drawZone { view.cancelZoneDrawing() }
        view.needsDisplay = true      // something changed: repaint
        view.window?.invalidateCursorRects(for: view)
    }
}

final class PlanCanvasView: NSView {
    private let model: EditorModel
    /// The edges of this view that floating panels cover. "Zoom to fit" keeps the house out from under them.
    var clearInsets = EdgeInsets()

    /// What the current mouse drag is doing.
    private enum Drag {
        case pan(lastPoint: CGPoint)
        case furniture(UUID, grabOffset: Point2)
        case device(UUID)
        case room(UUID, grabOffset: Point2)
        case wall(UUID, startWorld: Point2)
        case corner(roomID: UUID, at: Point2)
        /// Dragging the round handle on the middle of a curved wall, which changes how much it curves.
        case bend(UUID)
        case opening(UUID)
        case newRoom(start: Point2, current: Point2)
        /// Moving several selected things together. `base` is the house as it was when the drag began.
        case group(start: Point2, base: HouseProject, items: [ArrangeItem])
        /// Dragging out a selection box. `base` is what was already selected (kept when Shift is held);
        /// `clickedRoom` is the room under the first click, selected if the mouse never moves.
        case marquee(start: Point2, current: Point2, base: Set<Selection>, additive: Bool, clickedRoom: UUID?)
        /// Dragging a corner handle of a piece of furniture. `sx`/`sy` are -1 or 1: which corner, in the piece's own axes.
        case resizeFurniture(UUID, sx: Double, sy: Double)
        /// Dragging the round knob in front of a piece of furniture to turn it.
        case rotateFurniture(UUID)
        /// Moving a text label. `grabOffset` is where on the label the mouse took hold.
        case label(UUID, grabOffset: Point2)
        /// Dragging one measured end of a dimension line.
        case dimensionEnd(UUID, isStart: Bool)
        /// Dragging a dimension line sideways, nearer to or further from what it measures.
        case dimensionOffset(UUID)
        /// Sliding a whole zone. `lastWorld` is where the mouse was a moment ago.
        case zone(UUID, lastWorld: Point2)
        /// Dragging one corner of a zone; `index` says which corner.
        case zoneCorner(UUID, index: Int)
    }
    private var drag: Drag?
    private var didMove = false
    /// True while the Space bar is held: dragging then slides the plan instead of selecting.
    private var spaceIsDown = false

    // --- Drawing walls corner to corner (the "Draw Walls" tool) ---
    /// The corners clicked so far, in house coordinates. Empty when no outline is being drawn.
    var drawingScope: ViewScope = .wholeHouse
    private var outline: [Point2] = []
    /// Where the next corner would go if the mouse were clicked now.
    private var outlineCursor: Point2?
    /// The room the first corner was clicked in (open walls drawn inside a room join that room).
    private var outlineRoomID: UUID?
    private var rejectedClose = false
    /// A length being typed for the current wall, e.g. "12' 6".
    private var typedLength = ""
    /// A faint line shown when the next corner lines up with an existing one.
    private var alignmentGuide: (from: Point2, to: Point2)?

    // --- Outlining a zone (the "Zone" tool) ---
    /// The corners clicked so far, in house coordinates, and where the next one would go.
    private var zoneOutline: [Point2] = []
    private var zoneCursor: Point2?

    // --- Tape measure (the "Measure" tool) ---
    /// The two ends of the measurement, in house coordinates. The end follows the mouse until the second click.
    private var measureStart: Point2?
    private var measureEnd: Point2?
    private var measureIsFinished = false

    // --- Clickable dimensions ---
    /// A measurement label currently on screen, and what typing into it would change.
    private struct DimensionLabel {
        let target: DimensionTarget
        let rect: CGRect
        let value: Double
    }
    private var dimensionLabels: [DimensionLabel] = []       // rebuilt every time the canvas is drawn
    private var dimensionField: NSTextField?
    private var dimensionBeingEdited: DimensionTarget?
    /// True once the user has typed in the dimension box. Only then is the value applied, so merely
    /// opening the box and clicking away never changes the plan.
    private var dimensionTextWasTyped = false

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        registerForDraggedTypes([FurnitureDrag.type])
        // Lets the tool rail's zoom buttons zoom around the middle of the canvas.
        // ([weak self] stops this stored code from keeping the canvas alive after its window closes.)
        model.zoomPlan = { [weak self] factor in
            guard let self else { return }
            self.zoom(by: factor, around: CGPoint(x: self.bounds.midX, y: self.bounds.midY))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }                 // y grows downward, like the floor plan
    override var acceptsFirstResponder: Bool { true }     // so the view receives key presses

    private var project: HouseProject { model.project }

    // MARK: Pan / zoom

    /// The current pan/zoom; if none is set yet, one that fits the whole house in the view.
    private var transform: PlanTransform {
        PlanCanvas.fitted(model: model, viewport: bounds, clearInsets: clearInsets)
    }

    private func zoom(by factor: Double, around point: CGPoint) {
        var t = transform
        let anchor = t.toWorld(point)                       // keep the spot under the cursor fixed
        t.scale = min(400, max(4, t.scale * factor))
        t.offset = CGPoint(x: point.x - anchor.x * t.scale, y: point.y - anchor.y * t.scale)
        model.planTransform = t
    }

    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command) || !event.hasPreciseScrollingDeltas {
            // ⌘-scroll, or an ordinary mouse wheel: zoom.
            zoom(by: exp(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.08)), around: point)
        } else {
            var t = transform                               // trackpad two-finger scroll: pan
            t.offset.x += event.scrollingDeltaX
            t.offset.y += event.scrollingDeltaY
            model.planTransform = t
        }
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, around: convert(event.locationInWindow, from: nil))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(CGColor(gray: 0.985, alpha: 1))
        ctx.fill(bounds)
        let t = transform
        var options = PlanOptions()
        options.units = project.units
        options.scope = model.scope
        options.ghostOtherRooms = true
        options.plainFloors = model.structureOnly
        options.showGrid = model.showGrid
        // On an upper floor, the floor below shows through faintly as a guide for where walls go.
        if !model.scope.isRoom, model.floorIndex > 0 { options.underlayFloor = model.floorIndex - 1 }
        options.selection = model.selectionIDs
        options.showWallLengths = false  // Lay out all clickable labels together below.
        // The Layers menu: anything switched off there is not drawn.
        let hidden = model.displayedLayers
        options.showFurniture = !hidden.contains(.furniture)
        options.showDevices = !hidden.contains(.devices)
        options.showZones = !hidden.contains(.zones)
        options.showRoomLabels = !hidden.contains(.roomLabels)
        options.showRoomTints = !hidden.contains(.roomTints)
        options.showAnnotations = !hidden.contains(.annotations)
        options.showTraceImage = !hidden.contains(.tracingPicture)
        PlanRenderer(project: model.displayedProject, textures: model.document.textures).draw(in: ctx, transform: t, options: options, visible: bounds)

        // Square handles on the ends of a selected wall: drag them to reshape the room.
        if case .wall(let id) = model.selection, let loc = project.wallLocation(id) {
            let room = project.floors[loc.path.floor].rooms[loc.path.room]
            for corner in [room.walls[loc.wall].start, room.walls[loc.wall].end] {
                let p = t.toView(room.toWorld(corner))
                let rect = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
                ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(rect)
                ctx.setStrokeColor(PlanRenderer.highlight); ctx.setLineWidth(2); ctx.stroke(rect)
            }
            // A round handle on the middle of a curved wall: drag it to curve the wall more or less.
            if room.walls[loc.wall].isCurved {
                let p = t.toView(room.toWorld(room.walls[loc.wall].apex))
                let circle = CGRect(x: p.x - 5.5, y: p.y - 5.5, width: 11, height: 11)
                ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fillEllipse(in: circle)
                ctx.setStrokeColor(PlanRenderer.highlight); ctx.setLineWidth(2); ctx.strokeEllipse(in: circle)
            }
        }
        drawDimensions(ctx, t)
        drawFurnitureHandles(ctx, t)
        drawZoneHandles(ctx, t)
        drawZoneInProgress(ctx, t)
        // Square handles on the two measured ends of the selected dimension line: drag one to re-measure.
        if let dimension = dimensionWithHandles {
            for end in [dimension.start, dimension.end] {
                let p = t.toView(end)
                let rect = CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)
                ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(rect)
                ctx.setStrokeColor(PlanRenderer.highlight); ctx.setLineWidth(2); ctx.stroke(rect)
            }
        }

        // The selection box being dragged out.
        if case .marquee(let a, let b, _, _, _) = drag, didMove {
            let p = t.toView(a), q = t.toView(b)
            let rect = CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x), height: abs(p.y - q.y))
            ctx.setFillColor(PlanRenderer.highlight.copy(alpha: 0.08) ?? PlanRenderer.highlight); ctx.fill(rect)
            ctx.setStrokeColor(PlanRenderer.highlight); ctx.setLineWidth(1); ctx.stroke(rect)
        }

        // Rubber-band preview while dragging out a rectangular room.
        if case .newRoom(let a, let b) = drag {
            ctx.setStrokeColor(PlanRenderer.highlight); ctx.setLineWidth(2); ctx.setLineDash(phase: 0, lengths: [6, 4])
            let p = t.toView(a), q = t.toView(b)
            let rect = CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x), height: abs(p.y - q.y))
            ctx.stroke(rect)
            ctx.setLineDash(phase: 0, lengths: [])
            let label = "\(LengthFormatter.string(abs(a.x - b.x), units: project.units)) × \(LengthFormatter.string(abs(a.y - b.y), units: project.units))"
            drawText(ctx, label, center: CGPoint(x: rect.midX, y: rect.midY), size: 12, color: PlanRenderer.highlight, bold: true, background: CGColor(gray: 1, alpha: 0.85))
        }
        drawOutlineInProgress(ctx, t)
        drawMeasurement(ctx, t)
        drawPlacement(ctx, t)
        drawGuides(model.dragGuides, ctx, t)
    }

    /// Draws the tape measure: a line with a tick at each end and the distance in the middle.
    private func drawMeasurement(_ ctx: CGContext, _ t: PlanTransform) {
        guard let start = measureStart, let end = measureEnd else { return }
        let p = t.toView(start), q = t.toView(end)
        let length = hypot(q.x - p.x, q.y - p.y)
        ctx.setStrokeColor(PlanRenderer.highlight); ctx.setLineWidth(2)
        // Dashed while the second end is still following the mouse, solid once it is fixed.
        ctx.setLineDash(phase: 0, lengths: measureIsFinished ? [] : [6, 4])
        ctx.move(to: p); ctx.addLine(to: q); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        if length > 1 {
            let tick = CGPoint(x: -(q.y - p.y) / length * 6, y: (q.x - p.x) / length * 6)      // a short line at right angles
            for end in [p, q] { ctx.move(to: CGPoint(x: end.x - tick.x, y: end.y - tick.y)); ctx.addLine(to: CGPoint(x: end.x + tick.x, y: end.y + tick.y)) }
            ctx.strokePath()
        }
        drawText(ctx, LengthFormatter.string(start.distance(to: end), units: project.units),
                 center: CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2 - 14), size: 12,
                 color: PlanRenderer.highlight, bold: true, background: CGColor(gray: 1, alpha: 0.9))
    }

    /// Where a tape-measure end goes for a mouse position: on a nearby corner, else on a nearby wall face,
    /// else exactly under the mouse (or on the grid when Snap to Grid is on).
    private func measurePoint(near world: Point2, scale: Double) -> Point2 {
        let reach = 10 / scale                                    // 10 screen points, in metres
        if let corner = cornersToSnapTo().min(by: { $0.distance(to: world) < $1.distance(to: world) }), corner.distance(to: world) < reach {
            return corner
        }
        var best: (point: Point2, distance: Double)?
        for room in rooms() {
            let local = room.toLocal(world)
            for wall in room.walls {
                // The closest spot on the wall's room-side face: slide along the wall, but not past its ends.
                let along = min(wall.length, max(0, wall.offset(along: local)))
                let onWall = wall.point(at: along)
                let d = onWall.distance(to: local)
                if d < reach, d < (best?.distance ?? .infinity) { best = (room.toWorld(onWall), d) }
            }
        }
        return best?.point ?? (model.snapToGrid ? snap(world) : world)
    }

    /// Removes the tape-measure line.
    func clearMeasurement() {
        guard measureStart != nil else { return }
        measureStart = nil; measureEnd = nil; measureIsFinished = false
        needsDisplay = true
    }

    // MARK: Labels and dimension lines

    private var annotationsAreShown: Bool { !model.displayedLayers.contains(.annotations) }

    /// The dimension line that is selected on its own (its end handles are only shown then).
    private var dimensionWithHandles: DimensionLine? {
        guard model.tool == .select, annotationsAreShown, case .dimension(let id) = model.selection else { return nil }
        return project.dimension(id)
    }

    // MARK: Zones

    /// The zone that is selected on its own, with its room (corner handles are only shown for that).
    private var zoneWithHandles: (room: Room, zone: Zone)? {
        guard model.tool == .select, case .zone(let id) = model.selection,
              let zone = project.zone(id), let room = project.zoneRoom(id) else { return nil }
        return (room, zone)
    }

    /// A square handle on each corner of the selected zone: drag one to reshape the zone.
    private func drawZoneHandles(_ ctx: CGContext, _ t: PlanTransform) {
        guard let (room, zone) = zoneWithHandles else { return }
        ctx.setStrokeColor(PlanRenderer.highlight); ctx.setLineWidth(1.5); ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        for corner in zone.points {
            let p = t.toView(room.toWorld(corner))
            let square = CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)
            ctx.fill(square); ctx.stroke(square)
        }
    }

    /// Draws the zone being outlined: the edges clicked so far and a dashed line to the mouse.
    private func drawZoneInProgress(_ ctx: CGContext, _ t: PlanTransform) {
        guard let first = zoneOutline.first else { return }
        ctx.setStrokeColor(PlanRenderer.highlight); ctx.setLineWidth(2); ctx.setLineDash(phase: 0, lengths: [5, 4])
        ctx.move(to: t.toView(first))
        for corner in zoneOutline.dropFirst() { ctx.addLine(to: t.toView(corner)) }
        if let cursor = zoneCursor { ctx.addLine(to: t.toView(cursor)) }
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        // The first corner: clicking it again finishes the zone. It fills in when the mouse is on it.
        let start = t.toView(first)
        let closing = zoneOutline.count >= 3 && zoneCursor == first
        let dot = CGRect(x: start.x - 6, y: start.y - 6, width: 12, height: 12)
        ctx.setFillColor(closing ? PlanRenderer.highlight : CGColor(gray: 1, alpha: 1)); ctx.fillEllipse(in: dot)
        ctx.strokeEllipse(in: dot)
        if closing {
            drawText(ctx, "Click to finish the zone", center: CGPoint(x: start.x, y: start.y + 20), size: 11,
                     color: PlanRenderer.highlight, bold: true, background: CGColor(gray: 1, alpha: 0.9))
        }
    }

    /// Where the next zone corner goes for a mouse position: on the first corner when close to it (to
    /// finish the zone), otherwise under the mouse, tidied to the nearest inch/centimetre or grid line.
    private func zonePoint(near world: Point2, scale: Double) -> Point2 {
        if zoneOutline.count >= 3, world.distance(to: zoneOutline[0]) < 13 / scale { return zoneOutline[0] }
        return snap(world)
    }

    /// Turns the corners clicked so far into a zone.
    private func finishZone() {
        let corners = zoneOutline
        cancelZoneDrawing()
        model.addZone(corners: corners)
    }

    /// Throws away a half-drawn zone.
    func cancelZoneDrawing() {
        guard !zoneOutline.isEmpty || zoneCursor != nil else { return }
        zoneOutline = []; zoneCursor = nil
        needsDisplay = true
    }

    /// Key presses while a zone is being outlined. Returns false if the key wasn't for the zone tool.
    private func handleZoneKey(_ event: NSEvent) -> Bool {
        guard model.tool == .drawZone, !zoneOutline.isEmpty else { return false }
        switch event.keyCode {
        case 36, 76: if zoneOutline.count >= 3 { finishZone() }                        // Return / Enter
        case 51: zoneOutline.removeLast(); if zoneOutline.isEmpty { zoneCursor = nil }  // Delete: remove the last corner
        case 53: cancelZoneDrawing()                                                    // Esc
        default: return false
        }
        needsDisplay = true
        return true
    }

    // MARK: Furniture handles

    /// The one piece of furniture that is selected on its own, with its room (handles are only shown for that).
    private var furnitureWithHandles: (room: Room, item: Furniture)? {
        guard model.tool == .select, case .furniture(let id) = model.selection, let loc = project.furnitureLocation(id) else { return nil }
        let room = project.floors[loc.path.floor].rooms[loc.path.room]
        return (room, room.furniture[loc.index])
    }

    /// Where a piece of furniture's handles are on screen: its four corners (drag to resize) and a knob
    /// just beyond its front edge (drag to turn).
    private func handles(of item: Furniture, in room: Room, _ t: PlanTransform) -> (corners: [(sx: Double, sy: Double, at: CGPoint)], front: CGPoint, knob: CGPoint) {
        // From the piece's own axes (centre at 0,0, front along +y) to the screen.
        func view(_ p: Point2) -> CGPoint { t.toView(room.toWorld(item.position + p.rotated(by: item.rotation))) }
        let corners = [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)].map { sx, sy in
            (sx: sx, sy: sy, at: view(Point2(sx * item.size.width / 2, sy * item.size.depth / 2)))
        }
        // The knob sits 26 screen points out (but never closer than 25 cm, when zoomed far in).
        return (corners, view(Point2(0, item.size.depth / 2)), view(Point2(0, item.size.depth / 2 + max(0.25, 26 / t.scale))))
    }

    private func drawFurnitureHandles(_ ctx: CGContext, _ t: PlanTransform) {
        guard let (room, item) = furnitureWithHandles else { return }
        let h = handles(of: item, in: room, t)
        ctx.setStrokeColor(PlanRenderer.highlight); ctx.setLineWidth(1.5)
        ctx.move(to: h.front); ctx.addLine(to: h.knob); ctx.strokePath()
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        for corner in h.corners {
            let square = CGRect(x: corner.at.x - 4, y: corner.at.y - 4, width: 8, height: 8)
            ctx.fill(square); ctx.stroke(square)
        }
        let circle = CGRect(x: h.knob.x - 5, y: h.knob.y - 5, width: 10, height: 10)
        ctx.fillEllipse(in: circle); ctx.strokeEllipse(in: circle)
    }

    /// The furniture and devices in view that a selection box (two opposite corners, in house coordinates) touches.
    private func items(inBoxFrom a: Point2, to b: Point2) -> Set<Selection> {
        let lo = Point2(min(a.x, b.x), min(a.y, b.y)), hi = Point2(max(a.x, b.x), max(a.y, b.y))
        func touches(_ item: ArrangeItem) -> Bool {
            guard let box = project.bounds(of: item) else { return false }
            return box.min.x <= hi.x && box.max.x >= lo.x && box.min.y <= hi.y && box.max.y >= lo.y
        }
        let visibleRooms = model.displayedProject.rooms(in: model.scope), roomIDs = Set(visibleRooms.map(\.id))
        // Hidden layers are skipped, so a box can't pick up things that aren't on screen.
        var found: Set<Selection> = []
        if !model.displayedLayers.contains(.furniture) {
            found = Set(visibleRooms.flatMap(\.furniture).filter { touches(.furniture($0.id)) }.map { Selection.furniture($0.id) })
        }
        for device in project.devices where !model.displayedLayers.contains(.devices) && touches(.device(device.id))
            && (project.deviceRoomID(device).map(roomIDs.contains) ?? false) {
            found.insert(.device(device.id))
        }
        return found
    }

    /// Draws the walls clicked so far, the "rubber band" to the mouse, and the length of the wall being drawn.
    private func drawOutlineInProgress(_ ctx: CGContext, _ t: PlanTransform) {
        guard let first = outline.first else { return }
        ctx.setStrokeColor(PlanRenderer.highlight)
        if let guide = alignmentGuide {
            ctx.setLineWidth(1); ctx.setLineDash(phase: 0, lengths: [2, 4])
            ctx.move(to: t.toView(guide.from)); ctx.addLine(to: t.toView(guide.to)); ctx.strokePath()
        }
        ctx.setLineDash(phase: 0, lengths: []); ctx.setLineWidth(3)
        ctx.move(to: t.toView(first))
        for corner in outline.dropFirst() { ctx.addLine(to: t.toView(corner)) }
        ctx.strokePath()

        if let last = outline.last, let cursor = outlineCursor, cursor.distance(to: last) > 0.001 {
            let p = t.toView(last), q = t.toView(cursor)
            ctx.setLineWidth(2); ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.move(to: p); ctx.addLine(to: q); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            // While a length is being typed, show the typed text instead of the measured length.
            let label = typedLength.isEmpty ? LengthFormatter.string(last.distance(to: cursor), units: project.units) : "\(typedLength) ⏎"
            drawText(ctx, label, center: CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2 - 14), size: 12,
                     color: PlanRenderer.highlight, bold: true, background: CGColor(gray: 1, alpha: 0.9))
        }
        // The first corner: clicking it again closes the room. It fills in when the mouse is on it.
        let start = t.toView(first)
        let closing = outline.count >= 3 && outlineCursor == first
        let dot = CGRect(x: start.x - 6, y: start.y - 6, width: 12, height: 12)
        ctx.setFillColor(closing ? PlanRenderer.highlight : CGColor(gray: 1, alpha: 1)); ctx.fillEllipse(in: dot)
        ctx.setLineWidth(2); ctx.strokeEllipse(in: dot)
        if closing {
            drawText(ctx, "Click to close the room", center: CGPoint(x: start.x, y: start.y + 20), size: 11,
                     color: PlanRenderer.highlight, bold: true, background: CGColor(gray: 1, alpha: 0.9))
        }
    }

    // MARK: Clickable dimensions

    /// Works out which measurements are on screen, draws the ones the plan renderer doesn't already
    /// draw, and remembers where each label is so a click on it can start editing.
    private func drawDimensions(_ ctx: CGContext, _ t: PlanTransform) {
        dimensionLabels = []
        let units = project.units

        func label(_ target: DimensionTarget, value: Double, at anchor: CGPoint, highlighted: Bool) {
            let text = LengthFormatter.string(value, units: units)
            let font = NSFont.systemFont(ofSize: 10.5, weight: highlighted ? .bold : .regular)
            let width = max(36, ceil((text as NSString).size(withAttributes: [.font: font]).width) + 10)
            var rect = CGRect(x: anchor.x - width / 2, y: anchor.y - 10, width: width, height: 20)
            guard bounds.intersects(rect) else { return }
            // Try nearby positions on alternating sides, keeping the drawn and clickable boxes identical.
            var step = 0
            while !bounds.contains(rect) || dimensionLabels.contains(where: { $0.rect.intersects(rect) }) {
                step += 1
                guard step <= 2 * (dimensionLabels.count + 2) else { return }
                rect.origin.x = min(bounds.maxX - width, max(bounds.minX, rect.minX))
                rect.origin.y = anchor.y - 10 + CGFloat((step + 1) / 2) * (step.isMultiple(of: 2) ? 21 : -21)
            }
            let center = CGPoint(x: rect.midX, y: rect.midY)
            if step > 0 {
                ctx.setStrokeColor(CGColor(gray: 0.4, alpha: 0.65))
                ctx.setLineWidth(0.75)
                ctx.move(to: anchor)
                ctx.addLine(to: center)
                ctx.strokePath()
            }
            drawText(ctx, text, center: center, size: 10.5,
                     color: highlighted ? PlanRenderer.highlight : CGColor(gray: 0.25, alpha: 1),
                     bold: highlighted, background: CGColor(gray: 1, alpha: 0.92))
            dimensionLabels.append(DimensionLabel(target: target, rect: rect, value: value))
        }

        // Give selected dimensions the first choice of label positions.
        let dimensions: [EditableDimension]
        switch model.selection {
        case .furniture(let id): dimensions = project.furnitureDimensions(id)
        case .opening(let id): dimensions = project.openingDimensions(id)
        default: dimensions = []
        }
        for dimension in dimensions {
            // Shift the line 20 points to the side so it sits beside the wall rather than on it.
            let shift = dimension.displayShift.normalized
            var p = t.toView(dimension.from), q = t.toView(dimension.to)
            p.x += shift.x * 20; p.y += shift.y * 20; q.x += shift.x * 20; q.y += shift.y * 20
            let length = hypot(q.x - p.x, q.y - p.y)
            ctx.setStrokeColor(PlanRenderer.highlight); ctx.setLineWidth(1)
            if length > 1 {
                // The line, with a short cross-tick at each end.
                let tick = CGPoint(x: -(q.y - p.y) / length * 4, y: (q.x - p.x) / length * 4)
                ctx.move(to: p); ctx.addLine(to: q)
                for end in [p, q] { ctx.move(to: CGPoint(x: end.x - tick.x, y: end.y - tick.y)); ctx.addLine(to: CGPoint(x: end.x + tick.x, y: end.y + tick.y)) }
                ctx.strokePath()
            }
            let center = CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2)
            label(dimension.target, value: dimension.value, at: center, highlighted: true)
        }

        // Fit wall lengths around the selected dimensions.
        if model.showWallLengths {
            let sharedIDs = Set(project.floors[model.floorIndex].sharedWalls().flatMap { [$0.a.wallID, $0.b.wallID] })
            for room in rooms() {
                for wall in room.walls where wall.length * t.scale > 60 {
                    let shared = sharedIDs.contains(wall.id)
                    let out = room.outwardNormal(of: wall)
                    // (A curved wall is labelled beside the middle of its curve; one that bows inwards, on the room side.)
                    let inside = shared || room.outwardBulge(of: wall) < 0
                    let center = t.toView(room.toWorld(wall.apex + out * (inside ? -0.3 : wall.thickness + 0.26)))
                    label(.wallLength(wall.id), value: wall.length, at: center, highlighted: model.selectionIDs.contains(wall.id))
                }
            }
        }
    }

    /// Puts a small text box over a measurement so a new value can be typed.
    private func beginEditing(_ label: DimensionLabel) {
        endDimensionEditing(commit: false)
        let field = NSTextField(frame: label.rect.insetBy(dx: min(-10, (label.rect.width - 88) / 2), dy: -2))
        field.stringValue = LengthFormatter.string(label.value, units: project.units)
        dimensionTextWasTyped = false
        field.font = .systemFont(ofSize: 11.5, weight: .semibold)
        field.alignment = .center
        field.focusRingType = .none
        field.delegate = self
        addSubview(field)
        dimensionField = field
        dimensionBeingEdited = label.target
        window?.makeFirstResponder(field)      // also selects the old number, so typing replaces it
    }

    /// Closes the text box. With `commit`, the typed text is read as a length and applied.
    private func endDimensionEditing(commit: Bool, restoreFocus: Bool = true) {
        guard let field = dimensionField, let target = dimensionBeingEdited else { return }
        dimensionField = nil; dimensionBeingEdited = nil       // cleared first: removing the field triggers "editing ended" again
        let text = field.currentEditor()?.string ?? field.stringValue
        field.delegate = nil
        field.removeFromSuperview()
        if restoreFocus { window?.makeFirstResponder(self) }
        if commit, dimensionTextWasTyped, let value = LengthFormatter.parse(text, units: project.units) {
            model.edit("Change Dimension") { $0.setDimension(target, to: value) }
        }
        needsDisplay = true
    }

    override func resetCursorRects() {
        let hand = model.tool == .pan || (model.tool == .select && spaceIsDown)
        addCursorRect(bounds, cursor: hand ? .openHand : model.tool == .select ? .arrow : .crosshair)
    }

    // MARK: Hit testing — what is under the mouse?

    /// Snaps a length to the nearest inch (imperial) or centimetre (metric) so dragged things land on tidy numbers.
    /// With Snap to Grid on, it snaps to whole grid squares instead.
    private func snap(_ value: Double) -> Double {
        let step = model.snapToGrid ? PlanRenderer.gridStep(units: project.units)
                 : project.units == .imperial ? LengthFormatter.metresPerInch : 0.01
        return (value / step).rounded() * step
    }
    private func snap(_ p: Point2) -> Point2 { Point2(snap(p.x), snap(p.y)) }
    /// Snaps a point given in a room's own coordinates. The grid is drawn in house coordinates, so with
    /// Snap to Grid on the point is converted to house coordinates, snapped there, and converted back.
    private func snap(_ local: Point2, in room: Room) -> Point2 {
        model.snapToGrid ? room.toLocal(snap(room.toWorld(local))) : snap(local)
    }

    private func rooms() -> [Room] {
        // In single-room view only that room can be edited; the faint "ghost" rooms are just for context.
        return project.rooms(in: model.scope)
    }

    private func device(at world: Point2, tolerance: Double) -> Device? {
        guard !model.displayedLayers.contains(.devices) else { return nil }
        // Only devices in the rooms being shown (this floor's, or the one room in single-room view).
        return project.devices(in: model.scope).last { d in
            guard let p = project.worldPosition(of: d) else { return false }
            return Point2(p.x, p.z).distance(to: world) < tolerance
        }
    }

    private func wall(at world: Point2, tolerance: Double) -> (room: Room, wall: Wall)? {
        var best: (Room, Wall, Double)?
        for room in rooms() {
            let local = room.toLocal(world)
            for wall in room.walls where !wall.isOpenEdge {       // (an open edge has no wall to click; pick it in the sidebar)
                // Measure to the middle of the wall's thickness so clicking anywhere on the wall counts.
                let mid = room.outwardNormal(of: wall) * (wall.thickness / 2)
                let d = wall.distance(to: local - mid)
                if d < tolerance + wall.thickness / 2, d < (best?.2 ?? .infinity) { best = (room, wall, d) }
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    private func furniture(at world: Point2) -> (room: Room, item: Furniture)? {
        guard !model.displayedLayers.contains(.furniture) else { return nil }
        var best: (Room, Furniture)?
        for room in rooms() {
            let local = room.toLocal(world)
            for item in room.furniture where !model.structureOnly || item.isBuildingElement {
                let p = (local - item.position).rotated(by: -item.rotation)       // into the furniture's own axes
                guard abs(p.x) <= max(0.12, item.size.width / 2), abs(p.y) <= max(0.12, item.size.depth / 2) else { continue }
                // If several overlap (a lamp on a table, a table on a rug), prefer the one that is highest up.
                if best == nil || item.elevation + item.size.height >= best!.1.elevation + best!.1.size.height { best = (room, item) }
            }
        }
        return best
    }

    // MARK: Library placement

    private var dragPreview: FurniturePlacement?
    private var hoverPoint: CGPoint?
    private var pendingKind: String?

    /// Transfer keyboard control from a library search field only when placement starts.
    func updatePlacementTool() {
        guard case .addFurniture(let kind) = model.tool else {
            pendingKind = nil
            hoverPoint = nil
            return
        }
        guard pendingKind != kind, let window else { return }
        pendingKind = kind
        window.makeFirstResponder(self)
    }

    private func proposal(_ kind: String, at point: CGPoint, bypass: Bool, drop: Bool) -> FurniturePlacement? {
        let world = transform.toWorld(point)
        let target = bypass || model.snapToGrid ? world : snap(world)
        return model.placement(kind: kind, atWorld: target, bypass: bypass, requireFloor: drop,
                               rotation: drop ? 0 : model.placementRotation)
    }

    private func drawGuides(_ guides: [PlanGuide], _ ctx: CGContext, _ t: PlanTransform) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        for guide in guides {
            let a = t.toView(guide.start), b = t.toView(guide.end)
            let color = (guide.kind == .clearance ? NSColor.systemBlue : NSColor.systemPurple).cgColor
            ctx.setStrokeColor(color)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: guide.kind == .alignment ? [5, 3] : [])
            ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
            guard guide.kind != .alignment else { continue }
            ctx.setFillColor(color)
            for p in [a, b] { ctx.fillEllipse(in: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)) }
            let label = LengthFormatter.string(guide.start.distance(to: guide.end), units: project.units)
            drawText(ctx, guide.kind == .spacing ? "= " + label : label,
                     center: CGPoint(x: (a.x+b.x)/2, y: (a.y+b.y)/2 - 12),
                     size: 11, color: color, bold: true, background: CGColor(gray: 1, alpha: 0.95))
        }
    }

    private func drawPlacement(_ ctx: CGContext, _ t: PlanTransform) {
        var preview = dragPreview
        if preview == nil, case .addFurniture(let kind) = model.tool, let point = hoverPoint {
            preview = proposal(kind, at: point, bypass: NSEvent.modifierFlags.contains(.option), drop: false)
        }
        guard let preview, let room = project.room(preview.roomID) else { return }
        let item = preview.item
        let p = t.toView(room.toWorld(item.position))
        let m = CGAffineTransform(translationX: p.x, y: p.y).scaledBy(x: t.scale, y: t.scale)
            .rotated(by: room.rotation + item.rotation)
        let color = preview.overlap != nil ? NSColor.systemOrange : preview.support != nil || !preview.wallIDs.isEmpty ? .systemGreen : .systemBlue
        ctx.saveGState()
        ctx.setAlpha(0.58)
        PlanRenderer.drawFurnitureParts(ctx, item, transform: m)
        ctx.setAlpha(1)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(2)
        let path = CGMutablePath()
        path.addRect(CGRect(x: -item.size.width/2, y: -item.size.depth/2, width: item.size.width, height: item.size.depth), transform: m)
        ctx.addPath(path)
        ctx.strokePath()
        for wall in room.walls where preview.wallIDs.contains(wall.id) {
            ctx.move(to: t.toView(room.toWorld(wall.start)))
            ctx.addLine(to: t.toView(room.toWorld(wall.end)))
            ctx.strokePath()
        }
        ctx.restoreGState()
        drawGuides(preview.guides, ctx, t)
        if let hint = preview.hint {
            let text = NSAttributedString(string: hint, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.white])
            let size = text.size()
            let origin = CGPoint(x: p.x - size.width/2, y: path.boundingBox.maxY + 10)
            color.withAlphaComponent(0.95).setFill()
            NSBezierPath(roundedRect: CGRect(origin: origin, size: size).insetBy(dx: -6, dy: -3), xRadius: 5, yRadius: 5).fill()
            text.draw(at: origin)
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        hoverPoint = nil
        dragPreview = FurnitureDrag.kind(sender).flatMap {
            proposal($0, at: point, bypass: NSEvent.modifierFlags.contains(.option), drop: true)
        }
        needsDisplay = true
        return dragPreview == nil ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { dragPreview = nil; needsDisplay = true }
    override func draggingEnded(_ sender: NSDraggingInfo) { draggingExited(sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { draggingExited(sender) }
        guard draggingUpdated(sender) == .copy, let dragPreview else { return false }
        return model.place(dragPreview)
    }

    override func mouseExited(with event: NSEvent) { hoverPoint = nil; needsDisplay = true }
    override func flagsChanged(with event: NSEvent) { needsDisplay = true }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let t = transform
        let world = t.toWorld(point)
        let reach = 8 / t.scale                  // 8 screen points, expressed in metres
        didMove = false
        endDimensionEditing(commit: true)        // clicking elsewhere accepts a dimension that was being typed

        switch model.tool {
        case .drawRoom:
            drag = .newRoom(start: snap(world), current: snap(world))
        case .drawWall:
            if event.clickCount >= 2 {
                if !rejectedClose && !outline.isEmpty { finishOutline(closed: false) }
                return
            }
            rejectedClose = false
            let corner = outlinePoint(near: world, scale: t.scale, anyAngle: event.modifierFlags.contains(.option))
            typedLength = ""
            if outline.isEmpty {
                outline = [corner]
                outlineRoomID = rooms().first(where: { room in
                    room.walls.contains { wall in
                        [wall.start, wall.end].contains {
                            room.toWorld($0).distance(to: corner) < 0.001
                        }
                    }
                })?.id ?? rooms().first(where: { polygonContains($0.floorPolygon, $0.toLocal(corner)) })?.id
                    // Starting on the room's side of a wall also means "a wall inside this room", so it can split the room.
                    // (The outer side of a wall does not count: that is where a new room next door starts.)
                    ?? rooms().first(where: { room in
                        room.walls.contains { !$0.isOpenEdge && $0.distance(to: room.toLocal(corner)) < min(reach, $0.thickness / 2) }
                    })?.id
            } else if outline.count >= 3, corner == outline[0] {
                finishOutline(closed: true)
            } else {
                outline.append(corner)
            }
            if !outline.isEmpty { outlineCursor = corner }
        case .addOpening(let kind, let style):
            if let hit = wall(at: world, tolerance: reach * 1.5) {
                let offset = hit.wall.offset(along: hit.room.toLocal(world))
                model.addOpening(kind: kind, style: style, toWall: hit.wall.id, offset: offset)
            }
        case .addCloset(let inside, let walkIn):
            if let hit = wall(at: world, tolerance: reach * 1.5) {
                model.addCloset(toWall: hit.wall.id, at: hit.wall.offset(along: hit.room.toLocal(world)), inside: inside, walkIn: walkIn)
            }
        case .addFurniture(let kind):
            if let candidate = proposal(kind, at: point, bypass: event.modifierFlags.contains(.option), drop: false) {
                model.place(candidate)
            } else { model.addFurniture(kind: kind, atWorld: world) }
        case .addDevice(let kind):
            model.addDevice(kind: kind, atWorld: world)
        case .drawZone:
            let corner = zonePoint(near: world, scale: t.scale)
            if zoneOutline.isEmpty {
                // A zone belongs to a room, so it has to start on a room's floor.
                guard rooms().contains(where: { polygonContains($0.floorPolygon, $0.toLocal(corner)) }) else {
                    model.alert = AlertInfo(title: "Zones go inside a room", message: "Start the zone with a click on a room's floor.")
                    return
                }
                zoneOutline = [corner]
            } else if zoneOutline.count >= 3, corner == zoneOutline[0] || event.clickCount >= 2 {
                finishZone()        // clicking the first corner again, or a double-click, finishes
                return
            } else if corner != zoneOutline.last {
                zoneOutline.append(corner)
            }
            zoneCursor = corner
        case .addLabel:
            model.promptForLabel(at: model.snapToGrid ? snap(world) : world)
            return
        case .drawDimension:
            // Works like the tape measure, except the second click leaves a dimension line behind.
            let end = measurePoint(near: world, scale: t.scale)
            if measureStart == nil || measureIsFinished {
                measureStart = end; measureEnd = end; measureIsFinished = false
            } else {
                let start = measureStart ?? end
                clearMeasurement()
                model.addDimension(from: start, to: end)
            }
        case .setTraceScale:
            // Like the tape measure, but exactly under the mouse (the picture has no corners to catch on yet).
            if measureStart == nil || measureIsFinished {
                measureStart = world; measureEnd = world; measureIsFinished = false
            } else {
                let start = measureStart ?? world
                clearMeasurement()
                model.setTraceScale(from: start, to: world)      // asks for the real length
                return
            }
        case .measure:
            let end = measurePoint(near: world, scale: t.scale)
            if measureStart == nil || measureIsFinished {
                measureStart = end; measureEnd = end; measureIsFinished = false      // first click: start a new measurement
            } else {
                measureEnd = end; measureIsFinished = true                           // second click: fix the far end
            }
        case .pan:
            drag = .pan(lastPoint: point)
        case .select:
            if spaceIsDown { drag = .pan(lastPoint: point) }
            // Double-clicking a text label changes its text.
            else if event.clickCount == 2, annotationsAreShown, let id = project.labelID(at: world, onFloor: model.floorIndex) {
                model.editLabelText(id)
            }
            // Double-clicking a plain stretch of wall puts a new corner there.
            else if event.clickCount == 2, dimensionField == nil, !dimensionLabels.contains(where: { $0.rect.contains(point) }),
                    device(at: world, tolerance: reach * 1.4) == nil, furniture(at: world) == nil,
                    let hit = wall(at: world, tolerance: reach) {
                let along = hit.wall.offset(along: hit.room.toLocal(world))
                // A double-click on a door or window is left alone; only bare wall gets a corner.
                if !hit.wall.openings.contains(where: { abs(along - $0.offset) <= $0.width / 2 }) {
                    model.splitWall(hit.wall.id, at: snap(along))
                }
            }
            else { beginSelectDrag(at: point, world: world, reach: reach, shift: event.modifierFlags.contains(.shift)) }
        }
        needsDisplay = true
    }

    /// Works out what was clicked, selects it, and prepares to drag it. Things are tested from
    /// "smallest and on top" to "largest and underneath".
    private func beginSelectDrag(at point: CGPoint, world: Point2, reach: Double, shift: Bool) {
        // Shift-click adds a piece of furniture or a device to the selection (or takes it out). Clicking
        // something that is already part of a group starts moving the whole group.
        func handledAsGroup(_ item: Selection) -> Bool {
            if shift { model.toggleSelection(item); return true }
            if !model.selected.contains(item) { model.select(item) }
            guard model.selected.count > 1, model.selected.contains(item) else { return false }
            model.beginDrag(moving: model.selectionIDs)
            drag = .group(start: world, base: project, items: model.arrangeItems)
            return true
        }
        // The handles of the selected piece of furniture: the knob turns it, a corner resizes it.
        if let (room, item) = furnitureWithHandles {
            let h = handles(of: item, in: room, transform)
            if hypot(h.knob.x - point.x, h.knob.y - point.y) < 9 {
                model.beginDrag(moving: [item.id]); drag = .rotateFurniture(item.id)
                return
            }
            if let corner = h.corners.first(where: { hypot($0.at.x - point.x, $0.at.y - point.y) < 8 }) {
                model.beginDrag(moving: [item.id]); drag = .resizeFurniture(item.id, sx: corner.sx, sy: corner.sy)
                return
            }
        }
        // A corner handle of the selected zone: drag it to reshape the zone.
        if let (room, zone) = zoneWithHandles,
           let index = zone.points.firstIndex(where: { room.toWorld($0).distance(to: world) < reach * 1.2 }) {
            model.beginDrag(); drag = .zoneCorner(zone.id, index: index)
            return
        }
        // An end handle of the selected dimension line: drag it to measure to somewhere else.
        if let dimension = dimensionWithHandles {
            for (end, isStart) in [(dimension.start, true), (dimension.end, false)] where end.distance(to: world) < reach * 1.2 {
                model.beginDrag(); drag = .dimensionEnd(dimension.id, isStart: isStart)
                return
            }
        }
        // Text labels and dimension lines sit on top of the drawing, so they are checked before what is under them.
        if annotationsAreShown, !shift {
            if let id = project.labelID(at: world, onFloor: model.floorIndex), let label = project.label(id) {
                model.select(.label(id)); model.beginDrag(); drag = .label(id, grabOffset: world - label.position)
                return
            }
            if let id = project.dimensionID(at: world, onFloor: model.floorIndex, tolerance: reach) {
                model.select(.dimension(id)); model.beginDrag(); drag = .dimensionOffset(id)
                return
            }
        }
        // 0. A measurement label: start typing a new value.
        if let label = dimensionLabels.last(where: { $0.rect.contains(point) }) {
            beginEditing(label)
            return
        }
        // 1. A corner handle of the already-selected wall.
        if case .wall(let id) = model.selection, let loc = project.wallLocation(id) {
            let room = project.floors[loc.path.floor].rooms[loc.path.room]
            for corner in [room.walls[loc.wall].start, room.walls[loc.wall].end]
            where room.toWorld(corner).distance(to: world) < reach * 1.3 {
                model.beginDrag()
                drag = .corner(roomID: room.id, at: corner)
                return
            }
            if room.walls[loc.wall].isCurved, room.toWorld(room.walls[loc.wall].apex).distance(to: world) < reach * 1.3 {
                model.beginDrag()
                drag = .bend(id)
                return
            }
        }
        // 2. Device markers.
        if let device = device(at: world, tolerance: reach * 1.4) {
            if handledAsGroup(.device(device.id)) { return }
            model.select(.device(device.id)); model.beginDrag(moving: [device.id]); drag = .device(device.id)
            return
        }
        // 3. Doors and windows.
        if let hit = wall(at: world, tolerance: reach) {
            let along = hit.wall.offset(along: hit.room.toLocal(world))
            if let opening = hit.wall.openings.first(where: { abs(along - $0.offset) <= $0.width / 2 }) {
                model.select(.opening(opening.id)); model.beginDrag(); drag = .opening(opening.id)
                return
            }
        }
        // 4. Furniture.
        if let hit = furniture(at: world) {
            if handledAsGroup(.furniture(hit.item.id)) { return }
            model.select(.furniture(hit.item.id)); model.beginDrag(moving: [hit.item.id])
            drag = .furniture(hit.item.id, grabOffset: hit.room.toLocal(world) - hit.item.position)
            return
        }
        // 5. Walls.
        if let hit = wall(at: world, tolerance: reach) {
            model.select(.wall(hit.wall.id)); model.beginDrag(); drag = .wall(hit.wall.id, startWorld: world)
            return
        }
        // 5b. A zone on the floor: select it, and drag to slide it. (Shift is left to the selection box.)
        if !shift, !model.displayedLayers.contains(.zones), let zoneID = project.zoneID(at: world, in: rooms()) {
            model.select(.zone(zoneID)); model.beginDrag(); drag = .zone(zoneID, lastWorld: world)
            return
        }
        // 6. A room's floor: dragging an already-selected room moves it. Otherwise a click selects the room
        //    and a drag pulls out a selection box.
        // 7. Empty space: a click deselects, a drag pulls out a selection box.
        let kept: Set<Selection> = shift ? model.selected.filter { $0.arrangeItem != nil } : []
        if let roomID = project.roomID(at: world, onFloor: model.floorIndex), rooms().contains(where: { $0.id == roomID }), let room = project.room(roomID) {
            if model.selection == .room(roomID), !shift {
                model.beginDrag(); drag = .room(roomID, grabOffset: world - room.origin)
            } else {
                drag = .marquee(start: world, current: world, base: kept, additive: shift, clickedRoom: roomID)
            }
            return
        }
        drag = .marquee(start: world, current: world, base: kept, additive: shift, clickedRoom: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let t = transform
        let world = t.toWorld(point)
        didMove = true

        switch drag {
        case .pan(let last):
            var moved = t
            moved.offset.x += point.x - last.x
            moved.offset.y += point.y - last.y
            model.planTransform = moved
            drag = .pan(lastPoint: point)

        case .furniture(let id, let grabOffset):
            guard let loc = project.furnitureLocation(id) else { return }
            let room = project.floors[loc.path.floor].rooms[loc.path.room]
            let target = room.toLocal(world) - grabOffset
            let bypass = event.modifierFlags.contains(.option)
            model.movePiece(id, to: bypass ? target : snap(target, in: room), bypass: bypass)

        case .device(let id):
            model.drag { p in
                guard let i = p.devices.firstIndex(where: { $0.id == id }) else { return }
                // Dragging a device frees it from any furniture it was attached to and drops it in the room under the cursor.
                if let roomID = p.roomID(at: world, onFloor: self.model.floorIndex) ?? p.deviceRoomID(p.devices[i]), let room = p.room(roomID) {
                    if p.devices[i].furnitureID != nil, let f = p.furniture(p.devices[i].furnitureID!) {
                        p.devices[i].height = f.elevation + f.size.height
                    }
                    p.devices[i].furnitureID = nil
                    p.devices[i].roomID = roomID
                    p.devices[i].position = room.toLocal(world)
                }
            }

        case .room(let id, let grabOffset):
            model.drag { p in
                guard let path = p.roomPath(id) else { return }
                let before = p.floors[path.floor].rooms[path.room]
                p.floors[path.floor].rooms[path.room].origin = self.snap(world - grabOffset)
                // Snap flush against a neighbouring room when close (hold Option to place freely).
                if !event.modifierFlags.contains(.option) {
                    let nudge = p.snapAdjustment(forRoom: id)
                    p.floors[path.floor].rooms[path.room].origin = p.floors[path.floor].rooms[path.room].origin + nudge
                }
                p.carryClosets(ofRoom: id, movedFrom: before)      // a room's closets move with it
            }

        case .wall(let id, let start):
            // Round the full displacement so slow sub-grid motion isn't lost.
            model.dragWall(id, from: start, to: world, free: event.modifierFlags.contains(.option), snap: snap)

        case .bend(let id):
            model.drag { p in
                guard let loc = p.wallLocation(id) else { return }
                let room = p.floors[loc.path.floor].rooms[loc.path.room], wall = room.walls[loc.wall]
                // How far the mouse is from the straight line between the wall's ends, measured out of the room.
                let pull = (room.toLocal(world) - wall.midpoint).dot(room.outwardNormal(of: wall))
                // Never quite flat while dragging, or the handle being dragged would vanish.
                p.curveWall(id, bulge: abs(pull) < 0.03 ? (pull < 0 ? -0.03 : 0.03) : pull)
            }

        case .corner(let roomID, let at):
            guard let room = project.room(roomID) else { break }
            var target = snap(room.toLocal(world), in: room)
            // Line the corner up with its neighbours when nearly square (within ~4 cm), so walls stay straight.
            for wall in room.walls {
                for other in [wall.start, wall.end] where other.distance(to: at) > 0.02 && (wall.start.distance(to: at) < 0.02 || wall.end.distance(to: at) < 0.02) {
                    if abs(target.x - other.x) < 0.04 { target.x = other.x }
                    if abs(target.y - other.y) < 0.04 { target.y = other.y }
                }
            }
            if event.modifierFlags.contains(.shift), room.rectangularSpans != nil {
                let sides = room.walls.filter { min($0.start.distance(to: at), $0.end.distance(to: at)) < 0.02 }
                var next = project
                guard sides.count == 2, sides.allSatisfy({ next.moveWall($0.id, by: target - at) }) else { return }
                model.drag { $0 = next }
            } else {
                model.drag { $0.moveCorner(inRoom: roomID, from: at, to: target) }
            }
            drag = .corner(roomID: roomID, at: target)

        case .opening(let id):
            model.drag { p in
                guard let loc = p.openingLocation(id) else { return }
                let room = p.floors[loc.path.floor].rooms[loc.path.room], wall = room.walls[loc.wall]
                let along = wall.offset(along: room.toLocal(world))
                p.updateOpening(id) { $0.offset = self.snap(along) }
            }

        case .newRoom(let start, _):
            drag = .newRoom(start: start, current: snap(world))

        case .group(let start, let base, let items):
            // Start again from the house as it was and slide every item by the distance dragged so far.
            let delta = event.modifierFlags.contains(.option) ? world - start : snap(world - start)
            model.moveLayout(items, from: base, delta: delta, bypass: event.modifierFlags.contains(.option))

        case .marquee(let start, _, let base, let additive, let clickedRoom):
            drag = .marquee(start: start, current: world, base: base, additive: additive, clickedRoom: clickedRoom)
            model.selected = base.union(model.expandingGroups(items(inBoxFrom: start, to: world)))

        case .resizeFurniture(let id, let sx, let sy):
            model.drag { p in
                guard let loc = p.furnitureLocation(id) else { return }
                let room = p.floors[loc.path.floor].rooms[loc.path.room], f = room.furniture[loc.index]
                // The corner opposite the one being dragged stays exactly where it is.
                let anchor = f.position + Point2(-sx * f.size.width / 2, -sy * f.size.depth / 2).rotated(by: f.rotation)
                // How far the mouse is from that fixed corner, measured along the piece's own width and depth.
                let reach = (room.toLocal(world) - anchor).rotated(by: -f.rotation)
                let width = self.snap(sx * reach.x), depth = self.snap(sy * reach.y)
                p.updateFurniture(id) {
                    $0.resizeFootprint(width: width, depth: depth)
                    $0.position = anchor + Point2(sx * $0.size.width / 2, sy * $0.size.depth / 2).rotated(by: f.rotation)
                }
            }

        case .rotateFurniture(let id):
            model.drag { p in
                guard let loc = p.furnitureLocation(id) else { return }
                let room = p.floors[loc.path.floor].rooms[loc.path.room]
                let toMouse = room.toLocal(world) - room.furniture[loc.index].position
                guard toMouse.length > 0.01 else { return }
                // A piece's front points along its own +y, which is a quarter turn on from the angle atan2 measures.
                var angle = atan2(toMouse.y, toMouse.x) - .pi / 2
                // Turn in steps of 15° unless Option is held.
                if !event.modifierFlags.contains(.option) { angle = (angle / (.pi / 12)).rounded() * (.pi / 12) }
                p.updateFurniture(id) { $0.rotation = angle }
            }

        case .label(let id, let grabOffset):
            let target = world - grabOffset
            model.drag { p in p.updateLabel(id) { $0.position = self.model.snapToGrid ? self.snap(target) : target } }

        case .dimensionEnd(let id, let isStart):
            // Catches corners and walls, like the tape measure.
            let target = measurePoint(near: world, scale: t.scale)
            model.drag { p in p.updateDimension(id) { if isStart { $0.start = target } else { $0.end = target } } }

        case .dimensionOffset(let id):
            // How far the mouse is to the side of the measured points becomes the line's distance from them.
            model.drag { p in p.updateDimension(id) { $0.offset = (world - $0.start).dot($0.normal) } }

        case .zone(let id, let last):
            model.drag { p in
                guard let room = p.zoneRoom(id) else { return }
                // The zone is stored in its room's own coordinates, so turn the mouse movement into those.
                let delta = (world - last).rotated(by: -room.rotation)
                p.updateZone(id) { zone in zone.points = zone.points.map { $0 + delta } }
            }
            drag = .zone(id, lastWorld: world)

        case .zoneCorner(let id, let index):
            model.drag { p in
                guard let room = p.zoneRoom(id) else { return }
                let target = self.snap(room.toLocal(world), in: room)
                p.updateZone(id) { if $0.points.indices.contains(index) { $0.points[index] = target } }
            }

        case nil: break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = nil; needsDisplay = true }
        switch drag {
        case .furniture(let id, _):
            // Dropped on another room's floor: it belongs to that room now.
            let shown = Set(rooms().map(\.id))
            if didMove { model.drag { $0.rehomeFurniture(id, among: shown) } }
            model.endDrag("Move Furniture")
        case .device: model.endDrag("Move Device")
        case .room(let id, _):
            // A transient sliver of overlap while dragging must not resize a doorway.
            if didMove { model.drag { $0.alignOpenings(inRoom: id) } }
            model.endDrag("Move Room")
        case .wall: model.endDrag("Move Wall")
        case .bend: model.endDrag("Curve Wall")
        case .corner: model.endDrag("Move Corner")
        case .opening: model.endDrag("Move Opening")
        case .group(_, _, let items):
            let shown = Set(rooms().map(\.id))
            if didMove { model.drag { p in for case .furniture(let id) in items { p.rehomeFurniture(id, among: shown) } } }
            model.endDrag("Move \(items.count) Items")
        case .resizeFurniture: model.endDrag("Resize Furniture")
        case .rotateFurniture: model.endDrag("Rotate Furniture")
        case .zone: model.endDrag("Move Zone")
        case .label: model.endDrag("Move Label")
        case .dimensionEnd: model.endDrag("Change Dimension Line")
        case .dimensionOffset: model.endDrag("Move Dimension Line")
        case .zoneCorner: model.endDrag("Reshape Zone")
        case .marquee(_, _, _, let additive, let clickedRoom):
            // The mouse never moved, so this was a plain click: select the room under it, or nothing.
            if !didMove, !additive { model.select(clickedRoom.map { .room($0) }) }
        case .newRoom(let a, let b):
            let width = abs(a.x - b.x), depth = abs(a.y - b.y)
            if width > 0.5, depth > 0.5 { model.addRoom(center: (a + b) * 0.5, width: width, depth: depth) }
        default: break
        }
    }

    // MARK: Drawing walls corner to corner

    /// Mouse movement without a button held: keeps the rubber band (wall tool or tape measure) following the mouse.
    override func mouseMoved(with event: NSEvent) {
        if case .addFurniture = model.tool {
            hoverPoint = convert(event.locationInWindow, from: nil)
            needsDisplay = true
        } else { hoverPoint = nil }
        let t = transform
        if model.tool == .measure, measureStart != nil, !measureIsFinished {
            measureEnd = measurePoint(near: t.toWorld(convert(event.locationInWindow, from: nil)), scale: t.scale)
            needsDisplay = true
        }
        if model.tool == .drawDimension, measureStart != nil, !measureIsFinished {
            measureEnd = measurePoint(near: t.toWorld(convert(event.locationInWindow, from: nil)), scale: t.scale)
            needsDisplay = true
        }
        if model.tool == .setTraceScale, measureStart != nil, !measureIsFinished {
            measureEnd = t.toWorld(convert(event.locationInWindow, from: nil))
            needsDisplay = true
        }
        if model.tool == .drawZone, !zoneOutline.isEmpty {
            zoneCursor = zonePoint(near: t.toWorld(convert(event.locationInWindow, from: nil)), scale: t.scale)
            needsDisplay = true
        }
        guard model.tool == .drawWall, !outline.isEmpty else { return }
        outlineCursor = outlinePoint(near: t.toWorld(convert(event.locationInWindow, from: nil)), scale: t.scale,
                                     anyAngle: event.modifierFlags.contains(.option))
        needsDisplay = true
    }

    /// Asks AppKit to send `mouseMoved` events for this view (it only sends them where a "tracking area" asks for them).
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    /// Every existing corner worth snapping to: both ends of every wall, on its room face and its outer face
    /// (snapping to the outer face is how a new room ends up sharing a wall with its neighbour).
    private func cornersToSnapTo() -> [Point2] {
        var corners: [Point2] = []
        for room in rooms() {
            for wall in room.walls {
                corners += [wall.start, wall.end].map(room.toWorld)
                corners += room.footprint(of: wall).map(room.toWorld)
            }
        }
        return corners
    }

    /// Decides exactly where the next corner goes for a mouse position, so walls come out tidy:
    ///  1. on the first corner, to close the room;  2. on an existing corner;
    ///  3. otherwise at a multiple of 45° from the last corner, a whole number of inches/centimetres long,
    ///     and lined up with another corner when it is nearly level with one. Hold Option to switch 3 off.
    private func outlinePoint(near world: Point2, scale: Double, anyAngle: Bool) -> Point2 {
        alignmentGuide = nil
        let reach = 10 / scale                                    // 10 screen points, in metres
        if outline.count >= 3, world.distance(to: outline[0]) < reach * 1.3 { return outline[0] }
        let corners = cornersToSnapTo()
        if let corner = corners.min(by: { $0.distance(to: world) < $1.distance(to: world) }), corner.distance(to: world) < reach {
            return corner
        }
        guard let last = outline.last, !anyAngle else { return snap(world) }
        let offset = world - last
        let angle = atan2(offset.y, offset.x), step = Double.pi / 4
        let nearest = (angle / step).rounded() * step
        guard abs(angle - nearest) < 7 * .pi / 180 else { return snap(world) }      // far from 45°/90°: leave it free
        let direction = Point2(cos(nearest), sin(nearest))
        var length = snap(offset.dot(direction))
        // A level or upright wall can stop exactly in line with another corner (shown with a dotted guide).
        let others = corners + outline.dropLast()
        if abs(direction.y) < 1e-9 {
            let endX = last.x + direction.x * length
            if let match = others.min(by: { abs($0.x - endX) < abs($1.x - endX) }), abs(match.x - endX) < reach {
                length = (match.x - last.x) * direction.x
                alignmentGuide = (match, Point2(match.x, last.y))
            }
        } else if abs(direction.x) < 1e-9 {
            let endY = last.y + direction.y * length
            if let match = others.min(by: { abs($0.y - endY) < abs($1.y - endY) }), abs(match.y - endY) < reach {
                length = (match.y - last.y) * direction.y
                alignmentGuide = (match, Point2(last.x, match.y))
            }
        }
        return last + direction * length
    }

    /// Turns the corners clicked so far into walls: a new room if the outline was closed,
    /// otherwise open walls (joining the room they were started in, if any).
    private func finishOutline(closed: Bool) {
        let corners = outline, joining = closed ? nil : outlineRoomID
        // A wall drawn from one side of a room right across to the other can split it into two rooms.
        if let joining, let room = project.room(joining) {
            let reach = max(0.08, 10 / transform.scale)        // within 10 screen points of a wall counts as on it
            var trial = project
            if trial.splitRoom(joining, along: corners, reach: reach) != nil {
                switch model.askAboutSplit(room.name) {
                case .split:
                    if model.splitRoom(joining, along: corners, reach: reach) { cancelWallDrawing() }
                    return
                case .cancel: return             // leave the outline as it is, so the last corner can be changed
                case .partition: break           // carry on and add the walls inside the one room
                }
            }
        }
        let floor = model.floorIndex
        var roomID: UUID?
        model.edit(closed ? "Draw Room" : "Draw Walls") { roomID = $0.addWalls(along: corners, closed: closed, joining: joining, floor: floor) }
        if let roomID {
            cancelWallDrawing()
            model.select(.room(roomID))
        } else if closed {
            rejectedClose = true
            model.alert = AlertInfo(title: "Check the room outline", message: "Walls must enclose an area without crossing or doubling back. Press Delete to undo the last corner.")
        } else {
            cancelWallDrawing()
        }
    }

    /// Throws away a half-drawn outline.
    func cancelWallDrawing() {
        guard !outline.isEmpty || outlineCursor != nil else { return }
        outline = []; outlineCursor = nil; outlineRoomID = nil; typedLength = ""; alignmentGuide = nil
        needsDisplay = true
    }

    /// Key presses while an outline is being drawn. Returns false if the key wasn't for the drawing tool.
    private func handleOutlineKey(_ event: NSEvent) -> Bool {
        guard model.tool == .drawWall, let last = outline.last else { return false }
        switch event.keyCode {
        case 36, 76:                                              // Return / Enter
            if !typedLength.isEmpty {
                // Place the next corner exactly the typed distance away, in the direction the mouse is pointing.
                if let length = LengthFormatter.parse(typedLength, units: project.units), length > 0.02,
                   let cursor = outlineCursor, cursor.distance(to: last) > 0.001 {
                    outline.append(last + (cursor - last).normalized * length)
                    outlineCursor = outline.last
                }
                typedLength = ""
            } else {
                finishOutline(closed: false)
            }
        case 51:                                                  // Delete: remove a typed character, or the last corner
            if !typedLength.isEmpty { typedLength.removeLast() }
            else if outline.count > 1 { outline.removeLast() }
            else { cancelWallDrawing() }
        case 53:                                                  // Esc
            cancelWallDrawing()
        default:
            // Anything that can be part of a length: digits, a decimal point, ' and " for feet and inches, unit letters.
            guard let typed = event.characters, !typed.isEmpty, typed.allSatisfy({ "0123456789.'\" ftinmc".contains($0) }) else { return false }
            typedLength += typed
        }
        needsDisplay = true
        return true
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, drag != nil {
            model.cancelDrag()
            drag = nil
            needsDisplay = true
            return
        }
        if case .addFurniture = model.tool, event.charactersIgnoringModifiers?.lowercased() == "r",
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            model.placementRotation = (model.placementRotation + .pi/2).truncatingRemainder(dividingBy: 2 * .pi)
            needsDisplay = true
            return
        }
        if handleOutlineKey(event) || handleZoneKey(event) { return }
        let step = (event.modifierFlags.contains(.shift) ? 12 : 1) * (project.units == .imperial ? LengthFormatter.metresPerInch : 0.01)
        let nudge: Point2?
        switch event.keyCode {
        case 123: nudge = Point2(-step, 0)      // arrow keys
        case 124: nudge = Point2(step, 0)
        case 125: nudge = Point2(0, step)
        case 126: nudge = Point2(0, -step)
        case 53: model.tool = .select; nudge = nil     // Esc cancels the current tool
        case 49:                                       // Space: hold to pan by dragging
            spaceIsDown = true
            window?.invalidateCursorRects(for: self)
            return
        default: super.keyDown(with: event); return
        }
        guard let nudge else { return }
        if model.selected.count > 1 {
            let items = model.arrangeItems
            model.edit("Nudge \(items.count) Items") { p in for item in items { p.move(item, byWorld: nudge) } }
            return
        }
        switch model.selection {
        case .furniture(let id): model.edit("Nudge Furniture") { $0.updateFurniture(id) { $0.position = $0.position + nudge } }
        case .room(let id):
            model.edit("Nudge Room") { p in
                guard let path = p.roomPath(id) else { return }
                p.floors[path.floor].rooms[path.room].origin = p.floors[path.floor].rooms[path.room].origin + nudge
                p.alignOpenings(inRoom: id)
            }
        case .device(let id):
            model.edit("Nudge Device") { p in
                guard let i = p.devices.firstIndex(where: { $0.id == id }) else { return }
                p.devices[i].position = p.devices[i].position + nudge
            }
        case .label(let id): model.edit("Nudge Label") { $0.updateLabel(id) { $0.position = $0.position + nudge } }
        case .dimension(let id):
            model.edit("Nudge Dimension Line") { $0.updateDimension(id) { $0.start = $0.start + nudge; $0.end = $0.end + nudge } }
        case .zone(let id):
            model.edit("Nudge Zone") { p in
                guard let room = p.zoneRoom(id) else { return }
                let delta = nudge.rotated(by: -room.rotation)
                p.updateZone(id) { zone in zone.points = zone.points.map { $0 + delta } }
            }
        default: break
        }
    }
}

// The Edit menu's Cut, Copy, Paste and Select All. macOS sends these to whichever view has the keyboard
// focus, so they reach the canvas after a click on it, and still work normally inside text boxes.
// (`@objc` makes a function visible to that older menu system, which finds it by name.)
extension PlanCanvasView {
    override func keyUp(with event: NSEvent) {
        guard event.keyCode == 49 else { super.keyUp(with: event); return }
        spaceIsDown = false
        window?.invalidateCursorRects(for: self)
    }

    @objc func copy(_ sender: Any?) { model.copySelection() }
    @objc func cut(_ sender: Any?) { model.copySelection(); model.deleteSelection() }
    @objc func paste(_ sender: Any?) { model.pasteClipboard() }
    override func selectAll(_ sender: Any?) { model.selectAllObjects() }
}

/// Handles the little text box used to type a dimension.
/// (A "delegate" is an object a control reports to — here the text field tells the canvas when typing ends.)
extension PlanCanvasView: NSTextFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) { endDimensionEditing(commit: true); return true }   // Return
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { endDimensionEditing(commit: false); return true } // Esc
        return false
    }

    /// Called by the text field on every keystroke.
    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, field === dimensionField else { return }
        dimensionTextWasTyped = true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, field === dimensionField else { return }
        endDimensionEditing(commit: true, restoreFocus: false)
    }
}

extension PlanCanvas {
    static func fitted(model: EditorModel, viewport: CGRect, clearInsets: EdgeInsets) -> PlanTransform {
        let project = model.displayedProject
        if let t = model.planTransform { return t }
        // Fit what is being shown; on a floor with no rooms yet, fit its tracing picture or the floor below.
        let floor = project.floor(for: model.scope)
        let below = model.floorIndex > 0 ? project.floors[model.floorIndex - 1].worldBounds : nil
        let bounds = (project.bounds(of: model.scope)?.bounds ?? floor?.worldBounds ?? floor?.traceImage?.bounds ?? below
                      ?? Bounds2(min: Point2(-4, -3), max: Point2(4, 3))).expanded(by: 0.8)
        // Fit into the part of the view no panel covers (the whole view if that part is too small to be useful).
        var area = CGRect(x: clearInsets.leading, y: clearInsets.top,
                          width: viewport.width - clearInsets.leading - clearInsets.trailing,
                          height: viewport.height - clearInsets.top - clearInsets.bottom)
        if area.width < 120 || area.height < 120 { area = viewport }
        let scale = max(5, min(area.width / bounds.width, area.height / bounds.height))
        return PlanTransform(scale: scale, offset: CGPoint(x: area.midX - bounds.center.x * scale,
                                                           y: area.midY - bounds.center.y * scale))
    }

    /// Place the action strip beyond the projected selection, leaving handles and
    /// dimensions clear. Prefer the other side if the selection is near the dock.
    func actionCenter(in size: CGSize) -> CGPoint? {
        let t = Self.fitted(model: model, viewport: CGRect(origin: .zero, size: size), clearInsets: clearInsets)
        let points: [Point2]
        switch model.selection {
        case .furniture(let id):
            guard !model.displayedLayers.contains(.furniture), let box = model.project.bounds(of: ArrangeItem.furniture(id)) else { return nil }
            points = [box.min, box.max]
        case .wall(let id):
            guard let location = model.project.wallLocation(id) else { return nil }
            let room = model.project.floors[location.path.floor].rooms[location.path.room]
            let wall = room.walls[location.wall]
            points = [wall.start, wall.midpoint, wall.end].map(room.toWorld)
        case .room(let id):
            guard let room = model.project.room(id) else { return nil }
            points = room.floorPolygon.map(room.toWorld)
        default: return nil
        }
        guard let box = Bounds2(points: points) else { return nil }
        let top = t.toView(box.min), bottom = t.toView(box.max)
        let left = clearInsets.leading, right = size.width - clearInsets.trailing
        let low = clearInsets.top + 24, high = size.height - clearInsets.bottom - 24
        guard bottom.x > left, top.x < right, bottom.y > low, top.y < high, right - left > 384 else { return nil }
        let x = min(right - 190, max(left + 190, (top.x + bottom.x)/2))
        let y = bottom.y + 60 <= high ? bottom.y + 60 : top.y - 60 >= low ? top.y - 60 : high
        return CGPoint(x: x, y: y)
    }
}
