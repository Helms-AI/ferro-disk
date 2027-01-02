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
    case ignoredFiles(String)
    case locked(String)
    case indeterminate(String)
}

public protocol SentinelProcessProbe: Sendable {
    func openHandleHolder(forPath path: String) -> String?
    func activeBuildProcesses() -> [String]
    func runningPrograms(named names: Set<String>) -> [String]
    func hasMountedDiskImage(underPath path: String) -> Bool
    /// One reading of every path in use, for checking many candidates.
    func openPathSnapshot() -> SentinelOpenPathSnapshot?
}

extension SentinelProcessProbe {
    public func openPathSnapshot() -> SentinelOpenPathSnapshot? { nil }
}

public struct SentinelOpenPathSnapshot: Sendable {
    private let paths: [String]
    private let holders: [String: String]

    init(holders: [String: String]) {
        self.holders = holders
        // Byte order keeps everything under "folder/" in one run.
        paths = holders.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    public func holder(forPath path: String) -> String? {
        let target = VolumeDiskIndex.canonicalizePath(path)
        if let holder = holders[target] { return holder }
        let prefix = target + "/"
        var low = 0, high = paths.count
        while low < high {
            let middle = (low + high) / 2
            if paths[middle].utf8.lexicographicallyPrecedes(prefix.utf8) { low = middle + 1 } else { high = middle }
        }
        guard low < paths.count, paths[low].hasPrefix(prefix) else { return nil }
        return holders[paths[low]]
    }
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
    func removeLinkedWorktree(atPath path: String) throws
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
    /// `go` runs for as long as the compilers and tests it starts.
    public static let guardedBuildNames: Set<String> = [
        "swift-build", "swift-frontend", "swift-test", "cargo", "rustc", "go", "workerd", "xcodebuild",
    ]

    public init() {}

    /// `proc_listallpids` returns a process count, not a byte count.
    static func liveProcessIds() -> [pid_t] {
        var capacity = Int(proc_listallpids(nil, 0)) + 256
        while capacity > 256 {
            var pids = [pid_t](repeating: 0, count: capacity)
            let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size)))
            guard count > 0 else { return [] }
            if count < capacity { return Array(pids.prefix(count)) }
            capacity *= 2
        }
        return []
    }

    public func openHandleHolder(forPath path: String) -> String? {
        openPathSnapshot()?.holder(forPath: path)
    }

    private static func isInterpreter(_ name: String) -> Bool {
        ["node", "ruby", "php", "sh", "bash", "zsh", "dash"].contains(name) || name.lowercased().hasPrefix("python")
    }

    /// The script an interpreter runs: npm is `node …/npm-cli.js`, and pip is
    /// `python3 -m pip`.
    static func scriptName(in arguments: [String]) -> String? {
        var rest = arguments.dropFirst()
        while let next = rest.popFirst() {
            if next == "-m" { return rest.first }
            if next == "-c" || next == "-e" { return nil }
            if next.hasPrefix("-") { continue }
            let name = URL(fileURLWithPath: next).deletingPathExtension().lastPathComponent
            return name.hasSuffix("-cli") ? String(name.dropLast(4)) : name
        }
        return nil
    }

    private static func arguments(of pid: pid_t) -> [String] {
        var request = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&request, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        // The count, the program's path, padding, then the arguments.
        let rest = buffer[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        return rest.split(separator: 0, maxSplits: max(1, count), omittingEmptySubsequences: false)
            .prefix(count).map { String(decoding: $0, as: UTF8.self) }
    }

    /// FerroDisk keeps folders open to watch them for changes.
    static func countsAsUse(process: String?, isFolder: Bool) -> Bool {
        !(isFolder && process?.lowercased().hasPrefix("ferrodisk") == true)
    }

    /// Open files and working directories. The kernel reports resolved paths,
    /// such as /private/var for /var.
    public func openPathSnapshot() -> SentinelOpenPathSnapshot? {
        let selfPid = getpid()
        var holders: [String: String] = [:]
        for pid in Self.liveProcessIds() where pid > 1 && pid != selfPid {
            let name = processName(pid: pid)
            let holder = "\(name ?? "pid-\(pid)")(pid=\(pid))"

            var directories = proc_vnodepathinfo()
            if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &directories,
                            Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 {
                let current = Self.string(from: &directories.pvi_cdir.vip_path)
                if !current.isEmpty { holders[current] = holder }
            }

            // A running program doesn't hold its own file open.
            var program = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
            if proc_pidpath(pid, &program, UInt32(program.count)) > 0 {
                holders[String(decoding: program.prefix { $0 != 0 }, as: UTF8.self)] = holder
            }

            let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard needed > 0 else { continue }
            var descriptors = [proc_fdinfo](
                repeating: proc_fdinfo(), count: Int(needed) / MemoryLayout<proc_fdinfo>.size + 32)
            let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors,
                                      Int32(descriptors.count * MemoryLayout<proc_fdinfo>.size))
            guard filled > 0 else { continue }
            for descriptor in descriptors.prefix(Int(filled) / MemoryLayout<proc_fdinfo>.size)
            where descriptor.proc_fdtype == PROX_FDTYPE_VNODE {
                var info = vnode_fdinfowithpath()
                guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info,
                                     Int32(MemoryLayout<vnode_fdinfowithpath>.size)) > 0 else { continue }
                let isFolder = info.pvip.vip_vi.vi_stat.vst_mode & S_IFMT == S_IFDIR
                guard Self.countsAsUse(process: name, isFolder: isFolder) else { continue }
                let path = Self.string(from: &info.pvip.vip_path)
                if !path.isEmpty { holders[path] = holder }
            }
        }
        return SentinelOpenPathSnapshot(holders: holders)
    }

    private static func string<Path>(from path: inout Path) -> String {
        withUnsafeBytes(of: &path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    public func activeBuildProcesses() -> [String] {
        runningPrograms(named: Self.guardedBuildNames)
    }

    public func runningPrograms(named names: Set<String>) -> [String] {
        var found: Set<String> = []
        for pid in Self.liveProcessIds() where pid > 1 {
            guard let name = processName(pid: pid) else { continue }
            if names.contains(name) { found.insert(name) }
            if Self.isInterpreter(name), let script = Self.scriptName(in: Self.arguments(of: pid)), names.contains(script) {
                found.insert(script)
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

        if let metadata = LinkedWorktreeDiscovery.metadataDirectory(atPath: path),
           fm.fileExists(atPath: metadata + "/locked") {
            return .locked("worktree is locked")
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
                return ignoredFilesState(atPath: path)
            }
        }
        return .unmerged("branch '\(branch)' is not merged into main/develop")
    }

    /// `git status` hides ignored files, but removing the worktree deletes them.
    private func ignoredFilesState(atPath path: String) -> SentinelGitWorktreeState {
        guard let listing = runGit(
            ["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory"], in: path
        ) else {
            return .indeterminate("unable to list ignored files")
        }
        let personal = LinkedWorktreeDiscovery.personalFiles(inListing: listing)
        guard let first = personal.first else { return .cleanMergedSecondary }
        let more = personal.count > 1 ? " and \(personal.count - 1) more" : ""
        return .ignoredFiles("ignored files would be lost: \(first)\(more)")
    }

    private func runGit(_ args: [String], in dir: String) -> String? {
        let proc = Process()
        let out = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["--no-optional-locks", "-C", dir] + args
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
        proc.arguments = ["--no-optional-locks", "-C", dir] + args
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

public struct SentinelWorktreeRemovalError: Error, Equatable, Sendable, LocalizedError {
    public let reason: String
    public var errorDescription: String? { reason }
}

public struct SentinelToolError: Error, Equatable, Sendable, LocalizedError {
    public let reason: String
    public var errorDescription: String? { reason }
}

public struct LiveSentinelExecutor: SentinelFileExecutor {
    public init() {}

    public func trashItem(atPath path: String) throws {
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
    }

    public func unlinkCacheItem(atPath path: String) throws {
        try FileManager.default.removeItem(atPath: path)
    }

    /// Git repeats its own clean and lock checks here, because `--force` is
    /// never passed. The branch and its commits stay in the repository.
    public func removeLinkedWorktree(atPath path: String) throws {
        guard let metadata = LinkedWorktreeDiscovery.metadataDirectory(atPath: path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: path])
        }
        // <repository>/worktrees/<name>
        let repository = URL(fileURLWithPath: metadata).deletingLastPathComponent().deletingLastPathComponent().path
        let proc = Process()
        let errors = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["--git-dir", repository, "worktree", "remove", path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errors
        proc.standardInput = FileHandle.nullDevice
        try proc.run()
        let message = errors.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw SentinelWorktreeRemovalError(
                reason: String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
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

        return "\(adapter.rawValue): \(try Self.run(binary, args))"
    }

    /// Without this, `brew cleanup` also uninstalls formulae that nothing depends on.
    static let toolEnvironment = ["HOMEBREW_NO_AUTOREMOVE": "1"]

    static func run(_ binary: String, _ arguments: [String]) throws -> String {
        let name = URL(fileURLWithPath: binary).lastPathComponent
        guard FileManager.default.isExecutableFile(atPath: binary) else {
            throw SentinelToolError(reason: "\(name) is not installed.")
        }
        let proc = Process()
        let out = Pipe()
        proc.executableURL = URL(fileURLWithPath: binary)
        proc.arguments = arguments
        proc.environment = ProcessInfo.processInfo.environment.merging(toolEnvironment) { $1 }
        proc.standardOutput = out
        proc.standardError = out
        proc.standardInput = FileHandle.nullDevice
        try proc.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let summary = String(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
        guard proc.terminationStatus == 0 else {
            throw SentinelToolError(reason: "\(name) stopped with status \(proc.terminationStatus). \(summary)")
        }
        return summary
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
