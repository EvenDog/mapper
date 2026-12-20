import XCTest
import MapperCore
import MapperRender
import PDFKit

final class MeasurementReportTests: XCTestCase {
    func testReport() throws {
        var house = HouseProject(name: "Lake House")
        XCTAssertNil(MeasurementReport.pdf(project: house))
        for i in 1...9 {
            _ = house.addRectangularRoom(name: "Office \(i)", center: Point2(Double(i)*5, 0), width: 4, depth: 3)
        }
        house.units = .metric
        house.floors.append(Floor(name: "Upper floor"))
        house.floors[1].rooms = SampleHouse.make().floors[0].rooms
        let pdf = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(MeasurementReport.pdf(project: house))))
        XCTAssertEqual(pdf.pageCount, 3)
        XCTAssertTrue(pdf.page(at: 1)?.string?.contains("Office 9") == true)
        XCTAssertTrue(pdf.page(at: 2)?.string?.contains("Upper floor") == true)
        let sample = try XCTUnwrap(MeasurementReport.pdf(project: SampleHouse.make()))
        if let output = ProcessInfo.processInfo.environment["MAPPER_REPORT_SAMPLE"] {
            try sample.write(to: URL(fileURLWithPath: output))
        }
    }
}
