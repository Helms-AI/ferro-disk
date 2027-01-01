import Darwin
import FerroDiskScanner
import Foundation
import os

/// Samples the host process in ten-second windows. Manual scans alone
/// cannot trigger recovery actions.
public struct SentinelIndexWatchdog: Sendable {
    public enum Action: Equatable, Sendable {
        case observe
        case backOff
        case recovered
    }

    private var hotWindows = 0
    private var quietWindows = 0
    private var checkingRecovery = false

    public init() {}

    public mutating func observe(cpuPercent: Double, backgroundIndexActive: Bool) -> Action {
        hotWindows = backgroundIndexActive && cpuPercent >= 50 ? hotWindows + 1 : 0
        quietWindows = checkingRecovery && cpuPercent < 20 ? quietWindows + 1 : 0
        if hotWindows == 3 {
            hotWindows = 0
            checkingRecovery = true
            return .backOff
        }
        if quietWindows == 2 {
            checkingRecovery = false
            return .recovered
        }
        return .observe
    }

    public static func monitor(_ coordinator: DiskIndexCoordinator) async {
        let log = Logger(subsystem: "ai.helms.ferrodisk", category: "SentinelIndexWatchdog")
        var watchdog = Self()
        var previousCPU = clock()
        var previousTime = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            let now = ProcessInfo.processInfo.systemUptime
            let cpu = clock()
            defer { previousCPU = cpu; previousTime = now }
            guard now > previousTime, cpu >= previousCPU else { continue }
            let percent = Double(cpu - previousCPU) * 100 / Double(CLOCKS_PER_SEC) / (now - previousTime)
            let activity = await coordinator.backgroundWork()
            switch watchdog.observe(cpuPercent: percent, backgroundIndexActive: activity != .idle) {
            case .observe:
                break
            case .backOff:
                log.warning("Sustained CPU at \(Int(percent))% during \(activity.rawValue, privacy: .public). Pausing automatic repairs and deferring new index work for 90 seconds.")
                await coordinator.backOffLiveIndex()
            case .recovered:
                log.notice("FerroDisk CPU below 20% for two consecutive samples.")
            }
        }
    }
}
