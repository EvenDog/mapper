// Updater.swift
// "Check for Updates…" for the Mac app, using Sparkle (a widely used open-source updater library).
// Sparkle downloads a small "appcast" file from GitHub listing the newest version; if it is newer
// than this copy, Sparkle offers to download and install it. Every update is checked against the
// public key in Info.plist (SUPublicEDKey), so only updates signed with the matching private key install.
// All Sparkle code lives in this one file.

import Sparkle
import SwiftUI

/// Owns Sparkle's updater. Creating it also starts the automatic background checks (about once a day).
@MainActor
final class AppUpdater {
    let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
}

/// Adds "Check for Updates…" to the Mapper menu, just under "About Mapper".
struct UpdaterCommands: Commands {
    let updater: AppUpdater

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesButton(updater: updater.controller.updater)
        }
    }
}

/// The menu item. It greys itself out while a check is already running.
private struct CheckForUpdatesButton: View {
    @StateObject private var state: UpdaterState
    private let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        _state = StateObject(wrappedValue: UpdaterState(updater: updater))
    }

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!state.canCheckForUpdates)
    }
}

/// Mirrors Sparkle's "can a check start right now?" flag so SwiftUI redraws the menu item when it changes.
private final class UpdaterState: ObservableObject {
    @Published var canCheckForUpdates = false

    init(updater: SPUUpdater) {
        // `publisher(for:)` reports every change of the property; `assign(to:)` copies each one into ours.
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
    }
}
