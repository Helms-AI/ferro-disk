import Foundation

/// Where this build keeps its data, settings and services. A preview has its own, so it never touches the normal app's.
public struct AppFolders: Sendable, Equatable {
    public static let current = AppFolders(
        dataFolder: BuildIdentity.dataFolder, command: BuildIdentity.command,
        bundleID: BuildIdentity.bundleID, isPreview: BuildIdentity.isPreview)

    let dataFolder: String
    let command: String
    let bundleID: String
    public let isPreview: Bool

    public func support(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(dataFolder, isDirectory: true)
    }

    public func settings(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent(isPreview ? command : "ferrodisk", isDirectory: true)
    }

    /// The plist of a background service inside the app.
    public func service(_ name: String) -> String { "\(bundleID).\(name).plist" }

    /// macOS limits a socket path to 103 bytes. A long folder uses the user's own temporary folder instead.
    public static func socket(_ name: String, in folder: URL) -> URL {
        let direct = folder.appendingPathComponent(name)
        guard direct.path.utf8.count >= 104 else { return direct }
        let digest = direct.path.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        return URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ferrodisk-\(String(digest, radix: 16)).sock")
    }
}
