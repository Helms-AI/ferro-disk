import Darwin
import FerroDiskScanner
import Foundation
import IOKit.ps

// MARK: - Guard Gate Port Contracts

public enum SentinelGitWorktreeState: Sendable, Equatable {
    case notAGitWorktree
    case cleanMergedSecondary
    case primaryBranch(String)
    case dirty(String)
    case unmerged(String)
    case unpushed(String)
    case indeterminate(String)
}

public protocol SentinelProcessProbe: Sendable {
    func openHandleHolder(forPath path: String) -> String?
    func activeBuildProcesses() -> [String]
    func hasMountedDiskImage(underPath path: String) -> Bool
}

public protocol SentinelGitSafetyProbe: Sendable {
    func inspectWorktree(atPath path: String) -> SentinelGitWorktreeState
}

public protocol SentinelPowerProbe: Sendable {
    func isOnAcPower() -> Bool
    func currentLoadAverage1m() -> Double
}

public protocol SentinelFileExecutor: Sendable {
    func trashItem(atPath path: String) throws
    func unlinkCacheItem(atPath path: String) throws
    func runToolAdapter(_ adapter: SentinelToolAdapter, dryRun: Bool) throws -> String
}

public protocol SentinelCooldownLedger: Sendable {
    func lastRunDate(forProfileId profileId: String) async -> Date?
    func recordRun(forProfileId profileId: String, at date: Date) async
}

// MARK: - Path Glob Matcher (Supports *, **, ?, and {a,b} Brace Expansion)

public enum SentinelGlobMatcher {
    public static func matches(
        path rawPath: String,
        glob rawGlob: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> Bool {
        let stdPath = URL(fileURLWithPath: SentinelTomlCodec.expandPathPrefix(rawPath, homeDirectory: homeDirectory))
            .standardizedFileURL.path
        let expandedGlob = SentinelTomlCodec.expandPathPrefix(rawGlob, homeDirectory: homeDirectory)
        let patterns = expandBraces(expandedGlob)
        for pattern in patterns {
            if matchSinglePattern(path: stdPath, pattern: pattern) {
                return true
            }
        }
        return false
    }

    public static func expandBraces(_ pattern: String) -> [String] {
        guard let openIdx = pattern.firstIndex(of: "{"),
              let closeIdx = findMatchingBrace(in: pattern, from: openIdx) else {
            return [pattern]
        }
        let prefix = String(pattern[..<openIdx])
        let suffix = String(pattern[pattern.index(after: closeIdx)...])
        let body = String(pattern[pattern.index(after: openIdx)..<closeIdx])
        let parts = splitTopLevelCommas(body)
        var results: [String] = []
        for part in parts {
            for expandedSuffix in expandBraces(suffix) {
                results.append(prefix + part + expandedSuffix)
            }
        }
        return results
    }

    private static func findMatchingBrace(in s: String, from openIdx: String.Index) -> String.Index? {
        var depth = 0
        var idx = openIdx
        while idx < s.endIndex {
            let ch = s[idx]
            if ch == "{" { depth += 1 }
            else if ch == "}" {
                depth -= 1
                if depth == 0 { return idx }
            }
            idx = s.index(after: idx)
        }
        return nil
    }

    private static func splitTopLevelCommas(_ s: String) -> [String] {
        var out: [String] = []
        var current = ""
        var depth = 0
        for ch in s {
            if ch == "{" { depth += 1; current.append(ch) }
            else if ch == "}" { depth -= 1; current.append(ch) }
            else if ch == "," && depth == 0 {
                out.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        out.append(current)
        return out
    }

    private static func matchSinglePattern(path: String, pattern: String) -> Bool {
        // Convert glob pattern into anchored regex for accurate `**`, `*`, and `?` semantics.
        var regex = "^"
        var idx = pattern.startIndex
        while idx < pattern.endIndex {
            let ch = pattern[idx]
            let next = pattern.index(after: idx)
            if ch == "*" {
                if next < pattern.endIndex && pattern[next] == "*" {
                    let afterDouble = pattern.index(after: next)
                    if afterDouble < pattern.endIndex && pattern[afterDouble] == "/" {
                        regex += "(?:.*/)?"
                        idx = pattern.index(after: afterDouble)
                        continue
                    } else {
                        regex += ".*"
                        idx = afterDouble
                        continue
                    }
                } else {
                    regex += "[^/]*"
                }
            } else if ch == "?" {
                regex += "[^/]"
            } else if "\\.^+$|()[]{}".contains(ch) {
                regex += "\\\(ch)"
            } else {
                regex.append(ch)
            }
            idx = next
        }
        regex += "$"
        guard let re = try? NSRegularExpression(pattern: regex) else { return false }
        let range = NSRange(path.startIndex..<path.endIndex, in: path)
        return re.firstMatch(in: path, range: range) != nil
    }
}

// MARK: - iCloud & CloudStorage Guard

public enum SentinelCloudStorageGuard {
    public static func blockReason(
        forPath rawPath: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> String? {
        let std = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        let stdHome = URL(fileURLWithPath: homeDirectory).standardizedFileURL.path
        let protectedCloudRoots = [
            "\(stdHome)/Desktop",
            "\(stdHome)/Documents",
            "\(stdHome)/Library/Mobile Documents",
            "\(stdHome)/Library/CloudStorage",
        ]
        for root in protectedCloudRoots {
            if std == root || std.hasPrefix(root + "/") {
                return "Protected iCloud / CloudStorage synced location"
            }
        }
        if std.hasSuffix(".icloud") || std.contains("/CloudStorage/") {
            return "iCloud placeholder or CloudStorage item cannot be auto-deleted"
        }
        return nil
    }
}

// MARK: - Live Darwin Process & Open-Handle Probe (`libproc` + `getfsstat`)

public struct DarwinProcessProbe: SentinelProcessProbe {
    private static let guardedBuildNames: Set<String> = [
        "swift-frontend", "swift-test", "cargo", "rustc", "workerd", "tail", "xcodebuild",
    ]

    public init() {}

    public func openHandleHolder(forPath path: String) -> String? {
        let stdTarget = URL(fileURLWithPath: path).standardizedFileURL.path
        let countBytes = proc_listallpids(nil, 0)
        guard countBytes > 0 else { return nil }
        let estimatedCount = Int(countBytes) / MemoryLayout<pid_t>.size + 64
        var pids = [pid_t](repeating: 0, count: estimatedCount)
        let filledBytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filledBytes > 0 else { return nil }
        let pidCount = Int(filledBytes) / MemoryLayout<pid_t>.size
        let selfPid = getpid()

        for i in 0..<pidCount {
            let pid = pids[i]
            if pid <= 1 || pid == selfPid { continue }

            let fdBufSize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            if fdBufSize <= 0 { continue }
            let fdCount = Int(fdBufSize) / MemoryLayout<proc_fdinfo>.size
            if fdCount <= 0 || fdCount > 4096 { continue }
            var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: fdCount)
            let actualBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, fdBufSize)
            let actualCount = Int(actualBytes) / MemoryLayout<proc_fdinfo>.size

            for j in 0..<actualCount {
                if fds[j].proc_fdtype != PROX_FDTYPE_VNODE { continue }
                var vnodeInfo = vnode_fdinfowithpath()
                let vSize = proc_pidfdinfo(
                    pid,
                    fds[j].proc_fd,
                    PROC_PIDFDVNODEPATHINFO,
                    &vnodeInfo,
                    Int32(MemoryLayout<vnode_fdinfowithpath>.size)
                )
                if vSize <= 0 { continue }
                let fdPath = withUnsafePointer(to: &vnodeInfo.pvip.vip_path) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cstr in
                        String(cString: cstr)
                    }
                }
                if fdPath == stdTarget || fdPath.hasPrefix(stdTarget + "/") {
                    let procName = processName(pid: pid) ?? "pid-\(pid)"
                    return "\(procName)(pid=\(pid))"
                }
            }
        }
        return nil
    }

    public func activeBuildProcesses() -> [String] {
        let countBytes = proc_listallpids(nil, 0)
        guard countBytes > 0 else { return [] }
        let estimatedCount = Int(countBytes) / MemoryLayout<pid_t>.size + 64
        var pids = [pid_t](repeating: 0, count: estimatedCount)
        let filledBytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filledBytes > 0 else { return [] }
        let pidCount = Int(filledBytes) / MemoryLayout<pid_t>.size
        var found: Set<String> = []

        for i in 0..<pidCount {
            let pid = pids[i]
            if pid <= 1 { continue }
            if let name = processName(pid: pid), Self.guardedBuildNames.contains(name) {
                found.insert(name)
            }
        }
        return found.sorted()
    }

    public func hasMountedDiskImage(underPath path: String) -> Bool {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return false }
        var mounts = Array<Darwin.statfs>(repeating: Darwin.statfs(), count: Int(count) + 8)
        let bufSize = Int32(mounts.count * MemoryLayout<Darwin.statfs>.stride)
        let actual = getfsstat(&mounts, bufSize, MNT_NOWAIT)
        guard actual > 0 else { return false }

        for i in 0..<Int(actual) {
            var m = mounts[i]
            let mntOn = withUnsafePointer(to: &m.f_mntonname) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if mntOn == std || mntOn.hasPrefix(std + "/") {
                return true
            }
        }
        return false
    }

    private func processName(pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: Int(MAXCOMLEN) * 4)
        let len = proc_name(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return nil }
        let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}

// MARK: - Live Git Safety Probe

public struct LiveGitSafetyProbe: SentinelGitSafetyProbe {
    private static let primaryBranches: Set<String> = ["main", "master", "develop"]

    public init() {}

    public func inspectWorktree(atPath path: String) -> SentinelGitWorktreeState {
        let fm = FileManager.default
        let gitMarker = URL(fileURLWithPath: path).appendingPathComponent(".git").path
        guard fm.fileExists(atPath: gitMarker) else {
            return .notAGitWorktree
        }

        // Primary checkout has `.git` directory; linked worktree has `.git` file.
        var isDir: ObjCBool = false
        fm.fileExists(atPath: gitMarker, isDirectory: &isDir)
        if isDir.boolValue {
            return .primaryBranch("primary repository checkout")
        }

        guard let branch = runGit(["rev-parse", "--abbrev-ref", "HEAD"], in: path) else {
            return .indeterminate("unable to inspect branch")
        }
        if Self.primaryBranches.contains(branch) {
            return .primaryBranch(branch)
        }

        guard let status = runGit(["status", "--porcelain"], in: path) else {
            return .indeterminate("unable to inspect working tree status")
        }
        if !status.isEmpty {
            return .dirty("uncommitted or untracked changes present")
        }

        if let unpushed = runGit(["rev-list", "--count", "@{u}..HEAD"], in: path),
           let count = Int(unpushed), count > 0 {
            return .unpushed("\(count) unpushed commit(s)")
        }

        let mergedTargets = ["origin/main", "origin/develop", "main", "develop", "master"]
        for base in mergedTargets {
            if runGitStatus(["merge-base", "--is-ancestor", "HEAD", base], in: path) == 0 {
                return .cleanMergedSecondary
            }
        }
        return .unmerged("branch '\(branch)' is not merged into main/develop")
    }

    private func runGit(_ args: [String], in dir: String) -> String? {
        let proc = Process()
        let out = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["-C", dir] + args
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice
        do {
            try proc.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private func runGitStatus(_ args: [String], in dir: String) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["-C", dir] + args
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return -1
        }
    }
}

// MARK: - Live macOS Power & Load Probe

public struct DarwinPowerProbe: SentinelPowerProbe {
    public init() {}

    public func isOnAcPower() -> Bool {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(blob)?.takeRetainedValue() as String? else {
            return true
        }
        return type == kIOPSACPowerValue
    }

    public func currentLoadAverage1m() -> Double {
        var averages = [Double](repeating: 0, count: 3)
        let count = getloadavg(&averages, 3)
        return count > 0 ? averages[0] : 0.0
    }
}

// MARK: - Live File & Allowlisted Tool Adapter Executor

public struct LiveSentinelExecutor: SentinelFileExecutor {
    public init() {}

    public func trashItem(atPath path: String) throws {
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
    }

    public func unlinkCacheItem(atPath path: String) throws {
        try FileManager.default.removeItem(atPath: path)
    }

    public func runToolAdapter(_ adapter: SentinelToolAdapter, dryRun: Bool) throws -> String {
        let (binary, args): (String, [String])
        switch adapter {
        case .brewCleanup:
            binary = "/opt/homebrew/bin/brew"
            args = dryRun ? ["cleanup", "--dry-run"] : ["cleanup", "--prune=7"]
        case .uvCache:
            binary = resolveBinary("uv") ?? "/opt/homebrew/bin/uv"
            args = dryRun ? ["cache", "dir"] : ["cache", "prune"]
        case .npmCache:
            binary = resolveBinary("npm") ?? "/opt/homebrew/bin/npm"
            args = dryRun ? ["cache", "ls"] : ["cache", "verify"]
        case .goModcache:
            binary = resolveBinary("go") ?? "/opt/homebrew/bin/go"
            args = dryRun ? ["env", "GOMODCACHE"] : ["clean", "-modcache"]
        case .dockerBuilderPrune:
            binary = resolveBinary("docker") ?? "/usr/local/bin/docker"
            args = dryRun ? ["system", "df"] : ["builder", "prune", "--force"]
        case .simctlRuntimePrune:
            binary = "/usr/bin/xcrun"
            args = dryRun ? ["simctl", "runtime", "list"] : ["simctl", "runtime", "delete", "--notUsedSinceDays", "30"]
        case .simctlEraseUnused:
            binary = "/usr/bin/xcrun"
            args = dryRun ? ["simctl", "list", "devices", "unavailable"] : ["simctl", "delete", "unavailable"]
        }

        guard FileManager.default.isExecutableFile(atPath: binary) else {
            return "Adapter \(adapter.rawValue) unavailable (binary not installed)"
        }
        let proc = Process()
        let out = Pipe()
        proc.executableURL = URL(fileURLWithPath: binary)
        proc.arguments = args
        proc.standardOutput = out
        proc.standardError = out
        proc.standardInput = FileHandle.nullDevice
        try proc.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let summary = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(240) ?? ""
        return "\(adapter.rawValue) (exit=\(proc.terminationStatus)): \(summary)"
    }

    private func resolveBinary(_ name: String) -> String? {
        let home = NSHomeDirectory()
        for dir in ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }
}

// MARK: - Cooldown Ledger

public actor InMemoryCooldownLedger: SentinelCooldownLedger {
    private var lastRunByProfile: [String: Date] = [:]

    public init() {}

    public func lastRunDate(forProfileId profileId: String) -> Date? {
        lastRunByProfile[profileId]
    }

    public func recordRun(forProfileId profileId: String, at date: Date) {
        lastRunByProfile[profileId] = date
    }
}
