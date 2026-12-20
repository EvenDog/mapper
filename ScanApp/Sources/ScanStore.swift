import Foundation
import MapperCore
import SwiftUI

@MainActor
final class ScanStore: ObservableObject {
    @Published private(set) var scans: [ScanBundle] = []
    @Published private(set) var modified: [UUID: Date] = [:]
    @Published var lastError: String?
    private let folder: URL
    private var files: [UUID: URL] = [:]

    init(folder: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]) {
        self.folder = folder
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
            var skipped: [String] = []
            for url in urls where url.pathExtension.lowercased() == "mapperscan" {
                do {
                    let scan = try ScanImporter.decode(Data(contentsOf: url))
                    guard files[scan.id] == nil else { skipped.append(url.lastPathComponent); continue }
                    files[scan.id] = url
                    modified[scan.id] = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? scan.createdAt
                    scans.append(scan)
                } catch { skipped.append(url.lastPathComponent) }
            }
            scans.sort { modified[$0.id, default: $0.createdAt] > modified[$1.id, default: $1.createdAt] }
            if !skipped.isEmpty {
                lastError = "Unreadable or duplicate scans were left in Files. Check " + skipped.joined(separator: ", ")
            }
        } catch { lastError = error.localizedDescription }
    }

    // Keep the original path even when the display name changes or Files renamed the document.
    func fileURL(for scan: ScanBundle) -> URL {
        files[scan.id] ?? folder.appendingPathComponent("\(slug(scan.name).prefix(40))-\(scan.id.uuidString).mapperscan")
    }

    func scan(_ id: UUID) -> ScanBundle? { scans.first { $0.id == id } }

    static func angleKey(_ id: UUID) -> String { "favoriteAngles.\(id.uuidString)" }

    @discardableResult
    func create(name: String, copying original: ScanBundle? = nil) -> ScanBundle? {
        var scan = ScanBundle(name: name.isEmpty ? "My House" : name)
        scan.rooms = original?.rooms ?? []
        scan.deviceModel = original?.deviceModel ?? Self.deviceModel
        guard save(scan) else { return nil }
        scans.insert(scan, at: 0)
        return scan
    }

    @discardableResult
    func update(_ id: UUID, _ change: (inout ScanBundle) -> Void) -> Bool {
        guard let i = scans.firstIndex(where: { $0.id == id }) else {
            lastError = "This scan is no longer available."
            return false
        }
        var candidate = scans[i]
        change(&candidate)
        guard save(candidate) else { return false }
        scans[i] = candidate
        return true
    }

    func delete(_ id: UUID) {
        guard let i = scans.firstIndex(where: { $0.id == id }) else { return }
        do {
            try FileManager.default.removeItem(at: fileURL(for: scans[i]))
            UserDefaults.standard.removeObject(forKey: Self.angleKey(id))
            scans.remove(at: i)
            files[id] = nil
            modified[id] = nil
        } catch { lastError = "Couldn’t delete the scan. \(error.localizedDescription)" }
    }

    private func save(_ scan: ScanBundle) -> Bool {
        let url = fileURL(for: scan)
        do {
            try ScanImporter.encode(scan).write(to: url, options: .atomic)
            files[scan.id] = url
            modified[scan.id] = Date()
            return true
        } catch {
            lastError = "Couldn’t save the scan. \(error.localizedDescription)"
            return false
        }
    }

    static var deviceModel: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
