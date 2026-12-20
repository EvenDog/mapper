// Editor-only lighting. Saved dashboard pictures continue to use SceneBuilder's neutral rig.
import AppKit
import MapperCore
import MapperRender
import SceneKit
import SwiftUI

struct StudioSettings: Equatable {
    var hour = 14.0
    var orientation = 0.0
    var lamps = 0.65
    var detailed = true
    var markers = true
    var latitude = 40.0
    var declination = 0.0
    var interiorShadows = true
    // Solar time, with noon at 12. Rotate the horizontal vector to match the plan.
    var sunlight: (altitude: Double, bearing: Double) {
        let lat = latitude * .pi / 180, dec = declination * .pi / 180
        let h = (hour - 12) * .pi / 12
        let up = sin(lat) * sin(dec) + cos(lat) * cos(dec) * cos(h)
        let south = sin(lat) * cos(dec) * cos(h) - cos(lat) * sin(dec)
        let east = -cos(dec) * sin(h)
        return (asin(max(-1, min(1, up))), atan2(east, south) + orientation * .pi / 180)
    }
    var daylight: Double { max(0, sin(sunlight.altitude)) }
}

struct StudioPanel: View {
    @Binding var settings: StudioSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Lighting preview").font(.headline)
                Spacer()
                Button("Reset") { settings = StudioSettings() }.controlSize(.small)
            }
            HStack {
                ForEach([("Morning", 8.0), ("Day", 13.0), ("Sunset", 17.5), ("Night", 22.0)], id: \.0) { label, hour in
                    Button(label) { settings.hour = hour }.controlSize(.small)
                }
            }
            HStack {
                Text("Time of day")
                Spacer()
                Text(String(format: "%02d:%02d", Int(settings.hour), Int(settings.hour * 60) % 60))
                    .monospacedDigit()
            }
            Slider(value: $settings.hour, in: 0...23.75, step: 0.25).accessibilityLabel("Time of day")
            HStack {
                Text("Sun direction")
                Slider(value: $settings.orientation, in: -180...180, step: 5)
                Text("\(Int(settings.orientation))°").monospacedDigit()
            }
            HStack {
                Text("Interior lights")
                Slider(value: $settings.lamps, in: 0...1)
                Text(settings.lamps.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
            }
            DisclosureGroup("Sun path and shadows") {
                Picker("Season", selection: $settings.declination) {
                    Text("December").tag(-23.44)
                    Text("Equinox").tag(0.0)
                    Text("June").tag(23.44)
                }
                HStack {
                    Text("Latitude")
                    Slider(value: $settings.latitude, in: -80...80, step: 1)
                    Text("\(Int(abs(settings.latitude)))° \(settings.latitude < 0 ? "S" : "N")").monospacedDigit()
                }
                Text("Approximate solar time · Noon at 12:00").font(.caption).foregroundStyle(.secondary)
                Toggle("Ceiling light shadows", isOn: $settings.interiorShadows).disabled(!settings.detailed)
            }
            Toggle("Detailed materials and contact shadows", isOn: $settings.detailed)
            Toggle("Show device markers", isOn: $settings.markers)
            Divider()
            LiveStatus()
            Text("The slider scales preview brightness, including live lamps. These controls never operate real devices.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(width: 320)
    }
}

@MainActor
final class StudioLighting {
    private var fixtures: [(SCNLight, String)] = []
    private var shades: [(SCNMaterial, String)] = []
    private var markers: [(node: SCNNode, id: String, original: Any?)] = []
    private var live: [String: HAEntity]?
    private var offlinePreview = false
    private var badges = [ObjectIdentifier: SCNNode]()
    private var sun: SCNNode?
    private var ambient: SCNLight?
    private var lightTarget = SCNVector3Zero
    private var radius = 1.0

    // The graph is indexed once per scene. Adjusting the time never regenerates geometry.
    func prepare(_ scene: SCNScene, project: HouseProject, detailed: Bool) {
        fixtures = []; shades = []; markers = []; badges = [:]
        let children = scene.rootNode.childNodes
        sun = children.first { $0.light?.type == .directional }
        ambient = children.first { $0.light?.type == .ambient }?.light
        // Fit the shadow map to the house, independent of the camera's long clipping range.
        let bounds = scene.rootNode.boundingSphere
        lightTarget = bounds.center
        radius = max(1, Double(bounds.radius) * 1.1)
        sun?.light?.automaticallyAdjustsShadowProjection = false
        sun?.light?.orthographicScale = radius
        sun?.light?.zNear = 0.1
        sun?.light?.zFar = radius * 4
        scene.lightingEnvironment.contents = detailed ? StudioTextures.sky : nil
        var litItems = Set<UUID>()
        for node in children {
            guard let part = SceneBuilder.parse(nodeName: node.name), part.type == "room",
                  let room = project.room(part.id) else { continue }
            for child in node.childNodes {
                guard let element = SceneBuilder.parse(nodeName: child.name) else { continue }
                if element.type == "furniture", let item = room.furniture.first(where: { $0.id == element.id }) {
                    let parts = FurnitureCatalog.item(item.kind).parts(for: item)
                    for (piece, spec) in zip(child.childNodes, parts) {
                        guard let m = piece.geometry?.firstMaterial else { continue }
                        if spec.role == .glow {
                            let id = project.devices.first {
                                $0.furnitureID == item.id && $0.hasValidEntityID && [.lamp, .light, .ceilingLight].contains($0.kind)
                            }?.entityID ?? ""
                            shades.append((m, id))
                            if litItems.insert(item.id).inserted {
                                fixture(on: child, height: piece.position.y, ceiling: false, id: id)
                            }
                        } else if detailed {
                            let finish: FurnitureMaterial
                            switch spec.role {
                            case .metal: finish = .metal
                            case .timber: finish = .wood
                            case .primary, .secondary: finish = item.material
                            default: finish = .plastic
                            }
                            surface(m, finish)
                        }
                    }
                } else if detailed && element.type == "room", let m = child.geometry?.firstMaterial {
                    m.lightingModel = .physicallyBased
                    let type = room.flooring.type
                    m.roughness.contents = type == .tile ? 0.26 : type == .wood ? 0.45 : 0.89
                    if child.boundingBox.min.y < 0.01 && type != .image {
                        StudioTextures.apply(to: m, finish: type == .carpet ? .fabric : type == .wood ? .wood : .stone)
                    }
                } else if detailed {
                    for piece in child.childNodes {
                        for material in piece.geometry?.materials ?? [] {
                            material.lightingModel = .physicallyBased
                            material.roughness.contents = material.transparency < 1 ? 0.09 : 0.79
                        }
                    }
                }
            }
        }
        for node in children {
            guard let part = SceneBuilder.parse(nodeName: node.name), part.type == "device",
                  let device = project.devices.first(where: { $0.id == part.id }) else { continue }
            let id = device.hasValidEntityID ? device.entityID : ""
            markers.append((node, id, node.geometry?.firstMaterial?.diffuse.contents))
            guard [.lamp, .ceilingLight, .light].contains(device.kind),
                  device.furnitureID.map({ !litItems.contains($0) }) ?? true else { continue }
            fixture(on: node, height: device.kind == .ceilingLight ? -0.12 : 0, ceiling: device.kind == .ceilingLight, id: id)
        }
    }

    private func fixture(on node: SCNNode, height: Double, ceiling: Bool, id: String) {
        let source = SCNNode()
        let light = SCNLight()
        light.type = ceiling ? .spot : .omni
        if ceiling {
            source.eulerAngles.x = -.pi / 2
            light.spotInnerAngle = 72
            light.spotOuterAngle = 126
            light.zNear = 0.05
            light.zFar = 5
            light.shadowMapSize = CGSize(width: 1024, height: 1024)
            light.shadowRadius = 4
            light.shadowSampleCount = 12
            light.shadowBias = 0.01
            light.shadowColor = NSColor.black.withAlphaComponent(0.48)
        }
        light.attenuationStartDistance = ceiling ? 0.55 : 0.25
        light.attenuationEndDistance = ceiling ? 4.6 : 2.7
        light.attenuationFalloffExponent = 2
        source.light = light
        source.position.y = height
        node.addChildNode(source)
        fixtures.append((light, id))
    }

    func setLive(_ states: [String: HAEntity]?, offlinePreview: Bool) -> Bool {
        guard states != live || offlinePreview != self.offlinePreview else { return false }
        self.offlinePreview = offlinePreview
        let previous = live
        live = states
        for marker in markers where previous == nil || states == nil || previous?[marker.id] != states?[marker.id] {
            badges.removeValue(forKey: ObjectIdentifier(marker.node))?.removeFromParentNode()
        }
        return true
    }

    private func rgb(_ id: String) -> NSColor? {
        guard let info = live?[id]?.attributes, let c = info.rgb, c.count == 3,
              info.colorMode != "color_temp", info.kelvin == nil else { return nil }
        return NSColor(srgbRed: CGFloat(c[0]) / 255, green: CGFloat(c[1]) / 255, blue: CGFloat(c[2]) / 255, alpha: 1)
    }

    private func power(_ id: String) -> Double {
        guard let live, !id.isEmpty else { return 1 }
        return live[id]?.power ?? (offlinePreview ? 1 : 0)
    }

    private func badge(_ text: String) -> SCNNode {
        let caption = NSAttributedString(string: text.count > 18 ? String(text.prefix(17)) + "…" : text,
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 28, weight: .semibold), .foregroundColor: NSColor.white])
        let size = NSSize(width: ceil(caption.size().width) + 32, height: 52)
        let image = NSImage(size: size, flipped: false) { bounds in
            NSColor(white: 0.08, alpha: 0.9).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16).fill()
            caption.draw(at: NSPoint(x: 16, y: (52 - caption.size().height) / 2))
            return true
        }
        let plane = SCNPlane(width: size.width / 200, height: 0.26)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = image
        material.isDoubleSided = true
        plane.materials = [material]
        let label = SCNNode(geometry: plane)
        label.name = "live-reading"
        label.castsShadow = false
        label.position.y = 0.28
        let pivot = SCNNode()
        pivot.constraints = [SCNBillboardConstraint()]
        pivot.addChildNode(label)
        return pivot
    }

    private func surface(_ material: SCNMaterial, _ finish: FurnitureMaterial) {
        material.lightingModel = .physicallyBased
        let roughness: Double
        switch finish {
        case .fabric: roughness = 0.96
        case .wood: roughness = 0.48
        case .stone: roughness = 0.38
        case .glass: roughness = 0.08
        case .metal: roughness = 0.27; material.metalness.contents = 0.78
        case .plastic: roughness = 0.41
        }
        material.roughness.contents = roughness
        StudioTextures.apply(to: material, finish: finish)
    }

    func apply(_ settings: StudioSettings, scene: SCNScene, camera: SCNCamera) {
        let day = settings.daylight
        let twilight = min(1, day * 2.5)
        let (altitude, bearing) = settings.sunlight
        sun?.eulerAngles = SCNVector3(-altitude, bearing, 0)
        let reach = radius * 2
        sun?.position = SCNVector3(lightTarget.x + reach * cos(altitude) * sin(bearing),
                                   lightTarget.y + reach * sin(altitude),
                                   lightTarget.z + reach * cos(altitude) * cos(bearing))
        sun?.light?.color = NSColor(srgbRed: 1, green: 0.57 + 0.4 * twilight, blue: 0.33 + 0.59 * twilight, alpha: 1)
        sun?.light?.intensity = 590 * sqrt(day)
        sun?.light?.castsShadow = day > 0.01
        sun?.light?.shadowMode = .forward
        sun?.light?.shadowRadius = settings.detailed ? 4 : 1
        sun?.light?.shadowSampleCount = settings.detailed ? 16 : 4
        sun?.light?.shadowColor = NSColor.black.withAlphaComponent(0.46)
        ambient?.color = NSColor(srgbRed: 0.62 + 0.35 * twilight, green: 0.74 + 0.24 * twilight, blue: 1, alpha: 1)
        ambient?.intensity = 135 + 260 * twilight
        scene.lightingEnvironment.intensity = 0.19 + 0.55 * twilight
        scene.background.contents = NSColor(srgbRed: 0.095 + 0.83 * twilight, green: 0.12 + 0.82 * twilight,
                                            blue: 0.18 + 0.78 * twilight, alpha: 1)
        camera.screenSpaceAmbientOcclusionIntensity = settings.detailed ? 0.58 : 0
        camera.screenSpaceAmbientOcclusionRadius = 0.36
        camera.screenSpaceAmbientOcclusionBias = 0.018
        // Compensate for bright daylight without forcing the user to readjust the lamps.
        let power = settings.lamps * (1.7 - 1.15 * twilight)
        // Limit simultaneous shadow maps when previewing a whole house.
        var shadowSlots = settings.detailed && settings.interiorShadows ? 2 : 0
        for (light, id) in fixtures {
            light.intensity = power * self.power(id) * (light.attenuationEndDistance > 3 ? 10 : 4)
            if light.type == .spot {
                light.castsShadow = light.intensity > 0 && shadowSlots > 0
                if light.castsShadow { shadowSlots -= 1 }
            }
            if let color = rgb(id) {
                light.color = color
                light.temperature = 6500
            } else if let kelvin = live?[id]?.attributes.kelvin, (1000...40000).contains(kelvin) {
                light.color = NSColor.white
                light.temperature = CGFloat(kelvin)
            } else {
                light.color = NSColor(srgbRed: 1, green: 0.79, blue: 0.55, alpha: 1)
                light.temperature = 6500
            }
        }
        updateShades(settings)
        // Hide only the geometry. A hidden parent would turn off the light as well.
        for (node, id, original) in markers {
            guard let material = node.geometry?.firstMaterial else { continue }
            material.transparency = settings.markers ? 1 : 0
            guard let live, !id.isEmpty, !offlinePreview || live[id] != nil else {
                material.diffuse.contents = original
                continue
            }
            let entity = live[id]
            let color: NSColor
            switch entity?.state {
            case nil: color = .systemRed
            case "unavailable", "unknown": color = .systemOrange
            case "off", "closed", "idle": color = .systemGray
            case "on" where entity?.domain == "light": color = .systemYellow
            default: color = .systemTeal
            }
            material.diffuse.contents = color
            let key = ObjectIdentifier(node)
            if badges[key] == nil && settings.markers {
                let label = badge(entity?.reading ?? "Missing")
                badges[key] = label
                node.addChildNode(label)
            }
            badges[key]?.isHidden = !settings.markers
        }
    }

    func updateShades(_ settings: StudioSettings) {
        for (shade, id) in shades {
            let intensity = settings.lamps * power(id)
            if let color = rgb(id) {
                shade.emission.contents = color.blended(withFraction: 1 - intensity, of: .black)
                continue
            }
            // Approximate the warm-to-daylight shift on the visible shade as well.
            let mix = min(1, max(0, (Double(live?[id]?.attributes.kelvin ?? 2700) - 2700) / 3800))
            shade.emission.contents = NSColor(srgbRed: intensity, green: intensity * (0.79 + 0.21 * mix),
                                               blue: intensity * (0.44 + 0.56 * mix), alpha: 1)
        }
    }
}

// Small seamless monochrome maps preserve the user's base colour and imported floor images.
enum StudioTextures {
    static let sky: CGImage? = {
        guard let ctx = context(width: 256, height: 128) else { return nil }
        for y in 0..<128 {
            let t = Double(y) / 127
            let v = 0.35 + 0.57 * t
            ctx.setFillColor(CGColor(srgbRed: v, green: v, blue: min(1, v + t * 0.08), alpha: 1))
            ctx.fill(CGRect(x: 0, y: y, width: 256, height: 1))
        }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 48, y: 58, width: 35, height: 34))
        return ctx.makeImage()
    }()

    private static func context(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
    }

    static let grain = pattern(.wood)
    static let weave = pattern(.fabric)
    static let mineral = pattern(.stone)

    static func map(for finish: FurnitureMaterial) -> CGImage? {
        switch finish {
        case .wood: grain
        case .fabric: weave
        case .stone: mineral
        default: nil
        }
    }

    static func apply(to m: SCNMaterial, finish: FurnitureMaterial) {
        guard let texture = map(for: finish) else { return }
        m.multiply.contents = texture
        m.multiply.wrapS = .repeat
        m.multiply.wrapT = .repeat
        m.multiply.mipFilter = .linear
    }

    private static func pattern(_ finish: FurnitureMaterial) -> CGImage? {
        let n = 256
        guard let ctx = context(width: n, height: n), let data = ctx.data else { return nil }
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var state: UInt64 = 31
        for y in 0..<n {
            for x in 0..<n {
                state = state &* 6364136223846793005 &+ 1
                let noise = Double(state >> 56) / 255
                let u = Double(x) * 2 * .pi / Double(n), v = Double(y) * 2 * .pi / Double(n)
                let shade: Double
                switch finish {
                case .wood:
                    let warp = 2 * sin(u + 2 * sin(v)) + sin(2*u + v)
                    shade = 11 + 7 * sin(43*v + warp) + 4 * sin(91*v + 2*warp) + 7 * noise
                case .fabric: shade = 12 + 5 * sin(64*u) + 5 * sin(64*v) + 12 * noise
                default: shade = 5 + 3 * sin(2*u + sin(5*v)) + 13 * noise
                }
                let offset = 4 * (y*n + x)
                let value = UInt8(255 - shade)
                pixels[offset] = value; pixels[offset+1] = value; pixels[offset+2] = value; pixels[offset+3] = 255
            }
        }
        return ctx.makeImage()
    }
}
