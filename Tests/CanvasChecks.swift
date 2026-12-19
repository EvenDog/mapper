import SceneKit

extension PlanCanvasView {
    func checkCanvas() {
        let doc = model.document
        let id = doc.project.addRectangularRoom(name: "A", center: .zero, width: 4.003, depth: 4)
        let original = doc.project
        model.planTransform = PlanTransform(scale: 100, offset: CGPoint(x: 400, y: 400))
        let ctx = CGContext(data: nil, width: 800, height: 800, bitsPerComponent: 8, bytesPerRow: 3200, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        drawDimensions(ctx, transform)
        precondition(dimensionLabels.count == 4)
        let label = dimensionLabels[0]
        beginEditing(label)
        controlTextDidEndEditing(Notification(name: NSText.didEndEditingNotification, object: dimensionField!))
        precondition(doc.project == original && dimensionField == nil)
        print("Unchanged dimension passed")
        // Retyping the number that is already shown is a real edit: a 4.003 m wall shown rounded
        // becomes exactly the rounded length when the user types that text and presses Return.
        guard case .wallLength(let wallID) = label.target else { preconditionFailure("expected a wall label") }
        beginEditing(label)
        let shown = dimensionField!.stringValue
        dimensionField!.stringValue = shown
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: dimensionField!))
        endDimensionEditing(commit: true)
        let typed = LengthFormatter.parse(shown, units: doc.project.units)!
        precondition(abs(doc.project.wall(wallID)!.length - typed) < 1e-9 && abs(typed - label.value) > 1e-6)
        doc.project = original
        print("Retyped dimension passed")
        model.tool = .drawWall
        func click(_ world: Point2, _ count: Int) {
            let point = convert(transform.toView(world), to: nil)
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: count, pressure: 1)!
            mouseDown(with: event)
        }
        let room = doc.project.room(id)!
        let outside = room.footprint(of: room.walls[0])[2]
        click(room.toWorld(outside), 1)
        precondition(outlineRoomID == nil)
        cancelWallDrawing()
        outline = [.zero, Point2(1, 1), Point2(0, 1), Point2(1, 0)]
        click(.zero, 1)
        click(.zero, 2)
        precondition(doc.project == original && outline.count == 4 && model.alert != nil)
        cancelWallDrawing()
        print("Outer corner and rejected close passed")
        click(room.toWorld(room.walls[2].start), 1)
        precondition(outlineRoomID == id)
        click(.zero, 1)
        click(Point2(0.04,0.04), 2)
        precondition(doc.project.allRooms.count == 1 && doc.project.room(id)!.walls.count == 5)
        print("Corner ownership and double-click passed")
        let wall = room.walls[0]
        let door = doc.project.addOpening(Opening(kind: .door, offset: 2, width: 0.2), toWall: wall.id)!
        model.selection = .opening(door)
        model.planTransform = PlanTransform(scale: 18, offset: CGPoint(x: 400, y: 400))
        drawDimensions(ctx, transform)
        precondition(dimensionLabels.count >= 7)
        precondition(dimensionLabels[0].target == .openingFromStart(door))
        for (i, label) in dimensionLabels.enumerated() {
            precondition(!dimensionLabels.dropFirst(i+1).contains { $0.rect.intersects(label.rect) })
        }
        print("Disjoint label rectangles passed")
        // Tape measure: a click near each side wall catches the wall faces, reads the room's width, and changes nothing.
        let beforeMeasuring = doc.project
        model.selection = nil
        model.planTransform = PlanTransform(scale: 100, offset: CGPoint(x: 400, y: 400))
        model.tool = .measure
        click(Point2(-1.97, 0.5), 1)
        click(Point2(1.95, 0.5), 1)
        precondition(measureIsFinished && abs(measureStart!.distance(to: measureEnd!) - 4.003) < 1e-6)
        precondition(doc.project == beforeMeasuring)
        clearMeasurement()
        precondition(measureStart == nil)
        print("Tape measure passed")
        // Snap to Grid rounds to whole grid squares; off, it rounds to the nearest inch or centimetre.
        let square = PlanRenderer.gridStep(units: doc.project.units)
        model.snapToGrid = true
        precondition(abs(snap(square * 1.4) - square) < 1e-9 && abs(snap(square * 1.6) - square * 2) < 1e-9)
        model.snapToGrid = false
        precondition(abs(snap(square * 1.4) - square) > 0.01)
        print("Snap to grid passed")
        // The tool rail's zoom buttons reach the canvas through model.zoomPlan and keep the middle of the view still.
        let centre = transform.toWorld(CGPoint(x: 400, y: 400))
        model.zoomPlan?(1.25)
        precondition(abs(transform.scale - 125) < 1e-9 && transform.toWorld(CGPoint(x: 400, y: 400)).distance(to: centre) < 1e-9)
        print("Zoom buttons passed")
    }
}
extension PlanCanvasView {
    /// Box select, Shift-click, moving a group, the furniture handles, and copy and paste, driven by pretend mouse events.
    func checkArranging() {
        let doc = model.document
        let roomID = doc.project.addRectangularRoom(name: "A", center: .zero, width: 6, depth: 4)
        let left = FurnitureCatalog.make("sideTable", at: Point2(-1, 0)), right = FurnitureCatalog.make("sideTable", at: Point2(1, 0))
        doc.project.addFurniture(left, toRoom: roomID)
        doc.project.addFurniture(right, toRoom: roomID)
        model.planTransform = PlanTransform(scale: 100, offset: CGPoint(x: 400, y: 400))
        model.tool = .select
        func mouse(_ type: NSEvent.EventType, at viewPoint: CGPoint, shift: Bool = false) {
            let event = NSEvent.mouseEvent(with: type, location: convert(viewPoint, to: nil), modifierFlags: shift ? [.shift] : [], timestamp: 0,
                                           windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: mouseDown(with: event)
            case .leftMouseDragged: mouseDragged(with: event)
            default: mouseUp(with: event)
            }
        }
        func press(_ world: Point2, shift: Bool = false) { mouse(.leftMouseDown, at: transform.toView(world), shift: shift) }
        func dragTo(_ world: Point2) { mouse(.leftMouseDragged, at: transform.toView(world)) }
        func release(_ world: Point2) { mouse(.leftMouseUp, at: transform.toView(world)) }
        func position(_ id: UUID) -> Point2 { doc.project.furniture(id)!.position }

        // A box dragged across the room selects both tables; a plain click on the floor selects the room; outside, nothing.
        press(Point2(-2.5, -1.5)); dragTo(Point2(2.5, 1.5)); release(Point2(2.5, 1.5))
        precondition(model.selected == [.furniture(left.id), .furniture(right.id)] && model.selection == nil)
        // Dragging one of them moves both by the same amount, as one step.
        let before = doc.project
        press(Point2(-1, 0)); dragTo(Point2(-1, 0.5)); dragTo(Point2(-1, 1)); release(Point2(-1, 1))
        let moved = position(left.id).y
        precondition(moved > 0.9 && abs(position(right.id).y - moved) < 1e-9 && abs(position(left.id).x + 1) < 1e-9)
        precondition(model.selected.count == 2)
        doc.project = before
        press(Point2(0, -1.5)); release(Point2(0, -1.5))
        precondition(model.selection == .room(roomID))
        press(Point2(3.7, 3.7)); release(Point2(3.7, 3.7))
        precondition(model.selected.isEmpty)
        print("Box select and group move passed")

        // Shift-click adds and removes.
        press(Point2(-1, 0), shift: true); release(Point2(-1, 0))
        press(Point2(1, 0), shift: true); release(Point2(1, 0))
        precondition(model.selected.count == 2)
        press(Point2(1, 0), shift: true); release(Point2(1, 0))
        precondition(model.selection == .furniture(left.id) && doc.project == before)
        print("Shift-click passed")

        // Corner handle: dragging the bottom-right corner half a metre out grows the table and keeps the opposite corner still.
        let room = doc.project.room(roomID)!, table = doc.project.furniture(left.id)!
        let corner = table.position + Point2(table.size.width / 2, table.size.depth / 2)
        let fixed = table.position - Point2(table.size.width / 2, table.size.depth / 2)
        press(corner); dragTo(corner + Point2(0.5, 0.5)); release(corner + Point2(0.5, 0.5))
        let grown = doc.project.furniture(left.id)!
        precondition(abs(grown.size.width - table.size.width - 0.5) < 0.02 && abs(grown.size.depth - table.size.depth - 0.5) < 0.02)
        precondition((grown.position - Point2(grown.size.width / 2, grown.size.depth / 2)).distance(to: fixed) < 1e-9)
        // Knob: dragging it round to the right of the table turns the table a quarter turn.
        let knob = handles(of: grown, in: room, transform).knob
        mouse(.leftMouseDown, at: knob); dragTo(grown.position + Point2(1, 0)); release(grown.position + Point2(1, 0))
        precondition(abs(doc.project.furniture(left.id)!.rotation + .pi / 2) < 1e-9)
        print("Resize and rotate handles passed")

        // Copy and paste make a second, selected copy beside the first.
        copy(nil); paste(nil)
        precondition(doc.project.room(roomID)!.furniture.count == 3 && model.selection != nil && model.selection != .furniture(left.id))
        selectAll(nil)
        precondition(model.selected.count == 3)
        cut(nil)
        precondition(doc.project.room(roomID)!.furniture.isEmpty)
        print("Copy, paste, select all and cut passed")
    }
}
extension PlanCanvasView {
    /// Zones: outline one with the Zone tool, then select, slide, reshape and delete it with the mouse.
    func checkZones() {
        let doc = model.document
        let roomID = doc.project.addRectangularRoom(name: "A", center: .zero, width: 6, depth: 4)
        model.planTransform = PlanTransform(scale: 100, offset: CGPoint(x: 400, y: 400))
        func mouse(_ type: NSEvent.EventType, _ world: Point2) {
            let event = NSEvent.mouseEvent(with: type, location: convert(transform.toView(world), to: nil), modifierFlags: [], timestamp: 0,
                                           windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: mouseDown(with: event)
            case .leftMouseDragged: mouseDragged(with: event)
            default: mouseUp(with: event)
            }
        }
        func click(_ world: Point2) { mouse(.leftMouseDown, world); mouse(.leftMouseUp, world) }

        // A first click outside every room is refused with an explanation, and nothing is started.
        model.tool = .drawZone
        click(Point2(5, 5))
        precondition(model.alert != nil && doc.project.room(roomID)!.zoneList.isEmpty)
        model.alert = nil
        // Three corners and a click back on the first one make a zone, select it and return to the Select tool.
        click(Point2(-2, -1)); click(Point2(0, -1)); click(Point2(0, 1))
        precondition(doc.project.room(roomID)!.zoneList.isEmpty, "not finished yet")
        click(Point2(-2, -1))
        let zone = doc.project.room(roomID)!.zoneList[0]
        precondition(zone.points.count == 3 && model.selection == .zone(zone.id) && model.tool == .select)
        precondition(zone.points[2].distance(to: Point2(0, 1)) < 0.02, "the room is at the origin, so room and house coordinates agree")
        print("Drawing a zone passed")

        // A click on the floor outside the zone selects the room; a click inside selects the zone.
        click(Point2(2, 1.5))
        precondition(model.selection == .room(roomID))
        click(Point2(-0.5, -0.5))
        precondition(model.selection == .zone(zone.id))
        // Dragging from inside slides every corner by the same amount, as one undo step.
        mouse(.leftMouseDown, Point2(-0.5, -0.5)); mouse(.leftMouseDragged, Point2(0, -0.5)); mouse(.leftMouseDragged, Point2(0.5, -0.5)); mouse(.leftMouseUp, Point2(0.5, -0.5))
        let slid = doc.project.zone(zone.id)!
        precondition(zip(slid.points, zone.points).allSatisfy { ($0 - $1).distance(to: Point2(1, 0)) < 1e-9 })
        // Dragging a corner handle moves only that corner.
        let corner = slid.points[1]
        mouse(.leftMouseDown, corner); mouse(.leftMouseDragged, corner + Point2(0.5, -0.5)); mouse(.leftMouseUp, corner + Point2(0.5, -0.5))
        let reshaped = doc.project.zone(zone.id)!
        precondition(reshaped.points[1].distance(to: corner + Point2(0.5, -0.5)) < 0.02)
        precondition(reshaped.points[0] == slid.points[0] && reshaped.points[2] == slid.points[2])
        // Delete removes it.
        model.deleteSelection()
        precondition(doc.project.room(roomID)!.zoneList.isEmpty && model.selected.isEmpty)
        print("Selecting, sliding, reshaping and deleting a zone passed")
    }
}

extension PlanCanvasView {
    /// Structure: a double-click splits a wall; a second floor keeps its own rooms and devices; the tracing picture scales.
    func checkStructure() {
        let doc = model.document
        let roomID = doc.project.addRectangularRoom(name: "A", center: .zero, width: 6, depth: 4)
        model.planTransform = PlanTransform(scale: 100, offset: CGPoint(x: 400, y: 400))
        model.tool = .select
        func mouse(_ type: NSEvent.EventType, _ world: Point2, clicks: Int = 1) {
            let event = NSEvent.mouseEvent(with: type, location: convert(transform.toView(world), to: nil), modifierFlags: [], timestamp: 0,
                                           windowNumber: 0, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
            switch type {
            case .leftMouseDown: mouseDown(with: event)
            case .leftMouseDragged: mouseDragged(with: event)
            default: mouseUp(with: event)
            }
        }
        func click(_ world: Point2, clicks: Int = 1) { mouse(.leftMouseDown, world, clicks: clicks); mouse(.leftMouseUp, world, clicks: clicks) }

        // Double-clicking the north wall (y = -2) a metre right of its middle puts a corner there.
        click(Point2(1, -2.05)); click(Point2(1, -2.05), clicks: 2)
        let walls = doc.project.room(roomID)!.walls
        precondition(walls.count == 5 && doc.project.room(roomID)!.hasClosedPerimeter)
        precondition(walls.contains { $0.end.distance(to: Point2(1, -2)) < 0.03 } && walls.contains { $0.start.distance(to: Point2(1, -2)) < 0.03 })
        // The first half is selected, and dragging its end handle (the new corner) outwards reshapes the room.
        guard case .wall(let selectedWall) = model.selection else { preconditionFailure("the split wall should be selected") }
        let corner = doc.project.wall(selectedWall)!.end
        mouse(.leftMouseDown, corner); mouse(.leftMouseDragged, corner + Point2(0, -1)); mouse(.leftMouseUp, corner + Point2(0, -1))
        precondition(doc.project.room(roomID)!.area > 24 + 2.9 && doc.project.room(roomID)!.floorPolygon.count == 5)
        print("Double-click to add a corner passed")

        // A second floor: an empty one shows no rooms, and a room drawn there joins that floor.
        model.selection = nil
        model.addFloor(copyLayout: false)
        precondition(model.floorIndex == 1 && model.scope == .floor(doc.project.floors[1].id))
        click(Point2(0, 0))
        precondition(model.selected.isEmpty, "the ground-floor room underneath must not be clickable from upstairs")
        model.tool = .drawRoom
        mouse(.leftMouseDown, Point2(-1, -1)); mouse(.leftMouseDragged, Point2(1, 1)); mouse(.leftMouseUp, Point2(1, 1))
        precondition(doc.project.floors[1].rooms.count == 1 && doc.project.floors[0].rooms.count == 1)
        let upstairsRoom = doc.project.floors[1].rooms[0].id
        // A device added upstairs lands in the upstairs room, and can't be clicked from the ground floor.
        model.addDevice(kind: .ceilingLight, atWorld: Point2(0, 0))
        precondition(doc.project.devices.last?.roomID == upstairsRoom)
        model.scope = .wholeHouse
        model.tool = .select
        click(Point2(0, 0))
        precondition(model.selection == .room(roomID), "downstairs, the same spot is the downstairs room, not the upstairs light")
        print("Second floor passed")

        // Tracing picture: a 10 m wide picture in which a 2 m line is really 4 m becomes 20 m wide.
        doc.project.floors[0].traceImage = TraceImage(fileName: "missing.png", origin: Point2(-5, -5), pixelWidth: 1000, pixelHeight: 1000, metresPerPixel: 0.01)
        model.applyTraceScale(from: Point2(0, 0), to: Point2(2, 0), realLength: 4)
        let trace = doc.project.floors[0].traceImage!
        precondition(abs(trace.bounds.width - 20) < 1e-9 && abs(trace.origin.x + 10) < 1e-9)
        print("Tracing picture scale passed")
    }
}

extension PlanCanvasView {
    /// Annotate: drawing, moving and re-measuring a dimension line; moving a label; hidden layers can't be clicked.
    func checkAnnotations() {
        let doc = model.document
        let roomID = doc.project.addRectangularRoom(name: "A", center: .zero, width: 6, depth: 4)
        model.planTransform = PlanTransform(scale: 100, offset: CGPoint(x: 400, y: 400))
        func mouse(_ type: NSEvent.EventType, _ world: Point2) {
            let event = NSEvent.mouseEvent(with: type, location: convert(transform.toView(world), to: nil), modifierFlags: [], timestamp: 0,
                                           windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: mouseDown(with: event)
            case .leftMouseDragged: mouseDragged(with: event)
            default: mouseUp(with: event)
            }
        }
        func click(_ world: Point2) { mouse(.leftMouseDown, world); mouse(.leftMouseUp, world) }
        func dragMouse(from a: Point2, to b: Point2) { mouse(.leftMouseDown, a); mouse(.leftMouseDragged, b); mouse(.leftMouseUp, b) }

        // The Dimension Line tool: two clicks near the top wall's corners leave a 6 m measurement, set off outside the room.
        model.tool = .drawDimension
        click(Point2(-2.97, -2.03)); click(Point2(3.02, -1.98))
        guard case .dimension(let dimensionID) = model.selection, var dimension = doc.project.dimension(dimensionID) else { preconditionFailure("no dimension line") }
        precondition(abs(dimension.length - 6) < 1e-6, "the ends should catch the corners exactly")
        precondition(abs(dimension.lineStart.y + 2.75) < 1e-6)
        print("Drawing a dimension line passed")

        // Dragging the line moves it further out; the measurement doesn't change.
        model.tool = .select
        dragMouse(from: Point2(0, -2.75), to: Point2(0, -3.5))
        dimension = doc.project.dimension(dimensionID)!
        precondition(abs(abs(dimension.offset) - 1.5) < 0.02 && abs(dimension.length - 6) < 1e-6 && abs(dimension.lineStart.y + 3.5) < 0.02)
        // Dragging an end handle to the middle of the wall re-measures (and catches the wall).
        dragMouse(from: dimension.end, to: Point2(0.5, -1.96))
        dimension = doc.project.dimension(dimensionID)!
        precondition(abs(dimension.length - 3.5) < 1e-6 && abs(dimension.end.y + 2) < 1e-6)
        print("Moving and re-measuring a dimension line passed")

        // A label is clicked in preference to the room under it, and dragging moves it.
        let labelID = model.addLabel("Nook", at: Point2(0, 0))!
        model.selection = nil
        click(Point2(0.1, 0))
        precondition(model.selection == .label(labelID))
        dragMouse(from: Point2(0.1, 0), to: Point2(1.1, 1))
        let position = doc.project.label(labelID)!.position
        precondition(abs(position.x - 1) < 1e-6 && abs(position.y - 1) < 1e-6)
        model.undoManager?.undo()
        print("Selecting and moving a label passed")

        // Hidden layers: nothing on them can be clicked, boxed or caught by Select All.
        model.addFurniture(kind: "sofa", atWorld: Point2(-1.5, 1))
        let sofa = doc.project.room(roomID)!.furniture[0]
        let sofaAt = doc.project.room(roomID)!.toWorld(sofa.position)
        model.hiddenLayers = [.annotations, .furniture]
        click(doc.project.label(labelID)!.position)
        precondition(model.selection == .room(roomID), "a hidden label must not be clickable")
        model.selection = nil
        click(sofaAt)
        precondition(model.selection == .room(roomID), "hidden furniture must not be clickable")
        model.selection = nil       // (dragging a selected room would move it instead of drawing a box)
        dragMouse(from: Point2(-2.9, -1.9), to: Point2(2.9, 1.9))
        precondition(model.selected.isEmpty, "a box must not pick up hidden furniture")
        model.selectAllObjects()
        precondition(model.selected.isEmpty)
        draw(bounds)
        model.hiddenLayers = []
        click(sofaAt)
        precondition(model.selection == .furniture(sofa.id))
        // Delete removes the selected label or dimension line.
        model.select(.label(labelID)); model.deleteSelection()
        model.select(.dimension(dimensionID)); model.deleteSelection()
        precondition(doc.project.floors[0].labelList.isEmpty && doc.project.floors[0].dimensionList.isEmpty)
        print("Hidden layers passed")
    }
}

extension PlanCanvasView {
    /// Library and walls: a piece can be placed outside the house, hidden-overhead pieces are clickable, and a wall can be curved.
    func checkLibraryAndCurves() {
        let doc = model.document
        let roomID = doc.project.addRectangularRoom(name: "A", center: .zero, width: 6, depth: 4)
        model.planTransform = PlanTransform(scale: 60, offset: CGPoint(x: 400, y: 400))
        func click(_ world: Point2) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: convert(transform.toView(world), to: nil), modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                if type == .leftMouseDown { mouseDown(with: event) } else { mouseUp(with: event) }
            }
        }
        // The Furniture tool with a tree, clicked well outside the room: the tree lands exactly there.
        model.tool = .addFurniture("tree")
        click(Point2(0, 5))
        let room = doc.project.room(roomID)!
        precondition(room.furniture.count == 1 && room.toWorld(room.furniture[0].position).distance(to: Point2(0, 5)) < 0.03)
        // It can be clicked out there, and an upper cabinet (drawn as a dashed outline) can be clicked too.
        model.selection = nil
        click(Point2(0.2, 5.1))
        precondition(model.selection == .furniture(room.furniture[0].id))
        model.addFurniture(kind: "upperCabinet", atWorld: Point2(-2, -1.7))
        let cabinet = doc.project.room(roomID)!.furniture[1]
        precondition(cabinet.elevation > 1.3)
        model.selection = nil
        click(Point2(-2, -1.7))
        precondition(model.selection == .furniture(cabinet.id))
        draw(bounds)
        print("Outdoor and overhead pieces passed")

        // Curving a wall from the editor: still one wall, the room stays closed, and it can be clicked on its curve.
        func mouse(_ type: NSEvent.EventType, _ world: Point2) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: convert(transform.toView(world), to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let wallID = doc.project.room(roomID)!.walls.first { $0.midpoint.y < -1 }!.id
        precondition(model.curveWall(wallID, depth: 0.2, outward: true))
        func curved() -> Wall { doc.project.wall(wallID)! }
        func bulge() -> Double { doc.project.room(roomID)!.outwardBulge(of: curved()) }
        precondition(doc.project.room(roomID)!.walls.count == 4 && curved().isCurved && doc.project.room(roomID)!.hasClosedPerimeter)
        precondition(abs(bulge() - 1.2) < 1e-9)
        model.selection = nil
        click(curved().apex)                                   // the middle of the curve, 1.2 m off the straight line
        precondition(model.selection == .wall(wallID))
        draw(bounds)
        // Drag the round handle on the middle of the curve half a metre further out: the wall curves more.
        let apex = curved().apex
        mouseDown(with: mouse(.leftMouseDown, apex))
        mouseDragged(with: mouse(.leftMouseDragged, Point2(apex.x, apex.y - 0.25)))
        mouseDragged(with: mouse(.leftMouseDragged, Point2(apex.x, apex.y - 0.5)))
        mouseUp(with: mouse(.leftMouseUp, Point2(apex.x, apex.y - 0.5)))
        precondition(abs(bulge() - 1.7) < 0.02, "bulge is \(bulge())")
        // A door placed on the curve lands where it was clicked, measured along the curve.
        model.tool = .addOpening(.door, .hinged)
        click(curved().point(at: curved().length * 0.3))
        precondition(curved().openings.count == 1 && abs(curved().openings[0].offset - curved().length * 0.3) < 0.06)
        draw(bounds)
        // (Undo is not checked here: the undo manager belongs to the real document window, which this offscreen check has none of.)
        print("Curving a wall passed")
    }

    /// Adding closets with the closet tool, and dragging a room with its closets.
    func checkClosets() {
        let doc = model.document
        let id = doc.project.addRectangularRoom(name: "Bedroom", center: .zero, width: 4, depth: 3)
        model.planTransform = PlanTransform(scale: 100, offset: CGPoint(x: 400, y: 400))
        func event(_ type: NSEvent.EventType, _ world: Point2) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: convert(transform.toView(world), to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        // Click the bottom wall with "closet inside the room": a closet appears inside, selected, and the tool goes back to Select.
        model.tool = .addCloset(inside: true, walkIn: false)
        mouseDown(with: event(.leftMouseDown, Point2(0, -1.5))); mouseUp(with: event(.leftMouseUp, Point2(0, -1.5)))
        let closets = doc.project.closets(of: id)
        precondition(closets.count == 1 && doc.project.closetIsInside(closets[0]) && model.selection == .room(closets[0].id) && model.tool == .select)
        // Click the top wall with "walk-in closet behind the wall".
        model.tool = .addCloset(inside: false, walkIn: true)
        mouseDown(with: event(.leftMouseDown, Point2(0, 1.5))); mouseUp(with: event(.leftMouseUp, Point2(0, 1.5)))
        precondition(doc.project.closets(of: id).count == 2 && !doc.project.closetIsInside(doc.project.closets(of: id)[1]))
        // Clicking empty space does nothing and keeps the tool.
        model.tool = .addCloset(inside: true, walkIn: false)
        mouseDown(with: event(.leftMouseDown, Point2(3.5, 3.5))); mouseUp(with: event(.leftMouseUp, Point2(3.5, 3.5)))
        precondition(doc.project.closets(of: id).count == 2 && model.alert == nil)
        model.tool = .select
        // Drag the bedroom one metre to the right: both closets go with it.
        let before = doc.project.closets(of: id).map(\.origin)
        model.selection = .room(id)
        mouseDown(with: event(.leftMouseDown, Point2(1, 0.5)))
        mouseDragged(with: event(.leftMouseDragged, Point2(1.5, 0.5)))
        mouseDragged(with: event(.leftMouseDragged, Point2(2, 0.5)))
        mouseUp(with: event(.leftMouseUp, Point2(2, 0.5)))
        let after = doc.project.closets(of: id).map(\.origin)
        precondition(abs(doc.project.room(id)!.origin.x - 1) < 0.01)
        precondition(zip(before, after).allSatisfy { abs($1.x - $0.x - 1) < 0.01 && abs($1.y - $0.y) < 0.01 })
        // The closet behind the wall still shares its door with the bedroom.
        precondition(doc.project.room(id)!.walls[2].openings.first?.linkedOpeningID != nil)
        draw(bounds)
        print("Closets passed")
    }

    /// Splitting a room by drawing a wall across it, dragging furniture into the other part, and joining rooms.
    func checkRoomTools() {
        let doc = model.document
        let id = doc.project.addRectangularRoom(name: "Living Room", center: .zero, width: 6, depth: 4)
        let sofa = doc.project.addFurniture(FurnitureCatalog.make("sofa", at: Point2(-1.5, 0)), toRoom: id)!
        model.planTransform = PlanTransform(scale: 100, offset: CGPoint(x: 400, y: 400))
        func event(_ type: NSEvent.EventType, _ world: Point2, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: convert(transform.toView(world), to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
        }
        func drawAcross() {
            model.tool = .drawWall
            mouseDown(with: event(.leftMouseDown, Point2(1, -2)))
            mouseDown(with: event(.leftMouseDown, Point2(1, 2)))
            mouseDown(with: event(.leftMouseDown, Point2(1, 2), clicks: 2))
        }
        // Answer "keep as one room": the wall is added as a partition and there is still one room.
        var asked = 0
        model.askAboutSplit = { _ in asked += 1; return .partition }
        drawAcross()
        precondition(asked == 1 && doc.project.allRooms.count == 1 && doc.project.room(id)!.walls.count == 5)
        doc.project.deleteWall(doc.project.room(id)!.walls[4].id)
        // Answer "cancel": nothing changes and the outline is still there to adjust.
        model.askAboutSplit = { _ in .cancel }
        drawAcross()
        precondition(doc.project.allRooms.count == 1 && doc.project.room(id)!.walls.count == 4 && outline.count == 2)
        cancelWallDrawing()
        // Answer "split": two rooms, the new one selected, and the tool back to Select.
        model.askAboutSplit = { name in precondition(name == "Living Room"); return .split }
        drawAcross()
        precondition(doc.project.allRooms.count == 2 && model.tool == .select && outline.isEmpty)
        guard case .room(let newID) = model.selection, newID != id else { preconditionFailure("the new room should be selected") }
        precondition(doc.project.room(id)!.furniture.count == 1 && doc.project.room(newID)!.furniture.isEmpty)
        draw(bounds)
        print("Splitting a room passed")

        // Drag the sofa from the left room into the right one: it changes rooms and stays where it was dropped.
        model.selection = .furniture(sofa)
        mouseDown(with: event(.leftMouseDown, Point2(-1.5, 0)))
        mouseDragged(with: event(.leftMouseDragged, Point2(0, 0)))
        mouseDragged(with: event(.leftMouseDragged, Point2(2, 0.5)))
        mouseUp(with: event(.leftMouseUp, Point2(2, 0.5)))
        let moved = doc.project.room(newID)!.furniture.first!
        precondition(doc.project.room(id)!.furniture.isEmpty && moved.id == sofa)
        precondition(doc.project.room(newID)!.toWorld(moved.position).distance(to: Point2(2, 0.5)) < 0.05)
        // A drag that stays in the same room does not change rooms.
        mouseDown(with: event(.leftMouseDown, Point2(2, 0.5)))
        mouseDragged(with: event(.leftMouseDragged, Point2(2.2, 0)))
        mouseUp(with: event(.leftMouseUp, Point2(2.2, 0)))
        precondition(doc.project.room(newID)!.furniture.count == 1)
        print("Dragging furniture between rooms passed")

        // Join the two rooms again: first as open plan (still two rooms), then, in a fresh pair, as one room.
        let split = doc.project
        model.askAboutMerge = { _, _ in .cancel }
        model.joinRooms(id, with: newID)
        precondition(doc.project == split)
        model.askAboutMerge = { _, _ in .openPlan }
        model.joinRooms(id, with: newID)
        precondition(doc.project.allRooms.count == 2 && doc.project.room(id)!.walls.contains(where: \.isOpenEdge) && model.alert == nil)
        draw(bounds)
        doc.project = split
        model.askAboutMerge = { _, _ in .oneRoom }
        model.joinRooms(id, with: newID)
        precondition(doc.project.allRooms.count == 1 && doc.project.room(id)!.furniture.count == 1 && model.selection == .room(id))
        precondition(abs(doc.project.room(id)!.area - 24) < 1e-6)
        // Room type colours are a layer that can be hidden; drawing works either way.
        doc.project.setRoomType(id, to: .kitchen)
        draw(bounds)
        model.hiddenLayers.insert(.roomTints)
        draw(bounds)
        print("Joining rooms passed")
    }
}

@MainActor
private func checkExploration() {
    let model = EditorModel(document: HouseDocument())
    let room = model.document.project.addRectangularRoom(name: "Study", center: .zero, width: 6, depth: 4)
    _ = model.document.project.addRectangularRoom(name: "Hall", center: Point2(5,0), width: 4, depth: 4)
    _ = model.document.project.addFloor(name: "Upstairs", copyingLayoutOf: 0)
    let marker = Device(name: "Desk lamp", entityID: "light.study", kind: .lamp,
                        roomID: model.project.floors[1].rooms[0].id, position: .zero)
    model.document.project.devices.append(marker)
    let project = model.project
    let nav = model.navigation3D
    let driver = Scene3DView.Coordinator(model: model)
    let canvas = ExplorationView(frame: CGRect(x: 0, y: 0, width: 900, height: 600))
    canvas.driver = driver
    driver.view = canvas
    nav.driver = driver
    driver.refresh()
    nav.go(driver.framed(.orbit), record: false, animate: false)
    let scene = canvas.scene!
    precondition(scene.rootNode.childNode(withName: "device:\(marker.id)", recursively: false) == nil)
    model.select(.wall(project.allRooms[0].walls[0].id))
    driver.refresh()
    precondition(canvas.scene === scene)
    nav.setMeasuring(true)
    nav.measure(.zero)
    nav.measure(SIMD3(2,3,6))
    precondition(nav.distance3D == 7 && scene.rootNode.childNodes.filter { $0.name == "tape" }.count == 3)
    nav.setMeasuring(false)
    precondition(scene.rootNode.childNodes.allSatisfy { $0.name != "tape" })
    print("3D tape passed")
    let initial = nav.pose
    nav.snap(90, 20)
    precondition(canvas.scene === scene && nav.pose.yaw == 90)
    nav.history(back: true)
    precondition(nav.pose == initial)
    nav.history(back: false)
    precondition(nav.pose.yaw == 90)
    let anchor = SIMD3<Double>(1,0,2)
    let before = nav.pose.eye
    nav.zoom(2)
    var zoom = initial
    zoom.zoom(2, toward: anchor)
    precondition(abs(zoom.eye.x - (initial.eye.x + anchor.x)/2) < 1e-6 && before != nav.pose.eye)
    driver.choose(.iso)
    precondition(canvas.pointOfView?.camera?.usesOrthographicProjection == true && canvas.scene === scene)
    driver.focusRoom(room)
    precondition(nav.pose.focus == room && scene.rootNode.childNodes.contains { $0.opacity < 0.2 })
    driver.choose(.walk)
    var pose = nav.pose
    precondition(pose.eye.y == 1.6 && pose.center == pose.eye && pose.planPoint == .zero)
    pose.walk(keys: ["w","d"], seconds: 1)
    precondition(abs(pose.planPoint.length - 2.2) < 1e-6 && pose.eye.y == 1.6)
    print("Camera history, anchored zoom, focus, isometric and walking passed")
    driver.choose(.stack)
    let levels = canvas.scene!.rootNode.childNodes.filter { $0.name?.hasPrefix("room:") == true }.map { $0.position.y }
    precondition(levels.count == 4 && Set(levels).count == 2)
    let markers = canvas.scene!.rootNode.childNodes.filter { $0.name == "device:\(marker.id)" }
    precondition(markers.count == 1 && abs(markers[0].position.y - levels.max()! - marker.height) < 0.001)
    driver.choose(.orbit)
    let bases = canvas.scene!.rootNode.childNodes.flatMap(\.childNodes).filter { $0.name?.hasPrefix("base:") == true }
    precondition(bases.count == 8 && bases.contains { $0.opacity == 1 })
    nav.snap(0, 90)
    precondition(bases.allSatisfy { $0.opacity == 0 })
    nav.wallStyle = .low
    precondition(bases.allSatisfy { $0.opacity == 1 && abs($0.scale.y * loweredWallHeight - 1.1) < 0.001 })
    nav.wallStyle = .glass
    precondition(bases.allSatisfy { $0.opacity == 0 })
    precondition(model.project == project)
    print("Exploded floors and dynamic cutaway passed")
}

extension PlanCanvasView {
    func checkSplitStudio() {
        let doc = model.document
        let room = doc.project.addRectangularRoom(name: "Studio", center: .zero, width: 6, depth: 4)
        let sofa = doc.project.addFurniture(FurnitureCatalog.make("sofa", at: .zero), toRoom: room)!
        let lamp = Device(name: "Pendant", entityID: "light.pendant", kind: .ceilingLight,
                          roomID: room, position: Point2(1,1))
        doc.project.devices.append(lamp)
        model.mode = .split
        model.showPlan()
        precondition(model.mode == .split && model.mode.showsPlan && model.mode.showsScene)
        let nav = model.navigation3D
        let driver = Scene3DView.Coordinator(model: model)
        let canvas = ExplorationView(frame: CGRect(x: 0, y: 0, width: 340, height: 600))
        driver.view = canvas
        nav.driver = driver
        driver.refresh()
        nav.go(driver.framed(.orbit), record: false, animate: false)
        let scene = canvas.scene!
        let root = scene.rootNode
        let original = model.project
        let narrow = nav.pose
        let oldSize = canvas.bounds.size
        canvas.setFrameSize(CGSize(width: 700, height: 600))
        driver.resize(from: oldSize)
        precondition(nav.pose.distance < narrow.distance)
        nav.zoom(1.5)
        let manual = nav.pose
        canvas.setFrameSize(oldSize)
        driver.resize(from: CGSize(width: 700, height: 600))
        precondition(nav.pose == manual)
        let furniture = root.childNode(withName: "furniture:\(sofa)", recursively: true)!
        let marker = root.childNode(withName: "device:\(lamp.id)", recursively: false)!
        let sun = root.childNodes.compactMap(\.light).first { $0.type == .directional }!
        let bulb = marker.childNodes.compactMap(\.light).first!
        precondition(furniture.childNodes.first?.geometry?.firstMaterial?.lightingModel == .physicallyBased)
        precondition(sun.intensity > 0 && bulb.intensity > 0 && canvas.pointOfView!.camera!.screenSpaceAmbientOcclusionIntensity > 0)
        nav.lighting.hour = 22
        nav.lighting.markers = false
        precondition(sun.intensity == 0 && bulb.intensity > 0 && marker.geometry!.firstMaterial!.transparency == 0)
        nav.lighting.lamps = 0
        precondition(bulb.intensity == 0 && canvas.scene === scene && model.project == original)
        print("Studio lighting and preview isolation passed")

        model.planTransform = PlanTransform(scale: 100, offset: CGPoint(x: 400, y: 400))
        func event(_ type: NSEvent.EventType, _ point: Point2) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: convert(transform.toView(point), to: nil), modifierFlags: [],
                              timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let undo = UndoManager()
        model.undoManager = undo
        undo.beginUndoGrouping()
        mouseDown(with: event(.leftMouseDown, .zero))
        mouseDragged(with: event(.leftMouseDragged, Point2(1,0)))
        driver.refresh()
        precondition(model.selection == .furniture(sofa) && canvas.scene === scene)
        precondition(abs(furniture.position.x - 1) < 0.05)
        mouseUp(with: event(.leftMouseUp, Point2(1,0)))
        undo.endUndoGrouping()
        driver.refresh()
        precondition(model.movingItemIDs.isEmpty && undo.canUndo)
        undo.undo()
        driver.refresh()
        precondition(model.project == original && !undo.canUndo)
        nav.lighting.detailed = false
        precondition(canvas.pointOfView!.camera!.screenSpaceAmbientOcclusionIntensity == 0)
        print("Split live drag and shared undo passed")
    }
}

@main struct Check {
    @MainActor static func main() {
        checkExploration()
        let split = PlanCanvasView(model: EditorModel(document: HouseDocument()))
        split.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
        split.checkSplitStudio()
        let model = EditorModel(document: HouseDocument())
        func accept(_ editor: EditorModel) {
            guard let review = editor.scanReview else { preconditionFailure("Expected a scan preview") }
            editor.commitScan(review, choices: review.initial)
        }
        model.importSampleScan()
        precondition(model.scanReview != nil && model.project.allRooms.isEmpty && model.document.scans.isEmpty)
        model.scanReview = nil
        for _ in 1...3 { model.importSampleScan(); accept(model) }
        precondition(model.document.scans.count == 3)
        print("Three archives passed")
        // Sending a scan again after marking one more device on the phone adds just that device.
        let house = EditorModel(document: HouseDocument())
        var scan = SampleHouse.makeScan()
        let firstData = try! ScanImporter.encode(scan)
        house.importReceivedScan(scan, data: firstData)
        accept(house)
        let roomsBefore = house.project.allRooms, devicesBefore = house.project.devices.count
        scan.rooms[0].devices = (scan.rooms[0].devices ?? []) + [ScanDevice(name: "New Lamp", kind: .lamp, position: Point3(0, 1, 0))]
        house.importReceivedScan(scan, data: try! ScanImporter.encode(scan))
        accept(house)
        precondition(house.project.allRooms == roomsBefore && house.project.devices.count == devicesBefore + 1)
        precondition(house.document.scans.count == 2 && house.alert!.title.hasPrefix("Updated"))
        house.importReceivedScan(scan, data: try! ScanImporter.encode(scan))
        precondition(house.project.devices.count == devicesBefore + 1 && house.document.scans.count == 2 && house.alert!.title == "Already up to date")
        let old = house.project.allRooms[0].furniture[0]
        house.document.project.updateFurniture(old.id) { $0.name = "Custom desk"; $0.material = .metal }
        scan.rooms[0].objects[0].transform[12] += 0.4
        scan.rooms[0].objects.removeLast()
        house.importReceivedScan(scan, data: try! ScanImporter.encode(scan))
        let revision = house.scanReview!
        precondition(revision.changes.count == 2 && revision.initial.selected.isEmpty)
        var choices = revision.initial
        choices.selected.insert(old.id)
        house.commitScan(revision, choices: choices)
        let changed = house.project.furniture(old.id)!
        precondition(changed.name == "Custom desk" && changed.material == .metal && abs(changed.position.x-old.position.x-0.4) < 1e-6)
        precondition(house.project.allRooms[0].furniture.count == roomsBefore[0].furniture.count)
        let fresh = SampleHouse.makeScan()
        house.importReceivedScan(fresh, data: try! ScanImporter.encode(fresh))
        let comparison = house.scanReview!
        var compare = comparison.initial
        compare.comparing = house.project.allRooms[0].id
        compare.selected = []
        let beforeCompare = comparison.proposal(compare)
        precondition(!beforeCompare.changed && beforeCompare.edits.contains { $0.id == old.id })
        compare.selected = [old.id]
        house.commitScan(comparison, choices: compare)
        precondition(house.project.allRooms.count == 1 && house.project.furniture(old.id)?.name == "Custom desk")
        print("Scan review, cancel and selective furniture update passed")
        print("Scan update passed")
        let placement = EditorModel(document: HouseDocument())
        let host = placement.document.project.addRectangularRoom(name: "Bedroom", center: .zero, width: 4, depth: 4)
        let east = placement.project.room(host)!.walls[1]
        _ = placement.document.project.addOpening(Opening(kind: .door, offset: 2, width: 0.81), toWall: east.id)
        var closetScan = SampleHouse.makeScan()
        closetScan.rooms[0].name = "Closet"
        placement.importReceivedScan(closetScan, data: try! ScanImporter.encode(closetScan))
        let closetReview = placement.scanReview!
        let closet = closetReview.incoming[0].id
        var options = closetReview.initial
        let proposed = closetReview.proposal(options)
        precondition(proposed.suggestedParents[closet] == host && proposed.matchDetails[closet] != nil)
        options.parents[closet] = host
        options.cleanup = true
        placement.commitScan(closetReview, choices: options)
        precondition(placement.project.room(closet)?.parentRoomID == host)
        precondition(placement.project.wall(east.id)?.openings[0].linkedOpeningID != nil)
        print("Door alignment and closet suggestion passed")
        let view = PlanCanvasView(model: EditorModel(document: HouseDocument()))
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
        view.checkCanvas()
        let arranging = PlanCanvasView(model: EditorModel(document: HouseDocument()))
        arranging.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
        arranging.checkArranging()
        let zones = PlanCanvasView(model: EditorModel(document: HouseDocument()))
        zones.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
        zones.checkZones()
        let structure = PlanCanvasView(model: EditorModel(document: HouseDocument()))
        structure.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
        structure.checkStructure()
        let annotations = PlanCanvasView(model: EditorModel(document: HouseDocument()))
        annotations.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
        annotations.checkAnnotations()
        let library = PlanCanvasView(model: EditorModel(document: HouseDocument()))
        library.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
        library.checkLibraryAndCurves()
        let closets = PlanCanvasView(model: EditorModel(document: HouseDocument()))
        closets.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
        closets.checkClosets()
        let roomTools = PlanCanvasView(model: EditorModel(document: HouseDocument()))
        roomTools.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
        roomTools.checkRoomTools()
    }
}
