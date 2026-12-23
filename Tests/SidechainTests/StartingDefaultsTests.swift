import XCTest
@testable import SidechainOutput
@testable import SidechainTempo
@testable import SidechainCore
@testable import SidechainEngine

/// What a fresh install starts with in this fork: the laser alone and not confirmed, the Open DMX
/// cable with the output off, and "Listen" as the beat source. Saved files keep what they say.
final class StartingDefaultsTests: XCTestCase {
    /// The library the app runs with: the built-in profiles plus the bundled `Profiles/`.
    private let library: ProfileLibrary = {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Profiles", isDirectory: true)
        return ProfileLibrary(extra: ProfileLibrary.loadProfiles(in: directory).profiles)
    }()

    private var directory: URL!
    private var store: ConfigStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("sidechain-starting-\(UUID().uuidString)")
        store = ConfigStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func keys(_ value: some Encodable) throws -> Set<String> {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        return Set(try XCTUnwrap(object as? [String: Any]).keys)
    }

    private func preferences(_ json: String) throws -> Preferences {
        try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
    }

    // MARK: Rig

    func testTheStartingRigIsTheLaserAloneAndNotConfirmed() throws {
        let rig = try XCTUnwrap(RigAutoSetup.startingRig(library: library))
        XCTAssertEqual(rig.fixtures.map(\.profileID), [LaserRig.profileID])
        XCTAssertEqual(rig.fixtures.map(\.address), [1])
        XCTAssertEqual(rig.fixtures.map(\.group), [LaserRig.group])
        XCTAssertEqual(rig.layout?.groups.map(\.id), [LaserRig.group])
        XCTAssertEqual(rig.layout?.isClassic, false)
        XCTAssertEqual(rig.validate(library: library), [])
        XCTAssertNil(rig.confirmedFingerprint)
        XCTAssertFalse(rig.isConfirmed(library: library), "a laser is confirmed by its owner, never by the app")
    }

    func testThereIsNoStartingRigWithoutTheLaserProfile() {
        XCTAssertNil(RigAutoSetup.startingRig(library: ProfileLibrary()), "the profile ships in Profiles/, not in the built-in list")
    }

    func testFirstLaunchSavesTheLaserRigUnconfirmed() throws {
        XCTAssertFalse(store.hasSavedPatch)
        let launch = store.launchPatch(library: library)
        XCTAssertEqual(launch.errors, [])
        XCTAssertFalse(launch.unsaved)
        XCTAssertEqual(launch.patch.fixtures.map(\.profileID), [LaserRig.profileID])
        XCTAssertFalse(launch.patch.isConfirmed(library: library))
        XCTAssertTrue(store.hasSavedPatch)
        XCTAssertEqual(try store.loadPatch(), launch.patch, "patch.json holds what the app shows")
        XCTAssertNil(try store.loadPatch().confirmedFingerprint)
    }

    func testTheSecondLaunchLoadsTheSameRigAndStillDoesNotConfirmIt() throws {
        let first = store.launchPatch(library: library)
        let written = try Data(contentsOf: store.patchURL)
        let second = store.launchPatch(library: library)
        XCTAssertEqual(second.patch, first.patch)
        XCTAssertEqual(second.errors, [])
        XCTAssertFalse(second.unsaved)
        XCTAssertFalse(second.patch.isConfirmed(library: library))
        XCTAssertEqual(try Data(contentsOf: store.patchURL), written, "nothing is rewritten")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("patch.before-full-rig.json").path))
    }

    func testTheOwnersConfirmationOfTheStartingRigIsKept() throws {
        var patch = store.launchPatch(library: library).patch
        patch.setConfirmed(true, library: library)
        try store.savePatch(patch)
        let next = store.launchPatch(library: library)
        XCTAssertEqual(next.patch, patch)
        XCTAssertTrue(next.patch.isConfirmed(library: library))
    }

    func testFirstLaunchWithoutTheLaserProfileStartsEmptyAndSavesNothing() {
        let launch = store.launchPatch(library: ProfileLibrary())
        XCTAssertEqual(launch.patch, .empty)
        XCTAssertEqual(launch.errors, [])
        XCTAssertFalse(launch.unsaved, "nothing to confirm or save")
        XCTAssertFalse(store.hasSavedPatch, "the next launch with the profile still gets the starting rig")
    }

    func testAStartingRigThatCannotBeSavedIsShownUnsavedAndReported() throws {
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("sidechain-blocker-\(UUID().uuidString)")
        try Data("not a directory".utf8).write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }
        let launch = ConfigStore(directory: blocker).launchPatch(library: library)
        XCTAssertEqual(launch.patch.fixtures.map(\.profileID), [LaserRig.profileID])
        XCTAssertFalse(launch.patch.isConfirmed(library: library))
        XCTAssertTrue(launch.unsaved)
        XCTAssertEqual(launch.errors.count, 1)
        XCTAssertEqual(launch.errors.first?.hasPrefix("Automatic rig: "), true)
    }

    /// Deleting every light is a saved choice, not a first launch.
    func testASavedEmptyPatchStaysEmpty() throws {
        try store.savePatch(.empty)
        let launch = store.launchPatch(library: library)
        XCTAssertEqual(launch.patch, .empty)
        XCTAssertEqual(launch.errors, [])
        XCTAssertFalse(launch.unsaved)
        XCTAssertEqual(try store.loadPatch(), .empty)
    }

    func testASavedRigIsLoadedAsItIs() throws {
        var saved = VarytecRig.referenceRig()
        saved.setConfirmed(true, library: library)
        try store.savePatch(saved)
        let launch = store.launchPatch(library: library)
        XCTAssertEqual(launch.patch, saved)
        XCTAssertTrue(launch.patch.isConfirmed(library: library))
        XCTAssertEqual(launch.errors, [])

        var laser = LaserRig.laserOnlyPatch()
        laser.fixtures[0].address = 101
        try store.savePatch(laser)
        XCTAssertEqual(store.launchPatch(library: library).patch, laser, "a saved single light other than the bench lamp is kept")
    }

    func testTheEarlierLaserAndRopeRigIsRedrawnOnceAndStaysConfirmed() throws {
        var saved = RopeRig.laserAndRopePatch()
        saved.fixtures[0].offset = StagePoint(x: -0.46, y: -1.19)
        saved.layout?.groups[0].scale = 0.5
        saved.setConfirmed(true, library: library)
        try store.savePatch(saved)

        var today = RopeRig.laserAndRopePatch()
        for index in today.fixtures.indices { today.fixtures[index].id = saved.fixtures[index].id }
        today.setConfirmed(true, library: library)

        let launch = store.launchPatch(library: library)
        XCTAssertEqual(launch.patch, today, "the laser is drawn inside the arch, nothing else changed")
        XCTAssertTrue(launch.patch.isConfirmed(library: library))
        XCTAssertEqual(launch.errors, [])
        XCTAssertEqual(try store.loadPatch(), today, "the file was updated")
        XCTAssertEqual(store.launchPatch(library: library).patch, today, "and the next launch finds it as it is")
    }

    /// Unchanged from before: only the original single-lamp bench patch is upgraded, once, with a backup.
    func testTheSavedBenchPatchIsStillUpgradedWithABackup() throws {
        let bench = VarytecRig.tri180Test()
        try store.savePatch(bench)
        let launch = store.launchPatch(library: library)
        XCTAssertEqual(launch.errors, [])
        XCTAssertEqual(launch.patch.fixtures.map(\.address), [8, 24, 16])
        XCTAssertEqual(launch.patch.fixtures[0].id, bench.fixtures[0].id)
        XCTAssertTrue(launch.patch.isConfirmed(library: library))
        XCTAssertEqual(try store.loadPatch(), launch.patch)
        let backup = directory.appendingPathComponent("patch.before-full-rig.json")
        XCTAssertEqual(try JSONDecoder().decode(Patch.self, from: Data(contentsOf: backup)), bench)
    }

    func testAnUnreadablePatchStartsEmptyIsReportedAndIsNotOverwritten() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let damaged = Data("{\"fixtures\": [ this is not JSON".utf8)
        try damaged.write(to: store.patchURL)
        let launch = store.launchPatch(library: library)
        XCTAssertEqual(launch.patch, .empty)
        XCTAssertFalse(launch.unsaved)
        XCTAssertEqual(launch.errors.count, 1)
        XCTAssertEqual(launch.errors.first?.hasPrefix("Could not read patch.json: "), true)
        XCTAssertEqual(try Data(contentsOf: store.patchURL), damaged, "the starting rig never replaces a file that is there")
    }

    /// The stage shows the laser at once; the wire stays silent until the owner confirmed the rig.
    func testTheStartingRigIsDrawnButNothingIsSentUntilItIsConfirmed() throws {
        let output = FakeOutput()
        let clock = ManualClock()
        let engine = LightEngine(
            tempo: LocalTempoClock(bpm: 120, now: { clock.now }), output: output,
            library: library, clock: { clock.now }, runsTimer: false)
        engine.start()
        defer { engine.shutdown() }
        var patch = store.launchPatch(library: library).patch
        engine.setPatch(patch)
        engine.setOutputRequested(true)
        var state = EngineSnapshot()
        engine.onSnapshot = { state = $0 }
        defer { engine.onSnapshot = nil }
        for _ in 0..<5 {
            clock.now += 1.0 / 30
            engine.stepForTesting()
        }
        XCTAssertEqual(state.fixtures.count, 1)
        XCTAssertEqual(state.fixtures.first?.appearance?.kind, .laser)
        XCTAssertEqual(state.fixtures.first?.channels.count, 34)
        XCTAssertFalse(state.isDemo)
        XCTAssertEqual(state.readiness, .notConfirmed)
        XCTAssertFalse(state.armed)
        XCTAssertTrue(output.frames.isEmpty)

        patch.setConfirmed(true, library: library)
        engine.setPatch(patch)
        engine.stepForTesting()
        XCTAssertNotEqual(state.readiness, .notConfirmed, "the owner's tick is what lifts the block")
    }

    // MARK: Preferences

    func testFreshPreferencesListenAndUseTheOpenDMXCableWithTheOutputOff() {
        let fresh = Preferences()
        XCTAssertEqual(fresh.beatSource, .audio)
        XCTAssertEqual(fresh.output.driverID, OpenDMXDriver.driverID)
        XCTAssertEqual(OutputSettings().driverID, "opendmx")
        XCTAssertEqual(fresh.output.openDMX, OpenDMXDriver.Configuration(), "first cable found, lowest universe of the patch")
        XCTAssertFalse(fresh.outputEnabled, "the output never starts by itself")
        XCTAssertFalse(fresh.blackout)
        XCTAssertFalse(fresh.autoScenes)
        XCTAssertTrue(fresh.streamDeckEnabled)
        XCTAssertEqual(fresh.master, 0.25)
        XCTAssertNil(fresh.audioDeviceUID, "Listen follows the system output")
    }

    /// An id nobody knows still gets the cable: there is nothing else to build.
    func testAnUnknownDriverFallsBackToTheCable() {
        XCTAssertEqual(OutputDriverRegistry.defaultDriverID, OpenDMXDriver.driverID)
        let registry = Preferences().output.registry
        XCTAssertTrue(registry.make(id: "laserlink") is OpenDMXDriver)
        XCTAssertTrue(registry.make(id: Preferences().output.driverID) is OpenDMXDriver)
    }

    func testAMissingPreferencesFileLoadsTheStartingDefaults() {
        var issue: String?
        let loaded = store.loadPreferences(issue: &issue)
        XCTAssertNil(issue)
        XCTAssertEqual(loaded, Preferences())
        XCTAssertEqual(loaded.beatSource, .audio)
        XCTAssertEqual(loaded.output.driverID, OpenDMXDriver.driverID)
        XCTAssertFalse(loaded.outputEnabled)
    }

    func testASavedBeatSourceIsKept() throws {
        for source in BeatSource.allCases {
            let p = try preferences(#"{"beatSource":"\#(source.rawValue)"}"#)
            XCTAssertEqual(p.beatSource, source)
            XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p)).beatSource, source)
        }
        // preferences.json of an install that followed Ableton Link only and sent Art-Net.
        let old = #"""
            {"scene":"pulse","master":0.4,"energy":0.7,"subdivision":"one","startStopSync":false,"beatSource":"link",
             "preferredNodeIdentity":"00:50:c2:11:22:33","manualIP":"192.168.0.10",
             "xdjDeck":0,"outputEnabled":true,"blackout":false,"output":{"driverID":"artnet","sacn":{},"dmxUSBPro":{}}}
            """#
        let p = try preferences(old)
        XCTAssertEqual(p.beatSource, .link)
        XCTAssertEqual(p.output.driverID, OpenDMXDriver.driverID, "Art-Net is gone: the file loads as the cable")
        XCTAssertFalse(p.outputEnabled, "and the lights, switched on for Art-Net, stay off until turned on for the cable")
        let again = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(again, p)
        XCTAssertEqual(again.beatSource, .link, "a choice other than the starting one is still written")
        XCTAssertEqual(again.output.driverID, OpenDMXDriver.driverID)
        let always: Set<String> = [
            "scene", "master", "energy", "subdivision", "startStopSync", "beatSource", "outputEnabled", "blackout", "output",
        ]
        XCTAssertEqual(
            try keys(p), always,
            "untouched preferences gain no keys; `xdjDeck` (Pro DJ Link) and the Art-Net node and address are not written back")
        XCTAssertEqual(try keys(p.output), ["driverID"], "`sacn` and `dmxUSBPro` (the removed drivers) are not written back")
    }

    func testFreshPreferencesStartLowButSavedValuesSurvive() throws {
        XCTAssertEqual(Preferences().master, 0.25)
        let saved = try preferences(#"{"master":0.1,"scene":"aurora"}"#)
        XCTAssertEqual(saved.master, 0.1, accuracy: 1e-9)
        XCTAssertEqual(saved.beatSource, Preferences().beatSource, "a value the file does not have is the default")
        XCTAssertEqual(saved.beatSource, .audio)
    }

    func testAMissingOrUnknownBeatSourceIsTheStartingOne() throws {
        XCTAssertEqual(try preferences(#"{"master":0.4}"#).beatSource, .audio)
        XCTAssertEqual(try preferences(#"{"beatSource":"something-new"}"#).beatSource, .audio)
        XCTAssertEqual(try preferences(#"{"beatSource":7}"#).beatSource, .audio)
    }

    func testTheSavedCableKeepsTheLightsAsTheyWere() throws {
        let p = try preferences(#"{"outputEnabled":true,"output":{"driverID":"opendmx","openDMX":{"devicePath":"/dev/cu.usbserial-A"}}}"#)
        XCTAssertEqual(p.output.driverID, OpenDMXDriver.driverID)
        XCTAssertEqual(p.output.openDMX.devicePath, "/dev/cu.usbserial-A")
        XCTAssertTrue(p.outputEnabled, "nothing changed for a file that already named the cable")
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data), p)
        let output = try XCTUnwrap((JSONSerialization.jsonObject(with: data) as? [String: Any])?["output"] as? [String: Any])
        XCTAssertEqual(output["driverID"] as? String, "opendmx", "the driver is always written")
    }

    /// A file from before output drivers could be chosen has no `output` key: it gets the cable,
    /// like a file that never existed.
    func testPreferencesWithoutAnOutputChoiceGetTheStartingDriver() throws {
        XCTAssertEqual(try preferences(#"{"master":0.4,"outputEnabled":true}"#).output, OutputSettings())
        XCTAssertEqual(try preferences(#"{"output":{"sacn":{"priority":120}}}"#).output.driverID, OpenDMXDriver.driverID)
        XCTAssertEqual(try preferences(#"{"output":"nonsense"}"#).output.driverID, OpenDMXDriver.driverID)
    }

    /// Fresh preferences are written with the keys they always had, except `xdjDeck`, which went
    /// with the Pro DJ Link source: the new defaults add none, and an older build reads the same
    /// file (a missing `xdjDeck` was always its default).
    func testFreshPreferencesAreWrittenWithTheSameKeysAsBefore() throws {
        let always: Set<String> = [
            "scene", "master", "energy", "subdivision", "startStopSync", "beatSource", "outputEnabled", "blackout", "output",
        ]
        XCTAssertEqual(try keys(Preferences()), always)
        XCTAssertEqual(try keys(OutputSettings()), ["driverID"], "the cable's own settings are still the defaults")
        let data = try JSONEncoder().encode(Preferences())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["beatSource"] as? String, "audio")
        XCTAssertEqual((object["output"] as? [String: Any])?["driverID"] as? String, "opendmx")
        XCTAssertEqual(object["outputEnabled"] as? Bool, false)
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data), Preferences())
    }

    func testFreshPreferencesSurviveTheStore() throws {
        try store.savePreferences(Preferences())
        XCTAssertEqual(store.loadPreferences(), Preferences())
        var chosen = Preferences()
        chosen.beatSource = .link
        chosen.output.openDMX.devicePath = "/dev/cu.usbserial-A"
        try store.savePreferences(chosen)
        let loaded = store.loadPreferences()
        XCTAssertEqual(loaded.beatSource, .link)
        XCTAssertEqual(loaded.output.openDMX.devicePath, "/dev/cu.usbserial-A")
    }
}
