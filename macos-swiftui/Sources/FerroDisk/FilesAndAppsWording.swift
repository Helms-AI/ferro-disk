import Foundation

/// The sentence above the list of installed apps.
struct AppsHeadline: Equatable, Sendable {
    let text: String

    init(apps: [InstalledAppRecord], sort: String, size: String) {
        let noun = apps.count == 1 ? "app" : "apps"
        let condition = sort == "unused90" ? " not used for 90 days" : ""
        text = "\(apps.count) \(noun)\(condition), \(size)"
    }
}

/// The chosen row of a list. Nothing is chosen until a person chooses it.
enum ListStep {
    static func next(in ids: [String], from current: String?, by delta: Int) -> String? {
        guard let first = ids.first else { return nil }
        guard let index = current.flatMap({ ids.firstIndex(of: $0) }) else { return first }
        return ids[max(0, min(ids.count - 1, index + delta))]
    }

    static func chosen<Row>(_ id: String?, in rows: [Row], id key: KeyPath<Row, String>) -> Row? {
        id.flatMap { id in rows.first { $0[keyPath: key] == id } }
    }
}

/// Words for duplicate files that fit one copy and many.
enum DuplicateWording {
    static func copies(_ count: Int) -> String { count == 1 ? "1 copy" : "\(count) copies" }

    static func moveTitle(copies count: Int, preview: Bool) -> String {
        preview ? "Preview moving \(copies(count))" : "Move \(copies(count)) to Trash"
    }

    static func headline(groups: Int, size: String) -> String {
        groups == 1 ? "1 file has copies. They take \(size) extra." : "\(groups) files have copies. They take \(size) extra."
    }
}

/// The folders from the home folder, or from the top of the disk, to one folder.
struct FolderTrail: Equatable, Sendable {
    struct Step: Identifiable, Equatable, Sendable {
        let label: String
        let path: String
        var id: String { path }
    }

    let steps: [Step]

    init(path: String, home: String) {
        let full = URL(fileURLWithPath: path).standardizedFileURL.path
        let start = full == home || full.hasPrefix(home + "/") ? Step(label: "Home", path: home) : Step(label: "/", path: "/")
        var running = start.path == "/" ? "" : start.path
        steps = [start] + full.dropFirst(start.path.count).split(separator: "/").map { part in
            running += "/\(part)"
            return Step(label: String(part), path: running)
        }
    }
}

extension InstalledAppRecord {
    var lastUsedSentence: String {
        guard let lastUsed else { return "macOS has no record of its last use." }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "Last used \(formatter.localizedString(for: lastUsed, relativeTo: Date()))"
    }

    func isRunning(among bundles: [URL]) -> Bool {
        let own = URL(fileURLWithPath: path).standardizedFileURL.path
        return bundles.contains { $0.standardizedFileURL.path == own }
    }
}
