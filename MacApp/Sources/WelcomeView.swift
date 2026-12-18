// WelcomeView.swift
// The home screen: the small window Mapper shows when it starts, instead of a file picker.
// It offers the usual ways in — a new house, an existing file, the sample house — and
// lists the houses opened most recently.

import MapperCore
import SwiftUI

struct WelcomeView: View {
    // "Environment" values are tools SwiftUI hands to a view. These three create a new document
    // window, open a file in a document window, and close this window.
    @Environment(\.newDocument) private var newDocument
    @Environment(\.openDocument) private var openDocument
    @Environment(\.dismiss) private var dismiss

    /// The files in macOS's "Open Recent" list that still exist, newest first.
    @State private var recentHouses: [URL] = []
    @State private var errorMessage: String?

    var body: some View {
        HStack(spacing: 0) {
            // Left: the app's name and the main actions.
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 112, height: 112)
                Text("Mapper").font(.system(size: 30, weight: .bold))
                Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer().frame(height: 10)
                actionButton("New House", systemImage: "plus.square") {
                    newDocument { HouseDocument() }
                    dismiss()
                }
                actionButton("Open…", systemImage: "folder") {
                    // The standard Open panel; choosing a file opens it in an editor window.
                    NSDocumentController.shared.openDocument(nil)
                    dismiss()
                }
                actionButton("Open Sample House", systemImage: "house") {
                    newDocument {
                        let document = HouseDocument()
                        document.project = SampleHouse.make()
                        return document
                    }
                    dismiss()
                }
            }
            .padding(30)
            .frame(width: 300)

            Divider()

            // Right: recently opened houses.
            VStack(alignment: .leading, spacing: 0) {
                Text("Recent Houses").font(.headline).padding([.horizontal, .top], 16).padding(.bottom, 8)
                if recentHouses.isEmpty {
                    Text("Houses you open will appear here.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(recentHouses, id: \.self) { url in
                        Button { open(url) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(url.deletingPathExtension().lastPathComponent)
                                Text(url.deletingLastPathComponent().path(percentEncoded: false))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())      // makes the whole row clickable, not just the text
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.inset)
                }
            }
            .frame(width: 320)
        }
        .frame(height: 400)
        .onAppear {
            recentHouses = NSDocumentController.shared.recentDocumentURLs.filter {
                FileManager.default.fileExists(atPath: $0.path)
            }
        }
        .alert("Couldn’t open that house", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    /// One of the wide buttons on the left.
    private func actionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage).frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.large)
    }

    /// Opens a recent house in an editor window, then closes the home screen.
    private func open(_ url: URL) {
        // Opening a file takes a moment, so it runs as a `Task` (background work that can wait with `await`).
        Task {
            do {
                try await openDocument(at: url)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
