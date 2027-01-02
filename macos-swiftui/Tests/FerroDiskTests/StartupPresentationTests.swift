import XCTest
@testable import FerroDisk

final class StartupPresentationTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("startup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func item(_ keys: [String: Any], label: String = "com.example.helper", stage: String = "agent") throws -> StartupAgentCard {
        let file = folder.appendingPathComponent("\(label).plist")
        var plist = keys
        plist["Label"] = label
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: file)
        return LiveSystemEngine.startupItem(path: file.path, stage: stage, isProtected: stage == "protected")
    }

    func testEveryItemInAFolderIsListed() throws {
        for n in 0..<40 { _ = try item(["Program": "/bin/echo"], label: "com.example.n\(n)") }
        XCTAssertEqual(LiveSystemEngine.startupItems(in: folder.path, stage: "agent", isProtected: false).count, 40)
    }

    func testAnItemIsNamedAfterItsAppOrProgram() throws {
        XCTAssertEqual(try item(["Program": "/Applications/Shop Sync.app/Contents/MacOS/helper"]).title, "Shop Sync")
        XCTAssertEqual(try item(["ProgramArguments": ["/usr/bin/say", "hi"]]).title, "say")
        XCTAssertEqual(try item(["ProgramArguments": ["/bin/sh", "/usr/local/bin/backup.sh"]]).title, "backup.sh")
        XCTAssertEqual(try item(["ProgramArguments": ["/opt/node/bin/node", "/opt/shop/main.js"]]).title, "com.example.helper", "main.js says nothing")
        XCTAssertEqual(try item(["ProgramArguments": ["/bin/launchctl", "start", "x"]]).title, "com.example.helper")
        XCTAssertEqual(try item(["ProgramArguments": ["/bin/sh", "-c", "sleep 1"]]).title, "com.example.helper")
    }

    func testItSaysWhenAnItemStarts() throws {
        XCTAssertEqual(try item(["RunAtLoad": true]).moment, .login)
        XCTAssertEqual(try item(["RunAtLoad": true, "KeepAlive": true]).moment, .always)
        XCTAssertEqual(try item(["KeepAlive": ["SuccessfulExit": false]]).moment, .always)
        XCTAssertEqual(try item(["StartInterval": 600]).moment, .schedule)
        XCTAssertEqual(try item(["StartCalendarInterval": ["Hour": 3]]).moment, .schedule)
        XCTAssertEqual(try item(["MachServices": ["a": true]]).moment, .needed)
    }

    func testOnlyAProgramThatIsSurelyGoneIsReportedAsGone() throws {
        XCTAssertTrue(try item(["Program": folder.path + "/gone"]).programIsGone)
        XCTAssertTrue(try item(["ProgramArguments": ["/bin/sh", folder.path + "/gone.sh"]]).programIsGone)
        XCTAssertFalse(try item(["Program": "/bin/echo"]).programIsGone)
        XCTAssertFalse(try item(["Program": "helper"]).programIsGone, "launchd looks a short name up by itself")
        XCTAssertFalse(try item(["Program": "/Volumes/NoSuchDrive/tool"]).programIsGone, "the drive may be unplugged")
        XCTAssertFalse(try item(["Program": "/private/var/root/tool"]).programIsGone, "we can't look in there")
    }

    func testSystemItemsGetTheirStateFromTheSystem() throws {
        let daemon = try item(["Program": "/bin/echo", "KeepAlive": true], stage: "protected")
        let system = "services = {\n\t\t     321      - \tcom.example.helper\n\t\t       0      - \tcom.example.other\n\t}\n\tdisabled services = {\n\t\t\"com.example.off\" => disabled\n\t}"
        XCTAssertEqual(FerroAppModel.enrichStartupItems([daemon], running: "", disabled: "", system: system).first?.pid, 321)
        let same = "PID\tStatus\tLabel\n12\t0\tcom.example.helper"
        XCTAssertNil(FerroAppModel.enrichStartupItems([daemon], running: same, disabled: "", system: "").first?.pid,
                     "a program of yours with the same name is another one")
        let off = try item(["Program": "/bin/echo"], label: "com.example.off", stage: "protected")
        XCTAssertEqual(FerroAppModel.enrichStartupItems([off], running: "", disabled: "", system: system).first?.enabled, false)
    }

    func testTheListPutsLeftoversFirstAndNeverGuessesAState() throws {
        let gone = try item(["Program": folder.path + "/gone", "RunAtLoad": true], label: "a")
        let on = try item(["Program": "/bin/echo"], label: "b")
        let off = try item(["Program": "/bin/echo", "Disabled": true], label: "c")
        let run = FerroAppModel.enrichStartupItems(
            [try item(["Program": "/bin/echo"], label: "d")], running: "PID\tStatus\tLabel\n9\t0\td", disabled: "", system: "")
        let all = [off, on, gone] + run
        XCTAssertEqual(StartupGroup.make(all, stateIsKnown: true, matching: "").map(\.title), ["Program is gone", "Running now", "Not running", "Turned off"])
        XCTAssertEqual(StartupGroup.make(all, stateIsKnown: false, matching: "").map(\.title), ["Program is gone", "On", "Turned off"])
        XCTAssertEqual(StartupGroup.make(all, stateIsKnown: true, matching: "GONE").flatMap(\.items).map(\.id), [gone.id], "search reads the program too")
    }
}
