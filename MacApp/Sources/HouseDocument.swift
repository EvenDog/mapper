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
        if let bytes = files[Self.historyFile]?.regularFileContents { readHistory(bytes) }
    }

    struct Revision: Codable, Identifiable, Sendable {
        var id = UUID()
        var date = Date()
        let title: String
        var project: HouseProject
    }

    /// Imported meshes can dwarf the plan. Store each distinct mesh once across undoable versions.
    private struct Archive: Codable {
        struct Entry: Codable {
            var revision: Revision
            var models: [Int]?
        }
        var models: [FurnitureModel] = []
        var entries: [Entry] = []

        init(_ history: [Revision]) {
            for var revision in history {
                let refs = revision.project.furnitureModels?.map { asset in
                    if let i = models.firstIndex(of: asset) { return i }
                    models.append(asset)
                    return models.count - 1
                }
                revision.project.furnitureModels = nil
                entries.append(Entry(revision: revision, models: refs))
            }
        }

        var revisions: [Revision] {
            entries.compactMap { entry in
                var revision = entry.revision
                guard !revision.project.floors.isEmpty,
                      revision.project.formatVersion <= currentProjectFormatVersion else { return nil }
                if let refs = entry.models {
                    guard refs.allSatisfy(models.indices.contains) else { return nil }
                    revision.project.furnitureModels = refs.map { models[$0] }
                }
                return revision
            }
        }
    }

    struct Snapshot: Sendable {
        let package: ProjectPackage
        let history: [Revision]

        func wrapper() throws -> FileWrapper {
            var top = [ProjectPackage.projectFileName: FileWrapper(regularFileWithContents: try ProjectPackage.encodeProject(package.project))]
            for (folder, files) in [(ProjectPackage.texturesFolder, package.textures), (ProjectPackage.scansFolder, package.scans)]
            where !files.isEmpty {
                top[folder] = FileWrapper(directoryWithFileWrappers: files.mapValues { FileWrapper(regularFileWithContents: $0) })
            }
            if !history.isEmpty {
                let data = try JSONEncoder().encode(Archive(history))
                top[historyFile] = FileWrapper(regularFileWithContents: data)
            }
            return FileWrapper(directoryWithFileWrappers: top)
        }
    }

    static let historyFile = "history.json"
    static let limit = 10
    @Published private(set) var history: [Revision] = []
    private(set) var historyUnreadable = false

    /// Keep a single copy of each asset across versions. Imported files have unique names.
    func snapshot(contentType: UTType) throws -> Snapshot {
        let versions = [project] + history.map(\.project)
        let textureNames = Set(versions.flatMap { $0.textures.map(\.fileName) + $0.floors.compactMap(\.traceImage?.fileName) })
        let scanNames = Set(versions.flatMap { $0.scans.map(\.fileName) })
        let package = ProjectPackage(project: project, textures: textures.filter { textureNames.contains($0.key) },
                                     scans: scans.filter { scanNames.contains($0.key) })
        return Snapshot(package: package, history: history)
    }

    func fileWrapper(snapshot: Snapshot, configuration: WriteConfiguration) throws -> FileWrapper {
        try snapshot.wrapper()
    }

    func readHistory(_ data: Data) {
        do {
            let archive = try JSONDecoder().decode(Archive.self, from: data)
            history = Array(archive.revisions.prefix(Self.limit))
            historyUnreadable = history.count != archive.entries.count
        } catch { historyUnreadable = true }
    }

    private func recording(_ project: HouseProject, title: String) -> [Revision] {
        [Revision(title: title, project: project)] + history.prefix(Self.limit - 1)
    }

    func checkpoint(_ name: String, undoManager: UndoManager?) {
        replaceHistory(recording(project, title: name), undoManager: undoManager)
    }

    func replaceHistory(_ versions: [Revision], undoManager: UndoManager?) {
        let previous = history
        history = versions
        undoManager?.registerUndo(withTarget: self) { doc in doc.replaceHistory(previous, undoManager: undoManager) }
        undoManager?.setActionName(versions.isEmpty ? "Clear History" : "Save Version")
    }

    private func needsVersion(_ old: HouseProject, _ new: HouseProject) -> Bool {
        if old.id != new.id || old.scans != new.scans || old.textures != new.textures ||
            old.furnitureModels != new.furnitureModels || old.floors.count != new.floors.count { return true }
        for (a, b) in zip(old.floors, new.floors) {
            if a.id != b.id || a.elevation != b.elevation || a.traceImage?.fileName != b.traceImage?.fileName ||
                a.rooms.count != b.rooms.count { return true }
            for (r, s) in zip(a.rooms, b.rooms) {
                if r.id != s.id || r.parentRoomID != s.parentRoomID || r.origin != s.origin ||
                    r.rotation != s.rotation || r.walls != s.walls { return true }
            }
        }
        return false
    }

    /// Replaces the project and registers how to undo it. Undoing calls this again with the old
    /// project, which automatically registers the redo. Registering an undo is also what tells
    /// macOS the document has unsaved changes (so autosave kicks in).
    func apply(_ newProject: HouseProject, replacing oldProject: HouseProject, actionName: String, undoManager: UndoManager?) {
        if undoManager?.isUndoing != true && undoManager?.isRedoing != true &&
            (actionName == "Restore Version" || actionName == "Clean Up Floor" || needsVersion(oldProject, newProject)) {
            history = recording(oldProject, title: "Before " + actionName)
        }
        project = newProject
        undoManager?.registerUndo(withTarget: self) { document in
            document.apply(oldProject, replacing: newProject, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }
}
