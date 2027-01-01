import FerroDiskScanner
import Foundation
import os
import XCTest
@testable import FerroDisk

@MainActor
final class DuplicatePreviewTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: root)
    }

    private func write(_ name: String, bytes: Data) throws -> IndexedDuplicateCandidate {
        let file = root.appendingPathComponent(name)
        try bytes.write(to: file)
        let identity = try XCTUnwrap(FileIdentity.read(path: file.path))
        return IndexedDuplicateCandidate(path: file.path, bytes: Int64(bytes.count),
                                         modifiedEpoch: Double(identity.modifiedSeconds), inode: identity.inode)
    }

    func testIndexedPreviewIsBoundedAndContainsOnlyCompleteGroups() async throws {
        let snapshots = OSAllocatedUnfairLock(initialState: [[DuplicateCluster]]())
        var buckets: [Int64: [IndexedDuplicateCandidate]] = [:]
        for i in 1...50 {
            let data = Data(repeating: 0x35, count: 1024 + i)
            let candidates = try ["a", "b", "c"].map { try write("\(i)-\($0)", bytes: data) }
            buckets[Int64(data.count)] = candidates
        }
        let final = await LiveSystemEngine.shared.scanDuplicatesFromIndexedBuckets(
            buckets: buckets, maxConcurrency: 4,
            onPreview: { rows in snapshots.withLock { $0.append(rows) } },
            onProgress: { _, _ in }
        )
        XCTAssertEqual(final.count, 50)
        let previews = snapshots.withLock { $0 }
        XCTAssertEqual(previews.count, 1)
        let preview = try XCTUnwrap(previews.first)
        XCTAssertEqual(preview.count, 32)
        XCTAssertEqual(Set(preview.map(\.id)).count, preview.count)
        for group in preview {
            XCTAssertEqual(group.copies.count, 3)
            XCTAssertEqual(group.copies, final.first { $0.id == group.id }?.copies)
        }
    }

    func testCancelFromPreviewYieldsNoFinalGroups() async throws {
        let status = OSAllocatedUnfairLock(initialState: Task<[DuplicateCluster], Never>?.none)
        let snapshots = OSAllocatedUnfairLock(initialState: 0)
        var buckets: [Int64: [IndexedDuplicateCandidate]] = [:]
        for i in 1...36 {
            let data = Data(repeating: 0x66, count: 1024 + i)
            buckets[Int64(data.count)] = try ["a", "b"].map { try write("\(i)-\($0)", bytes: data) }
        }
        let scan = Task { @MainActor in
            await LiveSystemEngine.shared.scanDuplicatesFromIndexedBuckets(
                buckets: buckets, maxConcurrency: 1,
                onPreview: { rows in
                    snapshots.withLock { $0 += rows.count }
                    status.withLock { $0?.cancel() }
                },
                onProgress: { _, _ in }
            )
        }
        status.withLock { $0 = scan }
        let final = await scan.value
        XCTAssertEqual(snapshots.withLock { $0 }, 32)
        XCTAssertTrue(final.isEmpty)
    }

    func testStreamingPreviewRequiresFullHashesAndExcludesSingleCopies() async throws {
        let snapshots = OSAllocatedUnfairLock(initialState: [[DuplicateCluster]]())
        let original = Data(repeating: 0x78, count: 300_000)
        var collision = original
        collision[25_000] = 0x62
        _ = try write("a", bytes: original)
        _ = try write("b", bytes: collision)
        _ = try write("c", bytes: original)
        let final = await LiveSystemEngine.shared.scanDuplicatesStreaming(
            rootPath: root.path, minBytes: 1, maxConcurrency: 3,
            onPreview: { rows in snapshots.withLock { $0.append(rows) } },
            onProgress: { _, _ in }
        )
        XCTAssertEqual(final.count, 1)
        let previews = snapshots.withLock { $0 }
        XCTAssertEqual(previews.count, 1)
        let group = try XCTUnwrap(previews.first?.first)
        XCTAssertEqual(group.copies.map { URL(fileURLWithPath: $0.path).lastPathComponent }, ["a", "c"])
        XCTAssertEqual(group.copies, final.first?.copies)
        XCTAssertEqual(group.id, final.first?.id)
    }
}
