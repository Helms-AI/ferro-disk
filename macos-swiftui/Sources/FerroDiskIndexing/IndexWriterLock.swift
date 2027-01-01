import Darwin
import Foundation

/// Only one process may update the index files. macOS releases the lock when
/// its holder exits, so a crash never leaves the index blocked.
public final class IndexWriterLock: @unchecked Sendable {
    private let url: URL
    private let guardLock = NSLock()
    private var descriptor: Int32 = -1

    public init(url: URL) { self.url = url }

    public var isHeld: Bool { guardLock.withLock { descriptor >= 0 } }

    public func acquire() -> Bool {
        guardLock.withLock {
            if descriptor >= 0 { return true }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let fd = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return false }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                close(fd)
                return false
            }
            descriptor = fd
            return true
        }
    }

    public func release() {
        guardLock.withLock {
            guard descriptor >= 0 else { return }
            close(descriptor)
            descriptor = -1
        }
    }

    deinit { release() }
}
