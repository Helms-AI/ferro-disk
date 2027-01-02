import FerroDiskScanner
import Foundation

/// A large folder that no recipe covers, and what can be measured about it.
public struct SentinelUnknownFolder: Codable, Sendable, Equatable {
    public enum Evidence: String, Codable, Sendable, CaseIterable {
        case cacheTag = "cache_tag"
        case buildOutput = "build_output"
        case cacheFolder = "in_cache_folder"
        case repository = "holds_git_repository"
        case trackedProject = "inside_git_repository"
        case personal = "personal_folder"
        /// Only some of its contents are unexplained.
        case partial = "part_of_folder"
    }

    public struct Content: Codable, Sendable, Equatable {
        public let name: String
        public let bytes: Int64
        public let isFolder: Bool

        public init(name: String, bytes: Int64, isFolder: Bool) {
            self.name = name
            self.bytes = bytes
            self.isFolder = isFolder
        }
    }

    public let path: String
    public let bytes: Int64
    public let fileCount: Int64
    public let idleDays: Int?
    public let evidence: Set<Evidence>
    public let usedBy: String?
    public let contents: [Content]

    public init(
        path: String, bytes: Int64, fileCount: Int64 = 0, idleDays: Int? = nil, evidence: Set<Evidence> = [],
        usedBy: String? = nil, contents: [Content] = []
    ) {
        self.path = path
        self.bytes = bytes
        self.fileCount = fileCount
        self.idleDays = idleDays
        self.evidence = evidence
        self.usedBy = usedBy
        self.contents = contents
    }
}

extension SentinelUnknownFolder {
    static let cacheProofs: Set<Evidence> = [.cacheTag, .buildOutput, .cacheFolder]

    /// Facts that show the contents can be made or downloaded again.
    static func cacheEvidence(of path: String, homeDirectory home: String) -> Set<Evidence> {
        var evidence: Set<Evidence> = []
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
        if let tag = FileHandle(forReadingAtPath: path + "/CACHEDIR.TAG") {
            if (try? tag.read(upToCount: 43)) == Data("Signature: 8a477f597d28d172789f06886806bc55".utf8) {
                evidence.insert(.cacheTag)
            }
            try? tag.close()
        }
        if ["\(home)/Library/Caches", "\(home)/.cache", "/Library/Caches"].contains(parent) { evidence.insert(.cacheFolder) }
        if isNamedLikeBuildOutput(path), hasProjectFile(parent), git(["check-ignore", "-q", path], in: parent) {
            evidence.insert(.buildOutput)
        }
        return evidence
    }

    /// Git also ignores private data, databases and other worktrees.
    private static func isNamedLikeBuildOutput(_ path: String) -> Bool {
        let name = URL(fileURLWithPath: path).lastPathComponent
        return name.hasPrefix("cmake-build-") || [
            ".build", "build", "_build", "target", "dist", "out", "DerivedData", ".gradle", "node_modules", "Pods", "deps",
            ".next", ".nuxt", ".svelte-kit", ".angular", ".turbo", ".parcel-cache", ".cache", "__pycache__", ".tox", ".venv",
            "venv", "coverage",
        ].contains(name)
    }

    private static func hasProjectFile(_ folder: String) -> Bool {
        ["Package.swift", "package.json", "Cargo.toml", "go.mod", "pyproject.toml", "pom.xml", "build.gradle",
         "build.gradle.kts", "CMakeLists.txt", "Makefile", "Gemfile", "composer.json", "mix.exs"]
            .contains { FileManager.default.fileExists(atPath: "\(folder)/\($0)") }
    }

    static func git(_ arguments: [String], in folder: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-optional-locks", "-C", folder] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

/// Walks the saved index from large folders down to the ones that hold the
/// space, and leaves out everything a recipe already explains.
public struct SentinelUnknownFolderFinder: Sendable {
    private let home: String
    private let roots: [String]
    private let covered: Set<String>
    private let minimumBytes: Int64
    private let processProbe: any SentinelProcessProbe
    private let listing: @Sendable (String) -> IndexedDirectoryListing?

    public init(
        homeDirectory: String = NSHomeDirectory(), roots: [String]? = nil, covered: [String], minimumBytes: Int64,
        processProbe: any SentinelProcessProbe = DarwinProcessProbe(),
        listing: @escaping @Sendable (String) -> IndexedDirectoryListing?
    ) {
        home = homeDirectory
        self.roots = roots ?? [homeDirectory, "/Users/Shared", "/Library", "/opt", "/usr/local"]
        self.covered = Set(covered)
        self.minimumBytes = minimumBytes
        self.processProbe = processProbe
        self.listing = listing
    }

    /// Largest first.
    public func find(limit: Int) -> [SentinelUnknownFolder] {
        var found: [SentinelUnknownFolder] = []
        for root in roots {
            guard let top = listing(root), top.totalBytes >= minimumBytes else { continue }
            visit(root, bytes: top.totalBytes, files: top.fileCount, into: &found)
        }
        let largest = found.sorted { ($0.bytes, $1.path) > ($1.bytes, $0.path) }.prefix(limit)
        let open = processProbe.openPathSnapshot()
        return largest.map { folder in
            SentinelUnknownFolder(
                path: folder.path, bytes: folder.bytes, fileCount: folder.fileCount, idleDays: folder.idleDays,
                evidence: folder.evidence, usedBy: open?.holder(forPath: folder.path), contents: folder.contents)
        }
    }

    private func visit(_ path: String, bytes: Int64, files: Int64, into found: inout [SentinelUnknownFolder]) {
        if isPersonal(path) {
            found.append(SentinelUnknownFolder(path: path, bytes: bytes, fileCount: files, evidence: [.personal]))
            return
        }
        let proof = SentinelUnknownFolder.cacheEvidence(of: path, homeDirectory: home)
        let children = listing(path)?.children ?? []
        var explained: Int64 = 0
        var rest: [IndexedFolderSlice] = []
        for child in children {
            if covered.contains(child.path) {
                explained += child.bytes
            } else if proof.isEmpty, child.isDirectory, child.bytes >= minimumBytes, !Self.isPackage(path) {
                explained += child.bytes
                visit(child.path, bytes: child.bytes, files: child.fileCount, into: &found)
            } else {
                rest.append(child)
            }
        }
        guard bytes - explained >= minimumBytes else { return }
        var evidence = proof
        if explained > 0 { evidence.insert(.partial) }
        if proof.isEmpty { evidence.formUnion(repositoryEvidence(path, children: children)) }
        found.append(SentinelUnknownFolder(
            path: path, bytes: bytes - explained, fileCount: files, idleDays: idleDays(path, children: children),
            evidence: evidence,
            contents: rest.prefix(8).map { .init(name: $0.name, bytes: $0.bytes, isFolder: $0.isDirectory) }))
    }

    // MARK: Facts

    private static let personalFolders = [
        "Desktop", "Documents", "Pictures", "Movies", "Music", "Library/Mail", "Library/Messages",
        "Library/Mobile Documents", "Library/CloudStorage",
    ]

    private func isPersonal(_ path: String) -> Bool {
        Self.personalFolders.contains { path == "\(home)/\($0)" } || path.hasSuffix(".photoslibrary")
    }

    private static func isPackage(_ path: String) -> Bool {
        ["app", "bundle", "framework", "photoslibrary", "utm", "pvm", "vmwarevm", "xcarchive", "sparsebundle"]
            .contains(URL(fileURLWithPath: path).pathExtension.lowercased())
    }

    private func repositoryEvidence(
        _ path: String, children: [IndexedFolderSlice]
    ) -> Set<SentinelUnknownFolder.Evidence> {
        func holdsRepository(_ folder: String, depth: Int) -> Bool {
            if FileManager.default.fileExists(atPath: folder + "/.git") { return true }
            guard depth > 0 else { return false }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            return names.prefix(200).contains { holdsRepository("\(folder)/\($0)", depth: depth - 1) }
        }
        if holdsRepository(path, depth: 2) { return [.repository] }
        return SentinelUnknownFolder.git(["rev-parse", "--is-inside-work-tree"], in: path) ? [.trackedProject] : []
    }

    /// Days since the folder or anything directly inside it changed.
    private func idleDays(_ path: String, children: [IndexedFolderSlice]) -> Int? {
        let dates = ([path] + children.prefix(200).map(\.path)).compactMap {
            try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date
        }
        return dates.max().map { max(0, Int(Date().timeIntervalSince($0) / 86_400)) }
    }
}
