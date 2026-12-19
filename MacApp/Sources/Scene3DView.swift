// Scene3DView.swift
// The 3D model view. SceneKit's built-in camera control provides orbit (drag), pan
// (two-finger drag or Option-drag) and zoom (pinch/scroll). A click selects whatever is
// under the cursor; with "Move" switched on, dragging slides furniture and devices across the floor.
// It shows the very same house model as the 2D canvas — edits in either appear in both.

import AppKit
import MapperCore
import MapperRender
import SceneKit
import SwiftUI

struct Scene3DView: NSViewRepresentable {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable     // keeps the horizon level while orbiting
        view.defaultCameraController.maximumVerticalAngle = 89
        view.defaultCameraController.minimumVerticalAngle = 5
        view.addGestureRecognizer(NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.clicked(_:))))
        let pan = NSPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned(_:)))
        pan.isEnabled = false
        view.addGestureRecognizer(pan)
        context.coordinator.view = view
        context.coordinator.movePan = pan
        context.coordinator.rebuild(resetCamera: true)
        context.coordinator.startWatchingCamera()
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        view.allowsCameraControl = !model.moveIn3D
        c.movePan?.isEnabled = model.moveIn3D
        let resetRequested = c.lastResetFlag != model.resetCamera3D || c.lastScope != model.scope
        c.lastResetFlag = model.resetCamera3D
        c.lastScope = model.scope
        c.rebuild(resetCamera: resetRequested)
    }

    static func dismantleNSView(_ view: SCNView, coordinator: Coordinator) {
        coordinator.timer?.invalidate()
    }

    /// The coordinator is the helper object that receives clicks/drags from the AppKit view.
    @MainActor
    final class Coordinator: NSObject {
        let model: EditorModel
        weak var view: SCNView?
        weak var movePan: NSPanGestureRecognizer?
        var timer: Timer?
        var lastResetFlag = false
        var lastScope: ViewScope = .wholeHouse
        private var lastCutawaySector = Int.min
        /// The item being dragged in Move mode. `height` is the level of the invisible plane the drag slides along.
        private var dragging: (type: String, id: UUID, grabOffset: Point2, height: Double)?

        init(model: EditorModel) { self.model = model }

        /// Rebuilds the 3D scene from the model, keeping the camera where the user left it.
        func rebuild(resetCamera: Bool) {
            guard let view else { return }
            let project = model.project
            var options = SceneOptions()
            options.scope = model.scope
            options.showCeilings = model.showCeilings
            options.showDeviceMarkers = true
            options.selection = model.selectionIDs

            // Reuse the saved-view maths to decide the starting camera and which walls to lower.
            var framing = SavedView(name: "editor", scope: model.scope, mode: .dollhouse3D)
            framing.yawDegrees = model.camera3DYaw
            framing.pitchDegrees = model.camera3DPitch
            framing.hideWallsFacingCamera = model.cutaway
            options.loweredWalls = project.loweredWalls(for: framing)

            let scene = SceneBuilder.scene(project: project, textures: model.document.textures, options: options)
            let camera: SCNNode
            if !resetCamera, let existing = view.pointOfView {
                camera = SCNNode()
                camera.camera = existing.camera
                camera.transform = existing.transform
            } else if let proj = project.projection(for: framing, width: max(100, view.bounds.width), height: max(100, view.bounds.height)) {
                camera = SceneBuilder.cameraNode(for: proj)
                let bounds = project.bounds(of: model.scope)?.bounds
                view.defaultCameraController.target = SCNVector3(bounds?.center.x ?? 0, 0.5, bounds?.center.y ?? 0)
            } else {
                camera = SCNNode()
                camera.camera = SCNCamera()
                camera.position = SCNVector3(0, 10, 10)
                camera.look(at: SCNVector3(0, 0, 0))
            }
            scene.rootNode.addChildNode(camera)
            view.scene = scene
            view.pointOfView = camera
        }

        /// Twice a second, note which way the camera faces. That keeps "Save as Dashboard View" in step
        /// with what you see, and re-does the wall cutaway when you have orbited round to another side.
        func startWatchingCamera() {
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.cameraTick() }
            }
        }

        private func cameraTick() {
            guard let node = view?.pointOfView else { return }
            // The camera looks along its −Z axis; "toward the camera" is therefore its +Z axis.
            let back = node.simdWorldFront * -1
            let yaw = Double(atan2(back.x, back.z)) * 180 / .pi
            let pitch = Double(asin(max(-1, min(1, back.y)))) * 180 / .pi
            model.camera3DYaw = yaw
            model.camera3DPitch = max(5, min(89, pitch))
            let sector = Int((yaw / 30).rounded())
            if model.cutaway, sector != lastCutawaySector, dragging == nil {
                lastCutawaySector = sector
                rebuild(resetCamera: false)
            }
        }

        @objc func clicked(_ gesture: NSClickGestureRecognizer) {
            guard let view else { return }
            let hits = view.hitTest(gesture.location(in: view), options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            // Prefer small things over the surfaces behind them: device, furniture, wall, then the room's floor.
            let parsed = hits.compactMap { SceneBuilder.parse(nodeName: $0.node.name) }
            let rank = ["device": 0, "furniture": 1, "wall": 2, "room": 3]
            guard let first = parsed.first else { model.select(nil); return }
            let best = parsed.prefix(3).min { (rank[$0.type] ?? 9) < (rank[$1.type] ?? 9) } ?? first
            let pick = (rank[best.type] ?? 9) < (rank[first.type] ?? 9) && best.type == "device" ? best : first
            switch pick.type {
            case "device": model.select(.device(pick.id))
            case "furniture": model.select(.furniture(pick.id))
            case "wall": model.select(.wall(pick.id))
            case "room": model.select(.room(pick.id))
            default: model.select(nil)
            }
        }

        /// Where the mouse ray meets a horizontal plane at the given height (house coordinates).
        private func floorPoint(at location: CGPoint, height: Double) -> Point2? {
            guard let view else { return nil }
            let near = view.unprojectPoint(SCNVector3(location.x, location.y, 0))
            let far = view.unprojectPoint(SCNVector3(location.x, location.y, 1))
            let dy = Double(far.y - near.y)
            guard abs(dy) > 1e-9 else { return nil }
            let t = (height - Double(near.y)) / dy
            guard t > 0 else { return nil }
            return Point2(Double(near.x) + Double(far.x - near.x) * t, Double(near.z) + Double(far.z - near.z) * t)
        }

        @objc func panned(_ gesture: NSPanGestureRecognizer) {
            guard let view else { return }
            let location = gesture.location(in: view)
            switch gesture.state {
            case .began:
                let hits = view.hitTest(location, options: nil).compactMap { SceneBuilder.parse(nodeName: $0.node.name) }
                guard let hit = hits.first(where: { $0.type == "furniture" || $0.type == "device" }),
                      let world = floorPoint(at: location, height: 0) else { return }
                if hit.type == "furniture", let loc = model.project.furnitureLocation(hit.id) {
                    let room = model.project.floors[loc.path.floor].rooms[loc.path.room]
                    dragging = (hit.type, hit.id, room.toLocal(world) - room.furniture[loc.index].position, 0)
                    model.select(.furniture(hit.id))
                } else if hit.type == "device" {
                    // Slide a device along a plane at its own height, so it stays under the cursor (think: a ceiling light).
                    let height = model.project.devices.first { $0.id == hit.id }.flatMap { model.project.worldPosition(of: $0) }?.y ?? 0
                    dragging = (hit.type, hit.id, .zero, height)
                    model.select(.device(hit.id))
                }
                model.beginDrag()
            case .changed:
                guard let dragging, let world = floorPoint(at: location, height: dragging.height) else { return }
                model.drag { p in
                    if dragging.type == "furniture", let loc = p.furnitureLocation(dragging.id) {
                        let room = p.floors[loc.path.floor].rooms[loc.path.room]
                        p.updateFurniture(dragging.id) { $0.position = room.toLocal(world) - dragging.grabOffset }
                    } else if let i = p.devices.firstIndex(where: { $0.id == dragging.id }),
                              let roomID = p.roomID(at: world, onFloor: self.model.floorIndex) ?? p.devices[i].roomID, let room = p.room(roomID) {
                        p.devices[i].furnitureID = nil
                        p.devices[i].roomID = roomID
                        p.devices[i].position = room.toLocal(world)
                    }
                }
            case .ended, .cancelled:
                if let dragging { model.endDrag(dragging.type == "furniture" ? "Move Furniture" : "Move Device") }
                dragging = nil
            default: break
            }
        }
    }
}
