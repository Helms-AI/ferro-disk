import FerroDiskScanner
import Foundation

/// Finds linked Git worktrees as whole units. Change events only report files
/// in active folders, so an abandoned worktree needs a sweep to be noticed.
public struct LinkedWorktreeDiscovery: Sendable {
    public typealias SizeLookup = @Sendable (String) -> IndexedSubtreeTotals?

    static let rebuildableNames: Set<String> = [
        "node_modules", ".build", "target", "dist", "build", "out", ".next", ".turbo", ".wrangler",
        ".venv", "venv", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".gradle",
        "Pods", "DerivedData", "coverage", ".DS_Store",
    ]
    private static let maxDepth = 4
    private static let maxVisitedDirectories = 20_000

    private let homeDirectory: String

    public init(homeDirectory: String = NSHomeDirectory()) {
        self.homeDirectory = homeDirectory
    }

    /// Worktree roots under the profile's patterns. A Git checkout is never
    /// entered, so dependencies and nested folders cannot become candidates.
    public func worktreeRoots(
        for profile: SentinelJobProfile,
        deadline: CFAbsoluteTime = CFAbsoluteTimeGetCurrent() + 10
    ) -> [String] {
        var found: Set<String> = []
        var visited: Set<String> = []
        for trigger in profile.triggers {
            guard let glob = trigger.pathGlob, !glob.isEmpty else { continue }
            let expanded = SentinelTomlCodec.expandPathPrefix(glob, homeDirectory: homeDirectory)
            for pattern in SentinelGlobMatcher.expandBraces(expanded) {
                var pending = [(path: SentinelObserver.staticDirectoryPrefix(for: pattern), depth: 0)]
                while let (path, depth) = pending.popLast() {
                    guard visited.count < Self.maxVisitedDirectories, CFAbsoluteTimeGetCurrent() < deadline else {
                        return found.sorted()
                    }
                    guard visited.insert(path).inserted else { continue }
                    if let marker = Self.gitMarkerType(atPath: path) {
                        if marker == .typeRegular,
                           SentinelGlobMatcher.matches(path: path, glob: pattern, homeDirectory: homeDirectory) {
                            found.insert(path)
                        }
                        continue
                    }
                    guard depth < Self.maxDepth else { continue }
                    for child in Self.childDirectories(ofPath: path) {
                        pending.append((child, depth + 1))
                    }
                }
            }
        }
        return found.sorted()
    }

    public struct Folder: Sendable, Equatable {
        public let path: String
        public let isWorktree: Bool
    }

    /// Worktrees, plus project folders (`root/repository/name`) that hold no
    /// checkout at all, so leftovers are visible too.
    func folders(underRoots roots: [String]) -> [Folder] {
        var result: [Folder] = []
        for root in roots {
            let profile = SentinelJobProfile(
                id: "folders", name: "Folders", category: .worktrees,
                triggers: [SentinelTrigger(kind: .pathWatch, pathGlob: root + "/**")])
            let worktrees = worktreeRoots(for: profile)
            result += worktrees.map { Folder(path: $0, isWorktree: true) }
            for group in Self.childDirectories(ofPath: root) where Self.gitMarkerType(atPath: group) == nil {
                for path in Self.childDirectories(ofPath: group) where Self.gitMarkerType(atPath: path) == nil {
                    if !worktrees.contains(where: { $0.hasPrefix(path + "/") }) {
                        result.append(Folder(path: path, isWorktree: false))
                    }
                }
            }
        }
        var seen: Set<String> = []
        return result.filter { seen.insert($0.path).inserted }.sorted { $0.path < $1.path }
    }

    /// Entries of a NUL-separated ignored-file listing that are not build output.
    static func personalFiles(inListing listing: String) -> [Substring] {
        listing.split(separator: "\0").filter { entry in
            !entry.split(separator: "/").contains { rebuildableNames.contains(String($0)) }
        }
    }

    /// Oldest activity first, so a bounded run reaches the most abandoned ones.
    public func candidates(
        for profile: SentinelJobProfile,
        limit: Int = .max,
        deadline: CFAbsoluteTime = CFAbsoluteTimeGetCurrent() + 10,
        size: SizeLookup
    ) -> [SentinelCandidate] {
        worktreeRoots(for: profile, deadline: deadline)
            .compactMap { path in Self.lastActivity(atPath: path).map { (path, $0) } }
            .sorted { $0.1 < $1.1 }
            .prefix(limit)
            .map { path, activity in
                let totals = size(path)
                return SentinelCandidate(
                    path: path, bytes: totals?.bytes ?? 0, fileCount: totals?.fileCount ?? 1,
                    modifiedAt: activity, source: .pathWatch)
            }
    }

    /// Latest commit, checkout or top-level file change. The index is left out
    /// because a plain `git status` from any tool can rewrite it.
    public static func lastActivity(atPath path: String) -> Date? {
        guard let metadata = metadataDirectory(atPath: path) else { return nil }
        return [path, metadata + "/HEAD", metadata + "/logs/HEAD"]
            .compactMap { try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date }
            .max()
    }

    /// True for a directory that is not inside another Git checkout.
    static func isStandaloneDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return false
        }
        var parent = (path as NSString).deletingLastPathComponent
        while parent.count > 1 {
            if gitMarkerType(atPath: parent) != nil { return false }
            parent = (parent as NSString).deletingLastPathComponent
        }
        return true
    }

    static func metadataDirectory(atPath path: String) -> String? {
        guard gitMarkerType(atPath: path) == .typeRegular,
              let text = try? String(contentsOfFile: path + "/.git", encoding: .utf8),
              text.hasPrefix("gitdir:") else { return nil }
        let target = text.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = target.hasPrefix("/") ? target : path + "/" + target
        return FileManager.default.fileExists(atPath: resolved) ? resolved : nil
    }

    private static func gitMarkerType(atPath path: String) -> FileAttributeType? {
        try? FileManager.default.attributesOfItem(atPath: path + "/.git")[.type] as? FileAttributeType
    }

    private static func childDirectories(ofPath path: String) -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return [] }
        return names.compactMap { name in
            guard !rebuildableNames.contains(name) else { return nil }
            let child = path + "/" + name
            // Attributes describe the link itself, so symlinks are not followed.
            let type = try? FileManager.default.attributesOfItem(atPath: child)[.type] as? FileAttributeType
            return type == .typeDirectory ? child : nil
        }
    }
}
