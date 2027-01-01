import Foundation
import os

/// Work a saved index still owes. It is stored inside the index file, so the
/// event marker can move on and a restart continues where the app stopped.
struct PendingIndexWork: Sendable, Equatable {
    /// Changed folders that are cooling down after a slow scan.
    var directories: [String] = []
    var subtrees: [String] = []

    /// The folder check walks directory records in order. Records added while
    /// it runs were just scanned, so the end stays fixed.
    var checkNext: UInt32 = 0
    var checkEnd: UInt32 = 0
    /// Events were lost again after the check had started.
    var checkAgain = false
    /// When the whole index was last read from disk. Zero means unknown.
    var lastFullCheck: Double = 0

    /// A full check is cheap per second but long. Do not run them back to back.
    static let secondsBetweenChecks: Double = 7_200

    var isChecking: Bool { checkNext < checkEnd }
    var owesCheck: Bool { isChecking || checkAgain }

    var checkProgress: Double? {
        isChecking ? Double(checkNext) / Double(checkEnd) : nil
    }
}

extension VolumeDiskIndex {
    /// Counts a hard-linked file once for the whole check, as a full scan does.
    final class HardlinkLedger: Sendable {
        private let seen = OSAllocatedUnfairLock(initialState: Set<HardlinkKey>())

        func admit(_ key: HardlinkKey) -> Bool {
            seen.withLock { seen in
                guard seen.count < 2_000_000 else { return !seen.contains(key) }
                return seen.insert(key).inserted
            }
        }
    }

    /// Record that events were lost. Anything in the index may be out of date.
    mutating func noteLostEvents() {
        pendingWork.checkAgain = true
    }

    /// Start the owed check, or return how long to wait before it may start.
    mutating func beginCheckIfDue(now: Double = Date().timeIntervalSince1970) -> TimeInterval? {
        guard !pendingWork.isChecking else { return nil }
        let wait = pendingWork.lastFullCheck + PendingIndexWork.secondsBetweenChecks - now
        // A clock set backwards must not postpone the check indefinitely.
        if wait > 0, wait <= PendingIndexWork.secondsBetweenChecks { return wait }
        pendingWork.checkAgain = false
        pendingWork.checkNext = 0
        pendingWork.checkEnd = UInt32(nodeCount)
        return nil
    }

    /// Re-read folders in place until `shouldStop`, and at least one.
    @discardableResult
    mutating func continueCheck(ledger: HardlinkLedger, until shouldStop: () -> Bool) -> Bool {
        var didChange = false
        var paths: [DirId: String] = [:]
        while pendingWork.isChecking, !Task.isCancelled {
            if let path = checkablePath(for: pendingWork.checkNext, cache: &paths),
               checkDirectory(atPath: path, ledger: ledger).didChange {
                didChange = true
            }
            // A cancelled scan is incomplete, so that folder is still owed.
            if Task.isCancelled { break }
            pendingWork.checkNext += 1
            if shouldStop() { break }
        }
        if !pendingWork.isChecking, pendingWork.checkEnd > 0 {
            pendingWork.checkNext = 0
            pendingWork.checkEnd = 0
            pendingWork.lastFullCheck = Date().timeIntervalSince1970
        }
        return didChange
    }
}
