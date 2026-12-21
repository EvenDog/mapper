// Appearance.swift
// The app's own look: the Light / Dark / Match System choice, and the amber highlight colour
// used for the active tool and for selected things.

import AppKit
import SwiftUI

/// Whether Mapper is drawn light, dark, or the same as the rest of the Mac.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    /// The name the choice is saved under in the app's preferences, so it survives a relaunch.
    static let storageKey = "appearance"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "Match System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// The choice saved last time, or Match System if none has been made.
    static var saved: AppAppearance {
        AppAppearance(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .system
    }

    /// Switches every window, sheet and menu of the app at once.
    /// Setting the app's appearance to nil means "follow the Mac's own setting".
    @MainActor func apply() {
        NSApplication.shared.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// The Appearance submenu in the View menu.
struct AppearanceMenu: View {
    // @AppStorage keeps a value in the app's preferences and redraws the view when it changes.
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    var body: some View {
        // A Binding with its own "set" lets us save the choice and apply it in one step.
        Picker("Appearance", selection: Binding(get: { appearance }, set: { appearance = $0; $0.apply() })) {
            ForEach(AppAppearance.allCases) { Text($0.label).tag($0) }
        }
    }
}

extension Color {
    /// The amber fill behind the active tool. Bright, so text on top of it uses `onMapperAccent`.
    static let mapperAccent = Color(red: 0.96, green: 0.72, blue: 0.24)
    /// Near-black text and icons for on top of `mapperAccent` (white would be too faint to read).
    static let onMapperAccent = Color(red: 0.10, green: 0.08, blue: 0.03)
    // Switches, checkboxes and the main button in a dialog get their deeper amber from the app's accent
    // colour (AccentColor in Assets.xcassets), not from here. Ordinary buttons keep plain black or white text.
    /// Amber for outlines, small icons and text-only buttons: deep on a light background, bright on a dark one, so it shows on both.
    static let mapperAccentLine = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark ? NSColor(red: 0.96, green: 0.72, blue: 0.24, alpha: 1) : NSColor(red: 0.66, green: 0.38, blue: 0, alpha: 1)
    })
}
