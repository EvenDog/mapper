// ProjectStore.swift
// Saving and loading a project on disk.
//
// A project is a FOLDER (macOS shows it as a single file with the extension .mapperhouse):
//
//   MyHouse.mapperhouse/
//     project.json     the editable house (rooms, furniture, devices, saved views)
//     textures/        imported floor images
//     scans/           the original .mapperscan files, untouched
//
// Generated dashboard exports are never stored in here; they go to a folder you choose.

import Foundation

public enum ProjectError: LocalizedError, Equatable {
    case newerFormat(found: Int, supported: Int)
    case missingProjectFile

    public var errorDescription: String? {
        switch self {
        case .newerFormat(let found, let supported):
            "This file was made by a newer version of Mapper (format \(found); this app reads up to \(supported))."
        case .missingProjectFile:
            "This doesn’t look like a Mapper project: project.json is missing."
        }
    }
}

/// Everything in a project folder, held in memory.
public struct ProjectPackage: Equatable, Sendable {
    public var project: HouseProject
    /// File name → file contents for the `textures/` folder.
    public var textures: [String: Data] = [:]
    /// File name → file contents for the `scans/` folder.
    public var scans: [String: Data] = [:]

    public init(project: HouseProject, textures: [String: Data] = [:], scans: [String: Data] = [:]) {
        self.project = project; self.textures = textures; self.scans = scans
    }

    public static let projectFileName = "project.json"
    public static let texturesFolder = "textures"
    public static let scansFolder = "scans"
    public static let fileExtension = "mapperhouse"

    /// Turns the project into JSON text. Keys are sorted so the file is stable and easy to compare.
    public static func encodeProject(_ project: HouseProject) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(project)
    }

    public static func decodeProject(_ data: Data) throws -> HouseProject {
        // Peek at the version first, so a too-new file gives a clear message instead of a confusing decode error.
        struct VersionOnly: Decodable { var formatVersion: Int }
        if let v = try? JSONDecoder().decode(VersionOnly.self, from: data), v.formatVersion > currentProjectFormatVersion {
            throw ProjectError.newerFormat(found: v.formatVersion, supported: currentProjectFormatVersion)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var project = try decoder.decode(HouseProject.self, from: data)
        // Older repeated imports reused RoomPlan IDs. Preserve the first occurrence
        // and give subsequent independent scan openings their own editing identity.
        var seen = Set<UUID>()
        for f in project.floors.indices {
            for r in project.floors[f].rooms.indices {
                for w in project.floors[f].rooms[r].walls.indices {
                    let openings = project.floors[f].rooms[r].walls[w].openings
                    for (i, opening) in openings.enumerated() where !seen.insert(opening.id).inserted {
                        if opening.linkedOpeningID == nil {
                            project.floors[f].rooms[r].walls[w].openings[i].id = UUID()
                        }
                    }
                }
            }
        }
        return project
    }

    /// Writes the project folder to disk, replacing whatever was there.
    public func write(to url: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        try Self.encodeProject(project).write(to: url.appendingPathComponent(Self.projectFileName))
        for (folder, files) in [(Self.texturesFolder, textures), (Self.scansFolder, scans)] where !files.isEmpty {
            let dir = url.appendingPathComponent(folder)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for (name, data) in files { try data.write(to: dir.appendingPathComponent(name)) }
        }
    }

    /// Reads a project folder from disk.
    public static func read(from url: URL) throws -> ProjectPackage {
        let fm = FileManager.default
        let projectURL = url.appendingPathComponent(projectFileName)
        guard fm.fileExists(atPath: projectURL.path) else { throw ProjectError.missingProjectFile }
        var package = ProjectPackage(project: try decodeProject(Data(contentsOf: projectURL)))
        func load(_ folder: String) -> [String: Data] {
            let dir = url.appendingPathComponent(folder)
            var out: [String: Data] = [:]
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where !name.hasPrefix(".") {
                out[name] = try? Data(contentsOf: dir.appendingPathComponent(name))
            }
            return out
        }
        package.textures = load(texturesFolder)
        package.scans = load(scansFolder)
        return package
    }
}

/// Turns any name into a safe lowercase file/URL name: "Living Room!" → "living-room".
public func slug(_ text: String) -> String {
    var out = ""
    for ch in text.lowercased() {
        if ch.isASCII, ch.isLetter || ch.isNumber { out.append(ch) }
        else if !out.hasSuffix("-") { out.append("-") }
    }
    let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    return trimmed.isEmpty ? "untitled" : trimmed
}

/// A short fingerprint of some data (FNV-1a hash, 8 hex characters). Used to give each exported
/// image a version tag so browsers know when the picture has changed.
public func shortHash(_ data: Data) -> String {
    var hash: UInt32 = 2_166_136_261
    for byte in data {
        hash ^= UInt32(byte)
        hash = hash &* 16_777_619     // &* is "multiply and let it wrap around" instead of crashing on overflow
    }
    return String(format: "%08x", hash)
}
