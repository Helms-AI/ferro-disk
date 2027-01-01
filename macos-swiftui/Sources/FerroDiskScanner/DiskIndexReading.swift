import Foundation

/// Read access to the disk index, whichever process keeps it current.
public protocol DiskIndexReading: Sendable {
    func stats(forRoot root: String) async -> VolumeIndexStats?
    func directChildren(atPath path: String, excludedPatterns: [String]) async -> IndexedDirectoryListing?
    func subtreeBytes(atPath path: String) async -> Int64?
}

extension DiskIndexCoordinator: DiskIndexReading {
    public func subtreeBytes(atPath path: String) -> Int64? { subtreeTotals(atPath: path)?.bytes }
}
