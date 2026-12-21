// CommandPalette.swift
// Command search (⌘K): a small panel where you type part of a command's name, such as "clearance"
// or "dark", and press Return to run it. It lists what the dock, the title bar and the menus can do
// in one place, so nothing has to be hunted for.

import MapperCore
import SwiftUI

/// One thing the command search can run.
struct PaletteCommand: Identifiable {
    let title: String
    /// The name of an SF Symbol (Apple's built-in icon set) shown beside the title.
    let icon: String
    /// Extra words that should also find this command, e.g. "ruler distance" for Tape Measure.
    var keywords = ""
    /// False when the command cannot run right now (nothing selected, say). It is listed but greyed out.
    var isEnabled = true
    /// What to do when the command is chosen. "@MainActor" means it runs on the main thread, where all UI work happens.
    let run: @MainActor () -> Void

    var id: String { title }

    /// The commands that match what was typed, best match first.
    /// Every typed word has to appear somewhere in the title or keywords. An empty query matches everything.
    static func search(_ commands: [PaletteCommand], for query: String) -> [PaletteCommand] {
        let typed = query.lowercased().trimmingCharacters(in: .whitespaces)
        let words = typed.split(separator: " ")
        guard !words.isEmpty else { return commands }

        // Lower rank = better match: the title starts with what was typed, then a word in the title
        // starts with it, then the title contains it, then only the keywords do.
        func rank(_ command: PaletteCommand) -> Int? {
            let title = command.title.lowercased()
            let everything = title + " " + command.keywords.lowercased()
            guard words.allSatisfy({ everything.contains($0) }) else { return nil }
            if title.hasPrefix(typed) { return 0 }
            if title.split(separator: " ").contains(where: { $0.hasPrefix(words[0]) }) { return 1 }
            if words.allSatisfy({ title.contains($0) }) { return 2 }
            return 3
        }
        // Sorting by (rank, original position) keeps commands with the same rank in their listed order.
        return commands.enumerated()
            .compactMap { index, command in rank(command).map { (rank: $0, index: index, command: command) } }
            .sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }
            .map(\.command)
    }
}

extension EditorModel {
    /// Every command the search offers for this window, in the order shown before anything is typed.
    @MainActor var paletteCommands: [PaletteCommand] {
        // A drawing tool only works on the 2D plan, so choosing one switches to it first.
        func drawing(_ title: String, _ icon: String, _ keywords: String, _ tool: Tool) -> PaletteCommand {
            PaletteCommand(title: title, icon: icon, keywords: keywords) { self.showPlan(); self.tool = tool }
        }
        func view(_ title: String, _ icon: String, _ keywords: String, _ mode: EditorMode) -> PaletteCommand {
            PaletteCommand(title: title, icon: icon, keywords: keywords) { self.mode = mode }
        }
        func panel(_ tab: WorkspaceTab, _ keywords: String) -> PaletteCommand {
            PaletteCommand(title: "Show \(tab.rawValue) Panel", icon: tab.icon, keywords: keywords) { self.openBrowser(tab) }
        }
        // "On"/"off" in the title tells you what choosing it will do.
        func toggle(_ name: String, _ icon: String, _ keywords: String, isOn: Bool, _ flip: @escaping @MainActor () -> Void) -> PaletteCommand {
            PaletteCommand(title: "Turn \(isOn ? "Off" : "On") \(name)", icon: icon, keywords: keywords, run: flip)
        }
        func appearance(_ choice: AppAppearance, _ title: String, _ icon: String) -> PaletteCommand {
            PaletteCommand(title: title, icon: icon, keywords: "appearance theme colours") {
                UserDefaults.standard.set(choice.rawValue, forKey: AppAppearance.storageKey)
                choice.apply()
            }
        }
        let hasSelection = !selected.isEmpty
        let in3D = mode.showsScene

        return [
            // Tools
            PaletteCommand(title: "Select", icon: "cursorarrow", keywords: "pick move pointer arrow") { self.tool = .select },
            drawing("Draw Walls", "pencil.line", "line corner", .drawWall),
            drawing("Draw Rectangular Room", "rectangle.dashed", "add box", .drawRoom),
            drawing("Add Door", "door.left.hand.open", "entrance", .addOpening(.door, nil)),
            drawing("Add Window", "window.vertical.closed", "glass", .addOpening(.window, nil)),
            drawing("Add Opening", "rectangle.portrait.split.2x1", "doorway gap", .addOpening(.opening, nil)),
            drawing("Add Arched Opening", "rectangle.portrait.split.2x1", "archway doorway", .addOpening(.opening, .archway)),
            drawing("Add Wall Niche", "rectangle.portrait.split.2x1", "recess alcove", .addOpening(.opening, .niche)),
            drawing("Add Reach-In Closet", "cabinet", "wardrobe cupboard storage", .addCloset(inside: true, walkIn: false)),
            drawing("Add Walk-In Closet", "cabinet", "wardrobe cupboard storage", .addCloset(inside: true, walkIn: true)),
            PaletteCommand(title: "Add Furniture", icon: "sofa", keywords: "library chair table bed place") { self.openBrowser(.library) },
            PaletteCommand(title: "Add Device", icon: "powerplug", keywords: "light plug sensor switch home assistant place") {
                self.openBrowser(.devices)
                self.showDeviceGallery = true
            },
            PaletteCommand(title: "Draw Zone", icon: "square.dashed.inset.filled", keywords: "area glow home assistant entity") { self.startZoneMapping() },
            drawing("Tape Measure", "ruler", "ruler distance length how far", .measure),
            drawing("Add Dimension Line", "arrow.left.and.line.vertical.and.arrow.right", "measurement length", .drawDimension),
            drawing("Add Text Label", "textformat", "note write annotation", .addLabel),

            // Views and panels
            view("Show 2D Plan", "map", "flat top floor plan", .plan),
            view("Show 3D Model", "cube", "three dimensional dollhouse", .model3D),
            view("Show Split View", "rectangle.split.2x1", "side by side both 2d 3d", .split),
            view("Show Dashboard Preview", "rectangle.3.group", "home assistant", .dashboard),
            panel(.house, "rooms list sidebar"), panel(.devices, "lights sidebar"), panel(.scenes, "lighting sidebar"),
            panel(.layers, "hide show visibility sidebar"), panel(.library, "furniture models sidebar"),
            PaletteCommand(title: showSidebar ? "Hide Sidebar" : "Show Sidebar", icon: "sidebar.left", keywords: "panel rooms list") { self.showSidebar.toggle() },
            PaletteCommand(title: "Zoom to Fit", icon: "arrow.up.left.and.arrow.down.right", keywords: "centre reset whole house") {
                self.planTransform = nil
                self.resetCamera3D.toggle()
            },
            PaletteCommand(title: "Zoom In", icon: "plus.magnifyingglass", keywords: "closer bigger", isEnabled: mode != .dashboard) {
                if self.mode.showsPlan { self.zoomPlan?(1.25) } else { self.navigation3D.zoom(1.25) }
            },
            PaletteCommand(title: "Zoom Out", icon: "minus.magnifyingglass", keywords: "further smaller", isEnabled: mode != .dashboard) {
                if self.mode.showsPlan { self.zoomPlan?(0.8) } else { self.navigation3D.zoom(0.8) }
            },

            // Switches
            toggle("Grid", "grid", "lines squares", isOn: showGrid) { self.showGrid.toggle() },
            toggle("Snap to Grid", "circle.grid.cross", "align", isOn: snapToGrid) { self.snapToGrid.toggle() },
            toggle("Wall Measurements", "arrow.left.and.right", "lengths dimensions sizes", isOn: showWallLengths) { self.showWallLengths.toggle() },
            toggle("Structure Only", "square.split.2x2", "hide furniture devices walls", isOn: structureOnly) { self.structureOnly.toggle() },
            toggle("Smart Furniture Placement", "wand.and.stars", "snap wall", isOn: smartPlacement) { self.smartPlacement.toggle() },
            toggle("3D Cutaway", "square.3.layers.3d.down.right", "lower walls see inside", isOn: cutaway) { self.cutaway.toggle() },
            toggle("3D Ceilings", "rectangle.tophalf.inset.filled", "roof", isOn: showCeilings) { self.showCeilings.toggle() },

            // The selection
            PaletteCommand(title: "Duplicate", icon: "plus.square.on.square", keywords: "copy clone", isEnabled: hasSelection) { self.duplicateSelection() },
            PaletteCommand(title: "Rotate 90°", icon: "rotate.right", keywords: "turn", isEnabled: hasSelection) { self.rotateSelection(by: .pi / 2) },
            PaletteCommand(title: "Delete", icon: "trash", keywords: "remove erase", isEnabled: hasSelection) { self.deleteSelection() },
            PaletteCommand(title: "Group Furniture", icon: "square.on.square.dashed", keywords: "combine", isEnabled: canGroup) { self.setGrouped(true) },
            PaletteCommand(title: "Ungroup Furniture", icon: "square.dashed", keywords: "separate", isEnabled: canUngroup) { self.setGrouped(false) },
            PaletteCommand(title: "Copy", icon: "doc.on.doc", keywords: "clipboard", isEnabled: hasSelection) { self.copySelection() },
            PaletteCommand(title: "Paste", icon: "doc.on.clipboard", keywords: "clipboard", isEnabled: EditorModel.clipboard != nil) { self.pasteClipboard() },
            PaletteCommand(title: "Undo", icon: "arrow.uturn.backward", keywords: "back revert", isEnabled: undoManager?.canUndo ?? false) { self.undoManager?.undo() },
            PaletteCommand(title: "Redo", icon: "arrow.uturn.forward", keywords: "again", isEnabled: undoManager?.canRedo ?? false) { self.undoManager?.redo() },

            // The house
            PaletteCommand(title: "Check Clearances…", icon: "figure.walk", keywords: "passage walkway space gaps doors") { self.showPassages = true },
            PaletteCommand(title: "Clean Up Floor…", icon: "sparkles", keywords: "tidy straighten align fix walls") { self.showCleanup = true },
            PaletteCommand(title: "Clean Up Furniture…", icon: "trash", keywords: "clutter tidy scanned remove junk boxes wrong type") { self.showFurnitureCleanup = true },
            PaletteCommand(title: "Project History…", icon: "clock.arrow.circlepath", keywords: "versions restore earlier backup") { self.showHistory = true },
            PaletteCommand(title: "Save This 3D Angle as a Dashboard View", icon: "camera", keywords: "camera picture home assistant", isEnabled: in3D) {
                self.addView(scope: self.scope, mode: .dollhouse3D)
            },

            // Bringing things in and sending them out
            PaletteCommand(title: "Import Scan…", icon: "square.and.arrow.down", keywords: "iphone lidar open room") { self.importScanFromPanel() },
            PaletteCommand(title: "Load Sample House", icon: "house", keywords: "example demo") { self.loadSampleHouse() },
            PaletteCommand(title: "Import Sample Scan (Office)", icon: "square.and.arrow.down", keywords: "example demo") { self.importSampleScan() },
            PaletteCommand(title: "Export Home Assistant Dashboard…", icon: "square.and.arrow.up", keywords: "save yaml lovelace") { self.exportDashboard(views: nil) },
            PaletteCommand(title: "Export Plan as PDF or PNG…", icon: "square.and.arrow.up", keywords: "save print picture image scale") { self.showPlanExport = true },
            PaletteCommand(title: "Export Measurement Report PDF…", icon: "square.and.arrow.up", keywords: "save print sizes areas") { self.exportMeasurements() },

            // The app's look
            appearance(.light, "Light Mode", "sun.max"), appearance(.dark, "Dark Mode", "moon"),
            appearance(.system, "Match System Appearance", "circle.lefthalf.filled"),
        ]
    }
}

/// The search panel itself: a text field with the matching commands listed underneath.
struct CommandPalette: View {
    let commands: [PaletteCommand]
    @Binding var isShown: Bool
    @State private var query = ""
    /// Which row Return will run. The arrow keys move it. (The mouse does not: a pointer resting where
    /// the panel opens would otherwise change what Return does. A click runs the clicked row.)
    @State private var highlighted = 0
    // @FocusState tracks, and can set, whether the text field has the keyboard.
    @FocusState private var searchFocused: Bool

    var body: some View {
        let results = PaletteCommand.search(commands, for: query)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search commands", text: $query)
                    .textFieldStyle(.plain).font(.title3)
                    .focused($searchFocused)
                    .onSubmit { run(results) }
                    // The arrow keys move the highlight instead of the text cursor.
                    .onKeyPress(.downArrow) { highlighted = min(highlighted + 1, max(results.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { highlighted = max(highlighted - 1, 0); return .handled }
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
            Divider()
            if results.isEmpty {
                Text("No command matches “\(query)”").foregroundStyle(.secondary).padding(20)
            } else {
                // ScrollViewReader lets code scroll the list, here to keep the highlighted row in view.
                ScrollViewReader { scroller in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, command in
                                row(command, isHighlighted: index == highlighted)
                                    .onTapGesture { highlighted = index; run(results) }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: highlighted) { _, index in
                        if results.indices.contains(index) { scroller.scrollTo(results[index].id) }
                    }
                }
                .frame(maxHeight: 336)
            }
        }
        .frame(width: 500)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.3), radius: 24, y: 8)
        .onExitCommand { isShown = false }          // Esc closes the panel
        .onChange(of: query) { _, _ in highlighted = 0 }
        .onAppear { searchFocused = true }
    }

    private func row(_ command: PaletteCommand, isHighlighted: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: command.icon).frame(width: 22)
            Text(command.title)
            Spacer()
            if !command.isEnabled { Text("Not available now").font(.caption) }
        }
        .padding(.horizontal, 10).frame(height: 30)
        .foregroundStyle(isHighlighted ? Color.onMapperAccent : Color.primary)
        .background(isHighlighted ? Color.mapperAccent : .clear, in: RoundedRectangle(cornerRadius: 7))
        .opacity(command.isEnabled ? 1 : 0.45)
        .contentShape(Rectangle())
        .id(command.id)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Runs the highlighted command, if it can run, and closes the panel.
    private func run(_ results: [PaletteCommand]) {
        guard results.indices.contains(highlighted), results[highlighted].isEnabled else { return }
        isShown = false
        results[highlighted].run()
    }
}
