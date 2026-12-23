import SidechainEngine
import XCTest

/// Saved files moved from the folder of an earlier name of the app (`Application Support/RAYS`, and
/// `Application Support/Light System` before that) to `Application Support/Sidechain`. Nothing may be
/// lost on the way, and an older build must still find them.
final class ConfigDirectoryMigrationTests: XCTestCase {
    private var base: URL!
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        base = fileManager.temporaryDirectory.appendingPathComponent("sidechain-migration-\(UUID().uuidString)")
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: base)
    }

    private var current: URL { base.appendingPathComponent("Sidechain", isDirectory: true) }
    private var legacy: URL { base.appendingPathComponent("Light System", isDirectory: true) }
    private var rays: URL { base.appendingPathComponent("RAYS", isDirectory: true) }

    func testFreshMachineUsesTheNewFolderWithoutCreatingAnything() {
        XCTAssertEqual(ConfigStore.resolveDirectory(in: base).standardizedFileURL, current.standardizedFileURL)
        XCTAssertFalse(fileManager.fileExists(atPath: current.path))
        XCTAssertFalse(fileManager.fileExists(atPath: legacy.path))
    }

    func testLegacyFolderIsMovedWithItsFilesAndLinkedBack() throws {
        try fileManager.createDirectory(at: legacy.appendingPathComponent("Profiles"), withIntermediateDirectories: true)
        let patch = Data("{\"fixtures\":[]}".utf8)
        try patch.write(to: legacy.appendingPathComponent("patch.json"))
        try Data("{}".utf8).write(to: legacy.appendingPathComponent("Profiles/mine.json"))

        let resolved = ConfigStore.resolveDirectory(in: base)

        XCTAssertEqual(resolved.standardizedFileURL, current.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: current.appendingPathComponent("patch.json")), patch)
        XCTAssertTrue(fileManager.fileExists(atPath: current.appendingPathComponent("Profiles/mine.json").path))
        // The old path still leads to the same files, for an older build of the app.
        XCTAssertEqual(try fileManager.destinationOfSymbolicLink(atPath: legacy.path), "Sidechain")
        XCTAssertEqual(try Data(contentsOf: legacy.appendingPathComponent("patch.json")), patch)
    }

    func testExistingNewFolderWinsAndLegacyFolderIsLeftAlone() throws {
        try fileManager.createDirectory(at: current, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: legacy.appendingPathComponent("patch.json"))

        XCTAssertEqual(ConfigStore.resolveDirectory(in: base).standardizedFileURL, current.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: legacy.appendingPathComponent("patch.json")), Data("old".utf8))
        XCTAssertNil(try? fileManager.destinationOfSymbolicLink(atPath: legacy.path))
    }

    func testSecondLaunchAfterMigrationIsANoOp() throws {
        try fileManager.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: legacy.appendingPathComponent("midi.json"))
        _ = ConfigStore.resolveDirectory(in: base)

        XCTAssertEqual(ConfigStore.resolveDirectory(in: base).standardizedFileURL, current.standardizedFileURL)
        XCTAssertTrue(fileManager.fileExists(atPath: current.appendingPathComponent("midi.json").path))
    }

    func testStoreReadsMigratedFiles() throws {
        try fileManager.createDirectory(at: legacy, withIntermediateDirectories: true)
        var prefs = Preferences()
        prefs.master = 0.4
        try ConfigStore(directory: legacy).savePreferences(prefs)

        let store = ConfigStore(directory: ConfigStore.resolveDirectory(in: base))
        XCTAssertEqual(store.loadPreferences().master, 0.4)
    }

    /// The owner's case: the files are in `RAYS`, the name before this one.
    func testTheFolderOfTheLastNameIsMovedAndLinkedBack() throws {
        XCTAssertEqual(ConfigStore.directoryName, "Sidechain")
        XCTAssertEqual(ConfigStore.legacyDirectoryNames, ["RAYS", "Light System"])
        try fileManager.createDirectory(at: rays.appendingPathComponent("Profiles"), withIntermediateDirectories: true)
        var prefs = Preferences()
        prefs.master = 0.4
        try ConfigStore(directory: rays).savePreferences(prefs)
        try Data("{}".utf8).write(to: rays.appendingPathComponent("laser.json"))

        let resolved = ConfigStore.resolveDirectory(in: base)

        XCTAssertEqual(resolved.standardizedFileURL, current.standardizedFileURL)
        XCTAssertEqual(ConfigStore(directory: resolved).loadPreferences().master, 0.4)
        XCTAssertTrue(fileManager.fileExists(atPath: current.appendingPathComponent("laser.json").path))
        XCTAssertTrue(fileManager.fileExists(atPath: current.appendingPathComponent("Profiles").path))
        XCTAssertEqual(try fileManager.destinationOfSymbolicLink(atPath: rays.path), "Sidechain")
        XCTAssertEqual(ConfigStore(directory: rays).loadPreferences().master, 0.4, "a build under the old name finds the same files")
        let again = ConfigStore.resolveDirectory(in: base)
        XCTAssertEqual(again.standardizedFileURL, current.standardizedFileURL, "the next launch moves nothing")
    }

    /// A Mac that went through both renames: `Light System` is the link the first move left, to `RAYS`.
    func testALinkOfAnEarlierMoveStillLeadsToTheFiles() throws {
        try fileManager.createDirectory(at: rays, withIntermediateDirectories: true)
        try Data("patch".utf8).write(to: rays.appendingPathComponent("patch.json"))
        try fileManager.createSymbolicLink(atPath: legacy.path, withDestinationPath: "RAYS")

        XCTAssertEqual(ConfigStore.resolveDirectory(in: base).standardizedFileURL, current.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: current.appendingPathComponent("patch.json")), Data("patch".utf8))
        XCTAssertEqual(try fileManager.destinationOfSymbolicLink(atPath: rays.path), "Sidechain")
        XCTAssertEqual(try fileManager.destinationOfSymbolicLink(atPath: legacy.path), "RAYS", "left as it was")
        XCTAssertEqual(try Data(contentsOf: legacy.appendingPathComponent("patch.json")), Data("patch".utf8))
    }

    /// Both old folders hold files (an old build was run again after the first rename): the later
    /// name's files are the ones kept in use, and the older folder is left where it is.
    func testTheLatestNameWinsWhenBothOldFoldersHoldFiles() throws {
        try fileManager.createDirectory(at: rays, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("newer".utf8).write(to: rays.appendingPathComponent("patch.json"))
        try Data("older".utf8).write(to: legacy.appendingPathComponent("patch.json"))

        XCTAssertEqual(ConfigStore.resolveDirectory(in: base).standardizedFileURL, current.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: current.appendingPathComponent("patch.json")), Data("newer".utf8))
        XCTAssertEqual(try Data(contentsOf: legacy.appendingPathComponent("patch.json")), Data("older".utf8))
        XCTAssertNil(try? fileManager.destinationOfSymbolicLink(atPath: legacy.path))
    }
}
