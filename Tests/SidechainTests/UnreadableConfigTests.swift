import SidechainEngine
import XCTest

/// A damaged `preferences.json` used to load as defaults and be overwritten by the next save,
/// losing the output settings without a word. It is now copied aside and reported.
final class UnreadableConfigTests: XCTestCase {
    private var directory: URL!
    private var store: ConfigStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("sidechain-unreadable-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = ConfigStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private let damaged = Data("{\"master\": [ this is not JSON".utf8)

    func testMissingFilesLoadDefaultsWithoutAnIssue() {
        var issue: String?
        XCTAssertEqual(store.loadPreferences(issue: &issue), Preferences())
        XCTAssertNil(issue)
        XCTAssertEqual(store.loadLaserSettings(issue: &issue), LaserSettings())
        XCTAssertNil(issue)
    }

    func testValidFilesLoadWithoutAnIssue() throws {
        var prefs = Preferences()
        prefs.master = 0.6
        try store.savePreferences(prefs)

        var issue: String?
        XCTAssertEqual(store.loadPreferences(issue: &issue), prefs)
        XCTAssertNil(issue)
        XCTAssertFalse(contents().contains { $0.contains(".unreadable") })
    }

    func testDamagedPreferencesAreKeptAsideAndReported() throws {
        try damaged.write(to: store.preferencesURL)
        var issue: String?
        XCTAssertEqual(store.loadPreferences(issue: &issue), Preferences())
        let message = try XCTUnwrap(issue)
        XCTAssertTrue(message.contains("preferences.json"))
        XCTAssertTrue(message.contains("preferences.unreadable.json"))
        let copy = directory.appendingPathComponent("preferences.unreadable.json")
        XCTAssertEqual(try Data(contentsOf: copy), damaged)

        // The next save replaces preferences.json, but the damaged original survives.
        try store.savePreferences(Preferences())
        XCTAssertEqual(try Data(contentsOf: copy), damaged)
    }

    func testAnEarlierCopyIsNeverOverwritten() throws {
        try damaged.write(to: store.preferencesURL)
        var issue: String?
        _ = store.loadPreferences(issue: &issue)
        let second = Data("second damage".utf8)
        try second.write(to: store.preferencesURL)
        _ = store.loadPreferences(issue: &issue)

        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("preferences.unreadable.json")), damaged)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("preferences.unreadable-1.json")), second)
        XCTAssertTrue(try XCTUnwrap(issue).contains("preferences.unreadable-1.json"))
    }

    func testPlainLoadersKeepTheirOldSignatureAndAlsoPreserve() throws {
        try damaged.write(to: store.preferencesURL)
        XCTAssertEqual(store.loadPreferences(), Preferences())
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("preferences.unreadable.json").path))
    }

    private func contents() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    }
}
