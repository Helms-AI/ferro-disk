import FerroDiskScanner
import Foundation

struct StagedSlice: Equatable, Sendable {
    let slice: FolderSlice
    let identity: FileIdentity

    static func verify(_ slice: FolderSlice, under root: String) async -> StagedSlice? {
        await Task.detached(priority: .userInitiated) { () -> StagedSlice? in
            let parent = (slice.path as NSString).deletingLastPathComponent
            guard VolumeDiskIndex.canonicalizePath(parent) == VolumeDiskIndex.canonicalizePath(root),
                  let identity = FileIdentity.read(path: slice.path),
                  identity.isDirectory == slice.isDirectory,
                  slice.isDirectory || identity.allocatedBytes == slice.bytes else { return nil }
            return StagedSlice(slice: slice, identity: identity)
        }.value
    }
}

struct SunburstRemoval: Equatable, Sendable {
    let scope: FileScanScope
    let generation: Int
    let revision: Int
    let preview: Bool
    let targets: [String: StagedSlice]

    var paths: [String] { targets.keys.sorted() }
    var identities: [String: FileIdentity] { targets.mapValues(\.identity) }
    var measuredBytes: [String: Int64] { targets.mapValues { $0.slice.bytes } }
}
