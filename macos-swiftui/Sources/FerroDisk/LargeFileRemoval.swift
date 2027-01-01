import Foundation

/// Provenance from the scan. Old cache entries without this information stay read-only.
enum LargeFileSource: Codable, Equatable, Sendable {
    case file(inode: UInt64, logicalBytes: Int64?)
    case package(inode: UInt64)
}

extension FileIdentity {
    static func matchingLargeFile(_ item: LargeFileItem) -> FileIdentity? {
        guard let source = item.source, let identity = read(path: item.path), identity.inode != 0 else { return nil }
        let epoch = Double(identity.modifiedSeconds) + Double(identity.modifiedNanoseconds) / 1_000_000_000
        guard item.modified == Date(timeIntervalSince1970: epoch) else { return nil }
        switch source {
        case let .file(inode, length):
            // Both scan paths display allocated bytes. The index omits the logical length.
            guard !identity.isDirectory, inode == identity.inode, item.bytes == identity.allocatedBytes,
                  length == nil || length == identity.size else { return nil }
        case let .package(inode):
            // A package row measures its contents, not the directory entry.
            guard identity.isDirectory, inode == identity.inode else { return nil }
        }
        return identity
    }
}

struct LargeFileRequest: Equatable, Sendable {
    let item: LargeFileItem
    let generation: Int
    let scope: FileScanScope
    let preview: Bool

    func prepare() async -> LargeFileRemoval? {
        guard !Task.isCancelled else { return nil }
        let current = await Task.detached(priority: .userInitiated) {
            FileIdentity.matchingLargeFile(item)
        }.value
        guard let current, !Task.isCancelled else { return nil }
        return LargeFileRemoval(request: self, identity: current)
    }
}

struct LargeFileRemoval: Sendable {
    let request: LargeFileRequest
    let identity: FileIdentity
}
