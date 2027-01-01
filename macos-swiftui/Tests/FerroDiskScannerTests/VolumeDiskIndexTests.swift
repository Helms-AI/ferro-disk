import Darwin
@testable import FerroDiskScanner
import Foundation
import XCTest
import os

final class VolumeDiskIndexTests: XCTestCase {
    private func makeTempDir(_ prefix: String) throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func testFlatDirectoryChecksForCancellationBetweenReadBatches() throws {
        let root = try makeTempDir("ferro-flat")
        defer { try? FileManager.default.removeItem(at: root) }
        let prefix = String(repeating: "x", count: 200)
        for i in 0..<2000 {
            try Data().write(to: root.appendingPathComponent(prefix + String(i)))
        }
        let checks = OSAllocatedUnfairLock(initialState: 0)
        let index = VolumeDiskIndex.buildFull(rootPath: root.path, maxConcurrency: 1, isCancelled: {
            checks.withLock { count in
                count += 1
                return count >= 4
            }
        })
        XCTAssertTrue(index == nil, "A multi-batch directory must respond to cancellation during enumeration")
    }

    func testLargeSummarizedTreeReportsProgressBeforeCompletion() throws {
        let root = try makeTempDir("ferro-progress")
        defer { try? FileManager.default.removeItem(at: root) }
        let tree = root.appendingPathComponent("node_modules")
        for i in 0..<300 {
            let directory = tree.appendingPathComponent("dep-\(i)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data([1]).write(to: directory.appendingPathComponent("item"))
        }
        let updates = OSAllocatedUnfairLock(initialState: [VolumeIndexBuildProgress]())
        let visited = OSAllocatedUnfairLock(initialState: 0)
        let result = try XCTUnwrap(VolumeDiskIndex.buildFull(
            rootPath: root.path, maxConcurrency: 1,
            isCancelled: {
                let count = visited.withLock { $0 += 1; return $0 }
                if count == 50 { Thread.sleep(forTimeInterval: 0.3) }
                return false
            },
            onProgress: { report in updates.withLock { $0.append(report) } }
        ))
        let reports = updates.withLock { $0 }
        XCTAssertTrue(reports.contains { $0.filesScanned > 0 && $0.filesScanned < 300 })
        let final = try XCTUnwrap(reports.last)
        let stats = result.stats(isBuilding: false, isCatchingUp: false, isWatchingLive: false)
        XCTAssertEqual(final.filesScanned, stats.totalFiles)
        XCTAssertEqual(final.dirsScanned, stats.totalDirs + 1)
        XCTAssertEqual(final.bytesScanned, stats.totalBytes)
    }

    func testFullBuildCompletenessHardlinksAndRestrictedAccounting() throws {
        let root = try makeTempDir("ferro-idx-full")
        defer {
            // Ensure restricted dir permissions are restored before cleanup.
            let locked = root.appendingPathComponent("locked")
            chmod(locked.path, 0o700)
            try? FileManager.default.removeItem(at: root)
        }

        let fm = FileManager.default
        let subA = root.appendingPathComponent("subA", isDirectory: true)
        let subB = root.appendingPathComponent("subA/nested", isDirectory: true)
        let locked = root.appendingPathComponent("locked", isDirectory: true)
        try fm.createDirectory(at: subB, withIntermediateDirectories: true)
        try fm.createDirectory(at: locked, withIntermediateDirectories: true)

        // Two duplicate files (above custom 64 KB test threshold).
        let payload = Data(repeating: 0x41, count: 128 * 1024)
        let file1 = subA.appendingPathComponent("dup1.bin")
        let file2 = subB.appendingPathComponent("dup2.bin")
        try payload.write(to: file1)
        try payload.write(to: file2)

        // One large file (above custom 200 KB test threshold).
        let bigData = Data(repeating: 0x42, count: 256 * 1024)
        let bigFile = root.appendingPathComponent("big.bin")
        try bigData.write(to: bigFile)

        // One hardlink pair pointing to big.bin -> must be counted only once.
        let hardlinkPath = subA.appendingPathComponent("big-hardlink.bin")
        XCTAssertEqual(link(bigFile.path, hardlinkPath.path), 0)

        // One symlink -> must be skipped.
        let symPath = root.appendingPathComponent("sym-to-big")
        try fm.createSymbolicLink(atPath: symPath.path, withDestinationPath: bigFile.path)

        // Restricted directory (only enforceable when not running as root).
        let secret = locked.appendingPathComponent("secret.bin")
        try Data(repeating: 0x43, count: 4096).write(to: secret)
        let chmodRes = chmod(locked.path, 0o000)
        XCTAssertEqual(chmodRes, 0)

        let cfg = VolumeIndexConfig(
            largeFileThresholdBytes: 200_000,
            duplicateMinBytes: 64_000,
            purpose: .analysis
        )
        guard let index = VolumeDiskIndex.buildFull(rootPath: root.path, config: cfg, maxConcurrency: 2) else {
            return XCTFail("Expected VolumeDiskIndex.buildFull to succeed")
        }

        let stats = index.stats()
        // Regular unique files: big.bin, dup1.bin, dup2.bin = 3 (hardlink deduped, symlink skipped).
        // If running as root, secret.bin may also be readable.
        let isRoot = (geteuid() == 0)
        if !isRoot {
            XCTAssertEqual(stats.totalFiles, 3)
            XCTAssertEqual(stats.restrictedDirs, 1)
            XCTAssertFalse(stats.sampleRestrictedPaths.isEmpty)
        }

        let large = index.largeFiles(under: root.path, minimumBytes: 200_000) ?? []
        XCTAssertEqual(large.count, 1)
        XCTAssertEqual(large.first?.name, "big.bin")

        let buckets = index.duplicateSizeBuckets(under: root.path, minimumBytes: 64_000) ?? [:]
        XCTAssertEqual(buckets[Int64(payload.count)]?.count, 2)

        guard let listing = index.directChildren(atPath: root.path) else {
            return XCTFail("Expected directChildren listing")
        }
        XCTAssertTrue(listing.children.contains { $0.name == "big.bin" && !$0.isDirectory })
        XCTAssertTrue(listing.children.contains { $0.name == "subA" && $0.isDirectory })
        if !isRoot {
            XCTAssertTrue(listing.children.contains { $0.name == "locked" && $0.restrictedCount == 1 })
        }
    }

    func testSnapshotNamesSeparateLookalikesAndLeaveSpaceForStaging() throws {
        let base = try makeTempDir("snapshot-names")
        defer { try? FileManager.default.removeItem(at: base) }
        func location(_ root: String) -> URL {
            VolumeIndexSnapshotStore.snapshotURL(forRootPath: root, baseDirectory: base)
        }
        XCTAssertEqual(location("/").lastPathComponent, "root.ferroidx")
        XCTAssertNotEqual(location("/"), location("/root"))
        XCTAssertNotEqual(location("/Volumes/Build Data"), location("/Volumes/Build_Data"))
        XCTAssertNotEqual(location("/Volumes/日本"), location("/Volumes/한국"))
        let nested = base.appendingPathComponent(String(repeating: "directory/", count: 22))
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let url = location(nested.path)
        XCTAssertLessThanOrEqual(url.appendingPathExtension(UUID().uuidString).lastPathComponent.utf8.count, 255)
        let index = try XCTUnwrap(VolumeDiskIndex.buildFull(rootPath: nested.path, maxConcurrency: 1))
        try index.save(to: url)
        XCTAssertEqual(VolumeDiskIndex.load(from: url)?.rootPath, index.rootPath)
    }

    func testExistingNonBootCheckpointCanStillBeOpened() async throws {
        let base = try makeTempDir("snapshot-compatibility")
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("Test Volume")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let index = try XCTUnwrap(VolumeDiskIndex.buildFull(rootPath: root.path, maxConcurrency: 1))
        let oldName = index.rootPath.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_",
            options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        try index.save(to: base.appendingPathComponent(oldName + ".ferroidx"))
        let coordinator = DiskIndexCoordinator(baseDirectory: base, startLiveWatcher: false)
        await coordinator.enableVolume(rootPath: root.path)
        let stats = await coordinator.stats(forRoot: root.path)
        XCTAssertEqual(stats?.lastEventId, index.lastEventId)
        await coordinator.disableVolume(rootPath: root.path)
    }

    func testBinarySnapshotRoundTripAndCorruptionDetection() throws {
        let root = try makeTempDir("ferro-idx-snap")
        let snapDir = try makeTempDir("ferro-idx-snap-store")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: snapDir)
        }

        let sub = root.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let data = Data(repeating: 0x55, count: 160 * 1024)
        try data.write(to: sub.appendingPathComponent("a.dat"))
        try data.write(to: sub.appendingPathComponent("b.dat"))

        let cfg = VolumeIndexConfig(largeFileThresholdBytes: 100_000, duplicateMinBytes: 50_000)
        guard let built = VolumeDiskIndex.buildFull(rootPath: root.path, config: cfg, maxConcurrency: 2) else {
            return XCTFail("buildFull failed")
        }

        let snapURL = snapDir.appendingPathComponent("test.ferroidx")
        try built.save(to: snapURL)

        guard let loaded = VolumeDiskIndex.load(from: snapURL) else {
            return XCTFail("Expected snapshot load to succeed")
        }

        XCTAssertEqual(loaded.stats().totalFiles, built.stats().totalFiles)
        XCTAssertEqual(loaded.stats().totalBytes, built.stats().totalBytes)
        XCTAssertEqual(loaded.stats().totalDirs, built.stats().totalDirs)
        XCTAssertEqual(loaded.largeFiles(under: root.path, minimumBytes: 100_000)?.count, 2)
        XCTAssertEqual(loaded.duplicateSizeBuckets(under: root.path, minimumBytes: 50_000)?.count, 1)

        // Flip a byte inside the snapshot -> checksum check must reject it cleanly.
        var corrupted = try Data(contentsOf: snapURL)
        corrupted[12] ^= 0xFF
        try corrupted.write(to: snapURL)
        XCTAssertNil(VolumeDiskIndex.load(from: snapURL))
    }

    func testIncrementalDirectoryReconcileMatchesFreshScan() throws {
        let root = try makeTempDir("ferro-idx-inc")
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let dirA = root.appendingPathComponent("dirA", isDirectory: true)
        let dirB = root.appendingPathComponent("dirB", isDirectory: true)
        try fm.createDirectory(at: dirA, withIntermediateDirectories: true)
        try fm.createDirectory(at: dirB, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 100_000).write(to: dirA.appendingPathComponent("f1.bin"))
        try Data(repeating: 2, count: 40_000).write(to: dirB.appendingPathComponent("f2.bin"))

        let cfg = VolumeIndexConfig(largeFileThresholdBytes: 80_000, duplicateMinBytes: 30_000)
        guard var index = VolumeDiskIndex.buildFull(rootPath: root.path, config: cfg, maxConcurrency: 2) else {
            return XCTFail("buildFull failed")
        }

        // Mutate: add nested dirC with a big file, modify f1.bin, remove dirB.
        let dirC = dirA.appendingPathComponent("nestedC", isDirectory: true)
        try fm.createDirectory(at: dirC, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 180_000).write(to: dirC.appendingPathComponent("c.bin"))
        try Data(repeating: 4, count: 120_000).write(to: dirA.appendingPathComponent("f1.bin"))
        try fm.removeItem(at: dirB)

        _ = index.reconcileDirectory(atPath: dirA.path)
        _ = index.reconcileDirectory(atPath: root.path)

        guard let fresh = VolumeDiskIndex.buildFull(rootPath: root.path, config: cfg, maxConcurrency: 2) else {
            return XCTFail("fresh buildFull failed")
        }

        XCTAssertEqual(index.stats().totalFiles, fresh.stats().totalFiles)
        XCTAssertEqual(index.stats().totalBytes, fresh.stats().totalBytes)
        XCTAssertEqual(index.stats().totalDirs, fresh.stats().totalDirs)
        XCTAssertEqual(
            index.largeFiles(under: root.path, minimumBytes: 80_000)?.map(\.name).sorted(),
            fresh.largeFiles(under: root.path, minimumBytes: 80_000)?.map(\.name).sorted()
        )
    }

    func testLiveFSEventsReconcilerAndOfflineCatchUp() async throws {
        let root = try makeTempDir("ferro-idx-live")
        let snapDir = try makeTempDir("ferro-idx-live-store")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: snapDir)
        }

        let cfg = VolumeIndexConfig(largeFileThresholdBytes: 50_000, duplicateMinBytes: 50_000)
        let coord1 = DiskIndexCoordinator(baseDirectory: snapDir, config: cfg)
        await coord1.enableVolume(rootPath: root.path, maxConcurrency: 2)

        // Wait briefly for initial full build to finish.
        var ready = false
        for _ in 0..<40 {
            if await coord1.isReady(forPath: root.path) {
                ready = true
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(ready)

        // Live write inside a new nested directory.
        let liveDir = root.appendingPathComponent("live-drop", isDirectory: true)
        try FileManager.default.createDirectory(at: liveDir, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 80_000).write(to: liveDir.appendingPathComponent("drop.bin"))

        var sawLiveFile = false
        for _ in 0..<30 {
            await coord1.flushPendingEvents(forRoot: root.path)
            if let files = await coord1.largeFiles(under: root.path, minimumBytes: 50_000),
               files.contains(where: { $0.name == "drop.bin" }) {
                sawLiveFile = true
                break
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertTrue(sawLiveFile, "Expected FSEvents live update to pick up drop.bin")

        // Flush snapshot and shut down watcher.
        await coord1.flushCheckpoints()
        await coord1.disableVolume(rootPath: root.path)

        // Offline mutation while app is closed.
        let offlineFile = liveDir.appendingPathComponent("offline.bin")
        try Data(repeating: 9, count: 90_000).write(to: offlineFile)

        // New coordinator loads persisted snapshot & replays FSEvents since lastEventId.
        let coord2 = DiskIndexCoordinator(baseDirectory: snapDir, config: cfg)
        await coord2.enableVolume(rootPath: root.path, maxConcurrency: 2)

        var sawOfflineFile = false
        for _ in 0..<30 {
            await coord2.flushPendingEvents(forRoot: root.path)
            if let files = await coord2.largeFiles(under: root.path, minimumBytes: 50_000),
               files.contains(where: { $0.name == "offline.bin" }) {
                sawOfflineFile = true
                break
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertTrue(sawOfflineFile, "Expected offline FSEvents replay to pick up offline.bin")
        await coord2.disableVolume(rootPath: root.path)
    }

    func testRolledUpLeafCapturesDeepFilesAndReconcilesLive() throws {
        let root = try makeTempDir("ferro-idx-leaf")
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let deepDir = root.appendingPathComponent("node_modules/a/b/c", isDirectory: true)
        try fm.createDirectory(at: deepDir, withIntermediateDirectories: true)
        let deepBig = deepDir.appendingPathComponent("deep-big.bin")
        try Data(repeating: 0x61, count: 150_000).write(to: deepBig)

        let depthRoot = root.appendingPathComponent("d1/d2/d3", isDirectory: true)
        try fm.createDirectory(at: depthRoot, withIntermediateDirectories: true)
        let deepByDepth = depthRoot.appendingPathComponent("depth-big.bin")
        try Data(repeating: 0x62, count: 120_000).write(to: deepByDepth)

        let cfg = VolumeIndexConfig(
            largeFileThresholdBytes: 100_000,
            duplicateMinBytes: 50_000,
            purpose: .analysis,
            maxArenaDepth: 2
        )
        guard var index = VolumeDiskIndex.buildFull(rootPath: root.path, config: cfg, maxConcurrency: 2) else {
            return XCTFail("buildFull failed")
        }

        XCTAssertEqual(index.stats().totalFiles, 2)
        let large = index.largeFiles(under: root.path, minimumBytes: 100_000) ?? []
        XCTAssertEqual(large.map(\.name).sorted(), ["deep-big.bin", "depth-big.bin"])
        XCTAssertTrue(large.contains { $0.path.hasSuffix("/node_modules/a/b/c/deep-big.bin") })

        // Drilling inside a rolled-up leaf returns nil so UI falls back to a targeted scan.
        XCTAssertNil(index.directChildren(atPath: root.appendingPathComponent("node_modules").path))
        // Parent root still lists node_modules with exact rolled-up bytes!
        let rootListing = index.directChildren(atPath: root.path)
        XCTAssertTrue(rootListing?.children.contains { $0.name == "node_modules" && $0.fileCount == 1 } == true)

        // Mutate inside rolled-up leaf and reconcile that deep child path directly.
        try Data(repeating: 0x63, count: 180_000).write(to: deepDir.appendingPathComponent("extra.bin"))
        let res = index.reconcileDirectory(atPath: deepDir.path)
        XCTAssertTrue(res.didChange)
        XCTAssertEqual(index.stats().totalFiles, 3)
        XCTAssertEqual(index.largeFiles(under: root.path, minimumBytes: 100_000)?.count, 3)
    }
}
