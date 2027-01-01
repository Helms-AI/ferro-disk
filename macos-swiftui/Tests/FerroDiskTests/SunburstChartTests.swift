import CoreGraphics
import XCTest
@testable import FerroDisk

final class SunburstChartTests: XCTestCase {
    func testArcAndHitTestingShareGeometryAndIncludeUnchartedBytesInPercentages() throws {
        let slices: [FolderSlice] = (0..<10).map { index in
            FolderSlice(id: String(index), name: "Folder", path: "/\(index)", bytes: Int64(10 - index),
                        isDirectory: index.isMultiple(of: 2), fileCount: 2, dirCount: 1)
        }
        let chart = SunburstChart(slices: slices)
        XCTAssertEqual(chart.topSlices.map(\.id), Array(slices.prefix(8)).map(\.id))
        XCTAssertEqual(chart.totalBytes, 55)
        XCTAssertEqual(chart.totalFiles, 20)
        XCTAssertEqual(chart.totalDirectories, 15)
        XCTAssertEqual(chart.arcs.count, 8)
        let size = CGSize(width: 420, height: 400)
        var angle = 0.0
        for arc in chart.arcs {
            XCTAssertEqual(arc.startOffsetDeg, angle)
            XCTAssertEqual(arc.fraction, Double(arc.slice.bytes) / 55.0, accuracy: 0.000001)
            angle = arc.endOffsetDeg
            let middle = (arc.startOffsetDeg + arc.endOffsetDeg) / 2 * .pi / 180
            let point = CGPoint(x: 210 + 130 * sin(middle), y: 200 - 130 * cos(middle))
            guard case .wedge(let hit) = chart.hitTest(point: point, in: size) else {
                return XCTFail("Rendered wedge must be selectable")
            }
            XCTAssertEqual(hit.id, arc.id)
        }
        XCTAssertEqual(angle, 360)
        guard case .centerHub = chart.hitTest(point: CGPoint(x: 210, y: 200), in: size),
              case .outside = chart.hitTest(point: .zero, in: size) else {
            return XCTFail("Hub and outside clicks should not select a wedge")
        }
    }

    func testEmptyListingReportsZeroAndHasNoWedge() {
        let chart = SunburstChart(slices: [])
        XCTAssertEqual(chart.totalBytes, 0)
        XCTAssertTrue(chart.arcs.isEmpty)
        guard case .outside = chart.hitTest(point: CGPoint(x: 50, y: 15), in: CGSize(width: 100, height: 100)) else {
            return XCTFail("An empty listing must have no selectable wedge")
        }
    }
}
