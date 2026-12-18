// ViewRenderer.swift
// Turns a saved view into a finished picture, and writes a complete Home Assistant export
// folder (pictures + YAML + instructions). Pictures contain only the house: device controls
// are separate live elements that Home Assistant draws on top.

import CoreGraphics
import Foundation
import MapperCore
import Metal
import SceneKit

public enum RenderError: LocalizedError {
    case cannotRender(String)
    public var errorDescription: String? {
        switch self { case .cannotRender(let name): "Could not render the view “\(name)”." }
    }
}

public enum ViewRenderer {

    /// Renders a saved view at its saved size (or at `width`×`height` for an on-screen preview).
    public static func image(project: HouseProject, textures: [String: Data], view: SavedView,
                             width: Int? = nil, height: Int? = nil) throws -> CGImage {
        let w = width ?? view.imageWidth, h = height ?? view.imageHeight
        guard let proj = project.projection(for: view, width: Double(w), height: Double(h)),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw RenderError.cannotRender(view.name)
        }
        // Bitmap contexts start with y pointing up; flip so y points down like the floor plan.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        // Text and line sizes are designed for a 1000-pixel-wide picture and scale with the real size.
        let k = CGFloat(w) / 1000

        switch view.mode {
        case .plan2D:
            ctx.setFillColor(CGColor(gray: 0.97, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            var options = PlanOptions()
            options.units = project.units
            options.scope = view.scope
            options.showDevices = false          // devices are live Home Assistant elements, never painted in
            options.showRoomLabels = false       // labels are added below, the same way for 2D and 3D
            options.showWallLengths = false
            options.showGrid = false
            PlanRenderer(project: project, textures: textures)
                .draw(in: ctx, transform: PlanTransform(proj), options: options, visible: CGRect(x: 0, y: 0, width: w, height: h))

        case .dollhouse3D:
            var options = SceneOptions()
            options.scope = view.scope
            options.loweredWalls = project.loweredWalls(for: view)
            options.showCeilings = view.showCeilings
            let scene = SceneBuilder.scene(project: project, textures: textures, options: options)
            let camera = SceneBuilder.cameraNode(for: proj)
            scene.rootNode.addChildNode(camera)
            let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
            renderer.scene = scene
            renderer.pointOfView = camera
            renderer.autoenablesDefaultLighting = false
            let snapshot = renderer.snapshot(atTime: 0, with: CGSize(width: w, height: h), antialiasingMode: .multisampling4X)
            #if os(macOS)
            let cg = snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil)
            #else
            let cg = snapshot.cgImage
            #endif
            guard let cg else { throw RenderError.cannotRender(view.name) }
            // Drawing an image into a flipped context would turn it upside-down, so un-flip just for this.
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.restoreGState()
        }

        if view.showRoomLabels {
            if view.scope == .wholeHouse {
                // One label in the middle of each room.
                for label in project.roomLabelPlacements(for: view) {
                    drawText(ctx, label.name, center: CGPoint(x: label.x * Double(w), y: label.y * Double(h)), size: 17 * k,
                             color: CGColor(gray: 0.1, alpha: 1), bold: true, background: CGColor(gray: 1, alpha: 0.72))
                }
            } else if let label = project.roomLabelPlacements(for: view).first {
                // A single-room picture is mostly seen on a phone, where it is shown much smaller:
                // one large title at the top stays readable and keeps the room itself uncovered.
                drawText(ctx, label.name, center: CGPoint(x: Double(w) / 2, y: Double(h) * 0.065), size: 34 * k,
                         color: CGColor(gray: 0.1, alpha: 1), bold: true, background: CGColor(gray: 1, alpha: 0.72))
            }
        }
        guard let image = ctx.makeImage() else { throw RenderError.cannotRender(view.name) }
        return image
    }

    /// Renders the chosen views and writes the whole export folder. Returns the manifest describing it.
    /// The folder's own files are replaced; anything else in the folder is left alone.
    @discardableResult
    public static func writeExport(project: HouseProject, textures: [String: Data], views: [SavedView],
                                   to folder: URL, generatedAt: Date = Date()) throws -> ExportManifest {
        let fm = FileManager.default
        let imageDir = folder.appendingPathComponent(HAExporter.imageFolder(for: project))
        try fm.createDirectory(at: imageDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: folder.appendingPathComponent("cards"), withIntermediateDirectories: true)

        var exported: [ExportedView] = []
        for (view, stem) in zip(views, HAExporter.fileStems(for: views.map(\.name))) {
            let image = try Self.image(project: project, textures: textures, view: view)
            guard let data = jpegData(from: image) else { throw RenderError.cannotRender(view.name) }
            let fileName = stem + ".jpg"
            try data.write(to: imageDir.appendingPathComponent(fileName))
            exported.append(ExportedView(view: view, imageFileName: fileName, imageHash: shortHash(data),
                                         controls: project.controlPlacements(for: view),
                                         roomLabels: project.roomLabelPlacements(for: view)))
        }
        let files = HAExporter.files(project: project, views: exported, generatedAt: generatedAt)
        for (path, text) in files.textFiles {
            try text.write(to: folder.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        try HAExporter.encodeManifest(files.manifest).write(to: folder.appendingPathComponent("export.json"))
        return files.manifest
    }
}
