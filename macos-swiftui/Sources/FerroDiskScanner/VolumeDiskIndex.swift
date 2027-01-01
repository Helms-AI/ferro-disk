import CoreServices
import Darwin
import Foundation

// MARK: - Public Value Models

public struct IndexedLargeFile: Sendable, Equatable, Codable {
    public let name: String
    public let path: String
    public let bytes: Int64
    public let modifiedEpoch: Double
    public let inode: UInt64

    public init(name: String, path: String, bytes: Int64, modifiedEpoch: Double, inode: UInt64) {
        self.name = name
        self.path = path
        self.bytes = bytes
        self.modifiedEpoch = modifiedEpoch
        self.inode = inode
    }

    public var modifiedDate: Date {
        Date(timeIntervalSince1970: modifiedEpoch)
    }
}

public struct IndexedDuplicateCandidate: Sendable, Equatable {
    public let path: String
    public let bytes: Int64
    public let modifiedEpoch: Double
    public let inode: UInt64

    public init(path: String, bytes: Int64, modifiedEpoch: Double, inode: UInt64) {
        self.path = path
        self.bytes = bytes
        self.modifiedEpoch = modifiedEpoch
        self.inode = inode
    }

    public var modifiedDate: Date {
        Date(timeIntervalSince1970: modifiedEpoch)
    }
}

public struct IndexedFolderSlice: Sendable, Equatable {
    public let name: String
    public let path: String
    public let bytes: Int64
    public let isDirectory: Bool
    public let fileCount: Int64
    public let dirCount: Int64
    public let restrictedCount: Int32

    public init(
        name: String,
        path: String,
        bytes: Int64,
        isDirectory: Bool,
        fileCount: Int64,
        dirCount: Int64,
        restrictedCount: Int32 = 0
    ) {
        self.name = name
        self.path = path
        self.bytes = bytes
        self.isDirectory = isDirectory
        self.fileCount = fileCount
        self.dirCount = dirCount
        self.restrictedCount = restrictedCount
    }
}

public struct IndexedDirectoryListing: Sendable, Equatable {
    public let rootPath: String
    public let totalBytes: Int64
    public let fileCount: Int64
    public let dirCount: Int64
    public let restrictedCount: Int32
    public let children: [IndexedFolderSlice]

    public init(
        rootPath: String,
        totalBytes: Int64,
        fileCount: Int64,
        dirCount: Int64,
        restrictedCount: Int32,
        children: [IndexedFolderSlice]
    ) {
        self.rootPath = rootPath
        self.totalBytes = totalBytes
        self.fileCount = fileCount
        self.dirCount = dirCount
        self.restrictedCount = restrictedCount
        self.children = children
    }
}

public struct IndexedSubtreeTotals: Sendable, Equatable {
    public let bytes: Int64
    public let fileCount: Int64
    public let dirCount: Int64
    public let restrictedCount: Int32

    public init(bytes: Int64, fileCount: Int64, dirCount: Int64, restrictedCount: Int32) {
        self.bytes = bytes
        self.fileCount = fileCount
        self.dirCount = dirCount
        self.restrictedCount = restrictedCount
    }
}

public struct VolumeIndexStats: Codable, Sendable, Equatable {
    public let rootPath: String
    public let volumeUUID: String
    public let totalBytes: Int64
    public let totalFiles: Int64
    public let totalDirs: Int64
    public let restrictedDirs: Int32
    public let largeFileCount: Int
    public let duplicateCandidateCount: Int
    public let lastEventId: UInt64
    public let revision: UInt64
    public let isBuilding: Bool
    public let isCatchingUp: Bool
    public let isWatchingLive: Bool
    public let lastUpdatedAt: Date
    public let sampleRestrictedPaths: [String]
    /// Share of the folder check that is done, or nil when none is running.
    public let checkProgress: Double?

    public init(
        rootPath: String,
        volumeUUID: String,
        totalBytes: Int64,
        totalFiles: Int64,
        totalDirs: Int64,
        restrictedDirs: Int32,
        largeFileCount: Int,
        duplicateCandidateCount: Int,
        lastEventId: UInt64,
        revision: UInt64,
        isBuilding: Bool,
        isCatchingUp: Bool,
        isWatchingLive: Bool,
        lastUpdatedAt: Date,
        sampleRestrictedPaths: [String],
        checkProgress: Double? = nil
    ) {
        self.rootPath = rootPath
        self.volumeUUID = volumeUUID
        self.totalBytes = totalBytes
        self.totalFiles = totalFiles
        self.totalDirs = totalDirs
        self.restrictedDirs = restrictedDirs
        self.largeFileCount = largeFileCount
        self.duplicateCandidateCount = duplicateCandidateCount
        self.lastEventId = lastEventId
        self.revision = revision
        self.isBuilding = isBuilding
        self.isCatchingUp = isCatchingUp
        self.isWatchingLive = isWatchingLive
        self.lastUpdatedAt = lastUpdatedAt
        self.sampleRestrictedPaths = sampleRestrictedPaths
        self.checkProgress = checkProgress
    }
}

public struct VolumeIndexBuildProgress: Sendable {
    public let dirsScanned: Int64
    public let filesScanned: Int64
    public let bytesScanned: Int64
    public let restrictedDirs: Int32
    public let elapsedSeconds: Double

    public init(
        dirsScanned: Int64,
        filesScanned: Int64,
        bytesScanned: Int64,
        restrictedDirs: Int32,
        elapsedSeconds: Double
    ) {
        self.dirsScanned = dirsScanned
        self.filesScanned = filesScanned
        self.bytesScanned = bytesScanned
        self.restrictedDirs = restrictedDirs
        self.elapsedSeconds = elapsedSeconds
    }
}

public struct VolumeIndexConfig: Sendable, Equatable {
    public let largeFileThresholdBytes: Int64
    public let duplicateMinBytes: Int64
    public let purpose: MangoScanPurpose
    var repairPriority: ScanPriority?
    func excludesTemporaryDirectory(_ path: String, root: String) -> Bool {
        repairPriority != nil && MangoScanPolicy.excludesFromBackgroundIndex(path, root: root)
    }

    public let maxArenaDepth: Int

    public static let `default` = VolumeIndexConfig(
        largeFileThresholdBytes: 10_000_000,
        duplicateMinBytes: 1_000_000,
        purpose: .analysis,
        maxArenaDepth: 7
    )

    public init(
        largeFileThresholdBytes: Int64 = 10_000_000,
        duplicateMinBytes: Int64 = 1_000_000,
        purpose: MangoScanPurpose = .analysis,
        maxArenaDepth: Int = 7
    ) {
        self.largeFileThresholdBytes = max(1, largeFileThresholdBytes)
        self.duplicateMinBytes = max(1, duplicateMinBytes)
        self.purpose = purpose
        self.maxArenaDepth = max(1, maxArenaDepth)
    }
}

public struct IndexReconcileResult: Sendable, Equatable {
    public let didChange: Bool
    public let deltaBytes: Int64
    public let deltaFiles: Int64
    public let deltaDirs: Int64
    public let deltaRestricted: Int32

    public init(
        didChange: Bool,
        deltaBytes: Int64 = 0,
        deltaFiles: Int64 = 0,
        deltaDirs: Int64 = 0,
        deltaRestricted: Int32 = 0
    ) {
        self.didChange = didChange
        self.deltaBytes = deltaBytes
        self.deltaFiles = deltaFiles
        self.deltaDirs = deltaDirs
        self.deltaRestricted = deltaRestricted
    }
}

// MARK: - Snapshot File Store Helper

public enum VolumeIndexSnapshotStore {
    public static func defaultDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("FerroDisk", isDirectory: true)
            .appendingPathComponent("indexes", isDirectory: true)
    }

    public static func snapshotURL(forRootPath rootPath: String, baseDirectory: URL? = nil) -> URL {
        let dir = baseDirectory ?? defaultDirectoryURL()
        let canonical = VolumeDiskIndex.canonicalizePath(rootPath)
        guard canonical != "/" else { return dir.appendingPathComponent("root.ferroidx") }
        // Keep the leaf short enough for an atomic staging suffix. A readable
        // slug alone loses separators, punctuation and non-ASCII names.
        let identity = String(VolumeDiskIndex.fnv1a64(canonical.utf8), radix: 16)
        return dir.appendingPathComponent("volume.\(identity).ferroidx")
    }

    static func loadCheckpoint(forRootPath canonical: String, baseDirectory dir: URL) -> VolumeDiskIndex? {
        let current = snapshotURL(forRootPath: canonical, baseDirectory: dir)
        if let index = VolumeDiskIndex.load(from: current), index.rootPath == canonical {
            return index
        }
        guard canonical != "/" else { return nil }
        let previous = legacyURL(canonical: canonical, directory: dir)
        guard let previousIndex = VolumeDiskIndex.load(from: previous),
              previousIndex.rootPath == canonical else { return nil }
        return previousIndex
    }

    private static func legacyURL(canonical: String, directory dir: URL) -> URL {
        let slug: String
        if canonical == "/" {
            slug = "root"
        } else {
            let cleaned = canonical.map { ch -> Character in
                if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-") {
                    return ch
                }
                return "_"
            }
            slug = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        }
        return dir.appendingPathComponent("\(slug.isEmpty ? "volume" : slug).ferroidx")
    }

    public static func loadSnapshot(forPath path: String, baseDirectory: URL? = nil) -> VolumeDiskIndex? {
        let canonical = VolumeDiskIndex.canonicalizePath(path)
        let dir = baseDirectory ?? defaultDirectoryURL()

        // Prefer the most specific mounted volume root snapshot that contains `path`.
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            var bestMatch: VolumeDiskIndex?
            for file in files where file.pathExtension == "ferroidx" {
                guard let idx = VolumeDiskIndex.load(from: file) else { continue }
                guard idx.contains(path: canonical) else { continue }
                if let current = bestMatch, current.rootPath == idx.rootPath {
                    if file.lastPathComponent == snapshotURL(forRootPath: idx.rootPath, baseDirectory: dir).lastPathComponent {
                        bestMatch = idx
                    }
                    continue
                }
                if let current = bestMatch {
                    if idx.rootPath.count > current.rootPath.count {
                        bestMatch = idx
                    }
                } else {
                    bestMatch = idx
                }
            }
            if let match = bestMatch {
                let liveUUID = VolumeDiskIndex.resolveVolumeUUID(forPath: match.rootPath)
                if !liveUUID.isEmpty && !match.volumeUUID.isEmpty && liveUUID != match.volumeUUID {
                    return nil
                }
                return match
            }
        }
        return nil
    }
}

// MARK: - Compact Directory-Granularity Volume Index

/// Ultra-compact in-memory directory arena backed by `getattrlistbulk` and binary persistence.
///
/// Design invariants:
/// - Stores ONE compact `DirNode` per directory (~48–64 bytes + interned UTF-8 name bytes)
///   instead of millions of per-file rows.
/// - Maintains two tiny side-indexes: `largeFilesByDir` (>= 10 MB default) and
///   `dupCandidatesByDir` (>= 1 MB default).
/// - Zero artificial entry count cap.
/// - Tracks `EACCES`/`EPERM` directories explicitly as `restricted` so users see
///   what macOS TCC/permissions hid.
/// - Deduplicates multi-link regular files (`nlink > 1`) during full scans via `(dev, objId)`.
public struct VolumeDiskIndex: Sendable {
    public typealias DirId = UInt32
    public static let noNode: DirId = UInt32.max
    private static let snapshotMagic: [UInt8] = Array("FRIDX001".utf8)
    private static let snapshotVersion: UInt32 = 3
    /// Version 2 files lack pending work but are otherwise identical.
    private static let oldestReadableSnapshotVersion: UInt32 = 2

    private static let flagRestricted: UInt8 = 1 << 0
    private static let flagRemoved: UInt8 = 1 << 1
    private static let flagPackage: UInt8 = 1 << 2
    private static let flagRolledUpLeaf: UInt8 = 1 << 3

    private static let rolledUpLeafNames: Set<String> = [
        ".git",
        "node_modules",
        "DerivedData",
        "CoreSimulator",
        "sumdb",
        ".build",
        "Pods",
    ]

    private static let attrCmnError: UInt32 = 0x2000_0000
    private static let vnodeTypeRegularFile: UInt32 = 1
    private static let vnodeTypeDirectory: UInt32 = 2
    private static let bufferByteSize = 128 * 1024
    private static let maxSampleRestrictedPaths = 64
    private static let maxHardlinkEntries = 2_000_000

    private static let excludedRootSubtrees: Set<String> = [
        "/dev",
        "/System/Volumes",
        "/Volumes",
        "/private/var/vm",
        "/var/vm",
        "/.Spotlight-V100",
        "/.fseventsd",
    ]

    private static let packageExtensions: Set<String> = [
        "app", "utm", "xcarchive", "photoslibrary", "photolibrary",
        "vmwarevm", "pvm", "fcpbundle", "imovielibrary", "logicx",
        "band", "sparsebundle", "bundle", "framework", "kext",
        "plugin", "pkg", "mpkg", "appex", "playground", "rtfd",
        "pages", "numbers", "key",
    ]

    struct DirNode: Sendable {
        var parent: DirId
        var firstChild: DirId
        var nextSibling: DirId
        var nameOffset: UInt32
        var nameLength: UInt16
        var flags: UInt8
        var directRestricted: Int32
        var subtreeRestricted: Int32
        var directBytes: Int64
        var subtreeBytes: Int64
        var directFiles: Int64
        var subtreeFiles: Int64
        var subtreeDirs: Int64
        var mtimeSec: Int64

        var isRestricted: Bool {
            get { (flags & VolumeDiskIndex.flagRestricted) != 0 }
            set {
                if newValue { flags |= VolumeDiskIndex.flagRestricted }
                else { flags &= ~VolumeDiskIndex.flagRestricted }
            }
        }

        var isRemoved: Bool {
            get { (flags & VolumeDiskIndex.flagRemoved) != 0 }
            set {
                if newValue { flags |= VolumeDiskIndex.flagRemoved }
                else { flags &= ~VolumeDiskIndex.flagRemoved }
            }
        }

        var isPackage: Bool {
            get { (flags & VolumeDiskIndex.flagPackage) != 0 }
            set {
                if newValue { flags |= VolumeDiskIndex.flagPackage }
                else { flags &= ~VolumeDiskIndex.flagPackage }
            }
        }

        var isRolledUpLeaf: Bool {
            get { (flags & VolumeDiskIndex.flagRolledUpLeaf) != 0 }
            set {
                if newValue { flags |= VolumeDiskIndex.flagRolledUpLeaf }
                else { flags &= ~VolumeDiskIndex.flagRolledUpLeaf }
            }
        }
    }

    struct StoredFileEntry: Sendable, Equatable {
        let name: String
        let bytes: Int64
        let modifiedEpoch: Double
        let inode: UInt64
    }

    struct HardlinkKey: Hashable, Sendable {
        let dev: Int32
        let objId: UInt64
    }

    public private(set) var rootPath: String
    public private(set) var volumeUUID: String
    public private(set) var rootDev: Int32
    public private(set) var config: VolumeIndexConfig
    public var lastEventId: UInt64
    public private(set) var revision: UInt64
    public private(set) var capturedAtEpoch: Double
    public private(set) var sampleRestrictedPaths: [String]

    var pendingWork = PendingIndexWork()

    private var nodes: [DirNode]
    private var namePool: [UInt8]
    private var largeFilesByDir: [DirId: [StoredFileEntry]]
    private var dupCandidatesByDir: [DirId: [StoredFileEntry]]
    private var cachedLargeFileCount: Int
    private var cachedDupCandidateCount: Int

    private init(
        rootPath: String,
        volumeUUID: String,
        rootDev: Int32,
        config: VolumeIndexConfig,
        lastEventId: UInt64,
        revision: UInt64,
        capturedAtEpoch: Double,
        sampleRestrictedPaths: [String],
        nodes: [DirNode],
        namePool: [UInt8],
        largeFilesByDir: [DirId: [StoredFileEntry]],
        dupCandidatesByDir: [DirId: [StoredFileEntry]]
    ) {
        self.rootPath = rootPath
        self.volumeUUID = volumeUUID
        self.rootDev = rootDev
        self.config = config
        self.lastEventId = lastEventId
        self.revision = revision
        self.capturedAtEpoch = capturedAtEpoch
        self.sampleRestrictedPaths = sampleRestrictedPaths
        self.nodes = nodes
        self.namePool = namePool
        self.largeFilesByDir = largeFilesByDir
        self.dupCandidatesByDir = dupCandidatesByDir
        self.cachedLargeFileCount = largeFilesByDir.values.reduce(0) { $0 + $1.count }
        self.cachedDupCandidateCount = dupCandidatesByDir.values.reduce(0) { $0 + $1.count }
    }

    // MARK: - Path & Volume Helpers

    public static func canonicalizePath(_ path: String) -> String {
        let trimmed = path.isEmpty ? "/" : path
        if trimmed == "/" { return "/" }
        var cBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
        if realpath(trimmed, &cBuf) != nil {
            let bytes = cBuf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let resolved = String(decoding: bytes, as: UTF8.self)
            if !resolved.isEmpty {
                return stripTrailingSlash(resolved)
            }
        }
        return stripTrailingSlash(URL(fileURLWithPath: trimmed).standardizedFileURL.path)
    }

    private static func stripTrailingSlash(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") {
            p.removeLast()
        }
        return p.isEmpty ? "/" : p
    }

    public static func resolveVolumeUUID(forPath path: String) -> String {
        var st = stat()
        guard lstat(canonicalizePath(path), &st) == 0 else { return "" }
        guard let uuid = FSEventsCopyUUIDForDevice(st.st_dev) else { return "" }
        guard let cfStr = CFUUIDCreateString(kCFAllocatorDefault, uuid) else { return "" }
        return cfStr as String
    }

    public static func currentEventId() -> UInt64 {
        UInt64(FSEventsGetCurrentEventId())
    }

    public static func recommendedWorkerCount(requested: Int) -> Int {
        let info = ProcessInfo.processInfo
        if info.isLowPowerModeEnabled || info.thermalState == .critical {
            return 1
        }
        if info.thermalState == .serious {
            return max(1, min(requested, 2))
        }
        let maxAuto = min(12, max(6, info.activeProcessorCount / 2))
        return max(1, min(maxAuto, requested))
    }

    public func contains(path: String) -> Bool {
        let canonical = Self.canonicalizePath(path)
        if rootPath == "/" { return canonical.hasPrefix("/") }
        return canonical == rootPath || canonical.hasPrefix(rootPath + "/")
    }

    public var isEmpty: Bool {
        nodes.isEmpty
    }

    public func stats(
        isBuilding: Bool = false,
        isCatchingUp: Bool = false,
        isWatchingLive: Bool = false
    ) -> VolumeIndexStats {
        guard let root = nodes.first else {
            return VolumeIndexStats(
                rootPath: rootPath,
                volumeUUID: volumeUUID,
                totalBytes: 0,
                totalFiles: 0,
                totalDirs: 0,
                restrictedDirs: 0,
                largeFileCount: 0,
                duplicateCandidateCount: 0,
                lastEventId: lastEventId,
                revision: revision,
                isBuilding: isBuilding,
                isCatchingUp: isCatchingUp,
                isWatchingLive: isWatchingLive,
                lastUpdatedAt: Date(timeIntervalSince1970: capturedAtEpoch),
                sampleRestrictedPaths: sampleRestrictedPaths,
            checkProgress: pendingWork.checkProgress
            )
        }
        return VolumeIndexStats(
            rootPath: rootPath,
            volumeUUID: volumeUUID,
            totalBytes: max(0, root.subtreeBytes),
            totalFiles: max(0, root.subtreeFiles),
            totalDirs: max(0, root.subtreeDirs),
            restrictedDirs: max(0, root.subtreeRestricted),
            largeFileCount: cachedLargeFileCount,
            duplicateCandidateCount: cachedDupCandidateCount,
            lastEventId: lastEventId,
            revision: revision,
            isBuilding: isBuilding,
            isCatchingUp: isCatchingUp,
            isWatchingLive: isWatchingLive,
            lastUpdatedAt: Date(timeIntervalSince1970: capturedAtEpoch),
            sampleRestrictedPaths: sampleRestrictedPaths,
            checkProgress: pendingWork.checkProgress
        )
    }

    // MARK: - Single Unified Full Build (Zero Artificial Entry Cap)

    public static func buildFull(
        rootPath: String,
        config: VolumeIndexConfig = .default,
        maxConcurrency: Int = 4,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        onProgress: (@Sendable (VolumeIndexBuildProgress) -> Void)? = nil
    ) -> VolumeDiskIndex? {
        let startTime = CFAbsoluteTimeGetCurrent()
        let canonicalRoot = canonicalizePath(rootPath)
        var rootSt = stat()
        guard lstat(canonicalRoot, &rootSt) == 0 else { return nil }
        guard (rootSt.st_mode & S_IFMT) == S_IFDIR,
              !MangoScanPolicy.isDataless(flags: rootSt.st_flags) else {
            return nil
        }

        // Capture event ID BEFORE walking so any mutation during the scan is replayed via FSEvents.
        let startEventId = currentEventId()
        let volUUID = resolveVolumeUUID(forPath: canonicalRoot)
        let rootDev = rootSt.st_dev
        let rootMtime = Int64(rootSt.st_mtimespec.tv_sec)

        let builder = ParallelIndexBuilder(
            rootPath: canonicalRoot,
            rootDev: rootDev,
            rootMtimeSec: rootMtime,
            config: config,
            maxConcurrency: maxConcurrency,
            startTime: startTime,
            isCancelled: isCancelled,
            onProgress: onProgress
        )

        guard let built = builder.run() else {
            malloc_zone_pressure_relief(nil, 0)
            return nil
        }
        malloc_zone_pressure_relief(nil, 0)

        var index = VolumeDiskIndex(
            rootPath: canonicalRoot,
            volumeUUID: volUUID,
            rootDev: rootDev,
            config: config,
            lastEventId: startEventId,
            revision: 1,
            capturedAtEpoch: Date().timeIntervalSince1970,
            sampleRestrictedPaths: built.sampleRestrictedPaths,
            nodes: built.nodes,
            namePool: built.namePool,
            largeFilesByDir: built.largeFilesByDir,
            dupCandidatesByDir: built.dupCandidatesByDir
        )
        index.pendingWork.lastFullCheck = index.capturedAtEpoch
        return index
    }

    /// Scan policy belongs to the live session. An on-disk index stores
    /// directory totals and may originate from an unrestricted manual build.
    func forLiveUpdates(priority: ScanPriority) -> Self {
        var snapshot = self
        snapshot.config.repairPriority = priority
        return snapshot
    }

    // MARK: - Fast Arena Queries

    public func subtreeTotals(atPath path: String) -> IndexedSubtreeTotals? {
        guard let dirId = findDirId(forPath: path), dirId < nodes.count else { return nil }
        let n = nodes[Int(dirId)]
        guard !n.isRemoved else { return nil }
        return IndexedSubtreeTotals(
            bytes: max(0, n.subtreeBytes),
            fileCount: max(0, n.subtreeFiles),
            dirCount: max(0, n.subtreeDirs),
            restrictedCount: max(0, n.subtreeRestricted)
        )
    }

    public func directChildren(
        atPath path: String,
        excludedPatterns: [String] = []
    ) -> IndexedDirectoryListing? {
        let canonical = Self.canonicalizePath(path)
        guard let dirId = findDirId(forPath: canonical), dirId < nodes.count else { return nil }
        let dirNode = nodes[Int(dirId)]
        guard !dirNode.isRemoved, !dirNode.isRolledUpLeaf else { return nil }

        let patterns = ScanExclusions(excludedPatterns)

        var children: [IndexedFolderSlice] = []
        var childId = dirNode.firstChild
        while childId != Self.noNode && Int(childId) < nodes.count {
            let child = nodes[Int(childId)]
            if !child.isRemoved {
                let childName = decodeName(offset: child.nameOffset, length: child.nameLength)
                let childPath = Self.joinPath(canonical, childName)
                if !patterns.contains(childPath) {
                    if child.subtreeBytes > 0 || child.isRestricted || child.subtreeRestricted > 0 {
                        children.append(IndexedFolderSlice(
                            name: childName,
                            path: childPath,
                            bytes: max(0, child.subtreeBytes),
                            isDirectory: true,
                            fileCount: max(0, child.subtreeFiles),
                            dirCount: max(0, child.subtreeDirs),
                            restrictedCount: max(0, child.subtreeRestricted)
                        ))
                    }
                }
            }
            childId = child.nextSibling
        }

        // Direct regular files of ONLY this single displayed directory (~0.05 ms) so we never store
        // 8M individual file names in RAM while keeping Sunburst exact down to tiny files.
        let directFiles = Self.readDirectRegularFiles(atPath: canonical, expectedDev: rootDev)
        for file in directFiles {
            if patterns.contains(file.path) {
                continue
            }
            if file.bytes > 0 {
                children.append(IndexedFolderSlice(
                    name: file.name,
                    path: file.path,
                    bytes: file.bytes,
                    isDirectory: false,
                    fileCount: 1,
                    dirCount: 0,
                    restrictedCount: 0
                ))
            }
        }

        children.sort { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.name < rhs.name
        }

        return IndexedDirectoryListing(
            rootPath: canonical,
            totalBytes: max(0, dirNode.subtreeBytes),
            fileCount: max(0, dirNode.subtreeFiles),
            dirCount: max(0, dirNode.subtreeDirs),
            restrictedCount: max(0, dirNode.subtreeRestricted),
            children: children
        )
    }

    /// Keep at most the requested page in memory. The worst qualifying item sits at
    /// the root so a smaller entry can be rejected before resolving its path.
    private struct LargestFiles {
        let limit: Int
        private var heap: [IndexedLargeFile] = []

        init(limit: Int) {
            self.limit = limit
        }

        static func precedes(_ lhs: IndexedLargeFile, _ rhs: IndexedLargeFile) -> Bool {
            lhs.bytes == rhs.bytes ? lhs.path < rhs.path : lhs.bytes > rhs.bytes
        }

        func mayQualify(bytes: Int64) -> Bool {
            heap.count < limit || bytes >= heap[0].bytes
        }

        mutating func insert(_ file: IndexedLargeFile) {
            if heap.count < limit {
                heap.append(file)
                if heap.count == limit {
                    for index in (0..<(heap.count / 2)).reversed() { sink(index) }
                }
            } else if Self.precedes(file, heap[0]) {
                heap[0] = file
                sink(0)
            }
        }

        private mutating func sink(_ index: Int) {
            var parent = index
            while 2 * parent + 1 < heap.count {
                var child = 2 * parent + 1
                if child + 1 < heap.count, Self.precedes(heap[child], heap[child + 1]) {
                    child += 1
                }
                guard Self.precedes(heap[parent], heap[child]) else { return }
                heap.swapAt(parent, child)
                parent = child
            }
        }

        mutating func ordered() -> [IndexedLargeFile] {
            heap.sort(by: Self.precedes)
            return heap
        }
    }

    public func largeFiles(
        under path: String,
        minimumBytes: Int64,
        includeHidden: Bool = true,
        excludedPatterns: [String] = [],
        limit: Int = 2_000
    ) -> [IndexedLargeFile]? {
        let canonical = Self.canonicalizePath(path)
        guard let targetId = findDirId(forPath: canonical) else { return nil }
        guard limit > 0 else { return [] }
        let patterns = ScanExclusions(excludedPatterns)

        var results = LargestFiles(limit: limit)
        var ancestorCache: [DirId: Bool] = [targetId: true]
        var dirPathCache: [DirId: String] = [targetId: canonical]

        for (dirId, entries) in largeFilesByDir {
            guard isDescendant(dirId, of: targetId, cache: &ancestorCache) else { continue }
            var dirPath: String?
            for entry in entries where entry.bytes >= minimumBytes {
                guard results.mayQualify(bytes: entry.bytes) else { continue }
                let leafName = Self.lastPathSegment(entry.name)
                if !includeHidden && leafName.hasPrefix(".") { continue }
                let resolvedDir = dirPath ?? {
                    let p = buildPath(for: dirId, cache: &dirPathCache)
                    dirPath = p
                    return p
                }()
                let fullPath = Self.joinPath(resolvedDir, entry.name)
                if !includeHidden && Self.hasHiddenComponent(fullPath, relativeTo: canonical) { continue }
                if MangoScanPolicy.shouldSkip(path: fullPath, scanRoot: canonical, purpose: .largeFiles) { continue }
                if patterns.contains(fullPath) { continue }
                results.insert(IndexedLargeFile(
                    name: leafName,
                    path: fullPath,
                    bytes: entry.bytes,
                    modifiedEpoch: entry.modifiedEpoch,
                    inode: entry.inode
                ))
            }
        }

        return results.ordered()
    }

    public func duplicateSizeBuckets(
        under path: String,
        minimumBytes: Int64,
        includeHidden: Bool = true,
        excludedPatterns: [String] = []
    ) -> [Int64: [IndexedDuplicateCandidate]]? {
        guard minimumBytes >= config.duplicateMinBytes else { return nil }
        let canonical = Self.canonicalizePath(path)
        guard let targetId = findDirId(forPath: canonical) else { return nil }
        let patterns = ScanExclusions(excludedPatterns)

        var buckets: [Int64: [IndexedDuplicateCandidate]] = [:]
        var ancestorCache: [DirId: Bool] = [targetId: true]
        var dirPathCache: [DirId: String] = [targetId: canonical]

        for (dirId, entries) in dupCandidatesByDir {
            guard isDescendant(dirId, of: targetId, cache: &ancestorCache) else { continue }
            var dirPath: String?
            for entry in entries where entry.bytes >= minimumBytes {
                let leafName = Self.lastPathSegment(entry.name)
                if !includeHidden && leafName.hasPrefix(".") { continue }
                let resolvedDir = dirPath ?? {
                    let p = buildPath(for: dirId, cache: &dirPathCache)
                    dirPath = p
                    return p
                }()
                let fullPath = Self.joinPath(resolvedDir, entry.name)
                if !includeHidden && Self.hasHiddenComponent(fullPath, relativeTo: canonical) { continue }
                if MangoScanPolicy.shouldSkip(path: fullPath, scanRoot: canonical, purpose: .duplicateFiles) { continue }
                if patterns.contains(fullPath) { continue }
                buckets[entry.bytes, default: []].append(IndexedDuplicateCandidate(
                    path: fullPath,
                    bytes: entry.bytes,
                    modifiedEpoch: entry.modifiedEpoch,
                    inode: entry.inode
                ))
            }
        }

        return buckets.filter { $0.value.count >= 2 }
    }

    // MARK: - Incremental O(depth) Directory & Subtree Reconciliation

    @discardableResult
    public mutating func reconcileDirectory(atPath rawPath: String) -> IndexReconcileResult {
        reconcileInternal(atPath: rawPath, forceRecursiveSubtree: false)
    }

    @discardableResult
    public mutating func reconcileSubtree(atPath rawPath: String) -> IndexReconcileResult {
        reconcileInternal(atPath: rawPath, forceRecursiveSubtree: true)
    }

    var nodeCount: Int { nodes.count }

    /// The folder behind a record, or nil if it is gone or never indexed in the background.
    func checkablePath(for dirId: DirId, cache: inout [DirId: String]) -> String? {
        guard Int(dirId) < nodes.count, !nodes[Int(dirId)].isRemoved else { return nil }
        let path = buildPath(for: dirId, cache: &cache)
        return config.excludesTemporaryDirectory(path, root: rootPath) ? nil : path
    }

    mutating func checkDirectory(atPath path: String, ledger: HardlinkLedger) -> IndexReconcileResult {
        reconcileInternal(atPath: path, forceRecursiveSubtree: false, hardlinkDeduper: { ledger.admit($0) })
    }

    private mutating func reconcileInternal(
        atPath rawPath: String,
        forceRecursiveSubtree: Bool,
        hardlinkDeduper: (@Sendable (HardlinkKey) -> Bool)? = nil
    ) -> IndexReconcileResult {
        let canonical = Self.canonicalizePath(rawPath)
        guard contains(path: canonical) else { return IndexReconcileResult(didChange: false) }
        if canonical != rootPath && Self.shouldSkipDirectory(path: canonical, scanRoot: rootPath, purpose: config.purpose) {
            if let existingId = findDirId(forPath: canonical) {
                return removeSubtreeNode(existingId)
            }
            return IndexReconcileResult(didChange: false)
        }

        var st = stat()
        let exists = lstat(canonical, &st) == 0
        if !exists || (st.st_mode & S_IFMT) != S_IFDIR || st.st_dev != rootDev || MangoScanPolicy.isDataless(flags: st.st_flags) {
            if let existingId = findDirId(forPath: canonical) {
                return removeSubtreeNode(existingId)
            }
            return IndexReconcileResult(didChange: false)
        }

        // If `canonical` sits inside (or equals) an existing rolled-up leaf node, reconcile that leaf directly.
        if let leafHit = findRolledUpLeafCovering(canonical) {
            return reconcileRolledUpLeaf(dirId: leafHit.id, dirPath: leafHit.path, hardlinkDeduper: hardlinkDeduper)
        }

        // Ensure node and ancestor chain exist (handles newly created nested directories).
        guard let dirId = ensureDirId(forPath: canonical, mtimeSec: Int64(st.st_mtimespec.tv_sec)) else {
            return IndexReconcileResult(didChange: false)
        }

        let nodeDepth = depthOf(dirId)
        let leafName = Self.lastPathSegment(canonical)
        if nodes[Int(dirId)].isRolledUpLeaf || (dirId != 0 && (nodeDepth >= config.maxArenaDepth || Self.isRolledUpLeafName(leafName))) {
            return reconcileRolledUpLeaf(dirId: dirId, dirPath: canonical, hardlinkDeduper: hardlinkDeduper)
        }

        if forceRecursiveSubtree {
            return reconcileRecursiveSubtree(dirId: dirId, dirPath: canonical, mtimeSec: Int64(st.st_mtimespec.tv_sec))
        }

        let buf = UnsafeMutableRawPointer.allocate(byteCount: Self.bufferByteSize, alignment: 8)
        defer { buf.deallocate() }

        let scan = Self.scanSingleDirectory(
            dirPath: canonical,
            scanRoot: rootPath,
            rootDev: rootDev,
            config: config,
            buffer: buf,
            bufferSize: Self.bufferByteSize,
            hardlinkDeduper: hardlinkDeduper
        )

        var totalDeltaBytes: Int64 = 0
        var totalDeltaFiles: Int64 = 0
        var totalDeltaDirs: Int64 = 0
        var totalDeltaRestricted: Int32 = 0

        let oldNode = nodes[Int(dirId)]
        let dBytes = scan.directBytes - oldNode.directBytes
        let dFiles = scan.directFiles - oldNode.directFiles
        let dRestricted = scan.directRestricted - oldNode.directRestricted

        nodes[Int(dirId)].directBytes = scan.directBytes
        nodes[Int(dirId)].directFiles = scan.directFiles
        nodes[Int(dirId)].directRestricted = scan.directRestricted
        nodes[Int(dirId)].isRestricted = scan.isRestricted
        nodes[Int(dirId)].mtimeSec = Int64(st.st_mtimespec.tv_sec)

        updateSideIndex(dirId: dirId, large: scan.largeFiles, dup: scan.dupCandidates)

        if scan.isRestricted && sampleRestrictedPaths.count < Self.maxSampleRestrictedPaths && !sampleRestrictedPaths.contains(canonical) {
            sampleRestrictedPaths.append(canonical)
        }

        totalDeltaBytes += dBytes
        totalDeltaFiles += dFiles
        totalDeltaRestricted += dRestricted

        if dBytes != 0 || dFiles != 0 || dRestricted != 0 {
            propagateDelta(from: dirId, bytes: dBytes, files: dFiles, dirs: 0, restricted: dRestricted)
        }

        // Only diff subdirectories if the directory itself was readable.
        if !scan.isRestricted {
            let newChildNames = Set(scan.subdirs.map(\.name))
            var existingChildrenByName: [String: DirId] = [:]
            var cid = nodes[Int(dirId)].firstChild
            while cid != Self.noNode && Int(cid) < nodes.count {
                let cNode = nodes[Int(cid)]
                if !cNode.isRemoved {
                    let cName = decodeName(offset: cNode.nameOffset, length: cNode.nameLength)
                    existingChildrenByName[cName] = cid
                }
                cid = cNode.nextSibling
            }

            // Remove deleted child directories.
            for (oldName, oldChildId) in existingChildrenByName where !newChildNames.contains(oldName) {
                let res = removeSubtreeNode(oldChildId)
                totalDeltaBytes += res.deltaBytes
                totalDeltaFiles += res.deltaFiles
                totalDeltaDirs += res.deltaDirs
                totalDeltaRestricted += res.deltaRestricted
            }

            // Add newly discovered child directories with a mini subtree scan.
            let childDepth = nodeDepth + 1
            for sub in scan.subdirs where existingChildrenByName[sub.name] == nil {
                let childId = allocateNode(parent: dirId, name: sub.name, mtimeSec: sub.mtimeSec)
                if childDepth >= config.maxArenaDepth || Self.isRolledUpLeafName(sub.name) {
                    nodes[Int(childId)].isRolledUpLeaf = true
                    let rolled = Self.scanRolledUpSubtree(
                        rootDirPath: sub.path,
                        scanRoot: rootPath,
                        rootDev: rootDev,
                        config: config,
                        buffer: buf,
                        bufferSize: Self.bufferByteSize,
                        hardlinkDeduper: hardlinkDeduper
                    )
                    nodes[Int(childId)].directBytes = rolled.totalBytes
                    nodes[Int(childId)].directFiles = rolled.totalFiles
                    nodes[Int(childId)].directRestricted = rolled.restrictedCount
                    nodes[Int(childId)].subtreeBytes = rolled.totalBytes
                    nodes[Int(childId)].subtreeFiles = rolled.totalFiles
                    nodes[Int(childId)].subtreeDirs = rolled.innerDirCount
                    nodes[Int(childId)].subtreeRestricted = rolled.restrictedCount
                    nodes[Int(childId)].isRestricted = rolled.rootRestricted
                    updateSideIndex(dirId: childId, large: rolled.largeFiles, dup: rolled.dupCandidates)
                    for rPath in rolled.sampleRestrictedPaths where sampleRestrictedPaths.count < Self.maxSampleRestrictedPaths && !sampleRestrictedPaths.contains(rPath) {
                        sampleRestrictedPaths.append(rPath)
                    }
                } else {
                    _ = populateNewSubtree(dirId: childId, dirPath: sub.path, depth: childDepth, buffer: buf, bufferSize: Self.bufferByteSize, hardlinkDeduper: hardlinkDeduper)
                }
                let subtreeBytes = nodes[Int(childId)].subtreeBytes
                let subtreeFiles = nodes[Int(childId)].subtreeFiles
                let subtreeDirs = nodes[Int(childId)].subtreeDirs + 1
                let subtreeRestricted = nodes[Int(childId)].subtreeRestricted
                propagateDelta(from: dirId, bytes: subtreeBytes, files: subtreeFiles, dirs: subtreeDirs, restricted: subtreeRestricted)
                totalDeltaBytes += subtreeBytes
                totalDeltaFiles += subtreeFiles
                totalDeltaDirs += subtreeDirs
                totalDeltaRestricted += subtreeRestricted
            }
        }

        let changed = (totalDeltaBytes != 0 || totalDeltaFiles != 0 || totalDeltaDirs != 0 || totalDeltaRestricted != 0 || oldNode.isRestricted != scan.isRestricted)
        if changed {
            revision &+= 1
            capturedAtEpoch = Date().timeIntervalSince1970
        }
        return IndexReconcileResult(
            didChange: changed,
            deltaBytes: totalDeltaBytes,
            deltaFiles: totalDeltaFiles,
            deltaDirs: totalDeltaDirs,
            deltaRestricted: totalDeltaRestricted
        )
    }

    private mutating func reconcileRecursiveSubtree(dirId: DirId, dirPath: String, mtimeSec: Int64) -> IndexReconcileResult {
        // Subtract old subtree totals from parent, mark old subtree removed, then rebuild this node fresh.
        let old = nodes[Int(dirId)]
        let oldSubBytes = old.subtreeBytes
        let oldSubFiles = old.subtreeFiles
        let oldSubDirs = old.subtreeDirs
        let oldSubRestricted = old.subtreeRestricted

        var oldChild = old.firstChild
        while oldChild != Self.noNode && Int(oldChild) < nodes.count {
            let next = nodes[Int(oldChild)].nextSibling
            markSubtreeRemoved(oldChild)
            oldChild = next
        }
        nodes[Int(dirId)].firstChild = Self.noNode
        nodes[Int(dirId)].directBytes = 0
        nodes[Int(dirId)].directFiles = 0
        nodes[Int(dirId)].directRestricted = 0
        nodes[Int(dirId)].subtreeBytes = 0
        nodes[Int(dirId)].subtreeFiles = 0
        nodes[Int(dirId)].subtreeDirs = 0
        nodes[Int(dirId)].subtreeRestricted = 0
        nodes[Int(dirId)].isRestricted = false
        nodes[Int(dirId)].mtimeSec = mtimeSec
        updateSideIndex(dirId: dirId, large: [], dup: [])

        let buf = UnsafeMutableRawPointer.allocate(byteCount: Self.bufferByteSize, alignment: 8)
        defer { buf.deallocate() }
        populateNewSubtree(dirId: dirId, dirPath: dirPath, depth: depthOf(dirId), buffer: buf, bufferSize: Self.bufferByteSize)

        let updated = nodes[Int(dirId)]
        let dBytes = updated.subtreeBytes - oldSubBytes
        let dFiles = updated.subtreeFiles - oldSubFiles
        let dDirs = updated.subtreeDirs - oldSubDirs
        let dRestricted = updated.subtreeRestricted - oldSubRestricted

        if old.parent != Self.noNode && (dBytes != 0 || dFiles != 0 || dDirs != 0 || dRestricted != 0) {
            propagateDelta(from: old.parent, bytes: dBytes, files: dFiles, dirs: dDirs, restricted: dRestricted)
        }
        revision &+= 1
        capturedAtEpoch = Date().timeIntervalSince1970
        return IndexReconcileResult(
            didChange: true,
            deltaBytes: dBytes,
            deltaFiles: dFiles,
            deltaDirs: dDirs,
            deltaRestricted: dRestricted
        )
    }

    private mutating func reconcileRolledUpLeaf(
        dirId: DirId,
        dirPath: String,
        hardlinkDeduper: (@Sendable (HardlinkKey) -> Bool)? = nil
    ) -> IndexReconcileResult {
        let old = nodes[Int(dirId)]
        var oldChild = old.firstChild
        while oldChild != Self.noNode && Int(oldChild) < nodes.count {
            let next = nodes[Int(oldChild)].nextSibling
            markSubtreeRemoved(oldChild)
            oldChild = next
        }
        nodes[Int(dirId)].firstChild = Self.noNode
        nodes[Int(dirId)].isRolledUpLeaf = true

        let buf = UnsafeMutableRawPointer.allocate(byteCount: Self.bufferByteSize, alignment: 8)
        defer { buf.deallocate() }
        let rolled = Self.scanRolledUpSubtree(
            rootDirPath: dirPath,
            scanRoot: rootPath,
            rootDev: rootDev,
            config: config,
            buffer: buf,
            bufferSize: Self.bufferByteSize,
            hardlinkDeduper: hardlinkDeduper
        )

        var st = stat()
        if lstat(dirPath, &st) == 0 {
            nodes[Int(dirId)].mtimeSec = Int64(st.st_mtimespec.tv_sec)
        }
        nodes[Int(dirId)].directBytes = rolled.totalBytes
        nodes[Int(dirId)].directFiles = rolled.totalFiles
        nodes[Int(dirId)].directRestricted = rolled.restrictedCount
        nodes[Int(dirId)].subtreeBytes = rolled.totalBytes
        nodes[Int(dirId)].subtreeFiles = rolled.totalFiles
        nodes[Int(dirId)].subtreeDirs = rolled.innerDirCount
        nodes[Int(dirId)].subtreeRestricted = rolled.restrictedCount
        nodes[Int(dirId)].isRestricted = rolled.rootRestricted
        updateSideIndex(dirId: dirId, large: rolled.largeFiles, dup: rolled.dupCandidates)

        for rPath in rolled.sampleRestrictedPaths where sampleRestrictedPaths.count < Self.maxSampleRestrictedPaths && !sampleRestrictedPaths.contains(rPath) {
            sampleRestrictedPaths.append(rPath)
        }

        let dBytes = rolled.totalBytes - old.subtreeBytes
        let dFiles = rolled.totalFiles - old.subtreeFiles
        let dDirs = rolled.innerDirCount - old.subtreeDirs
        let dRestricted = rolled.restrictedCount - old.subtreeRestricted

        if old.parent != Self.noNode && (dBytes != 0 || dFiles != 0 || dDirs != 0 || dRestricted != 0) {
            propagateDelta(from: old.parent, bytes: dBytes, files: dFiles, dirs: dDirs, restricted: dRestricted)
        }
        let changed = (dBytes != 0 || dFiles != 0 || dDirs != 0 || dRestricted != 0 || old.isRestricted != rolled.rootRestricted)
        if changed {
            revision &+= 1
            capturedAtEpoch = Date().timeIntervalSince1970
        }
        return IndexReconcileResult(
            didChange: changed,
            deltaBytes: dBytes,
            deltaFiles: dFiles,
            deltaDirs: dDirs,
            deltaRestricted: dRestricted
        )
    }

    @discardableResult
    private mutating func populateNewSubtree(
        dirId: DirId,
        dirPath: String,
        depth: Int,
        buffer: UnsafeMutableRawPointer,
        bufferSize: Int,
        hardlinkDeduper: (@Sendable (HardlinkKey) -> Bool)? = nil
    ) -> Int {
        var stack: [(DirId, String, Int)] = [(dirId, dirPath, depth)]
        var visitedOrder: [DirId] = []
        visitedOrder.reserveCapacity(16)

        while let (curId, curPath, curDepth) = stack.popLast() {
            if Task.isCancelled { break }
            visitedOrder.append(curId)
            let scan = Self.scanSingleDirectory(
                dirPath: curPath,
                scanRoot: rootPath,
                rootDev: rootDev,
                config: config,
                buffer: buffer,
                bufferSize: bufferSize,
                hardlinkDeduper: hardlinkDeduper
            )
            nodes[Int(curId)].directBytes = scan.directBytes
            nodes[Int(curId)].directFiles = scan.directFiles
            nodes[Int(curId)].directRestricted = scan.directRestricted
            nodes[Int(curId)].isRestricted = scan.isRestricted
            updateSideIndex(dirId: curId, large: scan.largeFiles, dup: scan.dupCandidates)

            if scan.isRestricted && sampleRestrictedPaths.count < Self.maxSampleRestrictedPaths && !sampleRestrictedPaths.contains(curPath) {
                sampleRestrictedPaths.append(curPath)
            }

            if !scan.isRestricted {
                let nextDepth = curDepth + 1
                for sub in scan.subdirs {
                    let childId = allocateNode(parent: curId, name: sub.name, mtimeSec: sub.mtimeSec)
                    if nextDepth >= config.maxArenaDepth || Self.isRolledUpLeafName(sub.name) {
                        nodes[Int(childId)].isRolledUpLeaf = true
                        let rolled = Self.scanRolledUpSubtree(
                            rootDirPath: sub.path,
                            scanRoot: rootPath,
                            rootDev: rootDev,
                            config: config,
                            buffer: buffer,
                            bufferSize: bufferSize,
                            hardlinkDeduper: hardlinkDeduper
                        )
                        nodes[Int(childId)].directBytes = rolled.totalBytes
                        nodes[Int(childId)].directFiles = rolled.totalFiles
                        nodes[Int(childId)].directRestricted = rolled.restrictedCount
                        nodes[Int(childId)].subtreeBytes = rolled.totalBytes
                        nodes[Int(childId)].subtreeFiles = rolled.totalFiles
                        nodes[Int(childId)].subtreeDirs = rolled.innerDirCount
                        nodes[Int(childId)].subtreeRestricted = rolled.restrictedCount
                        nodes[Int(childId)].isRestricted = rolled.rootRestricted
                        updateSideIndex(dirId: childId, large: rolled.largeFiles, dup: rolled.dupCandidates)
                        for rPath in rolled.sampleRestrictedPaths where sampleRestrictedPaths.count < Self.maxSampleRestrictedPaths && !sampleRestrictedPaths.contains(rPath) {
                            sampleRestrictedPaths.append(rPath)
                        }
                    } else {
                        stack.append((childId, sub.path, nextDepth))
                    }
                }
            }
        }

        // Roll up strictly bottom-up within the newly added subtree.
        for id in visitedOrder.reversed() {
            var sBytes = nodes[Int(id)].directBytes
            var sFiles = nodes[Int(id)].directFiles
            var sDirs: Int64 = nodes[Int(id)].isRolledUpLeaf ? nodes[Int(id)].subtreeDirs : 0
            var sRestricted = nodes[Int(id)].directRestricted
            var cid = nodes[Int(id)].firstChild
            while cid != Self.noNode && Int(cid) < nodes.count {
                let child = nodes[Int(cid)]
                if !child.isRemoved {
                    sBytes = Self.saturatingAdd(sBytes, child.subtreeBytes)
                    sFiles += child.subtreeFiles
                    sDirs += child.subtreeDirs + 1
                    sRestricted += child.subtreeRestricted
                }
                cid = child.nextSibling
            }
            nodes[Int(id)].subtreeBytes = sBytes
            nodes[Int(id)].subtreeFiles = sFiles
            nodes[Int(id)].subtreeDirs = sDirs
            nodes[Int(id)].subtreeRestricted = sRestricted
        }

        return visitedOrder.count
    }

    private mutating func removeSubtreeNode(_ targetId: DirId) -> IndexReconcileResult {
        guard Int(targetId) < nodes.count else { return IndexReconcileResult(didChange: false) }
        let target = nodes[Int(targetId)]
        guard !target.isRemoved else { return IndexReconcileResult(didChange: false) }

        let dBytes = -target.subtreeBytes
        let dFiles = -target.subtreeFiles
        let dDirs = -(target.subtreeDirs + 1)
        let dRestricted = -target.subtreeRestricted

        // Unlink from parent's sibling list.
        let parentId = target.parent
        if parentId != Self.noNode && Int(parentId) < nodes.count {
            if nodes[Int(parentId)].firstChild == targetId {
                nodes[Int(parentId)].firstChild = target.nextSibling
            } else {
                var prev = nodes[Int(parentId)].firstChild
                while prev != Self.noNode && Int(prev) < nodes.count {
                    let next = nodes[Int(prev)].nextSibling
                    if next == targetId {
                        nodes[Int(prev)].nextSibling = target.nextSibling
                        break
                    }
                    prev = next
                }
            }
            propagateDelta(from: parentId, bytes: dBytes, files: dFiles, dirs: dDirs, restricted: dRestricted)
        }

        markSubtreeRemoved(targetId)
        revision &+= 1
        capturedAtEpoch = Date().timeIntervalSince1970
        return IndexReconcileResult(
            didChange: true,
            deltaBytes: dBytes,
            deltaFiles: dFiles,
            deltaDirs: dDirs,
            deltaRestricted: dRestricted
        )
    }

    private mutating func markSubtreeRemoved(_ rootId: DirId) {
        var stack: [DirId] = [rootId]
        while let id = stack.popLast() {
            guard Int(id) < nodes.count, !nodes[Int(id)].isRemoved else { continue }
            nodes[Int(id)].isRemoved = true
            updateSideIndex(dirId: id, large: [], dup: [])
            var cid = nodes[Int(id)].firstChild
            while cid != Self.noNode && Int(cid) < nodes.count {
                stack.append(cid)
                cid = nodes[Int(cid)].nextSibling
            }
            nodes[Int(id)].firstChild = Self.noNode
            nodes[Int(id)].nextSibling = Self.noNode
        }
    }

    private mutating func propagateDelta(
        from startId: DirId,
        bytes: Int64,
        files: Int64,
        dirs: Int64,
        restricted: Int32
    ) {
        var cur = startId
        while cur != Self.noNode && Int(cur) < nodes.count {
            nodes[Int(cur)].subtreeBytes = max(0, Self.saturatingAdd(nodes[Int(cur)].subtreeBytes, bytes))
            nodes[Int(cur)].subtreeFiles = max(0, nodes[Int(cur)].subtreeFiles + files)
            nodes[Int(cur)].subtreeDirs = max(0, nodes[Int(cur)].subtreeDirs + dirs)
            nodes[Int(cur)].subtreeRestricted = max(0, nodes[Int(cur)].subtreeRestricted + restricted)
            cur = nodes[Int(cur)].parent
        }
    }

    private mutating func updateSideIndex(dirId: DirId, large: [StoredFileEntry], dup: [StoredFileEntry]) {
        if let prev = largeFilesByDir.removeValue(forKey: dirId) {
            cachedLargeFileCount -= prev.count
        }
        if !large.isEmpty {
            largeFilesByDir[dirId] = large
            cachedLargeFileCount += large.count
        }

        if let prev = dupCandidatesByDir.removeValue(forKey: dirId) {
            cachedDupCandidateCount -= prev.count
        }
        if !dup.isEmpty {
            dupCandidatesByDir[dirId] = dup
            cachedDupCandidateCount += dup.count
        }
    }

    // MARK: - Arena Lookup & Interning Helpers

    private mutating func allocateNode(parent: DirId, name: String, mtimeSec: Int64) -> DirId {
        let newId = DirId(nodes.count)
        let utf8 = Array(name.utf8)
        let clampedLen = min(utf8.count, Int(UInt16.max))
        let offset = UInt32(namePool.count)
        namePool.append(contentsOf: utf8.prefix(clampedLen))

        var flags: UInt8 = 0
        if Self.isPackageName(name) {
            flags |= Self.flagPackage
        }

        let firstSib = (parent != Self.noNode && Int(parent) < nodes.count) ? nodes[Int(parent)].firstChild : Self.noNode
        let node = DirNode(
            parent: parent,
            firstChild: Self.noNode,
            nextSibling: firstSib,
            nameOffset: offset,
            nameLength: UInt16(clampedLen),
            flags: flags,
            directRestricted: 0,
            subtreeRestricted: 0,
            directBytes: 0,
            subtreeBytes: 0,
            directFiles: 0,
            subtreeFiles: 0,
            subtreeDirs: 0,
            mtimeSec: mtimeSec
        )
        nodes.append(node)
        if parent != Self.noNode && Int(parent) < nodes.count {
            nodes[Int(parent)].firstChild = newId
        }
        return newId
    }

    private mutating func ensureDirId(forPath canonical: String, mtimeSec: Int64) -> DirId? {
        guard !nodes.isEmpty else { return nil }
        let components = relativeComponents(forCanonicalPath: canonical)
        guard let comps = components else { return nil }
        var cur: DirId = 0
        for comp in comps {
            if let existing = findChild(of: cur, named: comp) {
                cur = existing
            } else {
                let newId = allocateNode(parent: cur, name: comp, mtimeSec: mtimeSec)
                propagateDelta(from: cur, bytes: 0, files: 0, dirs: 1, restricted: 0)
                cur = newId
            }
        }
        return cur
    }

    private func findDirId(forPath path: String) -> DirId? {
        guard !nodes.isEmpty else { return nil }
        let canonical = Self.canonicalizePath(path)
        guard let comps = relativeComponents(forCanonicalPath: canonical) else { return nil }
        var cur: DirId = 0
        for comp in comps {
            guard let next = findChild(of: cur, named: comp) else { return nil }
            cur = next
        }
        return cur
    }

    private func findChild(of parentId: DirId, named name: String) -> DirId? {
        guard Int(parentId) < nodes.count else { return nil }
        let targetBytes = Array(name.utf8)
        let targetLen = min(targetBytes.count, Int(UInt16.max))
        var cid = nodes[Int(parentId)].firstChild
        while cid != Self.noNode && Int(cid) < nodes.count {
            let child = nodes[Int(cid)]
            if !child.isRemoved && Int(child.nameLength) == targetLen {
                let start = Int(child.nameOffset)
                let end = start + targetLen
                if end <= namePool.count {
                    var match = true
                    for i in 0..<targetLen {
                        if namePool[start + i] != targetBytes[i] {
                            match = false
                            break
                        }
                    }
                    if match { return cid }
                }
            }
            cid = child.nextSibling
        }
        return nil
    }

    private func relativeComponents(forCanonicalPath canonical: String) -> [String]? {
        if canonical == rootPath { return [] }
        let relative: Substring
        if rootPath == "/" {
            guard canonical.hasPrefix("/") else { return nil }
            relative = canonical.dropFirst()
        } else {
            let prefix = rootPath + "/"
            guard canonical.hasPrefix(prefix) else { return nil }
            relative = canonical.dropFirst(prefix.count)
        }
        return relative.split(separator: "/").map(String.init)
    }

    private func isDescendant(_ candidate: DirId, of ancestor: DirId, cache: inout [DirId: Bool]) -> Bool {
        if let hit = cache[candidate] { return hit }
        var chain: [DirId] = []
        var cur = candidate
        var found = false
        while cur != Self.noNode && Int(cur) < nodes.count {
            if let hit = cache[cur] {
                found = hit
                break
            }
            chain.append(cur)
            if cur == ancestor {
                found = true
                break
            }
            cur = nodes[Int(cur)].parent
        }
        for id in chain {
            cache[id] = found
        }
        return found
    }

    private func buildPath(for dirId: DirId, cache: inout [DirId: String]) -> String {
        if let hit = cache[dirId] { return hit }
        if dirId == 0 {
            cache[0] = rootPath
            return rootPath
        }
        var segments: [String] = []
        var cur = dirId
        var base = rootPath
        while cur != Self.noNode && Int(cur) < nodes.count {
            if let hit = cache[cur] {
                base = hit
                break
            }
            if cur == 0 {
                base = rootPath
                break
            }
            let n = nodes[Int(cur)]
            segments.append(decodeName(offset: n.nameOffset, length: n.nameLength))
            cur = n.parent
        }
        var path = base
        for seg in segments.reversed() {
            path = Self.joinPath(path, seg)
        }
        cache[dirId] = path
        return path
    }

    private func decodeName(offset: UInt32, length: UInt16) -> String {
        let start = Int(offset)
        let end = start + Int(length)
        guard start >= 0, end <= namePool.count else { return "" }
        return String(decoding: namePool[start..<end], as: UTF8.self)
    }

    // MARK: - Binary Snapshot Persistence (FRIDX001 + FNV-1a 64-bit Checksum)

    public func save(to url: URL) throws {
        var writer = ByteWriter(estimatedCapacity: nodes.count * 64 + namePool.count + 4096)
        writer.appendBytes(Self.snapshotMagic)
        writer.writeUInt32(Self.snapshotVersion)
        writer.writeString(volumeUUID)
        writer.writeString(rootPath)
        writer.writeInt32(rootDev)
        writer.writeInt64(config.largeFileThresholdBytes)
        writer.writeInt64(config.duplicateMinBytes)
        writer.writeUInt32(UInt32(config.maxArenaDepth))
        writer.writeUInt64(lastEventId)
        writer.writeUInt64(revision)
        writer.writeDouble(capturedAtEpoch)

        writer.writeUInt32(UInt32(sampleRestrictedPaths.count))
        for p in sampleRestrictedPaths {
            writer.writeString(p)
        }

        writer.writeUInt32(UInt32(nodes.count))
        for n in nodes {
            writer.writeUInt32(n.parent)
            writer.writeUInt32(n.firstChild)
            writer.writeUInt32(n.nextSibling)
            writer.writeUInt32(n.nameOffset)
            writer.writeUInt16(n.nameLength)
            writer.writeUInt8(n.flags)
            writer.writeUInt8(0)
            writer.writeInt32(n.directRestricted)
            writer.writeInt32(n.subtreeRestricted)
            writer.writeInt64(n.directBytes)
            writer.writeInt64(n.subtreeBytes)
            writer.writeInt64(n.directFiles)
            writer.writeInt64(n.subtreeFiles)
            writer.writeInt64(n.subtreeDirs)
            writer.writeInt64(n.mtimeSec)
        }

        writer.writeUInt32(UInt32(namePool.count))
        writer.appendBytes(namePool)

        writeFileMap(largeFilesByDir, to: &writer)
        writeFileMap(dupCandidatesByDir, to: &writer)
        Self.writePendingWork(pendingWork, to: &writer)

        let checksum = Self.fnv1a64(writer.buffer)
        writer.writeUInt64(checksum)

        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(writer.buffer).write(to: url, options: .atomic)
    }

    public static func load(from url: URL) -> VolumeDiskIndex? {
        guard let data = try? Data(contentsOf: url), data.count >= snapshotMagic.count + 8 else {
            return nil
        }
        let bytes = Array(data)
        let payloadEnd = bytes.count - 8
        let expectedChecksum = ByteReader.readUInt64(from: bytes, at: payloadEnd)
        let actualChecksum = fnv1a64(bytes[0..<payloadEnd])
        guard expectedChecksum == actualChecksum else { return nil }

        var reader = ByteReader(bytes: bytes, end: payloadEnd)
        guard let magic = reader.readBytes(count: snapshotMagic.count), magic == snapshotMagic else { return nil }
        guard let version = reader.readUInt32(), (oldestReadableSnapshotVersion...snapshotVersion).contains(version) else { return nil }
        guard let volumeUUID = reader.readString(),
              let rootPath = reader.readString(),
              let rootDev = reader.readInt32(),
              let largeThreshold = reader.readInt64(),
              let dupThreshold = reader.readInt64(),
              let maxArenaDepth = reader.readUInt32(),
              let lastEventId = reader.readUInt64(),
              let revision = reader.readUInt64(),
              let capturedAtEpoch = reader.readDouble() else {
            return nil
        }

        guard let restrictedCount = reader.readUInt32(), restrictedCount <= 1024 else { return nil }
        var samples: [String] = []
        samples.reserveCapacity(Int(restrictedCount))
        for _ in 0..<restrictedCount {
            guard let s = reader.readString() else { return nil }
            samples.append(s)
        }

        guard let nodeCount = reader.readUInt32(), nodeCount <= 20_000_000 else { return nil }
        var nodes: [DirNode] = []
        nodes.reserveCapacity(Int(nodeCount))
        for _ in 0..<nodeCount {
            guard let parent = reader.readUInt32(),
                  let firstChild = reader.readUInt32(),
                  let nextSibling = reader.readUInt32(),
                  let nameOffset = reader.readUInt32(),
                  let nameLength = reader.readUInt16(),
                  let flags = reader.readUInt8(),
                  reader.readUInt8() != nil,
                  let directRestricted = reader.readInt32(),
                  let subtreeRestricted = reader.readInt32(),
                  let directBytes = reader.readInt64(),
                  let subtreeBytes = reader.readInt64(),
                  let directFiles = reader.readInt64(),
                  let subtreeFiles = reader.readInt64(),
                  let subtreeDirs = reader.readInt64(),
                  let mtimeSec = reader.readInt64() else {
                return nil
            }
            nodes.append(DirNode(
                parent: parent,
                firstChild: firstChild,
                nextSibling: nextSibling,
                nameOffset: nameOffset,
                nameLength: nameLength,
                flags: flags,
                directRestricted: directRestricted,
                subtreeRestricted: subtreeRestricted,
                directBytes: directBytes,
                subtreeBytes: subtreeBytes,
                directFiles: directFiles,
                subtreeFiles: subtreeFiles,
                subtreeDirs: subtreeDirs,
                mtimeSec: mtimeSec
            ))
        }

        guard let poolLen = reader.readUInt32(),
              let poolBytes = reader.readBytes(count: Int(poolLen)) else {
            return nil
        }

        guard let largeMap = readFileMap(from: &reader, maxDirId: nodeCount),
              let dupMap = readFileMap(from: &reader, maxDirId: nodeCount) else {
            return nil
        }
        var pendingWork = PendingIndexWork()
        if version >= 3 {
            guard let stored = readPendingWork(from: &reader, nodeCount: nodeCount) else { return nil }
            pendingWork = stored
        }

        var index = VolumeDiskIndex(
            rootPath: rootPath,
            volumeUUID: volumeUUID,
            rootDev: rootDev,
            config: VolumeIndexConfig(
                largeFileThresholdBytes: largeThreshold,
                duplicateMinBytes: dupThreshold,
                maxArenaDepth: Int(maxArenaDepth)
            ),
            lastEventId: lastEventId,
            revision: revision,
            capturedAtEpoch: capturedAtEpoch,
            sampleRestrictedPaths: samples,
            nodes: nodes,
            namePool: poolBytes,
            largeFilesByDir: largeMap,
            dupCandidatesByDir: dupMap
        )
        index.pendingWork = pendingWork
        return index
    }

    private static func writePendingWork(_ work: PendingIndexWork, to writer: inout ByteWriter) {
        for paths in [work.directories, work.subtrees] {
            writer.writeUInt32(UInt32(paths.count))
            for path in paths { writer.writeString(path) }
        }
        writer.writeUInt32(work.checkNext)
        writer.writeUInt32(work.checkEnd)
        writer.writeUInt8(work.checkAgain ? 1 : 0)
        writer.writeDouble(work.lastFullCheck)
    }

    private static func readPendingWork(from reader: inout ByteReader, nodeCount: UInt32) -> PendingIndexWork? {
        func readPaths() -> [String]? {
            guard let count = reader.readUInt32(), count <= 1_000_000 else { return nil }
            var paths: [String] = []
            for _ in 0..<count {
                guard let path = reader.readString() else { return nil }
                paths.append(path)
            }
            return paths
        }
        guard let directories = readPaths(), let subtrees = readPaths(),
              let next = reader.readUInt32(), let end = reader.readUInt32(),
              let again = reader.readUInt8(), let lastFullCheck = reader.readDouble(),
              next <= end, end <= nodeCount else { return nil }
        return PendingIndexWork(directories: directories, subtrees: subtrees, checkNext: next,
                                checkEnd: end, checkAgain: again != 0, lastFullCheck: lastFullCheck)
    }

    private func writeFileMap(_ map: [DirId: [StoredFileEntry]], to writer: inout ByteWriter) {
        writer.writeUInt32(UInt32(map.count))
        for (dirId, entries) in map {
            writer.writeUInt32(dirId)
            writer.writeUInt32(UInt32(entries.count))
            for entry in entries {
                writer.writeString(entry.name)
                writer.writeInt64(entry.bytes)
                writer.writeDouble(entry.modifiedEpoch)
                writer.writeUInt64(entry.inode)
            }
        }
    }

    private static func readFileMap(from reader: inout ByteReader, maxDirId: UInt32) -> [DirId: [StoredFileEntry]]? {
        guard let bucketCount = reader.readUInt32(), bucketCount <= maxDirId + 1 else { return nil }
        var map: [DirId: [StoredFileEntry]] = [:]
        map.reserveCapacity(Int(bucketCount))
        for _ in 0..<bucketCount {
            guard let dirId = reader.readUInt32(), dirId < maxDirId,
                  let count = reader.readUInt32(), count <= 5_000_000 else {
                return nil
            }
            var list: [StoredFileEntry] = []
            list.reserveCapacity(Int(count))
            for _ in 0..<count {
                guard let name = reader.readString(),
                      let bytes = reader.readInt64(),
                      let modEpoch = reader.readDouble(),
                      let inode = reader.readUInt64() else {
                    return nil
                }
                list.append(StoredFileEntry(name: name, bytes: bytes, modifiedEpoch: modEpoch, inode: inode))
            }
            map[dirId] = list
        }
        return map
    }

    // MARK: - Low-Level Darwin getattrlistbulk Directory Scanner

    private struct SubdirRef {
        let name: String
        let path: String
        let mtimeSec: Int64
    }

    private struct SingleDirScanResult {
        var directBytes: Int64 = 0
        var directFiles: Int64 = 0
        var directRestricted: Int32 = 0
        var isRestricted: Bool = false
        var largeFiles: [StoredFileEntry] = []
        var dupCandidates: [StoredFileEntry] = []
        var subdirs: [SubdirRef] = []
    }

    private static func makeAttrList() -> attrlist {
        var al = attrlist()
        al.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        al.reserved = 0
        al.commonattr = UInt32(ATTR_CMN_RETURNED_ATTRS)
            | attrCmnError
            | UInt32(ATTR_CMN_NAME)
            | UInt32(ATTR_CMN_DEVID)
            | UInt32(ATTR_CMN_OBJTYPE)
            | UInt32(ATTR_CMN_MODTIME)
            | UInt32(ATTR_CMN_FLAGS)
            | UInt32(ATTR_CMN_FILEID)
        al.volattr = 0
        al.dirattr = UInt32(ATTR_DIR_MOUNTSTATUS)
        al.fileattr = UInt32(ATTR_FILE_LINKCOUNT)
            | UInt32(ATTR_FILE_ALLOCSIZE)
            | UInt32(ATTR_FILE_DATALENGTH)
        al.forkattr = 0
        return al
    }

    private static func scanSingleDirectory(
        dirPath: String,
        scanRoot: String,
        rootDev: Int32,
        config: VolumeIndexConfig,
        buffer: UnsafeMutableRawPointer,
        bufferSize: Int,
        hardlinkDeduper: (@Sendable (HardlinkKey) -> Bool)? = nil,
        isCancelled: @Sendable () -> Bool = { Task.isCancelled }
    ) -> SingleDirScanResult {
        let pacer = config.repairPriority == nil ? nil : RepairPacer.liveUpdate
        pacer?.waitIfNeeded(cancelled: isCancelled)
        var result = SingleDirScanResult()
        let fd = open(dirPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        if fd < 0 {
            if errno == EACCES || errno == EPERM {
                result.isRestricted = true
                result.directRestricted = 1
            }
            return result
        }
        defer { close(fd) }

        let attrTemplate = makeAttrList()
        let raw = UnsafeRawPointer(buffer)
        let largeThreshold = config.largeFileThresholdBytes
        let dupThreshold = config.duplicateMinBytes

        // A flat directory can span thousands of reads. Keep cancellation
        // and the scan priority responsive even without another directory.
        var firstBatch = true
        while true {
            if !firstBatch {
                if isCancelled() { break }
                pacer?.waitIfNeeded(cancelled: isCancelled)
            }
            firstBatch = false
            var al = attrTemplate
            let count = getattrlistbulk(fd, &al, buffer, bufferSize, 0)
            if count <= 0 { break }

            var offset = 0
            for _ in 0..<Int(count) {
                guard let recLenU32 = readUnaligned(raw, offset: offset, limit: bufferSize, as: UInt32.self) else { break }
                let recLen = Int(recLenU32)
                let recEnd = offset + recLen
                guard recLen > 0, recEnd <= bufferSize else { break }

                var cursor = offset + MemoryLayout<UInt32>.size
                guard let returned = readUnaligned(raw, offset: cursor, limit: recEnd, as: attribute_set_t.self) else {
                    offset = recEnd
                    continue
                }
                cursor += MemoryLayout<attribute_set_t>.size

                var attrErr: UInt32 = 0
                if (returned.commonattr & attrCmnError) != 0 {
                    if let v = readUnaligned(raw, offset: cursor, limit: recEnd, as: UInt32.self) {
                        attrErr = v
                    }
                    cursor += MemoryLayout<UInt32>.size
                }

                guard (returned.commonattr & UInt32(ATTR_CMN_NAME)) != 0,
                      let nameRef = readUnaligned(raw, offset: cursor, limit: recEnd, as: attrreference_t.self) else {
                    offset = recEnd
                    continue
                }
                let nameRefOffset = cursor
                cursor += MemoryLayout<attrreference_t>.size

                var dev: Int32 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_DEVID)) != 0 {
                    if let v = readUnaligned(raw, offset: cursor, limit: recEnd, as: dev_t.self) {
                        dev = v
                    }
                    cursor += MemoryLayout<dev_t>.size
                }

                var objType: UInt32 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_OBJTYPE)) != 0 {
                    if let v = readUnaligned(raw, offset: cursor, limit: recEnd, as: UInt32.self) {
                        objType = v
                    }
                    cursor += MemoryLayout<UInt32>.size
                }

                var modTs = timespec(tv_sec: 0, tv_nsec: 0)
                if (returned.commonattr & UInt32(ATTR_CMN_MODTIME)) != 0 {
                    if let v = readUnaligned(raw, offset: cursor, limit: recEnd, as: timespec.self) {
                        modTs = v
                    }
                    cursor += MemoryLayout<timespec>.size
                }

                var flags: UInt32 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_FLAGS)) != 0 {
                    if let v = readUnaligned(raw, offset: cursor, limit: recEnd, as: UInt32.self) {
                        flags = v
                    }
                    cursor += MemoryLayout<UInt32>.size
                }

                var objId: UInt64 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_FILEID)) != 0 {
                    if let v = readUnaligned(raw, offset: cursor, limit: recEnd, as: UInt64.self) {
                        objId = v
                    }
                    cursor += MemoryLayout<UInt64>.size
                }

                var mountStatus: UInt32 = 0
                if (returned.dirattr & UInt32(ATTR_DIR_MOUNTSTATUS)) != 0 {
                    if let v = readUnaligned(raw, offset: cursor, limit: recEnd, as: UInt32.self) {
                        mountStatus = v
                    }
                    cursor += MemoryLayout<UInt32>.size
                }

                var linkCount: UInt32 = 1
                if (returned.fileattr & UInt32(ATTR_FILE_LINKCOUNT)) != 0 {
                    if let v = readUnaligned(raw, offset: cursor, limit: recEnd, as: UInt32.self) {
                        linkCount = v
                    }
                    cursor += MemoryLayout<UInt32>.size
                }

                var hasAllocSize = false
                var allocSize: Int64 = 0
                if (returned.fileattr & UInt32(ATTR_FILE_ALLOCSIZE)) != 0 {
                    if let v = readUnaligned(raw, offset: cursor, limit: recEnd, as: off_t.self) {
                        hasAllocSize = true
                        allocSize = Int64(v)
                    }
                    cursor += MemoryLayout<off_t>.size
                }

                var hasDataLen = false
                var dataLen: Int64 = 0
                if (returned.fileattr & UInt32(ATTR_FILE_DATALENGTH)) != 0 {
                    if let v = readUnaligned(raw, offset: cursor, limit: recEnd, as: off_t.self) {
                        hasDataLen = true
                        dataLen = Int64(v)
                    }
                }

                offset = recEnd

                guard attrErr == 0,
                      dev == rootDev,
                      (mountStatus & UInt32(DIR_MNTSTATUS_MNTPOINT)) == 0,
                      !MangoScanPolicy.isDataless(flags: flags) else {
                    continue
                }

                if objType == vnodeTypeRegularFile {
                    let bytes = resolveSparseSafeBytes(
                        hasAllocSize: hasAllocSize,
                        allocSize: allocSize,
                        hasDataLen: hasDataLen,
                        dataLen: dataLen
                    )

                    let shouldCount: Bool
                    if linkCount > 1, objId != 0, let deduper = hardlinkDeduper {
                        shouldCount = deduper(HardlinkKey(dev: dev, objId: objId))
                    } else {
                        shouldCount = true
                    }

                    if shouldCount {
                        result.directBytes = saturatingAdd(result.directBytes, bytes)
                        result.directFiles += 1
                    }

                    let logicalSize = hasDataLen ? max(0, dataLen) : bytes
                    if shouldCount && (bytes >= largeThreshold || logicalSize >= dupThreshold) {
                        let nameStart = nameRefOffset + Int(nameRef.attr_dataoffset)
                        let nameMaxLen = Int(nameRef.attr_length)
                        if nameStart >= 0 && nameMaxLen > 0 && nameStart + nameMaxLen <= recEnd {
                            let nameStr = String(cString: raw.advanced(by: nameStart).assumingMemoryBound(to: CChar.self))
                            if !nameStr.isEmpty {
                                let modEpoch = Double(modTs.tv_sec) + Double(modTs.tv_nsec) / 1_000_000_000.0
                                if bytes >= largeThreshold {
                                    result.largeFiles.append(StoredFileEntry(
                                        name: nameStr,
                                        bytes: bytes,
                                        modifiedEpoch: modEpoch,
                                        inode: objId
                                    ))
                                }
                                if logicalSize >= dupThreshold {
                                    result.dupCandidates.append(StoredFileEntry(
                                        name: nameStr,
                                        bytes: logicalSize,
                                        modifiedEpoch: modEpoch,
                                        inode: objId
                                    ))
                                }
                            }
                        }
                    }
                } else if objType == vnodeTypeDirectory {
                    let nameStart = nameRefOffset + Int(nameRef.attr_dataoffset)
                    let nameMaxLen = Int(nameRef.attr_length)
                    guard nameStart >= 0, nameMaxLen > 0, nameStart + nameMaxLen <= recEnd else { continue }
                    let nameStr = String(cString: raw.advanced(by: nameStart).assumingMemoryBound(to: CChar.self))
                    guard !nameStr.isEmpty else { continue }
                    let childPath = joinPath(dirPath, nameStr)
                    if config.excludesTemporaryDirectory(childPath, root: scanRoot)
                        || shouldSkipDirectory(path: childPath, scanRoot: scanRoot, purpose: config.purpose) {
                        continue
                    }
                    result.subdirs.append(SubdirRef(
                        name: nameStr,
                        path: childPath,
                        mtimeSec: Int64(modTs.tv_sec)
                    ))
                }
            }
        }
        return result
    }

    private struct DirectRegularFile {
        let name: String
        let path: String
        let bytes: Int64
    }

    private static func readDirectRegularFiles(atPath dirPath: String, expectedDev: Int32) -> [DirectRegularFile] {
        let fd = open(dirPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        let bufSize = 64 * 1024
        let buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 8)
        defer { buf.deallocate() }
        let raw = UnsafeRawPointer(buf)

        var al = attrlist()
        al.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        al.commonattr = UInt32(ATTR_CMN_RETURNED_ATTRS)
            | attrCmnError
            | UInt32(ATTR_CMN_NAME)
            | UInt32(ATTR_CMN_DEVID)
            | UInt32(ATTR_CMN_OBJTYPE)
            | UInt32(ATTR_CMN_FLAGS)
        al.fileattr = UInt32(ATTR_FILE_ALLOCSIZE) | UInt32(ATTR_FILE_DATALENGTH)

        var out: [DirectRegularFile] = []
        while true {
            var list = al
            let count = getattrlistbulk(fd, &list, buf, bufSize, 0)
            if count <= 0 { break }
            var offset = 0
            for _ in 0..<Int(count) {
                guard let recLenU32 = readUnaligned(raw, offset: offset, limit: bufSize, as: UInt32.self) else { break }
                let recLen = Int(recLenU32)
                let recEnd = offset + recLen
                guard recLen > 0, recEnd <= bufSize else { break }

                var cursor = offset + MemoryLayout<UInt32>.size
                guard let returned = readUnaligned(raw, offset: cursor, limit: recEnd, as: attribute_set_t.self) else {
                    offset = recEnd
                    continue
                }
                cursor += MemoryLayout<attribute_set_t>.size

                var attrErr: UInt32 = 0
                if (returned.commonattr & attrCmnError) != 0 {
                    attrErr = readUnaligned(raw, offset: cursor, limit: recEnd, as: UInt32.self) ?? 0
                    cursor += MemoryLayout<UInt32>.size
                }
                guard (returned.commonattr & UInt32(ATTR_CMN_NAME)) != 0,
                      let nameRef = readUnaligned(raw, offset: cursor, limit: recEnd, as: attrreference_t.self) else {
                    offset = recEnd
                    continue
                }
                let nameRefOffset = cursor
                cursor += MemoryLayout<attrreference_t>.size

                var dev: Int32 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_DEVID)) != 0 {
                    dev = readUnaligned(raw, offset: cursor, limit: recEnd, as: dev_t.self) ?? 0
                    cursor += MemoryLayout<dev_t>.size
                }
                var objType: UInt32 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_OBJTYPE)) != 0 {
                    objType = readUnaligned(raw, offset: cursor, limit: recEnd, as: UInt32.self) ?? 0
                    cursor += MemoryLayout<UInt32>.size
                }
                var flags: UInt32 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_FLAGS)) != 0 {
                    flags = readUnaligned(raw, offset: cursor, limit: recEnd, as: UInt32.self) ?? 0
                    cursor += MemoryLayout<UInt32>.size
                }
                var hasAlloc = false
                var allocSize: Int64 = 0
                if (returned.fileattr & UInt32(ATTR_FILE_ALLOCSIZE)) != 0 {
                    if let v = readUnaligned(raw, offset: cursor, limit: recEnd, as: off_t.self) {
                        hasAlloc = true
                        allocSize = Int64(v)
                    }
                    cursor += MemoryLayout<off_t>.size
                }
                var hasData = false
                var dataLen: Int64 = 0
                if (returned.fileattr & UInt32(ATTR_FILE_DATALENGTH)) != 0 {
                    if let v = readUnaligned(raw, offset: cursor, limit: recEnd, as: off_t.self) {
                        hasData = true
                        dataLen = Int64(v)
                    }
                }
                offset = recEnd

                guard attrErr == 0,
                      dev == expectedDev,
                      objType == vnodeTypeRegularFile,
                      !MangoScanPolicy.isDataless(flags: flags) else { continue }

                let bytes = resolveSparseSafeBytes(
                    hasAllocSize: hasAlloc,
                    allocSize: allocSize,
                    hasDataLen: hasData,
                    dataLen: dataLen
                )
                let nameStart = nameRefOffset + Int(nameRef.attr_dataoffset)
                let nameMaxLen = Int(nameRef.attr_length)
                guard nameStart >= 0, nameMaxLen > 0, nameStart + nameMaxLen <= recEnd else { continue }
                let nameStr = String(cString: raw.advanced(by: nameStart).assumingMemoryBound(to: CChar.self))
                if !nameStr.isEmpty {
                    out.append(DirectRegularFile(name: nameStr, path: joinPath(dirPath, nameStr), bytes: bytes))
                }
            }
        }
        return out
    }

    // MARK: - Parallel Full-Index Builder

    public func coveringRolledUpLeafPath(forPath rawPath: String) -> String? {
        findRolledUpLeafCovering(Self.canonicalizePath(rawPath))?.path
    }

    /// Newly created trees have no indexed descendants yet. Reconcile their
    /// first missing component once, even for out-of-order child events.
    func recursiveTarget(forCanonicalPath path: String) -> String? {
        guard let components = relativeComponents(forCanonicalPath: path), !nodes.isEmpty else { return nil }
        var parent: DirId = 0
        var target = rootPath
        for name in components {
            if nodes[Int(parent)].isRolledUpLeaf { return target }
            target = Self.joinPath(target, name)
            guard let child = findChild(of: parent, named: name) else {
                // A stale event or symlink does not establish a new tree.
                var info = stat()
                guard lstat(target, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
                      info.st_dev == rootDev else { return nil }
                return target
            }
            parent = child
        }
        return nodes[Int(parent)].isRolledUpLeaf ? target : nil
    }

    private func findRolledUpLeafCovering(_ canonical: String) -> (id: DirId, path: String)? {
        guard !nodes.isEmpty, let comps = relativeComponents(forCanonicalPath: canonical) else { return nil }
        var cur: DirId = 0
        var path = rootPath
        if nodes[0].isRolledUpLeaf {
            return (0, rootPath)
        }
        for comp in comps {
            guard let next = findChild(of: cur, named: comp) else { return nil }
            path = Self.joinPath(path, comp)
            if nodes[Int(next)].isRolledUpLeaf {
                return (next, path)
            }
            cur = next
        }
        return nil
    }

    private func depthOf(_ dirId: DirId) -> Int {
        var depth = 0
        var cur = dirId
        while cur != Self.noNode && cur != 0 && Int(cur) < nodes.count {
            depth += 1
            cur = nodes[Int(cur)].parent
        }
        return depth
    }

    private struct RolledUpSubtreeResult {
        var totalBytes: Int64 = 0
        var totalFiles: Int64 = 0
        var innerDirCount: Int64 = 0
        var restrictedCount: Int32 = 0
        var rootRestricted: Bool = false
        var largeFiles: [StoredFileEntry] = []
        var dupCandidates: [StoredFileEntry] = []
        var sampleRestrictedPaths: [String] = []
    }

    /// Zero-lock iterative DFS scanner for deep/ephemeral/package subtrees.
    /// Counts 100% of files, bytes, hardlinks, restricted folders, large files, and duplicate
    /// candidates (storing relative paths from `rootDirPath` in side-index entries) without
    /// creating individual `DirNode`s or acquiring `stateLock`.
    private static func scanRolledUpSubtree(
        rootDirPath: String,
        scanRoot: String,
        rootDev: Int32,
        config: VolumeIndexConfig,
        buffer: UnsafeMutableRawPointer,
        bufferSize: Int,
        hardlinkDeduper: (@Sendable (HardlinkKey) -> Bool)? = nil,
        isCancelled: @Sendable () -> Bool = { Task.isCancelled },
        didVisit: (SingleDirScanResult) -> Void = { _ in }
    ) -> RolledUpSubtreeResult {
        var out = RolledUpSubtreeResult()
        var stack: [(String, String)] = [(rootDirPath, "")]
        stack.reserveCapacity(64)

        while let (curPath, relPrefix) = stack.popLast() {
            if isCancelled() { break }
            let scan = scanSingleDirectory(
                dirPath: curPath,
                scanRoot: scanRoot,
                rootDev: rootDev,
                config: config,
                buffer: buffer,
                bufferSize: bufferSize,
                hardlinkDeduper: hardlinkDeduper,
                isCancelled: isCancelled
            )
            didVisit(scan)
            out.totalBytes = saturatingAdd(out.totalBytes, scan.directBytes)
            out.totalFiles += scan.directFiles
            if scan.isRestricted {
                out.restrictedCount += 1
                if relPrefix.isEmpty {
                    out.rootRestricted = true
                }
                if out.sampleRestrictedPaths.count < 8 {
                    out.sampleRestrictedPaths.append(curPath)
                }
                continue
            }

            if !scan.largeFiles.isEmpty {
                for entry in scan.largeFiles {
                    let relName = relPrefix.isEmpty ? entry.name : "\(relPrefix)/\(entry.name)"
                    out.largeFiles.append(StoredFileEntry(
                        name: relName,
                        bytes: entry.bytes,
                        modifiedEpoch: entry.modifiedEpoch,
                        inode: entry.inode
                    ))
                }
            }
            if !scan.dupCandidates.isEmpty {
                for entry in scan.dupCandidates {
                    let relName = relPrefix.isEmpty ? entry.name : "\(relPrefix)/\(entry.name)"
                    out.dupCandidates.append(StoredFileEntry(
                        name: relName,
                        bytes: entry.bytes,
                        modifiedEpoch: entry.modifiedEpoch,
                        inode: entry.inode
                    ))
                }
            }
            if !scan.subdirs.isEmpty {
                out.innerDirCount += Int64(scan.subdirs.count)
                for sub in scan.subdirs {
                    let childRel = relPrefix.isEmpty ? sub.name : "\(relPrefix)/\(sub.name)"
                    stack.append((sub.path, childRel))
                }
            }
        }
        return out
    }

    private static func isRolledUpLeafName(_ name: String) -> Bool {
        rolledUpLeafNames.contains(name) || isPackageName(name)
    }

    private static func lastPathSegment(_ path: String) -> String {
        guard let idx = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: idx)...])
    }

    private final class ParallelIndexBuilder: @unchecked Sendable {
        struct BuildOutput {
            let nodes: [DirNode]
            let namePool: [UInt8]
            let largeFilesByDir: [DirId: [StoredFileEntry]]
            let dupCandidatesByDir: [DirId: [StoredFileEntry]]
            let sampleRestrictedPaths: [String]
        }

        private final class WorkQueue: @unchecked Sendable {
            private let cond = NSCondition()
            private var stack: [(DirId, String, Int)] = []
            private var active = 0
            private var stopped = false

            func pushMany(_ items: [(DirId, String, Int)]) {
                guard !items.isEmpty else { return }
                cond.lock()
                if !stopped {
                    stack.append(contentsOf: items)
                    cond.broadcast()
                }
                cond.unlock()
            }

            func pop() -> (DirId, String, Int)? {
                cond.lock()
                defer { cond.unlock() }
                while true {
                    if stopped { return nil }
                    if let item = stack.popLast() {
                        active += 1
                        return item
                    }
                    if active == 0 {
                        stopped = true
                        cond.broadcast()
                        return nil
                    }
                    cond.wait()
                }
            }

            func done() {
                cond.lock()
                active -= 1
                if stack.isEmpty && active == 0 {
                    stopped = true
                    cond.broadcast()
                }
                cond.unlock()
            }

            func stop() {
                cond.lock()
                stopped = true
                stack.removeAll()
                cond.broadcast()
                cond.unlock()
            }
        }

        private let rootPath: String
        private let rootDev: Int32
        private let config: VolumeIndexConfig
        private let maxConcurrency: Int
        private let startTime: CFAbsoluteTime
        private let isCancelled: @Sendable () -> Bool
        private let onProgress: (@Sendable (VolumeIndexBuildProgress) -> Void)?

        private let stateLock = NSLock()
        private let hardlinkLock = NSLock()
        private var seenHardlinks: Set<HardlinkKey> = []

        private var nodes: [DirNode]
        private var namePool: [UInt8] = []
        private var largeFilesByDir: [DirId: [StoredFileEntry]] = [:]
        private var dupCandidatesByDir: [DirId: [StoredFileEntry]] = [:]
        private var sampleRestrictedPaths: [String] = []
        private var scannedDirs: Int64 = 0
        private var scannedFiles: Int64 = 0
        private var scannedBytes: Int64 = 0
        private var restrictedDirs: Int32 = 0
        private var lastProgressEmit: CFAbsoluteTime = 0

        init(
            rootPath: String,
            rootDev: Int32,
            rootMtimeSec: Int64,
            config: VolumeIndexConfig,
            maxConcurrency: Int,
            startTime: CFAbsoluteTime,
            isCancelled: @escaping @Sendable () -> Bool,
            onProgress: (@Sendable (VolumeIndexBuildProgress) -> Void)?
        ) {
            self.rootPath = rootPath
            self.rootDev = rootDev
            self.config = config
            self.maxConcurrency = maxConcurrency
            self.startTime = startTime
            self.isCancelled = isCancelled
            self.onProgress = onProgress
            self.nodes = [
                DirNode(
                    parent: VolumeDiskIndex.noNode,
                    firstChild: VolumeDiskIndex.noNode,
                    nextSibling: VolumeDiskIndex.noNode,
                    nameOffset: 0,
                    nameLength: 0,
                    flags: 0,
                    directRestricted: 0,
                    subtreeRestricted: 0,
                    directBytes: 0,
                    subtreeBytes: 0,
                    directFiles: 0,
                    subtreeFiles: 0,
                    subtreeDirs: 0,
                    mtimeSec: rootMtimeSec
                )
            ]
        }

        private func progress(at now: CFAbsoluteTime) -> VolumeIndexBuildProgress {
            VolumeIndexBuildProgress(
                dirsScanned: scannedDirs, filesScanned: scannedFiles,
                bytesScanned: scannedBytes, restrictedDirs: restrictedDirs,
                elapsedSeconds: now - startTime
            )
        }

        func run() -> BuildOutput? {
            let queue = WorkQueue()
            queue.pushMany([(0, rootPath, 0)])

            let workers = VolumeDiskIndex.recommendedWorkerCount(requested: maxConcurrency)
            let group = DispatchGroup()

            let deduper: @Sendable (HardlinkKey) -> Bool = { [weak self] key in
                guard let self else { return true }
                self.hardlinkLock.lock()
                defer { self.hardlinkLock.unlock() }
                if self.seenHardlinks.count >= VolumeDiskIndex.maxHardlinkEntries {
                    return !self.seenHardlinks.contains(key)
                }
                return self.seenHardlinks.insert(key).inserted
            }

            for _ in 0..<workers {
                group.enter()
                DispatchQueue.global(qos: config.repairPriority == .low ? .background : .utility).async { [weak self] in
                    defer { group.leave() }
                    guard let self else { return }
                    let buf = UnsafeMutableRawPointer.allocate(byteCount: VolumeDiskIndex.bufferByteSize, alignment: 8)
                    defer { buf.deallocate() }

                    var localDirs: Int64 = 0
                    var localFiles: Int64 = 0
                    var localBytes: Int64 = 0
                    var localRestricted: Int32 = 0

                    // Count each completed visit once, including inside a summarized tree.
                    func flushVisits() {
                        guard localDirs > 0 else { return }
                        let update: VolumeIndexBuildProgress? = self.stateLock.withLock {
                            self.scannedDirs += localDirs
                            self.scannedFiles += localFiles
                            self.scannedBytes = VolumeDiskIndex.saturatingAdd(self.scannedBytes, localBytes)
                            self.restrictedDirs += localRestricted
                            let now = CFAbsoluteTimeGetCurrent()
                            guard self.onProgress != nil, now - self.lastProgressEmit >= 0.25 else { return nil }
                            self.lastProgressEmit = now
                            return self.progress(at: now)
                        }
                        localDirs = 0
                        localFiles = 0
                        localBytes = 0
                        localRestricted = 0
                        if let update { self.onProgress?(update) }
                    }

                    func recordVisit(_ scan: SingleDirScanResult) {
                        localDirs += 1
                        localFiles += scan.directFiles
                        localBytes = VolumeDiskIndex.saturatingAdd(localBytes, scan.directBytes)
                        if scan.isRestricted { localRestricted += 1 }
                        if localDirs >= 128 { flushVisits() }
                    }

                    while let (dirId, dirPath, depth) = queue.pop() {
                        if self.isCancelled() {
                            queue.stop()
                            queue.done()
                            break
                        }

                        // Rolled-up leaf directory (deep ephemeral/package trees): scan 100% of files
                        // in a tight zero-lock local DFS without allocating child DirNodes.
                        if dirId != 0 && (depth >= self.config.maxArenaDepth || VolumeDiskIndex.isRolledUpLeafName(VolumeDiskIndex.lastPathSegment(dirPath))) {
                            let rolled = VolumeDiskIndex.scanRolledUpSubtree(
                                rootDirPath: dirPath,
                                scanRoot: self.rootPath,
                                rootDev: self.rootDev,
                                config: self.config,
                                buffer: buf,
                                bufferSize: VolumeDiskIndex.bufferByteSize,
                                hardlinkDeduper: deduper,
                                isCancelled: self.isCancelled,
                                didVisit: recordVisit
                            )

                            self.stateLock.lock()
                            self.nodes[Int(dirId)].isRolledUpLeaf = true
                            self.nodes[Int(dirId)].isRestricted = rolled.rootRestricted
                            self.nodes[Int(dirId)].directBytes = rolled.totalBytes
                            self.nodes[Int(dirId)].directFiles = rolled.totalFiles
                            self.nodes[Int(dirId)].directRestricted = rolled.restrictedCount
                            self.nodes[Int(dirId)].subtreeDirs = rolled.innerDirCount
                            if !rolled.largeFiles.isEmpty {
                                self.largeFilesByDir[dirId] = rolled.largeFiles
                            }
                            if !rolled.dupCandidates.isEmpty {
                                self.dupCandidatesByDir[dirId] = rolled.dupCandidates
                            }
                            for rPath in rolled.sampleRestrictedPaths where self.sampleRestrictedPaths.count < VolumeDiskIndex.maxSampleRestrictedPaths {
                                self.sampleRestrictedPaths.append(rPath)
                            }
                            self.stateLock.unlock()

                            queue.done()
                            continue
                        }

                        let scan = VolumeDiskIndex.scanSingleDirectory(
                            dirPath: dirPath,
                            scanRoot: self.rootPath,
                            rootDev: self.rootDev,
                            config: self.config,
                            buffer: buf,
                            bufferSize: VolumeDiskIndex.bufferByteSize,
                            hardlinkDeduper: deduper,
                            isCancelled: self.isCancelled
                        )

                        recordVisit(scan)
                        var newTasks: [(DirId, String, Int)] = []

                        self.stateLock.lock()
                        self.nodes[Int(dirId)].directBytes = scan.directBytes
                        self.nodes[Int(dirId)].directFiles = scan.directFiles
                        self.nodes[Int(dirId)].directRestricted = scan.directRestricted
                        self.nodes[Int(dirId)].isRestricted = scan.isRestricted

                        if scan.isRestricted && self.sampleRestrictedPaths.count < VolumeDiskIndex.maxSampleRestrictedPaths {
                            self.sampleRestrictedPaths.append(dirPath)
                        }
                        if !scan.largeFiles.isEmpty {
                            self.largeFilesByDir[dirId] = scan.largeFiles
                        }
                        if !scan.dupCandidates.isEmpty {
                            self.dupCandidatesByDir[dirId] = scan.dupCandidates
                        }

                        if !scan.isRestricted && !scan.subdirs.isEmpty {
                            newTasks.reserveCapacity(scan.subdirs.count)
                            let childDepth = depth + 1
                            for sub in scan.subdirs {
                                let childId = DirId(self.nodes.count)
                                let utf8 = Array(sub.name.utf8)
                                let clampedLen = min(utf8.count, Int(UInt16.max))
                                let offset = UInt32(self.namePool.count)
                                self.namePool.append(contentsOf: utf8.prefix(clampedLen))

                                let firstSib = self.nodes[Int(dirId)].firstChild
                                var flags: UInt8 = 0
                                if VolumeDiskIndex.isPackageName(sub.name) {
                                    flags |= VolumeDiskIndex.flagPackage
                                }
                                if childDepth >= self.config.maxArenaDepth || VolumeDiskIndex.isRolledUpLeafName(sub.name) {
                                    flags |= VolumeDiskIndex.flagRolledUpLeaf
                                }
                                self.nodes.append(DirNode(
                                    parent: dirId,
                                    firstChild: VolumeDiskIndex.noNode,
                                    nextSibling: firstSib,
                                    nameOffset: offset,
                                    nameLength: UInt16(clampedLen),
                                    flags: flags,
                                    directRestricted: 0,
                                    subtreeRestricted: 0,
                                    directBytes: 0,
                                    subtreeBytes: 0,
                                    directFiles: 0,
                                    subtreeFiles: 0,
                                    subtreeDirs: 0,
                                    mtimeSec: sub.mtimeSec
                                ))
                                self.nodes[Int(dirId)].firstChild = childId
                                newTasks.append((childId, sub.path, childDepth))
                            }
                        }

                        self.stateLock.unlock()
                        if dirId == 0 { flushVisits() }
                        if !newTasks.isEmpty {
                            queue.pushMany(newTasks)
                        }
                        queue.done()
                    }

                    flushVisits()
                }
            }

            group.wait()
            seenHardlinks.removeAll(keepingCapacity: false)
            if isCancelled() { return nil }
            onProgress?(progress(at: CFAbsoluteTimeGetCurrent()))

            // Parents are always allocated before children, so reverse order gives exact bottom-up rollups in O(N).
            for id in stride(from: nodes.count - 1, through: 0, by: -1) {
                var sBytes = nodes[id].directBytes
                var sFiles = nodes[id].directFiles
                var sDirs: Int64 = nodes[id].isRolledUpLeaf ? nodes[id].subtreeDirs : 0
                var sRestricted = nodes[id].directRestricted

                var cid = nodes[id].firstChild
                while cid != VolumeDiskIndex.noNode && Int(cid) < nodes.count {
                    let child = nodes[Int(cid)]
                    if !child.isRemoved {
                        sBytes = VolumeDiskIndex.saturatingAdd(sBytes, child.subtreeBytes)
                        sFiles += child.subtreeFiles
                        sDirs += child.subtreeDirs + 1
                        sRestricted += child.subtreeRestricted
                    }
                    cid = child.nextSibling
                }
                nodes[id].subtreeBytes = sBytes
                nodes[id].subtreeFiles = sFiles
                nodes[id].subtreeDirs = sDirs
                nodes[id].subtreeRestricted = sRestricted
            }

            return BuildOutput(
                nodes: nodes,
                namePool: namePool,
                largeFilesByDir: largeFilesByDir,
                dupCandidatesByDir: dupCandidatesByDir,
                sampleRestrictedPaths: sampleRestrictedPaths
            )
        }
    }

    // MARK: - Pure Helpers

    private static func readUnaligned<T>(_ base: UnsafeRawPointer, offset: Int, limit: Int, as type: T.Type) -> T? {
        let size = MemoryLayout<T>.size
        guard offset >= 0, offset + size <= limit else { return nil }
        return base.advanced(by: offset).loadUnaligned(as: T.self)
    }

    private static func resolveSparseSafeBytes(
        hasAllocSize: Bool,
        allocSize: Int64,
        hasDataLen: Bool,
        dataLen: Int64
    ) -> Int64 {
        let safeAlloc = hasAllocSize ? max(0, allocSize) : 0
        let safeData = hasDataLen ? max(0, dataLen) : 0
        if hasAllocSize && safeAlloc >= 0 {
            // Guard against APFS clone/preallocation anomalies where allocSize vastly exceeds logical size.
            if hasDataLen && safeData > 0 && safeAlloc > safeData + (safeData / 10) + 65_536 {
                return safeData
            }
            return safeAlloc
        }
        return safeData
    }

    private static func saturatingAdd(_ a: Int64, _ b: Int64) -> Int64 {
        let (sum, overflow) = a.addingReportingOverflow(b)
        if overflow {
            return b >= 0 ? Int64.max : 0
        }
        return sum
    }

    private static func shouldSkipDirectory(path: String, scanRoot: String, purpose: MangoScanPurpose) -> Bool {
        if scanRoot == "/" && excludedRootSubtrees.contains(path) {
            return true
        }
        return MangoScanPolicy.shouldSkip(path: path, scanRoot: scanRoot, purpose: purpose)
    }

    private static func isPackageName(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else { return false }
        let ext = name[name.index(after: dot)...].lowercased()
        return packageExtensions.contains(ext)
    }

    private static func joinPath(_ parent: String, _ name: String) -> String {
        if parent == "/" { return "/" + name }
        return parent + "/" + name
    }

    private static func hasHiddenComponent(_ path: String, relativeTo root: String) -> Bool {
        let rel: Substring
        if root == "/" {
            rel = path.dropFirst()
        } else if path.hasPrefix(root + "/") {
            rel = path.dropFirst(root.count + 1)
        } else {
            rel = Substring(path)
        }
        return rel.split(separator: "/").contains { $0.hasPrefix(".") }
    }

    fileprivate static func fnv1a64<S: Sequence>(_ bytes: S) -> UInt64 where S.Element == UInt8 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in bytes {
            hash ^= UInt64(b)
            hash &*= 0x0000_0100_0000_01b3
        }
        return hash
    }
}

// MARK: - Little-Endian Binary Writer / Reader

private struct ByteWriter {
    var buffer: [UInt8] = []

    init(estimatedCapacity: Int) {
        buffer.reserveCapacity(estimatedCapacity)
    }

    mutating func appendBytes(_ bytes: [UInt8]) {
        buffer.append(contentsOf: bytes)
    }

    mutating func writeUInt8(_ value: UInt8) {
        buffer.append(value)
    }

    mutating func writeUInt16(_ value: UInt16) {
        let le = value.littleEndian
        buffer.append(UInt8(truncatingIfNeeded: le))
        buffer.append(UInt8(truncatingIfNeeded: le >> 8))
    }

    mutating func writeUInt32(_ value: UInt32) {
        let le = value.littleEndian
        for shift in stride(from: 0, through: 24, by: 8) {
            buffer.append(UInt8(truncatingIfNeeded: le >> shift))
        }
    }

    mutating func writeInt32(_ value: Int32) {
        writeUInt32(UInt32(bitPattern: value))
    }

    mutating func writeUInt64(_ value: UInt64) {
        let le = value.littleEndian
        for shift in stride(from: 0, through: 56, by: 8) {
            buffer.append(UInt8(truncatingIfNeeded: le >> shift))
        }
    }

    mutating func writeInt64(_ value: Int64) {
        writeUInt64(UInt64(bitPattern: value))
    }

    mutating func writeDouble(_ value: Double) {
        writeUInt64(value.bitPattern)
    }

    mutating func writeString(_ value: String) {
        let utf8 = Array(value.utf8)
        writeUInt32(UInt32(utf8.count))
        buffer.append(contentsOf: utf8)
    }
}

private struct ByteReader {
    let bytes: [UInt8]
    let end: Int
    var cursor: Int = 0

    mutating func readUInt8() -> UInt8? {
        guard cursor + 1 <= end else { return nil }
        let v = bytes[cursor]
        cursor += 1
        return v
    }

    mutating func readUInt16() -> UInt16? {
        guard cursor + 2 <= end else { return nil }
        let v = UInt16(bytes[cursor]) | (UInt16(bytes[cursor + 1]) << 8)
        cursor += 2
        return v
    }

    mutating func readUInt32() -> UInt32? {
        guard cursor + 4 <= end else { return nil }
        let v = UInt32(bytes[cursor])
            | (UInt32(bytes[cursor + 1]) << 8)
            | (UInt32(bytes[cursor + 2]) << 16)
            | (UInt32(bytes[cursor + 3]) << 24)
        cursor += 4
        return v
    }

    mutating func readInt32() -> Int32? {
        readUInt32().map { Int32(bitPattern: $0) }
    }

    mutating func readUInt64() -> UInt64? {
        guard cursor + 8 <= end else { return nil }
        let v = Self.readUInt64(from: bytes, at: cursor)
        cursor += 8
        return v
    }

    mutating func readInt64() -> Int64? {
        readUInt64().map { Int64(bitPattern: $0) }
    }

    mutating func readDouble() -> Double? {
        readUInt64().map { Double(bitPattern: $0) }
    }

    mutating func readBytes(count: Int) -> [UInt8]? {
        guard count >= 0, cursor + count <= end else { return nil }
        let slice = Array(bytes[cursor..<(cursor + count)])
        cursor += count
        return slice
    }

    mutating func readString() -> String? {
        guard let len = readUInt32(), len <= 65_536, let data = readBytes(count: Int(len)) else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func readUInt64(from bytes: [UInt8], at start: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<8 {
            v |= UInt64(bytes[start + i]) << (i * 8)
        }
        return v
    }
}
