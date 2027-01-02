import FerroDiskIdentity
import FerroDiskScanner
import Foundation

public enum IndexServiceState: String, Codable, Sendable {
    case indexing
    case paused
    /// FerroDisk is indexing in its own process and still holds the index.
    case waitingForApp = "waiting_for_app"
    /// Indexing without access would record protected folders as empty.
    case needsFullDiskAccess = "needs_full_disk_access"

    public var label: String {
        switch self {
        case .indexing: return "Indexing"
        case .paused: return "Paused"
        case .waitingForApp: return "Taking over from FerroDisk"
        case .needsFullDiskAccess: return "Needs Full Disk Access"
        }
    }
}

/// What the service should do. It is saved, so it also holds after a restart.
public struct IndexServiceSettings: Codable, Sendable, Equatable {
    public var isPaused: Bool
    public var priority: ScanPriority
    public var volumes: [String]

    public init(isPaused: Bool = false, priority: ScanPriority = .low, volumes: [String] = ["/"]) {
        self.isPaused = isPaused
        self.priority = priority
        self.volumes = volumes
    }
}

public struct IndexServiceStatus: Codable, Sendable, Equatable {
    public let version: String
    /// Missing from helpers older than this field.
    public let build: String?
    public let pid: Int32
    public let startedAt: Date
    public let state: IndexServiceState
    public let settings: IndexServiceSettings
    public let cpuSeconds: Double
    public let residentBytes: Int64
    public let volumes: [VolumeIndexStats]

    public init(
        version: String, build: String?, pid: Int32, startedAt: Date, state: IndexServiceState,
        settings: IndexServiceSettings, cpuSeconds: Double, residentBytes: Int64, volumes: [VolumeIndexStats]
    ) {
        self.version = version
        self.build = build
        self.pid = pid
        self.startedAt = startedAt
        self.state = state
        self.settings = settings
        self.cpuSeconds = cpuSeconds
        self.residentBytes = residentBytes
        self.volumes = volumes
    }
}

public enum IndexServiceMethod: String, CaseIterable, Sendable {
    case status = "index.status"
    case pause = "index.pause"
    case resume = "index.resume"
    case setPriority = "index.set_priority"
    case setVolumes = "index.set_volumes"
    case rebuild = "index.rebuild"
    case save = "index.save"
}

/// Files the app and the service share.
public struct IndexServicePaths: Sendable {
    public let directory: URL

    public init(directory: URL = VolumeIndexSnapshotStore.defaultDirectoryURL().deletingLastPathComponent()) {
        self.directory = directory
    }

    public var indexes: URL { directory.appendingPathComponent("indexes", isDirectory: true) }
    public var socket: URL { AppFolders.socket("indexer.sock", in: directory) }
    public var settings: URL { directory.appendingPathComponent("index-service.json") }
    public var writerLock: URL { indexes.appendingPathComponent("writer.lock") }
}
