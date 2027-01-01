import FerroDiskScanner
import Foundation
import XCTest
@testable import FerroDisk

@MainActor
final class DuplicateArchiveTests: XCTestCase {
    private let scope = FileScanScope(root: "/sample", threshold: 200, hidden: true, exclusions: [".git"])
    private let timestamp = Date(timeIntervalSince1970: 1_782_000_000.125)

    private func group(_ id: String, prefix: String = "sample") -> DuplicateCluster {
        let copies = ["one", "two", "three"].map {
            DuplicateCopy(id: "\(id)-\($0)", path: "/\(prefix)/\(id)/\($0)", modified: timestamp, bytes: 220_000)
        }
        return DuplicateCluster(id: id, name: "Résumé 📁.zip", eachBytes: 220_000, copies: copies)
    }

    private func payload(_ groups: [DuplicateCluster]) -> DuplicatesCachePayload {
        DuplicatesCachePayload(rootPath: scope.root, minKB: scope.threshold, clusters: groups, progressText: "Ready")
    }

    private func fixture() -> (URL, ScreenStateCacheStore) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (directory, ScreenStateCacheStore(directoryURL: directory))
    }

    func testRestoresOrderedSummariesAndResolvesOnlyTheSelectedGroup() async throws {
        let (directory, store) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = [group("group-b"), group("group-a")]
        await DuplicateArchive(store: store).save(payload(source), scope: scope, at: timestamp)
        let reader = DuplicateArchive(store: store)
        let entry = await reader.load(scope: scope)
        let restored = try XCTUnwrap(entry)
        XCTAssertEqual(restored.cachedAt, timestamp)
        XCTAssertEqual(restored.screenId, "files_duplicates")
        XCTAssertEqual(restored.schemaVersion, 2)
        XCTAssertEqual(restored.payload.progressText, "Ready")
        let summaries = restored.payload.clusters
        XCTAssertEqual(summaries.map(\.id), source.map(\.id))
        XCTAssertTrue(summaries.allSatisfy { $0.copies.isEmpty })
        XCTAssertEqual(summaries.map(\.copyCount), [3, 3])
        XCTAssertEqual(summaries.map(\.wastedBytes), source.map(\.wastedBytes))
        let selected = try XCTUnwrap(summaries.last)
        let detail = await reader.detail(for: selected)
        XCTAssertEqual(detail?.copies, source.last?.copies)
        let impostor = DuplicateCluster(id: selected.id, name: "wrong", eachBytes: selected.eachBytes,
                                        copies: [], savedCopyCount: selected.copyCount)
        let rejected = await reader.detail(for: impostor)
        XCTAssertNil(rejected)
    }

    func testScopeMismatchAndClearedCacheDoNotExposeDetails() async throws {
        let (directory, store) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = DuplicateArchive(store: store)
        await reader.save(payload([group("group-a")]), scope: scope, at: timestamp)
        let loaded = await reader.load(scope: scope)
        let summary = try XCTUnwrap(loaded?.payload.clusters.first)
        let changed = FileScanScope(root: scope.root, threshold: scope.threshold, hidden: scope.hidden, exclusions: [])
        let miss = await reader.load(scope: changed)
        XCTAssertNil(miss)
        let detail = await reader.detail(for: summary)
        XCTAssertNil(detail)
        await store.clearAll()
        let cleared = await reader.load(scope: scope)
        XCTAssertNil(cleared)
    }

    func testInvalidReplacementPreservesLastValidSnapshotAndEmptyResultIsCacheable() async throws {
        let (directory, store) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = DuplicateArchive(store: store)
        let valid = group("group-a")
        await archive.save(payload([valid]), scope: scope, at: timestamp)
        await archive.save(payload([valid, valid]), scope: scope, at: timestamp)
        let previous = await archive.load(scope: scope)
        XCTAssertEqual(previous?.payload.clusters.count, 1)
        await archive.save(payload([]), scope: scope, at: timestamp)
        let empty = await archive.load(scope: scope)
        XCTAssertEqual(empty?.payload.clusters.count, 0)
    }

    func testAReaderKeepsTheSnapshotThatSuppliedItsSummaries() async throws {
        let (directory, store) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = DuplicateArchive(store: store)
        let writer = DuplicateArchive(store: store)
        let first = group("group-a")
        let replacement = group("group-a", prefix: "new")
        await writer.save(payload([first]), scope: scope, at: timestamp)
        let loaded = await reader.load(scope: scope)
        let summary = try XCTUnwrap(loaded?.payload.clusters.first)
        await writer.save(payload([replacement]), scope: scope, at: timestamp)
        let original = await reader.detail(for: summary)
        XCTAssertEqual(original?.copies, first.copies)
        let reloaded = await reader.load(scope: scope)
        let updated = try XCTUnwrap(reloaded?.payload.clusters.first)
        let current = await reader.detail(for: updated)
        XCTAssertEqual(current?.copies, replacement.copies)
    }

    func testUnrepresentableTotalCannotOverwriteAnExistingArchive() async throws {
        let (directory, store) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = DuplicateArchive(store: store)
        let valid = group("group-a")
        await archive.save(payload([valid]), scope: scope, at: timestamp)
        let copies = valid.copies.map {
            DuplicateCopy(id: $0.id, path: $0.path, modified: $0.modified, bytes: .max)
        }
        let oversized = DuplicateCluster(id: "invalid", name: valid.name, eachBytes: .max, copies: copies)
        await archive.save(payload([oversized]), scope: scope, at: timestamp)
        let entry = await archive.load(scope: scope)
        XCTAssertEqual(entry?.payload.clusters.first?.id, valid.id)
    }

    func testDamagedGroupIsRejectedIndependentlyAndTruncatedArchiveIsAMiss() async throws {
        let (directory, store) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = [group("group-a"), group("group-b")]
        let archive = DuplicateArchive(store: store)
        await archive.save(payload(source), scope: scope, at: timestamp)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let url = try XCTUnwrap(files.first)
        var bytes = try Data(contentsOf: url)
        let marker = try XCTUnwrap(bytes.range(of: Data("group-a-one".utf8)))
        bytes[marker.lowerBound] = 0xff
        try bytes.write(to: url, options: .atomic)
        let entry = await archive.load(scope: scope)
        let bad = try XCTUnwrap(entry?.payload.clusters.first)
        let good = try XCTUnwrap(entry?.payload.clusters.last)
        let broken = await archive.detail(for: bad)
        let unaffected = await archive.detail(for: good)
        XCTAssertNil(broken)
        XCTAssertEqual(unaffected?.copies, source.last?.copies)
        try bytes.prefix(12).write(to: url, options: .atomic)
        let truncated = await archive.load(scope: scope)
        XCTAssertNil(truncated)
    }
}
