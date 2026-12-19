// SidebarView.swift
// The list on the left: rooms (with their furniture), devices, and saved dashboard views.
// Clicking a row selects that item everywhere (canvas, 3D view and inspector).

import MapperCore
import SwiftUI

struct SidebarView: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument
    @EnvironmentObject private var homeAssistant: HomeAssistantStore

    var body: some View {
        // The List's selection is linked to the editor's selection in both directions.
        List(selection: Binding(get: { model.selection }, set: { model.select($0) })) {
            // With several floors the list shows the floor chosen in the title bar's "Showing" menu.
            let project = document.project
            let floorIndex = min(model.floorIndex, project.floors.count - 1), hasFloors = project.floors.count > 1
            Section(hasFloors ? "Rooms on \(project.floors[floorIndex].name)" : "Rooms") {
                ForEach(project.floors[floorIndex].rooms) { room in
                    DisclosureGroup {
                        ForEach(room.furniture) { item in
                            Label(item.name, systemImage: "sofa").tag(Selection.furniture(item.id))
                        }
                        ForEach(room.zoneList) { zone in
                            Label(zone.name, systemImage: "square.dashed").tag(Selection.zone(zone.id))
                        }
                        ForEach(room.walls) { wall in
                            Label("Wall — \(LengthFormatter.string(wall.length, units: document.project.units))", systemImage: "rectangle.portrait")
                                .foregroundStyle(.secondary)
                                .tag(Selection.wall(wall.id))
                        }
                    } label: {
                        Label(room.name, systemImage: "square.split.bottomrightquarter")
                    }
                    .tag(Selection.room(room.id))
                    .contextMenu {
                        Button("Show Only This Room") { model.scope = .room(room.id); model.planTransform = nil }
                        Button("Add Dashboard View of This Room") { model.addView(scope: .room(room.id), mode: .dollhouse3D) }
                    }
                }
                if project.floors[floorIndex].rooms.isEmpty {
                    Text("No rooms yet").foregroundStyle(.secondary)
                }
            }
            Section(hasFloors ? "Devices on \(project.floors[floorIndex].name)" : "Devices") {
                ForEach(hasFloors ? project.devices(in: project.scope(forFloor: floorIndex)) : project.devices) { device in
                    HStack {
                        Label(device.name, systemImage: device.kind.sfSymbol)
                        Spacer()
                        // A coloured dot: green found, orange unavailable, red missing/invalid, grey not checked.
                        Circle().fill(device.hasValidEntityID ? homeAssistant.status(of: device.entityID).color : .red)
                            .frame(width: 8, height: 8)
                            .help(device.hasValidEntityID ? homeAssistant.status(of: device.entityID).label : "Needs a \(device.kind.entityHint) entity ID")
                    }
                    .tag(Selection.device(device.id))
                }
                if document.project.devices.isEmpty {
                    Text("No devices yet").foregroundStyle(.secondary)
                }
            }
            Section("Dashboard Views") {
                ForEach(document.project.views) { view in
                    Label(view.name, systemImage: view.mode == .plan2D ? "map" : "cube")
                        .tag(Selection.view(view.id))
                }
                if document.project.views.isEmpty {
                    Text("No views yet").foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Menu {
                    Button("Room") { model.addRoomBesideHouse() }
                    Button("Floor…") { model.promptForNewFloor() }
                    Divider()
                    // "The whole house" is the floor being shown, once there is more than one.
                    let floorScope = model.project.scope(forFloor: model.floorIndex)
                    let whole = model.project.floors.count > 1 ? model.project.name(of: floorScope) : "Whole House"
                    Button("View of \(whole) (3D)") { model.addView(scope: floorScope, mode: .dollhouse3D) }
                    Button("View of \(whole) (2D plan)") { model.addView(scope: floorScope, mode: .plan2D) }
                    if let roomID = model.contextRoomID {
                        Button("View of Selected Room (3D)") { model.addView(scope: .room(roomID), mode: .dollhouse3D) }
                        Button("View of Selected Room (2D plan)") { model.addView(scope: .room(roomID), mode: .plan2D) }
                    }
                } label: { Label("Add", systemImage: "plus") }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
            }
            .padding(8)
            .background(.bar)
        }
    }
}
