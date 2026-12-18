// swift-tools-version: 6.0
// Package manifest: tells Swift what libraries this folder contains.
// MapperCore  = the house data model and all the maths (no drawing).
// MapperRender = drawing code (2D plans, 3D scenes, exported images) shared by the Mac and iPhone apps.
import PackageDescription

let package = Package(
    name: "MapperCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "MapperCore", targets: ["MapperCore"]),
        .library(name: "MapperRender", targets: ["MapperRender"]),
    ],
    targets: [
        .target(name: "MapperCore"),
        .target(name: "MapperRender", dependencies: ["MapperCore"]),
        .executableTarget(name: "mapper-sample", dependencies: ["MapperCore", "MapperRender"]),
        .testTarget(name: "MapperCoreTests", dependencies: ["MapperCore"]),
        .testTarget(name: "MapperRenderTests", dependencies: ["MapperCore", "MapperRender"]),
    ],
    swiftLanguageModes: [.v5]
)
