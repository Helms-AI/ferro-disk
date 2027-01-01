import Foundation
import XCTest
@testable import FerroDiskScanner

final class IndexedFileQueryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func add(_ path: String, blocks: Int = 1) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x35, count: 16384 * blocks).write(to: url)
    }

    private func index() throws -> VolumeDiskIndex {
        let config = VolumeIndexConfig(largeFileThresholdBytes: 1, duplicateMinBytes: 1, purpose: .analysis)
        return try XCTUnwrap(VolumeDiskIndex.buildFull(rootPath: root.path, config: config, maxConcurrency: 1))
    }

    func testIntermediateExclusionsApplyBeforeLimitingAndBucketing() throws {
        let included = ["a/keep", "b/.github/keep", "Pods/builds/keep", "NotPods/build/keep"]
        let excluded = ["a/.git/objects/skip", "b/Pods/build/nested/skip", "node_modules/.git/sub/skip", "c/blocked/skip"]
        for path in included + excluded { try add(path) }
        let disk = try index()
        let policies = [" .git ", "Pods/build", root.appendingPathComponent("c/blocked").path]
        let files = try XCTUnwrap(disk.largeFiles(under: root.path, minimumBytes: 1, excludedPatterns: policies))
        let duplicates = try XCTUnwrap(disk.duplicateSizeBuckets(under: root.path, minimumBytes: 1, excludedPatterns: policies))
        let paths = included.map { VolumeDiskIndex.canonicalizePath(root.appendingPathComponent($0).path) }.sorted()
        XCTAssertEqual(files.map(\.path), paths)
        XCTAssertEqual(duplicates.values.flatMap { $0 }.map(\.path).sorted(), paths)
        let limited = try XCTUnwrap(disk.largeFiles(under: root.path, minimumBytes: 1, excludedPatterns: policies, limit: 2))
        XCTAssertEqual(limited.map(\.path), Array(paths.prefix(2)))
    }

    func testBoundedResultsMatchFullOrderingForTiesAndSmallLimits() throws {
        for i in 0..<75 { try add("group-\(i % 5)/sample-\(i)", blocks: (i * 3) % 8 + 1) }
        let disk = try index()
        let all = try XCTUnwrap(disk.largeFiles(under: root.path, minimumBytes: 1, limit: .max))
        XCTAssertEqual(all.count, 75)
        let expected = all.sorted { $0.bytes == $1.bytes ? $0.path < $1.path : $0.bytes > $1.bytes }
        for limit in [-1, 0, 1, 2, 7, 15, 28, 74, 75, 100] {
            let limited = try XCTUnwrap(disk.largeFiles(under: root.path, minimumBytes: 1, limit: limit))
            XCTAssertEqual(limited, Array(expected.prefix(max(0, limit))))
        }
    }
}
