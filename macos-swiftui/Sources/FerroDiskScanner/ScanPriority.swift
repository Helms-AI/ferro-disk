import Darwin
import Foundation
import os

public enum ScanPriority: String, CaseIterable, Codable, Sendable {
    case low, balanced, high

    public static let preferenceKey = "ferro.scanPriority"

    public static func load(from defaults: UserDefaults) -> Self {
        if let value = defaults.string(forKey: preferenceKey) {
            return Self(rawValue: value) ?? .low
        }
        if let balanced = defaults.object(forKey: "ferro.scanPriorityBalanced") as? Bool {
            return balanced ? .balanced : .high
        }
        return .low
    }

    public func workerCount(limit: Int) -> Int {
        switch self {
        case .low: return 1
        case .balanced: return max(1, min(limit, 6))
        case .high: return max(1, min(limit, 16))
        }
    }

    public var label: String {
        switch self {
        case .low: return "Low"
        case .balanced: return "Balanced"
        case .high: return "High"
        }
    }
}

/// One worker per automatic repair. Sleep outside scanner locks between
/// short slices of directory work, including inside deep rolled-up trees.
final class RepairPacer: Sendable {
    @TaskLocal static var liveUpdate: RepairPacer?

    private struct State {
        var priority: ScanPriority
        var resumeAt: TimeInterval = 0
        var sliceStart: TimeInterval?
        var cpuStart: UInt64 = 0
    }

    private let state: OSAllocatedUnfairLock<State>

    init(priority: ScanPriority) {
        state = OSAllocatedUnfairLock(initialState: State(priority: priority))
    }

    func setPriority(_ priority: ScanPriority) {
        state.withLock { $0.priority = priority }
    }

    func pause(until deadline: TimeInterval) {
        state.withLock { $0.resumeAt = max($0.resumeAt, deadline) }
    }

    func waitIfNeeded(cancelled: @Sendable () -> Bool) {
        while !cancelled() {
            let now = ProcessInfo.processInfo.systemUptime
            let delay = state.withLock { state -> TimeInterval in
                if state.resumeAt > now {
                    state.sliceStart = nil
                    return min(state.resumeAt - now, 0.1)
                }
                let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                guard let start = state.sliceStart, cpu >= state.cpuStart else {
                    state.sliceStart = now
                    state.cpuStart = cpu
                    return 0
                }
                let used = Double(cpu - state.cpuStart) / 1_000_000_000
                guard used >= 0.008 else { return 0 }
                state.sliceStart = nil
                // Credit time spent waiting for disk or other processes.
                let elapsed = now - start
                switch state.priority {
                case .low: return min(0.1, used * 10 - elapsed)
                case .balanced: return min(0.1, used * 3 - elapsed)
                case .high: return 0
                }
            }
            if delay <= 0 { return }
            Thread.sleep(forTimeInterval: delay)
        }
    }
}
