import Darwin
import FerroDiskIdentity
import Foundation
import ServiceManagement

// MARK: - SMAppService.agent Lifecycle Controller

public enum SentinelServiceRegistrationStatus: String, Codable, Sendable, Equatable, Hashable {
    case enabled
    case requiresApproval = "requires_approval"
    case notRegistered = "not_registered"
    case notFound = "not_found"

    public var displayLabel: String {
        switch self {
        case .enabled: return "Active (Login Item)"
        case .requiresApproval: return "Requires Approval in Login Items"
        case .notRegistered: return "Off"
        case .notFound: return "Agent Plist Not Bundled"
        }
    }
}

public protocol SentinelServiceBackend: Sendable {
    func currentStatus() -> SentinelServiceRegistrationStatus
    func register() throws
    func unregister() async throws
}

public struct LiveSMAppServiceBackend: SentinelServiceBackend {
    public let plistName: String
    private let bundleURL: URL

    public init(plistName: String = SentinelServiceController.plistName, bundleURL: URL = Bundle.main.bundleURL) {
        self.plistName = plistName
        self.bundleURL = bundleURL
    }

    public func currentStatus() -> SentinelServiceRegistrationStatus {
        status(from: SMAppService.agent(plistName: plistName).status)
    }

    public func status(from status: SMAppService.Status) -> SentinelServiceRegistrationStatus {
        switch status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered: return .notRegistered
        case .notFound:
            // macOS also says this for a bundled helper that was never turned on.
            let plist = bundleURL.appendingPathComponent("Contents/Library/LaunchAgents/\(plistName)")
            return FileManager.default.fileExists(atPath: plist.path) ? .notRegistered : .notFound
        @unknown default: return .notRegistered
        }
    }

    public func register() throws {
        let service = SMAppService.agent(plistName: plistName)
        try service.register()
    }

    public func unregister() async throws {
        let service = SMAppService.agent(plistName: plistName)
        try await service.unregister()
    }
}

public struct SentinelServiceController: Sendable {
    public static let plistName = AppFolders.current.service("sentinel")
    public static let loginItemsSettingsURL = URL(string: "x-apple.systemsettings:com.apple.LoginItems-Settings.extension")!

    private let profileStore: SentinelProfileStore
    private let backend: any SentinelServiceBackend

    public init(
        profileStore: SentinelProfileStore = SentinelProfileStore(),
        backend: any SentinelServiceBackend = LiveSMAppServiceBackend()
    ) {
        self.profileStore = profileStore
        self.backend = backend
    }

    public func status() -> SentinelServiceRegistrationStatus {
        backend.currentStatus()
    }

    /// Flips Sentinel ON: persists `isEnabled = true` (preserving Observe & Alert default on fresh setup)
    /// and registers the bundled `SMAppService.agent`.
    @discardableResult
    public func enable() throws -> SentinelServiceRegistrationStatus {
        var config = profileStore.loadConfig()
        config.isEnabled = true
        try profileStore.saveConfig(config)
        try backend.register()
        return backend.currentStatus()
    }

    /// Flips Sentinel OFF: persists `isEnabled = false` and unregisters `SMAppService.agent`,
    /// strictly preserving all user profiles, proposals, baselines, and audit logs.
    @discardableResult
    public func disable() async throws -> SentinelServiceRegistrationStatus {
        var config = profileStore.loadConfig()
        config.isEnabled = false
        try profileStore.saveConfig(config)
        try await backend.unregister()
        return backend.currentStatus()
    }

    /// Applies low-overhead background I/O and CPU scheduling (`IOPOL_THROTTLE` + nice +10)
    /// so the background daemon stays well below `< 0.1%` idle CPU and `< 15 MB` RSS.
    public static func applyResourceBudget() {
        _ = setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_PROCESS, IOPOL_THROTTLE)
        _ = setpriority(PRIO_PROCESS, 0, 10)
    }

    /// Reads the current process resident memory (RSS) in bytes via `mach_task_basic_info`.
    public static func currentResidentBytes() -> Int64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Int64(info.resident_size)
    }
}
