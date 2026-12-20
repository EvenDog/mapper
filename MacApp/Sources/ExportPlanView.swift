// ExportPlanView.swift
// The "Export Plan" sheet: choose the floor or room, paper, scale and layers, see the page
// before saving, then save the drawing as a PDF (to print) or a PNG picture. The page layout
// and drawing are done by PlanSheet in the shared MapperRender code.

import MapperCore
import MapperRender
import SwiftUI
import UniformTypeIdentifiers

/// The three ways of choosing the scale, as shown in the Scale menu.
private enum ScaleChoice: Hashable {
    case best, fit
    /// A scale picked from the list, by its ratio (48 means 1/4" = 1').
    case fixed(Double)
}

struct ExportPlanView: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument
    /// `dismiss` closes this sheet.
    @Environment(\.dismiss) private var dismiss

    @State private var structureOnly: Bool
    @State private var options: SheetOptions
    @State private var scaleChoice = ScaleChoice.best
    /// Which page of a many-page drawing the preview shows (0 is the first).
    @State private var previewPage = 0
    @State private var pngDotsPerInch = 150.0

    init(model: EditorModel, document: HouseDocument) {
        self.model = model; self.document = document
        var start = SheetOptions()
        start.scope = model.scope
        _structureOnly = State(initialValue: model.structureOnly)
        // Start with the paper most people using these measurements have.
        start.paper = document.project.units == .imperial ? .letter : .a4
        _options = State(initialValue: start)
    }

    private var project: HouseProject { structureOnly ? document.project.structurePlan : document.project }

    /// The options with the Scale menu's choice applied.
    private var resolvedOptions: SheetOptions {
        var resolved = options
        if structureOnly {
            resolved.plainFloors = true
            resolved.showFurniture = true
            resolved.showZones = false
            resolved.showDevices = false
        }
        switch scaleChoice {
        case .best: resolved.scaleMode = .bestStandard
        case .fit: resolved.scaleMode = .fitToPage
        case .fixed(let ratio): resolved.scaleMode = .fixed(ratio)
        }
        return resolved
    }

    var body: some View {
        let chosen = resolvedOptions
        let layout = PlanSheet.layout(project: project, options: chosen)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                settings.frame(width: 330)
                Divider()
                preview(layout, chosen)
            }
            Divider()
            HStack {
                Text(summary(layout)).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save PNG…") { save(asPDF: false) }.disabled(layout == nil)
                Button("Save PDF…") { save(asPDF: true) }.disabled(layout == nil).keyboardShortcut(.defaultAction)
            }
            .padding(12)
            .background(.bar)
        }
        .frame(width: 920, height: 640)
        // If the choices change so there are fewer pages, don't leave the preview on a page that is gone.
        .onChange(of: layout?.pageCount) { _, count in previewPage = min(previewPage, max(0, (count ?? 1) - 1)) }
    }

    // MARK: Settings column

    private var settings: some View {
        Form {
            Section("What to draw") {
                Picker("Show", selection: $options.scope) {
                    let hasFloors = project.floors.count > 1
                    ForEach(Array(project.floors.enumerated()), id: \.element.id) { index, floor in
                        Text(hasFloors ? floor.name : "Whole house").tag(project.scope(forFloor: index))
                        ForEach(floor.rooms.filter { !$0.isCloset }) { Text(hasFloors ? "    \($0.name)" : $0.name).tag(ViewScope.room($0.id)) }
                    }
                }
            }
            Section("Page") {
                Picker("Paper", selection: $options.paper) {
                    ForEach(PaperSize.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Direction", selection: $options.orientation) {
                    ForEach(SheetOrientation.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Scale", selection: $scaleChoice) {
                    Text("Best fit, one page").tag(ScaleChoice.best)
                    Text("Fill the page").tag(ScaleChoice.fit)
                    Section("Exact scale, over several pages if needed") {
                        ForEach(PlanScale.standard(for: project.units), id: \.self) { Text($0.label).tag(ScaleChoice.fixed($0.ratio)) }
                    }
                }
                Toggle("Title strip with name, scale and scale bar", isOn: $options.showTitleStrip)
            }
            Section("Include") {
                Toggle("Structure Only", isOn: $structureOnly)
                if !structureOnly { Toggle("Furniture", isOn: $options.showFurniture) }
                Toggle("Wall lengths", isOn: $options.showWallLengths)
                Toggle("Room names and areas", isOn: $options.showRoomLabels)
                Toggle("Labels and dimension lines", isOn: $options.showAnnotations)
                if !structureOnly {
                    Toggle("Device markers", isOn: $options.showDevices)
                    Toggle("Zones", isOn: $options.showZones)
                }
                Toggle("Grid", isOn: $options.showGrid)
            }
            Section("PNG picture") {
                Picker("Sharpness", selection: $pngDotsPerInch) {
                    Text("Screen (72 dots per inch)").tag(72.0)
                    Text("Good (150)").tag(150.0)
                    Text("Print quality (300)").tag(300.0)
                }
                Text("A PNG is one picture of the whole plan at the scale above. A PDF stays sharp at any size and is the better choice for printing.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Preview

    @ViewBuilder private func preview(_ layout: SheetLayout?, _ chosen: SheetOptions) -> some View {
        VStack(spacing: 8) {
            if let layout, let picture = PlanSheet.image(page: min(previewPage, layout.pageCount - 1), layout: layout, project: project,
                                                         textures: document.textures, options: chosen, pixelsPerPoint: 1.5) {
                // `decorative` makes a SwiftUI picture straight from the drawn image.
                Image(decorative: picture, scale: 1.5)
                    .resizable().aspectRatio(contentMode: .fit)
                    .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                    .padding(20)
                if layout.pageCount > 1 {
                    HStack {
                        Button { previewPage -= 1 } label: { Image(systemName: "chevron.left") }.disabled(previewPage == 0)
                        Text("Page \(previewPage + 1) of \(layout.pageCount)").monospacedDigit()
                        Button { previewPage += 1 } label: { Image(systemName: "chevron.right") }.disabled(previewPage >= layout.pageCount - 1)
                    }
                    .padding(.bottom, 10)
                }
            } else {
                Text("There is nothing to draw here yet.\nAdd a room to this floor first.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    /// The line at the bottom: the scale and how many pages it comes to.
    private func summary(_ layout: SheetLayout?) -> String {
        guard let layout else { return "Nothing to export." }
        let pages = layout.pageCount == 1 ? "1 page" : "\(layout.pageCount) pages (\(layout.columns) across × \(layout.rows) down, to tape together)"
        return "Scale \(layout.scale.label)  ·  \(pages)"
    }

    // MARK: Saving

    /// Asks where to save, writes the PDF or PNG there, and shows the file in the Finder.
    private func save(asPDF: Bool) {
        let chosen = resolvedOptions
        let panel = NSSavePanel()
        panel.allowedContentTypes = [asPDF ? .pdf : .png]
        let part = project.name(of: chosen.scope)
        panel.nameFieldStringValue = "\(project.name) - \(part)" + (asPDF ? ".pdf" : ".png")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data = asPDF ? PlanSheet.pdfData(project: project, textures: document.textures, options: chosen)
                         : PlanSheet.pngData(project: project, textures: document.textures, options: chosen, dotsPerInch: pngDotsPerInch)
        do {
            guard let data else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url)
            dismiss()
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            dismiss()
            model.alert = AlertInfo(title: "The plan couldn’t be saved", message: error.localizedDescription)
        }
    }
}
