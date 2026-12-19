// HouseDocument.swift
// One open project. Reads and writes the .mapperhouse folder and holds the house model
// while it is being edited. All changes go through `apply`, which also records Undo.

import MapperCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// The .mapperhouse project type (declared in the app's Info.plist as a folder that looks like a file).
    static let mapperHouse = UTType(exportedAs: "com.mapper.house")
    /// The .mapperscan file the iPhone app produces.
    static let mapperScan = UTType(importedAs: "com.mapper.scan")
}

final class HouseDocument: ReferenceFileDocument {
    /// `@Published` tells SwiftUI to redraw any view showing the project whenever it changes.
    @Published var project: HouseProject
    /// Imported floor images and original scan files, by file name. They are saved alongside project.json.
    var textures: [String: Data] = [:]
    var scans: [String: Data] = [:]

    static var readableContentTypes: [UTType] { [.mapperHouse] }

    /// A new, empty project.
    init() {
        project = HouseProject(name: "My House")
    }

    /// Opening an existing project folder. A FileWrapper is macOS's in-memory picture of a file or folder.
    init(configuration: ReadConfiguration) throws {
        let files = configuration.file.fileWrappers ?? [:]
        guard let data = files[ProjectPackage.projectFileName]?.regularFileContents else {
            throw ProjectError.missingProjectFile
        }
        project = try ProjectPackage.decodeProject(data)
        func load(_ folder: String) -> [String: Data] {
            var out: [String: Data] = [:]
            for (name, wrapper) in files[folder]?.fileWrappers ?? [:] { out[name] = wrapper.regularFileContents }
            return out
        }
        textures = load(ProjectPackage.texturesFolder)
        scans = load(ProjectPackage.scansFolder)
    }

    /// A frozen copy of everything, taken on the main thread; saving then happens in the background.
    func snapshot(contentType: UTType) throws -> ProjectPackage {
        // Only keep files the project still refers to (e.g. not a scan whose import was undone).
        let textureNames = Set(project.textures.map(\.fileName)).union(project.floors.compactMap(\.traceImage?.fileName))
        let scanNames = Set(project.scans.map(\.fileName))
        return ProjectPackage(project: project,
                              textures: textures.filter { textureNames.contains($0.key) },
                              scans: scans.filter { scanNames.contains($0.key) })
    }

    func fileWrapper(snapshot: ProjectPackage, configuration: WriteConfiguration) throws -> FileWrapper {
        var top: [String: FileWrapper] = [
            ProjectPackage.projectFileName: FileWrapper(regularFileWithContents: try ProjectPackage.encodeProject(snapshot.project)),
        ]
        for (folder, files) in [(ProjectPackage.texturesFolder, snapshot.textures), (ProjectPackage.scansFolder, snapshot.scans)]
        where !files.isEmpty {
            top[folder] = FileWrapper(directoryWithFileWrappers: files.mapValues { FileWrapper(regularFileWithContents: $0) })
        }
        return FileWrapper(directoryWithFileWrappers: top)
    }

    /// Replaces the project and registers how to undo it. Undoing calls this again with the old
    /// project, which automatically registers the redo. Registering an undo is also what tells
    /// macOS the document has unsaved changes (so autosave kicks in).
    func apply(_ newProject: HouseProject, replacing oldProject: HouseProject, actionName: String, undoManager: UndoManager?) {
        project = newProject
        undoManager?.registerUndo(withTarget: self) { document in
            document.apply(oldProject, replacing: newProject, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }
}
