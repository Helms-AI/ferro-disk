import Foundation

/// Match normalized paths on component boundaries in both live and indexed scans.
public struct ScanExclusions: Sendable {
    private enum Rule: Sendable {
        case absolute(path: String, prefix: String)
        case relative(suffix: String, segment: String)

        func matches(_ path: String) -> Bool {
            switch self {
            case let .absolute(exact, prefix):
                return path == exact || path.hasPrefix(prefix)
            case let .relative(suffix, segment):
                return path.hasSuffix(suffix) || path.contains(segment)
            }
        }
    }

    private let rules: [Rule]

    public init(_ entries: [String], resolvingAliases: Bool = true) {
        rules = entries.compactMap { raw in
            let entry = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entry.isEmpty else { return nil }
            if entry.hasPrefix("/") || entry.hasPrefix("~") {
                let expanded = (entry as NSString).expandingTildeInPath
                let path = resolvingAliases
                    ? VolumeDiskIndex.canonicalizePath(expanded)
                    : URL(fileURLWithPath: expanded, isDirectory: false).standardizedFileURL.path
                return .absolute(path: path, prefix: path == "/" ? "/" : path + "/")
            }
            let suffix = "/" + entry.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return .relative(suffix: suffix, segment: suffix + "/")
        }
    }

    public var isEmpty: Bool { rules.isEmpty }

    public func contains(_ path: String) -> Bool {
        rules.contains { $0.matches(path) }
    }
}
