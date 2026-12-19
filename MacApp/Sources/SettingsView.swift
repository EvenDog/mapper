// SettingsView.swift
// The Settings window (Mapper → Settings…). It has two tabs: General (where the tool rail
// sits) and Home Assistant (the connection, defined in HomeAssistant.swift).

import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
            HomeAssistantSettingsView()
                .tabItem { Label("Home Assistant", systemImage: "house") }
        }
    }
}

struct GeneralSettingsView: View {
    // @AppStorage keeps a value in the app's preferences file: it survives quitting the app, and every
    // view that reads the same key updates the moment it changes.
    @AppStorage(ToolRailPosition.storageKey) private var railPosition = ToolRailPosition.top

    var body: some View {
        Form {
            Section("Toolbar") {
                Picker("Position", selection: $railPosition) {
                    ForEach(ToolRailPosition.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("Top shows the tools in one row above the drawing. Left shows them in two columns beside it, which leaves more height for the drawing.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 330)
    }
}
