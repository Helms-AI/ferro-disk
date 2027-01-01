import Darwin
import FerroDiskScanner
import Foundation

/// A live identity for an item approved by a preview. Never persisted or restored from disk.
struct FileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let isDirectory: Bool
    let allocatedBytes: Int64
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    static func read(path: String) -> FileIdentity? {
        var info = stat()
        guard path.hasPrefix("/"), lstat(path, &info) == 0,
              [S_IFREG, S_IFDIR].contains(info.st_mode & S_IFMT),
              !MangoScanPolicy.isDataless(flags: info.st_flags),
              FerroSafetyPolicy.blockReason(for: path) == nil else { return nil }
        return FileIdentity(
            device: info.st_dev, inode: info.st_ino, size: info.st_size,
            isDirectory: (info.st_mode & S_IFMT) == S_IFDIR, allocatedBytes: Int64(info.st_blocks) * 512,
            modifiedSeconds: info.st_mtimespec.tv_sec, modifiedNanoseconds: info.st_mtimespec.tv_nsec,
            changedSeconds: info.st_ctimespec.tv_sec, changedNanoseconds: info.st_ctimespec.tv_nsec
        )
    }

    static func validate(_ paths: [String], expected: [String: FileIdentity], keeper: String? = nil) -> Bool {
        guard !paths.isEmpty, Set(paths).count == paths.count else { return false }
        if let keeper {
            guard !paths.contains(keeper), let identity = expected[keeper],
                  read(path: keeper) == identity else { return false }
        }
        return paths.allSatisfy { path in
            guard let identity = expected[path] else { return false }
            return read(path: path) == identity
        }
    }
}
