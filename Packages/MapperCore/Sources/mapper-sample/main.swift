// mapper-sample: a tiny command-line tool that writes the sample house, the sample scan and a
// sample Home Assistant export to a folder. Used to produce the files in the repo's Sample/ folder.
// Run with:  swift run mapper-sample <output-folder>

import Foundation
import MapperCore
import MapperRender

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Sample")
do {
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let project = SampleHouse.make()
    try ProjectPackage(project: project).write(to: output.appendingPathComponent("Sample House.\(ProjectPackage.fileExtension)"))
    try ScanImporter.encode(SampleHouse.makeScan()).write(to: output.appendingPathComponent("Sample Scan - Office.mapperscan"))
    let manifest = try ViewRenderer.writeExport(project: project, textures: [:], views: project.views,
                                                to: output.appendingPathComponent("Sample Export"))
    print("Wrote sample project, sample scan and \(manifest.views.count) exported views to \(output.path)")
} catch {
    print("Failed: \(error.localizedDescription)")
    exit(1)
}
