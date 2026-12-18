// ScanApp.swift
// "Mapper Scan": the iPhone app. It scans rooms with the LiDAR sensor using Apple's RoomPlan,
// lets you review, name and line up the rooms, and shares the result as a .mapperscan file
// for the Mac editor to import.

import SwiftUI

@main
struct ScanApp: App {
    @StateObject private var store = ScanStore()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                HomeView()
            }
            .environmentObject(store)
        }
    }
}
