import XCTest
@testable import MapperCore

final class LightingSceneTests: XCTestCase {
    func testOldProjectAndRemovingAllPresets() throws {
        var house = HouseProject(name: "Legacy")
        let data = try ProjectPackage.encodeProject(house)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("lightingScenes"))
        XCTAssertEqual(try ProjectPackage.decodeProject(data).sceneList, [.movie, .relax, .off])
        house.lightingScenes = []
        XCTAssertEqual(try ProjectPackage.decodeProject(ProjectPackage.encodeProject(house)).sceneList, [])
    }

    func testCustomizedScenesRoundTrip() throws {
        var house = HouseProject(name: "Test")
        var custom = LightingScene(name: "Dinner", symbol: "fork.knife", tint: "Mint")
        custom.pinned = true
        custom.lights["light.table"] = SceneLight(percent: 50, rgb: [255, 100, 20])
        custom.lights["light.sink"] = SceneLight(on: false)
        var movie = LightingScene.movie
        movie.name = "Cinema"
        movie.preset = SceneLight(percent: 12, kelvin: 2200)
        house.lightingScenes = [movie, custom]
        XCTAssertEqual(try ProjectPackage.decodeProject(ProjectPackage.encodeProject(house)), house)
    }
}
