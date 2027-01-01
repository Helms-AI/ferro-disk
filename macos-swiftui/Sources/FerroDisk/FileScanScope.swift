import Darwin
import FerroDiskScanner
import Foundation

/// Identifies the policy under which a list was verified. A cache hit alone never authorizes removal.
struct FileScanScope: Codable, Equatable, Sendable {
    let root: String
    let threshold: Int
    let hidden: Bool
    let exclusions: [String]
}

struct DuplicateRemoval: Sendable {
    let group: DuplicateCluster
    let keeper: DuplicateCopy
    let generation: Int
    let scope: FileScanScope
    let rule: String
    let preview: Bool

    var removals: [String] {
        group.copies.compactMap { $0.id == keeper.id ? nil : $0.path }
    }
}

extension FileIdentity {
    func matchesModifiedDate(_ date: Date) -> Bool {
        date == Date(timeIntervalSince1970: Double(modifiedSeconds) + Double(modifiedNanoseconds) / 1_000_000_000)
    }
}

struct IndexListingRequest: Equatable, Sendable {
    let page: String
    let volume: String
    let revision: UInt64
    let generation: Int
    let scope: FileScanScope
}

/// Distinguish a real empty directory from a failed read or a replaced mount.
struct ScanDirectory: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t

    static func read(_ path: String) async -> ScanDirectory? {
        guard !Task.isCancelled else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard descriptor >= 0 else { return nil as ScanDirectory? }
            defer { close(descriptor) }
            var info = stat()
            guard fstat(descriptor, &info) == 0, !MangoScanPolicy.isDataless(flags: info.st_flags) else { return nil }
            return ScanDirectory(device: info.st_dev, inode: info.st_ino)
        }.value
    }
}
