import FerroDiskScanner
import Foundation

/// Measures the facts a worktree playbook sorts by. Read-only.
public struct WorktreeFactCollector: Sendable {
    private static let baseBranches = ["main", "master", "develop"]
    private static let workers = 4

    private let homeDirectory: String
    private let processProbe: any SentinelProcessProbe

    public init(
        homeDirectory: String = NSHomeDirectory(), processProbe: any SentinelProcessProbe = DarwinProcessProbe()
    ) {
        self.homeDirectory = homeDirectory
        self.processProbe = processProbe
    }

    public func collect(
        roots: [String], now: Date = Date(), size: LinkedWorktreeDiscovery.SizeLookup
    ) -> [SentinelPlaybookItem] {
        guard !Task.isCancelled else { return [] }
        let expanded = roots.map { SentinelTomlCodec.expandPathPrefix($0, homeDirectory: homeDirectory) }
        let folders = LinkedWorktreeDiscovery(homeDirectory: homeDirectory).folders(underRoots: expanded)
        let usage = processProbe.openPathSnapshot()
        let sizes = folders.map { size($0.path)?.bytes }
        let results = ResultSlots(count: folders.count)
        // Git is mostly waiting on disk, so a few at a time is enough.
        DispatchQueue.concurrentPerform(iterations: min(Self.workers, max(1, folders.count))) { worker in
            for index in stride(from: worker, to: folders.count, by: Self.workers) {
                results.set(index, inspect(folders[index], usage: usage, bytes: sizes[index], now: now))
            }
        }
        return results.items
    }

    /// Interactive reports use the running index. Child tasks inherit cancellation,
    /// and only the next available slot starts a folder's Git queries.
    func collect(
        roots: [String], coordinator: DiskIndexCoordinator, progress: @Sendable (Int, Int) async -> Void
    ) async -> [SentinelPlaybookItem] {
        guard !Task.isCancelled else { return [] }
        let expanded = roots.map { SentinelTomlCodec.expandPathPrefix($0, homeDirectory: homeDirectory) }
        let folders = LinkedWorktreeDiscovery(homeDirectory: homeDirectory).folders(underRoots: expanded)
        await progress(0, folders.count)
        guard !folders.isEmpty, !Task.isCancelled else { return [] }
        let usage = processProbe.openPathSnapshot()
        let now = Date()
        return await withTaskGroup(of: SentinelPlaybookItem.self) { group in
            var items: [SentinelPlaybookItem] = []
            for (index, folder) in folders.enumerated() {
                guard !Task.isCancelled else { break }
                if index >= Self.workers, let item = await group.next() {
                    items.append(item)
                    if items.count % 8 == 0 || folders.count < 32 { await progress(items.count, folders.count) }
                }
                guard !Task.isCancelled else { break }
                group.addTask {
                    let bytes = await coordinator.subtreeTotals(atPath: folder.path)?.bytes
                    return inspect(folder, usage: usage, bytes: bytes, now: now)
                }
            }
            for await item in group { items.append(item) }
            guard !Task.isCancelled else { return [] }
            await progress(items.count, folders.count)
            return items.sorted { $0.path < $1.path }
        }
    }

    private func inspect(
        _ folder: LinkedWorktreeDiscovery.Folder, usage: SentinelOpenPathSnapshot?, bytes: Int64?, now: Date
    ) -> SentinelPlaybookItem {
        let path = folder.path
        var item = SentinelPlaybookItem(path: path)
        item.measures[.bytes] = bytes.map(Double.init)
        item.flags[.linkedWorktree] = folder.isWorktree
        if let usage { item.flags[.inUse] = usage.holder(forPath: path) != nil }
        guard folder.isWorktree else { return item }

        guard let metadata = LinkedWorktreeDiscovery.metadataDirectory(atPath: path) else {
            item.flags[.brokenLink] = true
            return item
        }
        item.flags[.brokenLink] = false
        item.flags[.locked] = FileManager.default.fileExists(atPath: metadata + "/locked")
        if let activity = LinkedWorktreeDiscovery.lastActivity(atPath: path) {
            item.measures[.idleDays] = max(0, now.timeIntervalSince(activity) / 86_400)
        }
        // <repository>/.git/worktrees/<name>, or <repository>.git/worktrees/<name>
        let common = URL(fileURLWithPath: metadata).standardizedFileURL
            .deletingLastPathComponent().deletingLastPathComponent()
        item.texts[.repository] = common.lastPathComponent == ".git"
            ? common.deletingLastPathComponent().lastPathComponent
            : common.deletingPathExtension().lastPathComponent

        let git = ReadOnlyGit(directory: path)
        if let branch = git.run(["rev-parse", "--abbrev-ref", "HEAD"]) {
            item.texts[.branch] = branch
            item.flags[.primaryBranch] = Self.baseBranches.contains(branch)
        }
        if let status = git.run(["status", "--porcelain"]) {
            item.flags[.uncommittedChanges] = !status.isEmpty
        }
        if let ignored = git.run(["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory"]) {
            item.flags[.personalIgnoredFiles] = LinkedWorktreeDiscovery.personalFiles(inListing: ignored).first != nil
        }
        if let listing = git.run(["for-each-ref", "--contains=HEAD", "--format=%(refname)", "refs/heads", "refs/remotes"]) {
            let refs = Set(listing.split(separator: "\n").map(String.init))
            let bases = Self.baseBranches.flatMap { ["refs/heads/\($0)", "refs/remotes/origin/\($0)"] }
            let merged = !refs.isDisjoint(with: bases)
            item.flags[.merged] = merged
            item.flags[.pushed] = refs.contains { $0.hasPrefix("refs/remotes/") }
            item.flags[.sameChangesInBase] = merged ? true : hasSameChanges(git)
        }
        return item
    }

    /// `git cherry` marks a commit with "-" when the base already has its change.
    private func hasSameChanges(_ git: ReadOnlyGit) -> Bool? {
        var answered = false
        for base in Self.baseBranches.map({ "refs/remotes/origin/\($0)" }) {
            guard git.run(["rev-parse", "--verify", "--quiet", base]) != nil else { continue }
            guard let marks = git.run(["cherry", base, "HEAD"]) else { continue }
            answered = true
            let lines = marks.split(separator: "\n")
            // Merge commits are not listed, so an empty answer proves nothing.
            if !lines.isEmpty, lines.allSatisfy({ $0.hasPrefix("-") }),
               git.run(["rev-list", "--merges", "--max-count=1", "\(base)..HEAD"]) == "" {
                return true
            }
        }
        return answered ? false : nil
    }
}

private final class ResultSlots: @unchecked Sendable {
    private let lock = NSLock()
    private var slots: [SentinelPlaybookItem?]

    init(count: Int) { slots = Array(repeating: nil, count: count) }

    func set(_ index: Int, _ item: SentinelPlaybookItem) {
        lock.withLock { slots[index] = item }
    }

    var items: [SentinelPlaybookItem] { lock.withLock { slots.compactMap { $0 } } }
}

/// Runs git without taking locks or asking for input. Nil means it failed or
/// took too long, which callers must treat as unknown.
struct ReadOnlyGit: Sendable {
    let directory: String
    var timeout: TimeInterval = 15

    func run(_ arguments: [String]) -> String? {
        guard !Task.isCancelled else { return nil }
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-optional-locks", "-C", directory] + arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let pid = process.processIdentifier
        let stop = DispatchWorkItem { kill(pid, SIGTERM) }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: stop)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stop.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
