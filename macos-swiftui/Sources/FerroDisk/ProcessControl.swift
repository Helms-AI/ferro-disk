import Darwin
import Foundation

/// What became of a request to quit.
enum QuitRequest: Equatable, Sendable {
    case asked, alreadyEnded, refused
}

/// Questions about one running process. A process is its number and the moment it started,
/// because macOS gives the number of an ended process to a new one.
enum RunningProcess {
    static func start(of pid: Int) -> UInt64? {
        var usage = rusage_info_v4()
        let answer = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid_t(pid), RUSAGE_INFO_V4, $0) }
        }
        return answer == 0 ? usage.ri_proc_start_abstime : nil
    }

    static func isRunning(_ process: LiveProcessRow) -> Bool {
        start(of: process.id) == process.started
    }

    static func askToQuit(_ process: LiveProcessRow) -> QuitRequest {
        guard !process.isProtected, process.id > 1 else { return .refused }
        guard isRunning(process) else { return .alreadyEnded }
        if kill(pid_t(process.id), SIGTERM) == 0 { return .asked }
        return errno == ESRCH ? .alreadyEnded : .refused
    }
}

enum ProcessChoice {
    /// The chosen process with its newest figures. Another process never takes its place.
    static func current(_ chosen: LiveProcessRow?, in rows: [LiveProcessRow]) -> LiveProcessRow? {
        guard let chosen else { return nil }
        return rows.first { $0.id == chosen.id && $0.started == chosen.started } ?? chosen
    }
}
