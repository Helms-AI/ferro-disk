import Darwin
import FerroDiskScanner
import Foundation

/// One atomic JSON array containing the groups, an ordered index, and its fixed-width byte length.
/// Opening the archive reads only the index. A reader keeps its file descriptor across replacements
/// so a pending selection cannot accidentally resolve against a different scan.
actor DuplicateArchive {
    private struct Row: Codable {
        let id: String
        let name: String
        let eachBytes: Int64
        let count: Int
        let length: Int

        func addWaste(to total: inout Int64) -> Bool {
            guard count >= 2, eachBytes >= 0, eachBytes <= (Int64.max - total) / Int64(count - 1) else { return false }
            total += eachBytes * Int64(count - 1)
            return true
        }

        var summary: DuplicateCluster {
            DuplicateCluster(id: id, name: name, eachBytes: eachBytes, copies: [], savedCopyCount: count)
        }
    }

    private struct Index: Codable {
        let version: Int
        let scope: FileScanScope
        let cachedAt: Date
        let progressText: String
        let rows: [Row]
    }

    private struct Snapshot {
        let file: FileHandle
        let ranges: [String: Range<Int>]
    }

    private static let filename = "files_duplicates_v2.json"
    private static let trailerBytes = 24
    private static let maxIndexBytes = 64 * 1024 * 1024
    private static let maxGroupBytes = 256 * 1024 * 1024
    private let store: ScreenStateCacheStore
    private var snapshot: Snapshot?

    init(store: ScreenStateCacheStore) {
        self.store = store
    }

    func save(_ payload: DuplicatesCachePayload, scope: FileScanScope, at date: Date) async {
        guard payload.rootPath == scope.root, payload.minKB == scope.threshold else { return }
        let directory = await store.directoryURL
        let destination = directory.appendingPathComponent(Self.filename)
        let temporary = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            guard manager.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return }
            defer { try? manager.removeItem(at: temporary) }
            let file = try FileHandle(forWritingTo: temporary)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            var buffer = Data("[".utf8)
            var total: Int64 = 0
            var rows: [Row] = []
            rows.reserveCapacity(payload.clusters.count)
            var ids = Set<String>()
            for group in payload.clusters {
                guard !Task.isCancelled, ids.insert(group.id).inserted, Self.isComplete(group) else { return }
                let data = try encoder.encode(group)
                guard data.count <= Self.maxGroupBytes else { return }
                let row = Row(id: group.id, name: group.name, eachBytes: group.eachBytes,
                              count: group.copies.count, length: data.count)
                guard row.addWaste(to: &total) else { return }
                rows.append(row)
                buffer.append(data)
                buffer.append(0x2C) // comma
                if buffer.count >= 256 * 1024 {
                    try file.write(contentsOf: buffer)
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            if !buffer.isEmpty { try file.write(contentsOf: buffer) }
            let index = Index(version: 2, scope: scope, cachedAt: date, progressText: payload.progressText, rows: rows)
            let bytes = try encoder.encode(index)
            guard bytes.count <= Self.maxIndexBytes else { return }
            try file.write(contentsOf: bytes)
            try file.write(contentsOf: Data(String(format: ",\"%020llu\"]", UInt64(bytes.count)).utf8))
            try file.close()
            guard !Task.isCancelled else { return }
            // A failed rename leaves the previously committed archive intact.
            guard rename(temporary.path, destination.path) == 0 else { return }
        } catch {
            // This cache is opportunistic. Never replace a completed scan with a partial write.
        }
    }

    func load(scope: FileScanScope) async -> CachedScreenEntry<DuplicatesCachePayload>? {
        let url = await store.directoryURL.appendingPathComponent(Self.filename)
        snapshot = nil
        guard !Task.isCancelled, let file = try? FileHandle(forReadingFrom: url),
              let size = try? file.seekToEnd(), let end = Int(exactly: size), end > Self.trailerBytes,
              let trailer = Self.read(file, offset: end - Self.trailerBytes, count: Self.trailerBytes),
              trailer.starts(with: ",\"".utf8), trailer.suffix(2).elementsEqual("\"]".utf8),
              let length = Int(String(decoding: trailer.dropFirst(2).dropLast(2), as: UTF8.self)),
              length > 0, length <= Self.maxIndexBytes, length < end - Self.trailerBytes else { return nil }
        let indexStart = end - Self.trailerBytes - length
        guard Self.read(file, offset: 0, count: 1) == Data("[".utf8),
              let bytes = Self.read(file, offset: indexStart, count: length),
              let index = try? JSONDecoder().decode(Index.self, from: bytes),
              index.version == 2, index.scope == scope else { return nil }

        var ranges: [String: Range<Int>] = [:]
        ranges.reserveCapacity(index.rows.count)
        var offset = 1
        var total: Int64 = 0
        for row in index.rows {
            guard !row.id.isEmpty, ranges[row.id] == nil, row.length > 0, row.length <= Self.maxGroupBytes,
                  row.count <= row.length, row.length < indexStart - offset, row.addWaste(to: &total)
            else { return nil }
            ranges[row.id] = offset..<(offset + row.length)
            offset += row.length + 1 // separator
        }
        guard offset == indexStart, !Task.isCancelled else { return nil }
        snapshot = Snapshot(file: file, ranges: ranges)
        let payload = DuplicatesCachePayload(rootPath: scope.root, minKB: scope.threshold,
                                             clusters: index.rows.map(\.summary), progressText: index.progressText)
        return CachedScreenEntry(schemaVersion: 2, screenId: "files_duplicates", cachedAt: index.cachedAt,
                                 scopeKey: scope.root, payload: payload)
    }

    func detail(for group: DuplicateCluster) -> DuplicateCluster? {
        guard !Task.isCancelled, let snapshot, let range = snapshot.ranges[group.id],
              let bytes = Self.read(snapshot.file, offset: range.lowerBound, count: range.count),
              let full = try? JSONDecoder().decode(DuplicateCluster.self, from: bytes),
              full.id == group.id, full.name == group.name, full.eachBytes == group.eachBytes,
              full.copies.count == group.copyCount, Self.isComplete(full) else { return nil }
        return full
    }

    private static func isComplete(_ group: DuplicateCluster) -> Bool {
        guard !group.id.isEmpty, group.eachBytes >= 0, group.copies.count >= 2, group.savedCopyCount == nil else { return false }
        var ids = Set<String>()
        return group.copies.allSatisfy {
            !$0.id.isEmpty && !$0.path.isEmpty && $0.bytes == group.eachBytes && ids.insert($0.id).inserted
        }
    }

    private static func read(_ file: FileHandle, offset: Int, count: Int) -> Data? {
        guard (try? file.seek(toOffset: UInt64(offset))) != nil,
              let bytes = try? file.read(upToCount: count), bytes.count == count else { return nil }
        return bytes
    }
}
