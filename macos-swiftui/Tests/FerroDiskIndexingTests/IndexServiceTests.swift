import Darwin
import FerroDiskScanner
import FerroDiskSentinel
import Foundation
import ServiceManagement
import XCTest
@testable import FerroDiskIndexing

final class IndexServiceTests: XCTestCase {
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Bool
        init(_ value: Bool) { self.value = value }
        var current: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    private struct Fixture {
        let paths: IndexServicePaths
        let root: String
    }

    private func makeFixture() throws -> Fixture {
        // Socket paths are limited to 103 bytes.
        let base = URL(fileURLWithPath: "/tmp/fdx-" + UUID().uuidString.prefix(8))
        let root = base.appendingPathComponent("root", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("a"), withIntermediateDirectories: true)
        try Data(count: 5_000).write(to: root.appendingPathComponent("a/file"))
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let paths = IndexServicePaths(directory: base.appendingPathComponent("support", isDirectory: true))
        try FileManager.default.createDirectory(at: paths.directory, withIntermediateDirectories: true)
        let settings = IndexServiceSettings(priority: .high, volumes: [VolumeDiskIndex.canonicalizePath(root.path)])
        try JSONEncoder().encode(settings).write(to: paths.settings)
        return Fixture(paths: paths, root: settings.volumes[0])
    }

    private func serve(_ service: IndexService, _ paths: IndexServicePaths) throws -> SentinelIpcServer {
        let server = SentinelIpcServer(socketURL: paths.socket, priority: .high) { await service.handle($0) }
        try server.start()
        return server
    }

    private func eventually(_ condition: () async -> Bool) async throws -> Bool {
        for _ in 0..<1_000 {
            if await condition() { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    func testOnlyOneWriterHoldsTheIndex() throws {
        let fixture = try makeFixture()
        let first = IndexWriterLock(url: fixture.paths.writerLock), second = IndexWriterLock(url: fixture.paths.writerLock)
        XCTAssertTrue(first.acquire())
        XCTAssertFalse(second.acquire())
        first.release()
        XCTAssertTrue(second.acquire())
    }

    func testServiceCanBeQueriedPausedAndResumed() async throws {
        let fixture = try makeFixture()
        let service = IndexService(paths: fixture.paths, hasFullDiskAccess: { true })
        let server = try serve(service, fixture.paths)
        defer { server.stop() }
        let client = IndexServiceClient(paths: fixture.paths)
        await service.refresh()
        let indexed = try await eventually { (try? await client.status())?.volumes.first?.totalFiles == 1 }
        XCTAssertTrue(indexed)

        let paused = try await client.pause()
        XCTAssertEqual(paused.state, .paused)
        do {
            try await client.rebuild()
            XCTFail("A paused service must refuse to rebuild")
        } catch {}
        // The choice holds after a restart.
        let restarted = IndexService(paths: fixture.paths, hasFullDiskAccess: { true })
        await restarted.refresh()
        let held = await restarted.status()
        XCTAssertEqual(held.state, .paused)

        let resumed = try await client.resume()
        XCTAssertEqual(resumed.state, .indexing)
        let prioritized = try await client.setPriority(.balanced)
        XCTAssertEqual(prioritized.settings.priority, .balanced)
        await service.shutDown()
    }

    func testServiceWithoutDiskAccessLeavesTheIndexAlone() async throws {
        let fixture = try makeFixture()
        let access = Flag(false)
        let service = IndexService(paths: fixture.paths, hasFullDiskAccess: { access.current })
        await service.refresh()
        let refused = await service.status()
        XCTAssertEqual(refused.state, .needsFullDiskAccess)
        let other = IndexWriterLock(url: fixture.paths.writerLock)
        XCTAssertTrue(other.acquire(), "The app must still be able to index")
        other.release()
        access.current = true
        await service.refresh()
        let granted = await service.status()
        XCTAssertEqual(granted.state, .indexing)
        await service.shutDown()
    }

    func testAppHandsOverToTheServiceAndTakesBackWhenItStops() async throws {
        let fixture = try makeFixture()
        let access = DiskIndexAccess(paths: fixture.paths, isServiceEnabled: { true })
        await access.start(volumes: [fixture.root], priority: .high, maxConcurrency: 1, onStats: { _ in })
        let first = await access.host
        XCTAssertEqual(first, .app)

        let service = IndexService(paths: fixture.paths, hasFullDiskAccess: { true })
        let server = try serve(service, fixture.paths)
        await service.refresh()
        let waiting = await service.status()
        XCTAssertEqual(waiting.state, .waitingForApp)
        let handedOver = try await eventually {
            await access.refresh()
            await service.refresh()
            return await service.status().state == .indexing
        }
        XCTAssertTrue(handedOver)
        let host = await access.host
        XCTAssertEqual(host, .service)
        // The app still answers, now from what the service saved.
        let answers = try await eventually { await access.directChildren(atPath: fixture.root)?.fileCount == 1 }
        // Playbooks and growth alerts read the same index.
        let reader: any DiskIndexReading = access
        let bytes = await reader.subtreeBytes(atPath: fixture.root)
        let listed = await access.directChildren(atPath: fixture.root)?.totalBytes
        XCTAssertNotNil(bytes)
        XCTAssertEqual(bytes, listed)
        let reported = try await eventually {
            await access.refresh()
            return await access.stats(containing: fixture.root + "/inside")?.totalFiles == 1
        }
        XCTAssertTrue(reported)
        XCTAssertTrue(answers)

        server.stop()
        await access.refresh()
        let busy = await access.host
        XCTAssertEqual(busy, .service, "A silent service that still holds the index must not be doubled")
        await service.shutDown()
        await access.refresh()
        let last = await access.host
        XCTAssertEqual(last, .app)
        await access.stop()
    }

    /// macOS keeps running the old helper after an app update.
    func testAppReplacesAnOutdatedServiceOnce() async throws {
        let fixture = try makeFixture()
        let replaced = Counter()
        for (running, bundled, expected) in [("new", "new", 0), ("old", nil, 0), ("old", "new", 1), (nil, "new", 2)] as [(String?, String?, Int)] {
            let service = IndexService(paths: fixture.paths, build: running, hasFullDiskAccess: { true })
            let server = try serve(service, fixture.paths)
            let access = DiskIndexAccess(paths: fixture.paths, bundledBuild: bundled, isServiceEnabled: { true },
                                         replaceService: { replaced.add() })
            await access.start(volumes: [fixture.root], priority: .high, maxConcurrency: 1, onStats: { _ in })
            await access.refresh()
            XCTAssertEqual(replaced.value, expected, "\(running ?? "none") to \(bundled ?? "none")")
            await access.stop()
            server.stop()
            await service.shutDown()
        }
    }

    func testBuildChangesWithTheHelperOrItsLaunchSettings() throws {
        let contents = try makeFixture().paths.directory.appendingPathComponent("Contents")
        XCTAssertNil(IndexServiceBuild.identifier(inContents: contents))
        let helper = contents.appendingPathComponent("Resources/ferrodisk-indexer")
        let plist = contents.appendingPathComponent("Library/LaunchAgents/" + DiskIndexAccess.servicePlistName)
        for file in [helper, plist] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("one".utf8).write(to: file)
        }
        let first = IndexServiceBuild.identifier(inContents: contents)
        XCTAssertNotNil(first)
        XCTAssertEqual(first, IndexServiceBuild.identifier(inContents: contents))
        try Data("two".utf8).write(to: plist)
        let second = IndexServiceBuild.identifier(inContents: contents)
        XCTAssertNotEqual(first, second)
        try Data("two".utf8).write(to: helper)
        XCTAssertNotEqual(second, IndexServiceBuild.identifier(inContents: contents))
    }

    func testInvalidRequestsAreRefused() async throws {
        let fixture = try makeFixture()
        let service = IndexService(paths: fixture.paths, hasFullDiskAccess: { true })
        let server = try serve(service, fixture.paths)
        defer { server.stop() }
        let client = SentinelIpcClient(socketURL: fixture.paths.socket)
        for (method, params) in [("index.erase", [:]), ("index.set_priority", ["priority": "max"]),
                                 ("index.set_volumes", ["volumes": "[\"relative\"]"])] {
            do {
                let _: IndexServiceStatus? = try await client.call(method: method, params: params)
                XCTFail("\(method) must be refused")
            } catch {}
        }
    }

    /// Writing to a closed socket raises SIGPIPE, which ends the whole process.
    func testServerSurvivesAClientThatLeavesEarly() async throws {
        let fixture = try makeFixture()
        let server = SentinelIpcServer(socketURL: fixture.paths.socket, priority: .high) { request in
            try? await Task.sleep(for: .milliseconds(100))
            return .success(id: request.id, payload: ["pong": "ok"])
        }
        try server.start()
        defer { server.stop() }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(fixture.paths.socket.path.utf8)) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        XCTAssertEqual(connected, 0)
        let request = Array(#"{"jsonrpc":"2.0","id":"1","method":"sentinel.ping"}"#.utf8) + [0x0A]
        XCTAssertEqual(write(fd, request, request.count), request.count)
        close(fd)
        try await Task.sleep(for: .milliseconds(300))
        let reachable = await SentinelIpcClient(socketURL: fixture.paths.socket).isDaemonReachable()
        XCTAssertTrue(reachable)
    }

    func testHelperStopsWhenAsked() async throws {
        let fixture = try makeFixture()
        let helper = Process()
        helper.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ferrodisk-indexer")
        helper.arguments = ["serve", "--directory", fixture.paths.directory.path]
        try helper.run()
        defer { if helper.isRunning { kill(helper.processIdentifier, SIGKILL) } }
        let client = IndexServiceClient(paths: fixture.paths)
        let answered = try await eventually { (try? await client.status()) != nil }
        XCTAssertTrue(answered)
        helper.terminate()
        let stopped = try await eventually { !helper.isRunning }
        XCTAssertTrue(stopped)
        XCTAssertEqual(helper.terminationReason, .exit)
        XCTAssertEqual(helper.terminationStatus, 0)
    }

    func testCheckingStatusNeverStartsIndexing() async throws {
        let fixture = try makeFixture()
        let access = DiskIndexAccess(paths: fixture.paths, isServiceEnabled: { false })
        await access.refresh()
        let before = await access.host
        XCTAssertEqual(before, .none)
        await access.start(volumes: [fixture.root], priority: .high, maxConcurrency: 1, onStats: { _ in })
        await access.stop()
        await access.refresh()
        let after = await access.host
        XCTAssertEqual(after, .none, "Quitting must not start it again")
    }

    /// macOS answers "not found" both for a missing helper and for one that
    /// was never turned on. Only the first must disable the switch.
    func testHelperThatWasNeverTurnedOnCountsAsOff() throws {
        let app = URL(fileURLWithPath: "/tmp/fdx-" + UUID().uuidString.prefix(8))
        addTeardownBlock { try? FileManager.default.removeItem(at: app) }
        let backend = LiveSMAppServiceBackend(plistName: "test.plist", bundleURL: app)
        XCTAssertEqual(backend.status(from: .notFound), .notFound)
        let agents = app.appendingPathComponent("Contents/Library/LaunchAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try Data().write(to: agents.appendingPathComponent("test.plist"))
        XCTAssertEqual(backend.status(from: .notFound), .notRegistered)
        XCTAssertEqual(backend.status(from: .enabled), .enabled)
    }

    /// A running process may not notice that access was allowed. A new one does.
    func testServiceEndsItsRunToPickUpNewDiskAccess() async throws {
        let fixture = try makeFixture()
        let blocked = IndexService(paths: fixture.paths, accessRetrySeconds: 0.1, hasFullDiskAccess: { false })
        let ended = Flag(false)
        let run = Task {
            await blocked.run()
            ended.current = true
        }
        let stopped = try await eventually { ended.current }
        run.cancel()
        XCTAssertTrue(stopped)
    }

    /// On a busy Mac, one batch of file events can keep the index busy for long.
    func testServiceAnswersWhileTheIndexIsBusy() async throws {
        let fixture = try makeFixture()
        let coordinator = DiskIndexCoordinator(baseDirectory: fixture.paths.indexes)
        let service = IndexService(paths: fixture.paths, coordinator: coordinator, hasFullDiskAccess: { true })
        let server = try serve(service, fixture.paths)
        defer { server.stop() }
        await service.refresh()
        let client = IndexServiceClient(paths: fixture.paths)
        let indexed = try await eventually { (try? await client.status())?.volumes.first?.totalFiles == 1 }
        XCTAssertTrue(indexed)

        let busy = Task.detached { await coordinator.stayBusy(seconds: 2) }
        try await Task.sleep(for: .milliseconds(200))
        let start = Date()
        let status = try await client.status()
        let paused = try await client.pause()
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
        XCTAssertEqual(status.volumes.first?.totalFiles, 1)
        XCTAssertEqual(paused.state, .paused)
        await busy.value
        await service.shutDown()
    }

    func testAppReadsTheSavedIndexWhileTheServiceIsSilent() async throws {
        let fixture = try makeFixture()
        let service = IndexService(paths: fixture.paths, hasFullDiskAccess: { true })
        await service.refresh()
        let saved = VolumeIndexSnapshotStore.snapshotURL(forRootPath: fixture.root, baseDirectory: fixture.paths.indexes)
        let isSaved = try await eventually { FileManager.default.fileExists(atPath: saved.path) }
        XCTAssertTrue(isSaved)
        // No server: the service holds the index but does not answer.
        let access = DiskIndexAccess(paths: fixture.paths, isServiceEnabled: { true })
        await access.start(volumes: [fixture.root], priority: .high, maxConcurrency: 1, onStats: { _ in })
        let listing = await access.directChildren(atPath: fixture.root)
        XCTAssertEqual(listing?.fileCount, 1)
        await access.stop()
        await service.shutDown()
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}

private extension DiskIndexCoordinator {
    func stayBusy(seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
}
