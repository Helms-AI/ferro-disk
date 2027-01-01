import Foundation
import XCTest
@testable import FerroDisk

@MainActor
final class CleanupScanTests: XCTestCase {
    func testAllocatedBytesCountHardLinksOnceWithinATarget() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let file = dir.appendingPathComponent("data")
        try Data(repeating: 0x33, count: 131_072).write(to: file)
        let single = await LiveSystemEngine.shared.measureDirectoryAllocated(atPath: dir.path)
        XCTAssertGreaterThan(single.bytes, 0)
        try fm.linkItem(at: file, to: dir.appendingPathComponent("other"))
        let linked = await LiveSystemEngine.shared.measureDirectoryAllocated(atPath: dir.path)
        XCTAssertEqual(linked.bytes, single.bytes)
    }

    func testMissingTargetsNeverSelectTheEntireCategory() {
        let model = FerroAppModel(startServices: false)
        model.strata = [
            StrataScanResult(id: "logs", icon: "", title: "", subtitle: "", paths: ["/fixture"], bytes: 4096, fileCount: 1)
        ]
        XCTAssertEqual(model.totalSelectedReclaimBytes, 0)
        model.strataTargets = ["logs": []]
        XCTAssertEqual(model.totalSelectedReclaimBytes, 0)
    }
}
