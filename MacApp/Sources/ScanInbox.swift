// ScanInbox.swift
// The Mac end of "Send to Mac". While Mapper is open it listens on the local network for scans
// sent from the Mapper Scan iPhone app (see ScanTransfer.swift in MapperCore for how the sending
// works). When one arrives it asks what to do with it — nothing is added to a house unasked.

import AppKit
import MapperCore

@MainActor
final class ScanInbox {
    /// One inbox for the whole app (every window shares it).
    static let shared = ScanInbox()

    /// The editor of the house window used most recently; a received scan can be added to it.
    weak var activeEditor: EditorModel?

    private var receiver: ScanReceiver?
    /// A scan the user chose to open in a NEW house, waiting for that new window to appear.
    private var waitingForNewHouse: (bundle: ScanBundle, data: Data)?

    /// Starts listening. The Mac shows up on the phone under its own name (e.g. "Daniel's MacBook Pro").
    func start() {
        guard receiver == nil else { return }
        let receiver = ScanReceiver { data in
            // The bytes arrive on a background thread; `Task { @MainActor … }` hops to the main thread for the UI.
            Task { @MainActor in ScanInbox.shared.received(data) }
        }
        do {
            try receiver.start(name: Host.current().localizedName ?? "Mac")
            self.receiver = receiver
        } catch {
            NSLog("Mapper: could not start listening for scans: \(error.localizedDescription)")
        }
    }

    /// Called by each house window when it opens: hands over a scan that was waiting for a new house.
    func editorAppeared(_ editor: EditorModel) {
        activeEditor = editor
        guard let waiting = waitingForNewHouse else { return }
        waitingForNewHouse = nil
        editor.importReceivedScan(waiting.bundle, data: waiting.data)
    }

    /// A scan has arrived: check it really is one, then ask where it should go.
    private func received(_ data: Data) {
        // Anything on the network could connect, so data that is not a valid scan is simply ignored.
        guard let bundle = try? ScanImporter.decode(data) else { return }
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "Scan received from iPhone"
        let rooms = bundle.rooms.count == 1 ? "1 room" : "\(bundle.rooms.count) rooms"
        alert.informativeText = "“\(bundle.name)” (\(rooms)) was sent to this Mac."
        let target = activeEditor
        if let target {
            // A house that already has rooms from this scan only takes what changed (see EditorModel.updateFromScan).
            let verb = target.project.containsRooms(from: bundle) ? "Update" : "Add to"
            alert.addButton(withTitle: "\(verb) “\(target.project.name)”")
        }
        alert.addButton(withTitle: "Open in New House")
        alert.addButton(withTitle: "Discard")

        // Buttons are numbered in the order they were added, starting at `.alertFirstButtonReturn`.
        let choice = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        switch (target, choice) {
        case (let target?, 0):
            target.importReceivedScan(bundle, data: data)
        case (.some, 1), (nil, 0):
            waitingForNewHouse = (bundle, data)
            NSDocumentController.shared.newDocument(nil)       // the same as File → New; its window then collects the scan
        default:
            break       // Discard
        }
    }
}
