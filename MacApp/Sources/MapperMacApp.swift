// MapperMacApp.swift
// The Mac app's starting point. It is a "document-based" app: each window edits one
// .mapperhouse project, and macOS provides New / Open / Save / autosave / Undo for free
// through SwiftUI's DocumentGroup.

import MapperCore
import SwiftUI

@main
struct MapperMacApp: App {
    @StateObject private var homeAssistant = HomeAssistantStore()
    /// Checks GitHub for new versions (see Updater.swift). Created once and kept for the life of the app.
    private let updater = AppUpdater()

    init() {
        // Start listening for scans sent from the iPhone app (see ScanInbox.swift).
        ScanInbox.shared.start()
        // Show hover tips after a third of a second; macOS waits much longer by default.
        // "register" sets a fallback value for this app only: it is not saved and changes no other app.
        // The number is in milliseconds (thousandths of a second).
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 350])
        // Use the light or dark look chosen last time (see Appearance.swift).
        AppAppearance.saved.apply()
    }

    var body: some Scene {
        // The home screen. Being the first scene listed makes it the window shown at launch.
        Window("Welcome to Mapper", id: "welcome") {
            WelcomeView()
        }
        .windowResizability(.contentSize)      // fixed size: the window is exactly as big as its content
        .defaultPosition(.center)

        DocumentGroup(newDocument: { HouseDocument() }) { file in
            ContentView(document: file.document)
                .environmentObject(homeAssistant)
                .frame(minWidth: 1100, minHeight: 680)
        }
        .commands {
            EditorCommands()
            UpdaterCommands(updater: updater)
        }

        // The standard Settings window (Mapper → Settings…): the Home Assistant connection.
        Settings {
            SettingsView()
                .environmentObject(homeAssistant)
        }
    }
}

/// Lets menu commands reach the editor of whichever window is in front.
/// ("Focused values" are SwiftUI's way for menus to talk to the active window.)
struct EditorModelKey: FocusedValueKey { typealias Value = EditorModel }
extension FocusedValues {
    var editorModel: EditorModel? {
        get { self[EditorModelKey.self] }
        set { self[EditorModelKey.self] = newValue }
    }
}

struct EditorCommands: Commands {
    @FocusedValue(\.editorModel) private var model

    var body: some Commands {
        // "before: .toolbar" puts this at the top of the View menu.
        CommandGroup(before: .toolbar) {
            Button("Find Command…") { model?.showCommandPalette = true }
                .keyboardShortcut("k").disabled(model == nil)
            AppearanceMenu()
            Divider()
        }
        CommandGroup(after: .importExport) {
            Button("Import Scan…") { model?.importScanFromPanel() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Button("Import Sample Scan (Office)") { model?.importSampleScan() }
            Button("Load Sample House") { model?.loadSampleHouse() }
            Divider()
            Button("Export Home Assistant Dashboard…") { model?.exportDashboard(views: nil) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            Button("Export Measurement Report PDF…") { model?.exportMeasurements() }
            Button("Export Plan as PDF or PNG…") { model?.showPlanExport = true }
                .keyboardShortcut("p", modifiers: [.command, .shift])
        }
        CommandMenu("Edit House") {
            Toggle("Structure Only", isOn: Binding(get: { model?.structureOnly ?? false }, set: { model?.structureOnly = $0 }))
                .keyboardShortcut("b", modifiers: [.command, .shift]).disabled(model == nil || model?.mode == .dashboard)
            Button("Project History…") { model?.showHistory = true }
            Button("Check Clearances…") { model?.showPassages = true }
            Button("Clean Up Floor…") { model?.showCleanup = true }
            Button("Clean Up Furniture…") { model?.showFurnitureCleanup = true }
            Button("Group Furniture") { model?.setGrouped(true) }
                .keyboardShortcut("g").disabled(model?.canGroup != true)
            Button("Ungroup Furniture") { model?.setGrouped(false) }
                .keyboardShortcut("g", modifiers: [.command, .shift]).disabled(model?.canUngroup != true)
            Button("Duplicate") { model?.duplicateSelection() }
                .keyboardShortcut("d")
            Button("Delete") { model?.deleteSelection() }
                .keyboardShortcut(.delete, modifiers: [])
            Button("Rotate 90°") { model?.rotateSelection(by: .pi / 2) }
                .keyboardShortcut("r")
            Divider()
            Button("Zoom to Fit") { model?.planTransform = nil; model?.resetCamera3D.toggle() }
                .keyboardShortcut("0")
        }
    }
}
