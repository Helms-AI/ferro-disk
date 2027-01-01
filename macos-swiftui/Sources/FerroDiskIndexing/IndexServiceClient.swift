import FerroDiskScanner
import FerroDiskSentinel
import Foundation

/// Controls the index service from the app, the command line or an AI tool.
public struct IndexServiceClient: Sendable {
    private let client: SentinelIpcClient

    public init(paths: IndexServicePaths = IndexServicePaths()) {
        client = SentinelIpcClient(socketURL: paths.socket)
    }

    public func status() async throws -> IndexServiceStatus { try await call(.status) }
    @discardableResult public func pause() async throws -> IndexServiceStatus { try await call(.pause) }
    @discardableResult public func resume() async throws -> IndexServiceStatus { try await call(.resume) }
    /// Write current results to disk, where every reader finds them.
    @discardableResult public func save() async throws -> IndexServiceStatus { try await call(.save) }

    @discardableResult
    public func setPriority(_ priority: ScanPriority) async throws -> IndexServiceStatus {
        try await call(.setPriority, ["priority": priority.rawValue])
    }

    @discardableResult
    public func setVolumes(_ volumes: [String]) async throws -> IndexServiceStatus {
        try await call(.setVolumes, ["volumes": String(decoding: JSONEncoder().encode(volumes), as: UTF8.self)])
    }

    @discardableResult
    public func rebuild(volume: String? = nil) async throws -> IndexServiceStatus {
        try await call(.rebuild, volume.map { ["volume": $0] } ?? [:])
    }

    private func call(_ method: IndexServiceMethod, _ parameters: [String: String] = [:]) async throws -> IndexServiceStatus {
        let status: IndexServiceStatus? = try await client.call(method: method.rawValue, params: parameters)
        guard let status else { throw SentinelIpcError.invalidResponse }
        return status
    }
}
