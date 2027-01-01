import Foundation

struct AppRemovalRequest: Equatable, Sendable {
    let app: InstalledAppRecord
    let generation: Int
    let preview: Bool

    var paths: [String] { app.footprints.map(\.path) }

    func prepare() async -> AppRemoval? {
        guard !Task.isCancelled else { return nil }
        let result = await Task.detached(priority: .userInitiated) { () -> AppRemoval? in
            var identities: [String: FileIdentity] = [:]
            for item in app.footprints {
                guard identities[item.path] == nil, !item.path.split(separator: "/").contains(".."),
                      let identity = FileIdentity.read(path: item.path), identity.inode == item.scanInode else { return nil }
                identities[item.path] = identity
            }
            guard identities[app.path]?.isDirectory == true else { return nil }
            return AppRemoval(request: self, identities: identities)
        }.value
        return Task.isCancelled ? nil : result
    }
}

struct AppRemoval: Sendable {
    let request: AppRemovalRequest
    let identities: [String: FileIdentity]
}
