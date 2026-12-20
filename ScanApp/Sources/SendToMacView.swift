// SendToMacView.swift
// The "Send to Mac" sheet: lists the Macs on this Wi-Fi that have Mapper open, and sends the
// scan to the one you tap. It remembers that Mac, and next time sends to it without asking.
// The network plumbing is in MapperCore's ScanTransfer.swift.

import MapperCore
import Network
import SwiftUI

/// Keeps an up-to-date list of Macs advertising Mapper on the local network.
@MainActor
final class MacBrowser: ObservableObject {
    /// One Mac that was found: its name, and the address the system gave us for connecting to it.
    struct Mac: Identifiable {
        let name: String
        let endpoint: NWEndpoint
        var id: String { name }
    }

    @Published var macs: [Mac] = []
    private var browser: NWBrowser?

    func start() {
        let browser = NWBrowser(for: .bonjour(type: ScanTransfer.serviceType, domain: nil), using: ScanTransfer.parameters)
        // Called whenever a Mac appears or disappears. `[weak self]` avoids keeping this object alive by accident.
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap { result -> Mac? in
                // A Bonjour result's endpoint is a "service" with a name; other kinds are not ours.
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                return Mac(name: name, endpoint: result.endpoint)
            }.sorted { $0.name < $1.name }
            Task { @MainActor in self?.macs = found }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }
}

struct SendToMacView: View {
    let scanName: String
    let fileURL: URL
    let project: HouseProject
    let issues: [HouseScanIssue]
    @State private var reviewed = false

    init(scan: ScanBundle, fileURL: URL) {
        self.fileURL = fileURL
        scanName = scan.name
        let preview = scan.previewProject
        project = preview
        issues = preview.floors[0].scanChecks()
    }

    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser = MacBrowser()
    @State private var phase = Phase.choosing
    /// The Mac the last scan went to. `@AppStorage` keeps a small setting on the phone between launches.
    @AppStorage("lastMacName") private var lastMacName = ""
    /// False once the user asks to pick a Mac by hand, so we stop sending to the remembered one.
    @State private var mayUseRememberedMac = true

    /// Where the sheet is in the process.
    private enum Phase: Equatable {
        case choosing
        case sending(String)        // the Mac's name
        case sent(String)
        case failed(String)         // what went wrong
    }

    var body: some View {
        NavigationStack {
            List {
                if !issues.isEmpty && !reviewed {
                    HouseChecks(project: project, issues: issues)
                    Button("Continue to Macs") { reviewed = true }
                    Text("Choose Done to correct the scan, or continue and choose a Mac to send it as is.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    switch phase {
                    case .choosing:
                        Section {
                            if browser.macs.isEmpty {
                                HStack(spacing: 12) { ProgressView(); Text("Looking for Macs…").foregroundStyle(.secondary) }
                            }
                            ForEach(browser.macs) { mac in
                                Button { send(to: mac) } label: { Label(mac.name, systemImage: "laptopcomputer") }
                            }
                        } header: {
                            if issues.isEmpty && mayUseRememberedMac && !lastMacName.isEmpty { Text("Looking for \(lastMacName)…") }
                        } footer: {
                            Text("Open Mapper on your Mac and make sure both devices are on the same Wi-Fi. The first time, allow Mapper Scan to find devices on your local network.")
                        }
                    case .sending(let mac):
                        HStack(spacing: 12) { ProgressView(); Text("Sending “\(scanName)” to \(mac)…") }
                    case .sent(let mac):
                        Label("Sent to \(mac). Finish the import on the Mac.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Button("Send to a Different Mac") { chooseByHand() }
                    case .failed(let reason):
                        Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Button("Try Again") { chooseByHand() }
                    }
                }
            }
            .navigationTitle("Send to Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onAppear { browser.start() }
        // `onReceive` runs this every time the list of Macs changes: if the remembered Mac has shown up, send to it.
        .onReceive(browser.$macs) { macs in
            guard issues.isEmpty, mayUseRememberedMac, phase == .choosing,
                  let remembered = macs.first(where: { $0.name == lastMacName }) else { return }
            send(to: remembered)
        }
        .onDisappear { browser.stop() }
    }

    /// Back to the list of Macs, without sending to the remembered one automatically.
    private func chooseByHand() {
        mayUseRememberedMac = false
        phase = .choosing
    }

    private func send(to mac: MacBrowser.Mac) {
        guard let data = try? Data(contentsOf: fileURL) else {
            phase = .failed("The scan file could not be read.")
            return
        }
        phase = .sending(mac.name)
        ScanSender.send(data, to: mac.endpoint) { result in
            // The sender reports back on the main thread, so it is safe to update the screen here.
            Task { @MainActor in
                switch result {
                case .success:
                    lastMacName = mac.name
                    phase = .sent(mac.name)
                case .failure(let error): phase = .failed(error.localizedDescription)
                }
            }
        }
    }
}
