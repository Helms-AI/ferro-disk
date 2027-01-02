import Foundation

/// A size that one folder kept from `from` until `until`.
public struct SentinelSizeRun: Codable, Sendable, Equatable, Hashable {
    public let bytes: Int64
    public let inodes: Int64
    public let from: Date
    public var until: Date
}

public struct SentinelGrowth: Sendable, Equatable {
    public let bytes: Int64
    public let inodes: Int64

    public init(bytes: Int64, inodes: Int64) {
        self.bytes = bytes
        self.inodes = inodes
    }
}

/// The measured sizes of one folder, oldest first.
public struct SentinelSizeHistory: Codable, Sendable, Equatable, Hashable {
    public private(set) var runs: [SentinelSizeRun] = []

    public init() {}

    public mutating func record(bytes: Int64, inodes: Int64, at now: Date) {
        if let last = runs.last, last.bytes == bytes, last.inodes == inodes {
            runs[runs.count - 1].until = now
        } else {
            runs.append(SentinelSizeRun(bytes: bytes, inodes: inodes, from: now, until: now))
            thinOut(now: now)
        }
    }

    public var lastMeasured: Date? { runs.last?.until }

    /// Nil when nothing was measured inside the window.
    /// Only sizes seen inside the window count, so time without measurements
    /// can make growth look smaller than it was, never larger.
    public func growth(withinHours hours: Int, now: Date) -> SentinelGrowth? {
        let opens = now.addingTimeInterval(-Double(hours) * 3_600)
        guard let latest = runs.last, let baseline = runs.first(where: { $0.until >= opens }) else { return nil }
        return SentinelGrowth(
            bytes: max(0, latest.bytes - baseline.bytes), inodes: max(0, latest.inodes - baseline.inodes))
    }

    /// Keeps about ten-minute detail for a day, hourly for a week and
    /// six-hourly for 30 days, the longest window a profile can ask for.
    private mutating func thinOut(now: Date) {
        var kept: [SentinelSizeRun] = []
        for (position, run) in runs.enumerated() {
            let age = now.timeIntervalSince(run.until)
            if age > 30 * 86_400 { continue }
            let spacing: TimeInterval = age < 86_400 ? 600 : age < 7 * 86_400 ? 3_600 : 21_600
            let isLast = position == runs.count - 1
            let lasted = run.until.timeIntervalSince(run.from) >= spacing
            if isLast || lasted || kept.last.map({ run.from.timeIntervalSince($0.from) >= spacing }) ?? true {
                kept.append(run)
            }
        }
        runs = kept
    }
}

extension SentinelTrigger {
    /// Whether any limit in this trigger is reached. Without limits, any
    /// growth is enough. A rehearsal has no history, so it assumes the growth.
    func isReached(by candidate: SentinelCandidate, rehearsal: Bool, now: Date) -> Bool {
        if aboveSizeMB == nil, minGrowthMB == nil, minInodeDelta == nil { return rehearsal || candidate.hasGrown }
        if let aboveSizeMB, candidate.bytes / 1_048_576 >= aboveSizeMB { return true }
        guard minGrowthMB != nil || minInodeDelta != nil else { return false }
        guard let growth = candidate.sizeHistory?.growth(withinHours: windowHours ?? 24, now: now) else {
            return rehearsal
        }
        if let minGrowthMB, growth.bytes / 1_048_576 >= minGrowthMB { return true }
        if let minInodeDelta, growth.inodes >= minInodeDelta { return true }
        return false
    }
}
