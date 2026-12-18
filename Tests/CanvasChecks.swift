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
    }
}
@main struct Check {
    @MainActor static func main() {
        let model = EditorModel(document: HouseDocument())
        for _ in 1...3 { model.importSampleScan() }
        precondition(model.document.scans.count == 3)
        print("Three archives passed")
        let view = PlanCanvasView(model: EditorModel(document: HouseDocument()))
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
        view.checkCanvas()
    }
}
