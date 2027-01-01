import CryptoKit
import Foundation

/// Tells two builds of the helper apart. The version alone is not enough, and
/// its launch settings count too, because macOS applies them only when it starts.
public enum IndexServiceBuild {
    /// `nil` when this app has no bundled helper.
    public static func identifier(inContents contents: URL = Bundle.main.bundleURL.appendingPathComponent("Contents")) -> String? {
        let helper = contents.appendingPathComponent("Resources/ferrodisk-indexer")
        let plist = contents.appendingPathComponent("Library/LaunchAgents/" + DiskIndexAccess.servicePlistName)
        guard let program = try? Data(contentsOf: helper, options: .mappedIfSafe),
              let settings = try? Data(contentsOf: plist) else { return nil }
        var hash = SHA256()
        hash.update(data: program)
        hash.update(data: settings)
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
