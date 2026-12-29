import Darwin
import FerroDiskSentinel
import Foundation
import XCTest

final class SentinelDaemonAndIpcTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        // Use a short /tmp path so AF_UNIX sun_path stays well under 104 bytes.
        let shortId = String(UUID().uuidString.prefix(8)).lowercased()
        tempRoot = URL(fileURLWithPath: "/tmp/fsent-\(shortId)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testServiceControllerToggleOnOffPreservesProfilesAndDefaultsToObserveOnly() async throws {
        let userDir = tempRoot.appendingPathComponent("profiles", isDirectory: true)
        let configURL = tempRoot.appendingPathComponent("sentinel-config.json")
        let store = SentinelProfileStore(
            bundledDirectory: nil,
            userDirectory: userDir,
            pluginDirectory: tempRoot.appendingPathComponent("plugins.d", isDirectory: true),
            configURL: configURL,
            homeDirectory: tempRoot.path
        )

        let sampleProfile = SentinelJobProfile(
            id: "keep-me-on-toggle",
            name: "Keep Me",
            category: .caches,
            enabled: true,
            mode: .observeOnly,
            triggers: [SentinelTrigger(kind: .pathWatch, pathGlob: "~/Library/Caches/demo-*")],
            action: SentinelAction(kind: .notifyOnly)
        )
        _ = try store.saveUserProfile(sampleProfile)

        let backend = StubServiceBackend()
        let controller = SentinelServiceController(profileStore: store, backend: backend)

        // Fresh install: OFF and notRegistered
        XCTAssertFalse(store.loadConfig().isEnabled)
        XCTAssertEqual(controller.status(), .notRegistered)

        // Flip ON -> registers SMAppService.agent and keeps Observe & Alert default
        let afterEnable = try controller.enable()
        XCTAssertEqual(afterEnable, .enabled)
        XCTAssertEqual(backend.registerCalls, 1)
        let cfgOn = store.loadConfig()
        XCTAssertTrue(cfgOn.isEnabled)
        XCTAssertEqual(cfgOn.globalMode, .observeOnly)

        // Flip OFF -> unregisters SMAppService.agent and preserves user profiles
        let afterDisable = try await controller.disable()
        XCTAssertEqual(afterDisable, .notRegistered)
        XCTAssertEqual(backend.unregisterCalls, 1)
        XCTAssertFalse(store.loadConfig().isEnabled)
        XCTAssertEqual(store.loadAll().profiles.map(\.id), ["keep-me-on-toggle"])
    }

    func testUnixDomainSocketIpcPermissions0600AndJsonRpcRoundTrip() async throws {
        let sockURL = tempRoot.appendingPathComponent("sentinel.sock")
        let server = SentinelIpcServer(socketURL: sockURL) { request in
            switch request.method {
            case "sentinel.ping":
                return .success(id: request.id, payload: ["pong": "ok"])
            case "sentinel.status":
                let status = SentinelDaemonStatus(
                    pid: Int(getpid()),
                    rssBytes: 4_194_304,
                    cpuPercent: 0.02,
                    isEnabled: true,
                    globalMode: .observeOnly,
                    serviceStatus: .enabled,
                    indexRevision: 42,
                    profileCount: 3,
                    enabledProfileCount: 2,
                    pendingProposalCount: 1,
                    headroom: nil,
                    recentAnomalies: [],
                    uptimeSeconds: 120,
                    pausedReason: nil
                )
                return .success(id: request.id, encodable: status)
            default:
                return .error(id: request.id, code: -32601, message: "Method not found")
            }
        }

        try server.start()
        defer { server.stop() }

        // Verify socket file exists with strict 0600 owner-only permissions
        var st = stat()
        XCTAssertEqual(stat(sockURL.path, &st), 0)
        XCTAssertEqual(st.st_mode & 0o777, 0o600, "sentinel.sock must be owner-only 0600")

        let client = SentinelIpcClient(socketURL: sockURL)
        let ping: [String: String]? = try await client.call(method: "sentinel.ping")
        XCTAssertEqual(ping?["pong"], "ok")

        let status: SentinelDaemonStatus? = try await client.call(method: "sentinel.status")
        XCTAssertEqual(status?.indexRevision, 42)
        XCTAssertEqual(status?.globalMode, .observeOnly)
        XCTAssertEqual(status?.pendingProposalCount, 1)
    }

    func testLaunchAgentPlistMatchesSpecContract() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repoRoot = testFileURL
            .deletingLastPathComponent() // FerroDiskSentinelTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // macos-swiftui
            .deletingLastPathComponent() // ferro-disk root
        let plistURL = repoRoot.appendingPathComponent("LaunchAgents/ai.helms.ferrodisk.sentinel.plist")
        let data = try Data(contentsOf: plistURL)
        let parsed = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        XCTAssertEqual(parsed["Label"] as? String, "ai.helms.ferrodisk.sentinel")
        XCTAssertEqual(parsed["BundleProgram"] as? String, "Contents/Resources/ferrodisk-sentinel")
        XCTAssertEqual(parsed["RunAtLoad"] as? Bool, false)
        XCTAssertEqual(parsed["ProcessType"] as? String, "Background")
        let keepAlive = try XCTUnwrap(parsed["KeepAlive"] as? [String: Any])
        XCTAssertEqual(keepAlive["SuccessfulExit"] as? Bool, false)
    }
}

private final class StubServiceBackend: SentinelServiceBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _status: SentinelServiceRegistrationStatus = .notRegistered
    private var _registerCalls = 0
    private var _unregisterCalls = 0

    var registerCalls: Int { lock.lock(); defer { lock.unlock() }; return _registerCalls }
    var unregisterCalls: Int { lock.lock(); defer { lock.unlock() }; return _unregisterCalls }

    func currentStatus() -> SentinelServiceRegistrationStatus {
        lock.lock(); defer { lock.unlock() }
        return _status
    }

    func register() throws {
        lock.lock(); defer { lock.unlock() }
        _registerCalls += 1
        _status = .enabled
    }

    func unregister() async throws {
        lock.withLock {
            _unregisterCalls += 1
            _status = .notRegistered
        }
    }
}
