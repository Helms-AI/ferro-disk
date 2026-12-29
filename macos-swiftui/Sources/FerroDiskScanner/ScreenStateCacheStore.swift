import Foundation

/// Typed cache key for persisting a single screen's non-real-time state.
public struct ScreenCacheKey<Payload: Codable & Sendable>: Sendable, Hashable {
    public let screenId: String
    public let schemaVersion: Int

    public init(screenId: String, schemaVersion: Int = 1) {
        self.screenId = screenId
        self.schemaVersion = schemaVersion
    }
}

/// On-disk envelope wrapping a cached screen payload with versioning and timestamp metadata.
public struct CachedScreenEntry<Payload: Codable & Sendable>: Codable, Sendable {
    public let schemaVersion: Int
    public let screenId: String
    public let cachedAt: Date
    public let scopeKey: String?
    public let payload: Payload

    public init(
        schemaVersion: Int,
        screenId: String,
        cachedAt: Date,
        scopeKey: String?,
        payload: Payload
    ) {
        self.schemaVersion = schemaVersion
        self.screenId = screenId
        self.cachedAt = cachedAt
        self.scopeKey = scopeKey
        self.payload = payload
    }
}

/// Shared, atomic, per-screen JSON state cache store.
/// Each screen writes to its own `<screenId>.json` file under the cache directory so
/// saves are O(1), isolated, and corrupt-file tolerant.
public actor ScreenStateCacheStore {
    public static let shared = ScreenStateCacheStore()

    public let directoryURL: URL

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.directoryURL = appSupport
                .appendingPathComponent("FerroDisk", isDirectory: true)
                .appendingPathComponent("screen-cache", isDirectory: true)
        }
    }

    public func load<P: Codable & Sendable>(_ key: ScreenCacheKey<P>) -> CachedScreenEntry<P>? {
        let url = fileURL(for: key.screenId)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let entry = try? decoder.decode(CachedScreenEntry<P>.self, from: data),
              entry.schemaVersion == key.schemaVersion,
              entry.screenId == key.screenId else {
            return nil
        }
        return entry
    }

    @discardableResult
    public func save<P: Codable & Sendable>(
        _ key: ScreenCacheKey<P>,
        payload: P,
        scopeKey: String? = nil,
        at date: Date = Date()
    ) -> CachedScreenEntry<P> {
        let entry = CachedScreenEntry(
            schemaVersion: key.schemaVersion,
            screenId: key.screenId,
            cachedAt: date,
            scopeKey: scopeKey,
            payload: payload
        )
        let fm = FileManager.default
        let url = fileURL(for: key.screenId)
        try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(entry) {
            try? data.write(to: url, options: .atomic)
        }
        return entry
    }

    public func remove<P: Codable & Sendable>(_ key: ScreenCacheKey<P>) {
        let url = fileURL(for: key.screenId)
        try? FileManager.default.removeItem(at: url)
    }

    public func clearAll() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files where file.pathExtension == "json" {
            try? fm.removeItem(at: file)
        }
    }

    private func fileURL(for screenId: String) -> URL {
        let sanitized = screenId.map { char -> Character in
            if char.isASCII && (char.isLetter || char.isNumber || char == "_" || char == "-") {
                return char
            }
            return "_"
        }
        return directoryURL.appendingPathComponent("\(String(sanitized)).json")
    }
}

/// Session-scoped stale-while-revalidate refresh tracker.
/// Ensures cached screens refresh automatically on first visit and after cooldown expires,
/// without hammering full-drive scanners during rapid tab switching.
public struct ScreenRefreshPolicy: Sendable {
    private var lastLiveRefreshAt: [String: Date] = [:]

    public init() {}

    public func shouldAutoRefresh(
        screenId: String,
        now: Date = Date(),
        cooldownSeconds: TimeInterval
    ) -> Bool {
        guard let last = lastLiveRefreshAt[screenId] else {
            return true
        }
        return now.timeIntervalSince(last) >= cooldownSeconds
    }

    public mutating func markRefreshed(screenId: String, at now: Date = Date()) {
        lastLiveRefreshAt[screenId] = now
    }

    public mutating func reset(screenId: String) {
        lastLiveRefreshAt.removeValue(forKey: screenId)
    }
}
