// HAExport.swift
// Writes the text files of a Home Assistant export: the dashboard YAML, one YAML file per
// card, the install instructions, a manifest, and an offline preview page.
// (YAML is the indented plain-text format Home Assistant uses for dashboard configuration.)
//
// The pictures themselves are rendered elsewhere (MapperRender); this file only needs to know
// each picture's file name and where every device control sits on it.
//
// The dashboard uses Home Assistant's built-in "Picture Elements" card: a background image with
// live elements on top. The image never contains device states — each device is a separate
// `state-icon` element that Home Assistant itself keeps up to date and makes tappable.

import Foundation

/// One zone's glow picture in an export: a see-through image of just that area, laid over the view.
public struct ExportedZone: Codable, Equatable, Sendable {
    public var name: String
    public var entityID: String
    public var imageFileName: String
    public var imageHash: String
    /// The centre of the glow picture and its width, as fractions of the view's picture.
    public var x: Double
    public var y: Double
    public var width: Double

    public init(name: String, entityID: String, imageFileName: String, imageHash: String, x: Double, y: Double, width: Double) {
        self.name = name; self.entityID = entityID; self.imageFileName = imageFileName; self.imageHash = imageHash
        self.x = x; self.y = y; self.width = width
    }
}

/// One rendered picture plus everything that sits on top of it.
public struct ExportedView: Codable, Equatable, Sendable {
    public var viewID: UUID
    public var name: String
    public var scope: ViewScope
    public var mode: ViewMode
    public var imageFileName: String
    public var imageWidth: Int
    public var imageHeight: Int
    /// Fingerprint of the image file; changes whenever the picture changes.
    public var imageHash: String
    public var iconSize: Double
    public var controls: [ControlPlacement]
    public var roomLabels: [RoomLabelPlacement]
    public var zones: [ExportedZone]

    public init(view: SavedView, imageFileName: String, imageHash: String,
                controls: [ControlPlacement], roomLabels: [RoomLabelPlacement], zones: [ExportedZone] = []) {
        viewID = view.id; name = view.name; scope = view.scope; mode = view.mode
        self.imageFileName = imageFileName
        imageWidth = view.imageWidth; imageHeight = view.imageHeight
        self.imageHash = imageHash; iconSize = view.iconSize
        self.controls = controls; self.roomLabels = roomLabels; self.zones = zones
    }
}

/// The record written to `export.json`: what was exported, when, and from which project.
public struct ExportManifest: Codable, Equatable, Sendable {
    public var projectID: UUID
    public var projectName: String
    public var generatedAt: Date
    public var dashboardPath: String
    public var imageURLPrefix: String
    public var views: [ExportedView]
    public var skippedDevices: [String]
}

public struct HAExportFiles: Sendable {
    /// Relative path inside the export folder → text contents.
    public var textFiles: [String: String]
    public var manifest: ExportManifest
}

public enum HAExporter {

    /// Single-name convenience retained for older callers.
    @available(*, deprecated, message: "Use fileStems(for:) for unique names across a whole export.")
    public static func fileStem(for view: SavedView) -> String { slug(view.name) }

    /// Folder inside the export where images go. Mirrors where they live in Home Assistant:
    /// `<config>/www/mapper/<project>/` which Home Assistant serves at `/local/mapper/<project>/`.
    public static func imageFolder(for project: HouseProject) -> String {
        "www/\(slug(project.homeAssistant.assetFolder))/\(slug(project.name))"
    }

    static func imageURLPrefix(for project: HouseProject) -> String {
        "/local/\(slug(project.homeAssistant.assetFolder))/\(slug(project.name))"
    }

    /// Allocate names once in export order, including collisions with numbered names.
    public static func fileStems(for names: [String]) -> [String] {
        var used = Set<String>()
        return names.map { name in
            let base = slug(name)
            var stem = base
            var number = 2
            while !used.insert(stem).inserted {
                stem = "\(base)-\(number)"
                number += 1
            }
            return stem
        }
    }

    /// Builds every text file of the export.
    public static func files(project: HouseProject, views: [ExportedView], generatedAt: Date = Date()) -> HAExportFiles {
        let stems = Dictionary(zip(views.map(\.viewID), fileStems(for: views.map(\.name))), uniquingKeysWith: { first, _ in first })
        let dashboardPath = slug(project.homeAssistant.dashboardPath)
        let prefix = imageURLPrefix(for: project)
        // Whole-house views come first so the overview is the dashboard's first tab.
        let ordered = views.filter { !$0.scope.isRoom } + views.filter { $0.scope.isRoom }

        var skipped = project.devices.filter { !$0.hasValidEntityID }.map {
            $0.entityID.isEmpty ? "\($0.name) (no entity ID)" : "\($0.name) (“\($0.entityID)” is not a \($0.kind.entityHint) ID)"
        }
        skipped += project.allRooms.flatMap(\.zoneList).filter { !$0.hasValidEntityID }.map {
            $0.entityID.isEmpty ? "Zone \($0.name) (no entity ID)" : "Zone \($0.name) (“\($0.entityID)” is not an on/off entity)"
        }
        let locksToggle = project.homeAssistant.locksToggleOnTap ?? false

        var files: [String: String] = [:]
        var dashboard = "# Generated by Mapper from “\(project.name)”. Re-exporting replaces this file.\n"
        dashboard += "title: \(quoted(project.name))\nviews:\n"
        for view in ordered {
            let card = cardYAML(view: view, allViews: ordered, stems: stems, dashboardPath: dashboardPath, imagePrefix: prefix, locksToggleOnTap: locksToggle)
            dashboard += "  - title: \(quoted(view.name))\n"
            dashboard += "    path: \(stems[view.viewID] ?? slug(view.name))\n"
            dashboard += "    type: panel\n"       // panel = one card filling the whole screen
            dashboard += "    cards:\n"
            dashboard += indent(card, by: 6, firstLinePrefix: "- ")
            files["cards/\(stems[view.viewID] ?? slug(view.name)).yaml"] = "# Picture Elements card for “\(view.name)”. Paste into a Manual card.\n" + card
        }
        for motion in DashboardMotion.allCases {
            files[imageFolder(for: project) + "/" + motion.filename] = motion.svg
        }
        files["dashboard.yaml"] = dashboard

        let manifest = ExportManifest(projectID: project.id, projectName: project.name, generatedAt: generatedAt,
                                      dashboardPath: dashboardPath, imageURLPrefix: prefix,
                                      views: ordered, skippedDevices: skipped)
        files["README.md"] = readme(project: project, manifest: manifest, stems: stems)
        files["preview.html"] = previewHTML(project: project, manifest: manifest)
        return HAExportFiles(textFiles: files, manifest: manifest)
    }

    public static func encodeManifest(_ manifest: ExportManifest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(manifest)
    }

    // MARK: - Card YAML

    /// The Picture Elements card for one view. Elements are drawn in the order they are listed, so the
    /// zone glows come first (underneath), then the navigation buttons, then the device controls on top.
    static func cardYAML(view: ExportedView, allViews: [ExportedView], stems: [UUID: String], dashboardPath: String,
                         imagePrefix: String, locksToggleOnTap: Bool = false) -> String {
        var y = "type: picture-elements\n"
        // `?v=<hash>` makes the address change whenever the picture changes, so devices never show a stale cached image.
        y += "image: \(imagePrefix)/\(view.imageFileName)?v=\(view.imageHash)\n"
        y += "elements:\n"
        let pad = Int((48 - view.iconSize) / 2).clamped(4, 14)   // keeps the tap target about 48px across

        // Zone glows: a see-through picture of the area that only exists while its entity is on.
        // `pointer-events: none` lets taps pass through to whatever is underneath.
        for zone in view.zones {
            y += """
              - type: conditional
                conditions:
                  - condition: state
                    entity: \(zone.entityID)
                    state: "on"
                elements:
                  - type: image
                    image: \(imagePrefix)/\(zone.imageFileName)?v=\(zone.imageHash)
                    title: \(quoted(zone.name))
                    tap_action:
                      action: none
                    hold_action:
                      action: none
                    style:
                      left: \(percent(zone.x))
                      top: \(percent(zone.y))
                      width: \(percent(zone.width))
                      pointer-events: none

            """
        }

        // Navigation: on a whole-house view, a button on each room that has its own view;
        // on a room view, a "home" button back to the overview.
        if !view.scope.isRoom {
            for label in view.roomLabels {
                guard let target = allViews.first(where: { $0.scope == .room(label.roomID) }) else { continue }
                y += """
                  - type: icon
                    icon: mdi:arrow-expand-all
                    title: \(quoted("Open \(label.name)"))
                    tap_action:
                      action: navigate
                      navigation_path: /\(dashboardPath)/\(stems[target.viewID] ?? slug(target.name))
                    style:
                      left: \(percent(label.x))
                      top: \(percent(min(0.97, label.y + 0.055)))
                      --mdc-icon-size: 20px
                      padding: 8px
                      border-radius: 50%
                      color: "#37474f"
                      background: rgba(255, 255, 255, 0.72)

                """
            }
        } else if let home = overview(for: view, in: allViews) {
            y += """
              - type: icon
                icon: mdi:home
                title: \(quoted("Back to \(home.name)"))
                tap_action:
                  action: navigate
                  navigation_path: /\(dashboardPath)/\(stems[home.viewID] ?? slug(home.name))
                style:
                  left: 7%
                  top: 7%
                  --mdc-icon-size: 26px
                  padding: 10px
                  border-radius: 50%
                  color: "#37474f"
                  background: rgba(255, 255, 255, 0.85)
                  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.35)

            """
        }

        for control in view.controls where isExportable(control) {
            let layers = DashboardMotion.states(for: control)
            for (state, motion) in layers where motion == .light {
                y += motion.layer(control, state: state, prefix: imagePrefix, size: view.iconSize)
            }
            y += controlYAML(control, iconSize: view.iconSize, pad: pad, locksToggleOnTap: locksToggleOnTap)
            for (state, motion) in layers where motion != .light {
                y += motion.layer(control, state: state, prefix: imagePrefix, size: view.iconSize)
            }
            // A small red badge that only appears while the device is offline.
            y += """
              - type: conditional
                conditions:
                  - condition: state
                    entity: \(control.entityID)
                    state: unavailable
                elements:
                  - type: icon
                    icon: mdi:alert-circle
                    title: \(quoted("\(control.name) is unavailable"))
                    style:
                      left: \(percent(control.x))
                      top: \(percent(control.y))
                      transform: translate(30%, -150%)
                      --mdc-icon-size: 18px
                      color: "#d32f2f"
                      pointer-events: none

            """
        }
        if !y.hasSuffix("\n") { y += "\n" }
        if y.hasSuffix("elements:\n") { y = String(y.dropLast("elements:\n".count)) + "elements: []\n" }
        return y
    }

    /// The whole-floor view a room view's "home" button goes back to: the one that shows that room
    /// (so an upstairs bedroom goes back to the upstairs plan), or failing that the first whole-floor view.
    static func overview(for roomView: ExportedView, in allViews: [ExportedView]) -> ExportedView? {
        let overviews = allViews.filter { !$0.scope.isRoom }
        guard case .room(let roomID) = roomView.scope else { return overviews.first }
        return overviews.first { $0.roomLabels.contains { $0.roomID == roomID } } ?? overviews.first
    }

    /// The live element for one device. Lights, plugs, fans and blinds are an icon that toggles on a tap.
    /// Sensors, cameras and media players are an icon that opens Home Assistant's own pop-up. Locks and
    /// garage doors do the same unless `locksToggleOnTap` is on. Temperature, humidity and thermostats
    /// are a small text label showing the reading. Press-and-hold always opens the pop-up.
    static func controlYAML(_ control: ControlPlacement, iconSize: Double, pad: Int, locksToggleOnTap: Bool) -> String {
        let behaviour = control.kind.dashboardControl
        let action = control.action(locksToggleOnTap: locksToggleOnTap)
        let design = control.design
        if case .reading(let attribute, let suffix) = behaviour, control.showsReading {
            var y = """
              - type: state-label
                entity: \(control.entityID)

            """
            if design.showLabel { y += "    prefix: \(quoted(control.name + " · "))\n" }
            if let attribute { y += "    attribute: \(attribute)\n" }
            if let suffix { y += "    suffix: \(quoted(suffix))\n" }
            y += """
                title: \(quoted(control.name))
                tap_action:
                  action: \(action)
                hold_action:
                  action: more-info
                style:
                  left: \(percent(control.x))
                  top: \(percent(control.y))
                  font-size: \(Int(iconSize * 0.5))px
                  font-weight: 600
                  padding: 4px 9px
                  border-radius: 999px
                  color: "#1c2a33"
                  background: \(design.cssBackground)
                  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.35)

            """
            return y
        }
        var y = """
          - type: state-icon
            entity: \(control.entityID)

        """
        if let icon = design.icon { y += "    icon: \(icon.mdiIcon)\n" }
        else if !control.kind.usesHomeAssistantIcon { y += "    icon: \(control.kind.mdiIcon)\n" }
        // `state_color: true` makes Home Assistant tint the icon when the device is on.
        y += """
            title: \(quoted(control.name))
            state_color: true
            tap_action:
              action: \(action)
            hold_action:
              action: more-info
            double_tap_action:
              action: more-info
            style:
              left: \(percent(control.x))
              top: \(percent(control.y))
              --mdc-icon-size: \(Int(iconSize))px
              padding: \(pad)px
              border-radius: 50%
              background: \(design.cssBackground)
              box-shadow: 0 1px 4px rgba(0, 0, 0, 0.35)

        """
        if design.showLabel {
            let offset = Int(iconSize / 2) + pad + 3
            let shift = control.y > 0.88 ? "calc(-100% - \(offset)px)" : "\(offset)px"
            y += """
              - type: state-label
                entity: \(control.entityID)
                prefix: \(quoted(control.name + " · "))
                style:
                  left: \(percent(control.x))
                  top: \(percent(control.y))
                  transform: translate(-50%, \(shift))
                  pointer-events: none
                  font-size: 11px
                  white-space: nowrap
                  background: rgba(0, 0, 0, 0.72)
                  color: "#ffffff"
                  padding: 2px 6px
                  border-radius: 8px

            """
        }
        return y
    }

    /// True when a control's entity ID is usable for its kind of device.
    static func isExportable(_ control: ControlPlacement) -> Bool {
        Device(name: "", entityID: control.entityID, kind: control.kind, roomID: nil, position: .zero).hasValidEntityID
    }

    // MARK: - README

    static func readme(project: HouseProject, manifest: ExportManifest, stems: [UUID: String]) -> String {
        let folder = imageFolder(for: project)
        let home = manifest.views.first { !$0.scope.isRoom }
        let firstRoom = manifest.views.first { $0.scope.isRoom }
        let lockSentence = project.homeAssistant.locksToggleOnTap ?? false
            ? "Locks and garage doors operate with ONE TAP (chosen in Mapper's project settings)."
            : "Locks and garage doors also open the pop-up first, so a stray touch can't unlock a door (this can be changed in Mapper's project settings)."
        var s = """
        # \(project.name) — Home Assistant dashboard export

        Generated by Mapper. This folder is a *generated* export: edit the house in the Mac app and
        export again rather than editing these files by hand.

        ## What's in this folder

        - `\(folder)/` — the background pictures, transparent lighting overlays and animated SVG markers. Copy the entire folder.
        - `dashboard.yaml` — a complete dashboard with one tab per view
        - `cards/` — the same views as single cards, if you'd rather paste one into an existing dashboard
        - `preview.html` — open in a browser to try the layout with SIMULATED device states (no Home Assistant needed)
        - `export.json` — a record of what was exported (entity IDs and control positions)

        ## Install (first time)

        1. **Copy the images.** Copy the `www/\(slug(project.homeAssistant.assetFolder))` folder from this export into the
           `www` folder inside your Home Assistant configuration folder (the folder that contains
           `configuration.yaml`), so you end up with `config/\(folder)/`.
           Use the Samba share or Studio Code Server add-on, or any file access you already have.
           If `www` did not exist before, restart Home Assistant once so it starts serving that folder.
        2. **Create the dashboard.** In Home Assistant: Settings → Dashboards → Add Dashboard →
           "New dashboard from scratch". Give it the title you like and set the URL to
           `\(manifest.dashboardPath)` (the navigation buttons in this export expect that exact URL).
        3. **Paste the configuration.** Open the new dashboard → pencil (Edit) → ⋮ menu → "Raw configuration
           editor". Replace everything with the contents of `dashboard.yaml` and press Save.
        4. Open the dashboard on your iPad or iPhone (the Home Assistant Companion app works the same as a browser).

        Tap a light, plug, fan or blind to switch it. Sensors, cameras, TVs, speakers and vacuums open the
        normal Home Assistant details pop-up when tapped. \(lockSentence)
        Temperature, humidity and thermostat devices show their reading as a small label.
        Press and hold (or double-tap) anything for the details pop-up, which includes brightness for lights that support it.

        Zones are areas of the floor that light up while their entity is on.

        ## Recommended starting pages

        """
        if let home { s += "- **iPad:** `/\(manifest.dashboardPath)/\(stems[home.viewID] ?? slug(home.name))` (\(home.name))\n" }
        if let firstRoom { s += "- **iPhone:** `/\(manifest.dashboardPath)/\(stems[firstRoom.viewID] ?? slug(firstRoom.name))` (\(firstRoom.name)), or whichever room you use most\n" }
        s += """

        The tabs along the top switch between views. On the whole-house view, the small ⤢ button on
        a room opens that room; the home button on a room view goes back.

        ## Updating after you change the house

        Changing device states never needs a re-export — the icons are live.
        After changing geometry, furniture, finishes, cameras or device positions:

        1. Export again from Mapper into a fresh folder (or replace this one).
        2. Copy the new `\(folder)/` images over the old ones (same file names, so nothing else moves).
        3. Paste the new `dashboard.yaml` over the old raw configuration and save.

        Step 3 matters even if only a picture changed: every image address ends in `?v=…`, a fingerprint
        of the picture. A new picture gets a new fingerprint, which forces browsers and the Companion
        app to fetch it instead of showing a cached copy. If you still see an old picture, pull down
        to refresh, or in the Companion app use Settings → Companion App → Debugging → Reset frontend cache.

        Entity mappings live in the Mapper project, not in this export, so re-exporting always keeps them.

        ## State indicators

        - **On** — icon in Home Assistant's "active" colour (amber for lights)
        - **Off** — muted grey-blue icon
        - **Unavailable** — greyed icon plus a small red ⚠ badge
        - **Missing entity** (the ID does not exist in Home Assistant) — Home Assistant draws its own
          yellow warning element in that spot; fix the entity ID in Mapper and re-export

        ## Views in this export


        """
        for v in manifest.views {
            let ids = v.controls.filter { isExportable($0) }.map(\.entityID)
            s += "- **\(v.name)** — `\(v.imageFileName)` (\(v.imageWidth)×\(v.imageHeight)), \(v.zones.count) zone(s), \(ids.count) control(s)"
            s += ids.isEmpty ? "\n" : ": " + ids.map { "`\($0)`" }.joined(separator: ", ") + "\n"
        }
        if !manifest.skippedDevices.isEmpty {
            s += "\n## Devices left out\n\nThese have no usable entity ID yet, so nothing was exported for them:\n\n"
            for d in manifest.skippedDevices { s += "- \(d)\n" }
        }
        return s
    }

    // MARK: - Offline preview page

    /// A self-contained web page that lays the controls over the images the same way the
    /// Picture Elements card does (percentage positions, centred on the point), with pretend
    /// device states you can click. It is clearly labelled as simulated.
    static func previewHTML(project: HouseProject, manifest: ExportManifest) -> String {
        let folder = imageFolder(for: project)
        struct PreviewView: Encodable {
            var name: String; var image: String; var w: Int; var h: Int; var icon: Double
            var controls: [ControlPlacement]; var rooms: [RoomLabelPlacement]; var isHouse: Bool
            var zones: [PreviewZone]
            var actions: [String]
        }
        struct PreviewZone: Encodable { var name: String; var entityID: String; var image: String; var x: Double; var y: Double; var width: Double }
        let previewViews = manifest.views.map {
            PreviewView(name: $0.name, image: "\(folder)/\($0.imageFileName)?v=\($0.imageHash)", w: $0.imageWidth, h: $0.imageHeight,
                        icon: $0.iconSize, controls: $0.controls.filter { isExportable($0) },
                        rooms: $0.roomLabels, isHouse: !$0.scope.isRoom,
                        zones: $0.zones.map { PreviewZone(name: $0.name, entityID: $0.entityID, image: "\(folder)/\($0.imageFileName)?v=\($0.imageHash)",
                                                          x: $0.x, y: $0.y, width: $0.width) },
                        actions: $0.controls.filter { isExportable($0) }.map { $0.action(locksToggleOnTap: project.homeAssistant.locksToggleOnTap ?? false) })
        }
        let json = (try? JSONEncoder().encode(previewViews)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        return """
        <!DOCTYPE html>
        <html lang="en"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(htmlEscaped(project.name)) — dashboard preview (simulated)</title>
        <style>
          body { margin: 0; font: 15px -apple-system, system-ui, sans-serif; background: #e9ecef; color: #1c2a33; }
          .banner { background: #fff3cd; border-bottom: 1px solid #e0c36a; padding: 8px 14px; font-weight: 600; }
          .bar { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; padding: 10px 14px; }
          .bar button, .bar select { font: inherit; padding: 6px 12px; border-radius: 8px; border: 1px solid #b5bdc4; background: #fff; }
          .bar button.active { background: #03a9f4; color: #fff; border-color: #03a9f4; }
          #frame { margin: 0 auto 30px; background: #fafafa; box-shadow: 0 2px 14px rgba(0,0,0,.25); overflow: auto; }
          #tabs { display: flex; gap: 4px; background: #03a9f4; padding: 0 8px; overflow-x: auto; }
          #tabs div { color: #fff; padding: 12px 14px; white-space: nowrap; cursor: pointer; opacity: .75; }
          #tabs div.active { opacity: 1; box-shadow: inset 0 -3px #fff; }
          #card { position: relative; line-height: 0; }
          #card img { width: 100%; display: block; }
          .el { position: absolute; transform: translate(-50%, -50%); border-radius: 50%; cursor: pointer;
                display: flex; align-items: center; justify-content: center; line-height: 1;
                background: rgba(255,255,255,.88); box-shadow: 0 1px 4px rgba(0,0,0,.35); }
          .el.off { color: #44739e; } .el.on { color: #ffc107; background: #fffde7; box-shadow: 0 0 0 3px rgba(255,193,7,.45), 0 1px 4px rgba(0,0,0,.35); }
          .el.unavailable { color: #bdbdbd; }
          .el.unavailable::after { content: "!"; position: absolute; top: -6px; right: -6px; width: 16px; height: 16px;
                border-radius: 50%; background: #d32f2f; color: #fff; font: 700 12px/16px system-ui; text-align: center; }
          .el.text { border-radius: 999px; width: auto !important; height: auto !important; padding: 4px 9px; font-weight: 600; color: #1c2a33; }
          .zone { animation: illuminate .45s ease-out; }
          @keyframes illuminate { from {opacity:0} to {opacity:1} }
          @media (prefers-reduced-motion: reduce) { .zone { animation:none } }
          .zone { position: absolute; transform: translate(-50%, -50%); pointer-events: none; }
          .nav { background: rgba(255,255,255,.72); color: #37474f; font-size: 15px; }
          .tip { position: absolute; transform: translate(-50%, 0); font: 600 11px system-ui; line-height: 1.2; background: rgba(0,0,0,.6);
                color: #fff; padding: 2px 6px; border-radius: 6px; white-space: nowrap; pointer-events: none; }
        </style></head><body>
        <div class="banner">SIMULATED STATES — this preview is not connected to Home Assistant. Click a control to try its configured tap action. Option-click marks it unavailable. Shift-click simulates a change even on protected controls. A zone glows while its entity is "on".</div>
        <div class="bar">
          <span>Screen size:</span>
          <select id="size">
            <option value="1180x820">iPad landscape (1180×820)</option>
            <option value="820x1180">iPad portrait (820×1180)</option>
            <option value="393x852">iPhone portrait (393×852)</option>
            <option value="852x393">iPhone landscape (852×393)</option>
          </select>
          <label><input type="checkbox" id="labels"> Show all device names</label>
          <label><input type="checkbox" id="zones"> Light up every zone</label>
        </div>
        <div id="frame"><div id="tabs"></div><div id="card"></div></div>
        <script>
        const views = \(json.replacingOccurrences(of: "<", with: "\\u003c"));
        const glyph = { ceilingLight: "◉", lamp: "♁", light: "✹", plug: "⏻", wallSwitch: "◧",
          motionSensor: "⇶", contactSensor: "▯", leakSensor: "☂", smokeDetector: "♨", fan: "✣", blind: "▤",
          temperatureSensor: "♨", humiditySensor: "◊", thermostat: "◎", camera: "◘", lock: "⚿", garageDoor: "⌂", doorbell: "♪", tv: "▭", speaker: "♫", vacuum: "◌" };
        // Kinds shown as a text reading instead of an icon, with a pretend value.
        const reading = { temperatureSensor: "21.5 °C", humiditySensor: "45 %", thermostat: "21°" };
        const state = {};   // entity id -> "on" | "off" | "unavailable" (pretend values)
        let current = 0;
        function render(changing) {
          const [w, h] = document.getElementById("size").value.split("x").map(Number);
          const frame = document.getElementById("frame");
          frame.style.width = w + "px"; frame.style.height = h + "px";
          const tabs = document.getElementById("tabs"); tabs.innerHTML = "";
          views.forEach((v, i) => { const t = document.createElement("div"); t.textContent = v.name;
            t.className = i === current ? "active" : ""; t.onclick = () => { current = i; render(); }; tabs.appendChild(t); });
          const v = views[current]; const card = document.getElementById("card"); card.innerHTML = "";
          if (!v) return;
          const img = document.createElement("img"); img.src = v.image; card.appendChild(img);
          const showLabels = document.getElementById("labels").checked;
          const allZones = document.getElementById("zones").checked;
          v.zones.forEach(z => { if (!allZones && state[z.entityID] !== "on") return;
            const g = document.createElement("img"); g.className = "zone"; g.src = z.image; g.title = z.name;
            g.style.cssText = `left:${z.x * 100}%;top:${z.y * 100}%;width:${z.width * 100}%`; card.appendChild(g); });
          const pad = Math.max(4, Math.min(14, Math.floor((48 - v.icon) / 2)));
          if (v.isHouse) v.rooms.forEach(r => { const target = views.findIndex(x => !x.isHouse && x.rooms.some(q => q.roomID === r.roomID));
            if (target < 0) return; const b = document.createElement("div"); b.className = "el nav"; b.textContent = "⤢"; b.title = "Open " + r.name;
            b.style.cssText = `left:${r.x * 100}%;top:${Math.min(97, r.y * 100 + 5.5)}%;width:36px;height:36px`;
            b.onclick = () => { current = target; render(); }; card.appendChild(b); });
          else { const hi = views.findIndex(x => x.isHouse); if (hi >= 0) { const b = document.createElement("div"); b.className = "el nav";
            b.textContent = "⌂"; b.title = "Back"; b.style.cssText = "left:7%;top:7%;width:46px;height:46px;font-size:24px";
            b.onclick = () => { current = hi; render(); }; card.appendChild(b); } }
          v.controls.forEach((c, index) => { const s = state[c.entityID] || (state[c.entityID] = "off");
            const style = c.style || {}, value = !style.icon && reading[c.kind];
            const el = document.createElement("div"); el.className = "el " + s + (value ? " text" : "");
            el.textContent = value ? (style.showLabel ? c.name + " · " : "") + value : glyph[style.icon || c.kind] || "●";
            const cover = c.kind === "blind" || c.kind === "garageDoor";
            const light = ["light","lamp","ceilingLight"].includes(c.kind);
            if (s === "on" && light) el.style.boxShadow = "0 0 24px 10px #ffcc56aa";
            if (!style.icon && (s === "on" && (cover || c.kind === "fan") || cover && s === "off" && changing === c.entityID)) {
              const motion = s === "off" ? "lowering" : c.kind === "garageDoor" ? "garage" : c.kind;
              const picture = document.createElement("img");
              picture.src = "\(folder)/mapper-state-" + motion + ".svg";
              picture.style.width = "78%"; picture.alt = ""; el.replaceChildren(picture);
            }
            el.title = c.name + " — " + c.entityID + " (" + s + ", simulated)";
            el.style.cssText = `left:${c.x * 100}%;top:${c.y * 100}%;width:${v.icon + pad * 2}px;height:${v.icon + pad * 2}px;font-size:${v.icon * .8}px`;
            if (style.background) el.style.background = "rgb(" + ["r","g","b"].map(k => Math.round(style.background[k]*255)).join(",") + ")";
            el.onclick = e => {
              if (e.shiftKey) { state[c.entityID] = s === "on" ? "off" : "on"; render(c.entityID); return; }
              if (!e.altKey && v.actions[index] === "none") return;
              if (!e.altKey && v.actions[index] === "more-info") { alert(el.title); return; }
              state[c.entityID] = e.altKey ? "unavailable" : (s === "on" ? "off" : "on"); render(c.entityID); };
            card.appendChild(el);
            if ((showLabels || style.showLabel) && !(value && style.showLabel)) { const t = document.createElement("div"); t.className = "tip"; t.textContent = c.name + (style.showLabel ? " · " + (value || s) : "");
              t.style.cssText = `left:${c.x * 100}%;top:calc(${c.y * 100}% + ${v.icon / 2 + pad + 3}px)`;
              if (c.y > .88) t.style.top = "calc(" + (c.y * 100) + "% - " + (v.icon / 2 + pad + 20) + "px)";
              card.appendChild(t); } });
        }
        document.getElementById("size").onchange = render; document.getElementById("labels").onchange = render; document.getElementById("zones").onchange = render;
        const wanted = new URLSearchParams(location.search);   // e.g. preview.html?size=393x852&view=1
        if (wanted.get("size")) document.getElementById("size").value = wanted.get("size");
        if (wanted.get("view")) current = Number(wanted.get("view")) || 0;
        if (wanted.get("on")) wanted.get("on").split(",").forEach(id => state[id] = "on");
        if (wanted.get("unavailable")) wanted.get("unavailable").split(",").forEach(id => state[id] = "unavailable");
        render();
        </script></body></html>

        """
    }

    // MARK: - Small text helpers

    static func percent(_ fraction: Double) -> String { String(format: "%.2f%%", fraction * 100) }

    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\r") + "\""
    }

    static func htmlEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Indents every line of `text`; the first line gets `firstLinePrefix` (used for YAML list dashes).
    static func indent(_ text: String, by spaces: Int, firstLinePrefix: String = "") -> String {
        let padding = String(repeating: " ", count: spaces)
        let inner = String(repeating: " ", count: firstLinePrefix.count)
        var out = ""
        var first = true
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.isEmpty { continue }
            out += padding + (first ? firstLinePrefix : inner) + line + "\n"
            first = false
        }
        return out
    }
}

private extension Int {
    func clamped(_ lo: Int, _ hi: Int) -> Int { Swift.min(hi, Swift.max(lo, self)) }
}
