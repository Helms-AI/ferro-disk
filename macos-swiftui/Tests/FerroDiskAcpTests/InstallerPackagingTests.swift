import Foundation
import XCTest

/// Runs the installer script on a tiny stand-in app. No signing key, network or real app is used.
final class InstallerPackagingTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private var work = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: work) }

    private func run(_ tool: String, _ arguments: [String], in folder: URL? = nil) throws -> (code: Int32, text: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = folder ?? work
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func makeApp(version: String) throws -> URL {
        let app = work.appendingPathComponent("FerroDisk.app")
        let programs = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: "/usr/bin/true"), to: programs.appendingPathComponent("FerroDisk"))
        let info = [
            "CFBundleName": "FerroDisk", "CFBundleExecutable": "FerroDisk", "CFBundlePackageType": "APPL",
            "CFBundleIdentifier": "ai.helms.ferrodisk.test", "CFBundleShortVersionString": version,
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    private func package(_ app: URL, _ options: String...) throws -> (code: Int32, text: String) {
        let script = root.appendingPathComponent("scripts/package-dmg.sh").path
        return try run("/bin/sh", [script, "--app", app.path, "--out", work.appendingPathComponent("out").path] + options)
    }

    func testBuildsAVersionedImageWithAMatchingChecksum() throws {
        let result = try package(makeApp(version: "9.8.7"), "--unsigned")
        XCTAssertEqual(result.code, 0, result.text)
        let output = work.appendingPathComponent("out")
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: output.path).sorted(),
            ["FerroDisk-9.8.7-macos-arm64.dmg", "SHA256SUMS.txt"])
        let check = try run("/usr/bin/shasum", ["-a", "256", "-c", "SHA256SUMS.txt"], in: output)
        XCTAssertEqual(check.code, 0, check.text)
    }

    func testRefusesAnUnusableVersionAndKeepsAnExistingImage() throws {
        XCTAssertNotEqual(try package(makeApp(version: "9.8"), "--unsigned").code, 0)
        try FileManager.default.removeItem(at: work.appendingPathComponent("FerroDisk.app"))
        let app = try makeApp(version: "9.8.7")
        let image = work.appendingPathComponent("out/FerroDisk-9.8.7-macos-arm64.dmg")
        try FileManager.default.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: image)
        XCTAssertNotEqual(try package(app, "--unsigned").code, 0)
        XCTAssertEqual(try Data(contentsOf: image), Data("keep".utf8))
    }

    func testRefusesToSignAnAppThatIsNotReadyForDistribution() throws {
        let result = try package(makeApp(version: "9.8.7"))
        XCTAssertNotEqual(result.code, 0)
        XCTAssertTrue(result.text.contains("Developer ID"), result.text)
    }
}
