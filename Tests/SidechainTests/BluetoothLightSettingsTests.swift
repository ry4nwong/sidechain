import XCTest
@testable import SidechainOutput
@testable import SidechainCore
@testable import SidechainControl
@testable import SidechainEngine

/// The Bluetooth light in the saved files: its preference key, old files, and which light is mirrored.
final class BluetoothLightSettingsTests: XCTestCase {
    /// The library the app runs with: the built-in profiles plus the bundled `Profiles/`.
    private let library: ProfileLibrary = {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Profiles", isDirectory: true)
        return ProfileLibrary(extra: ProfileLibrary.loadProfiles(in: directory).profiles)
    }()

    private func keys(_ prefs: Preferences) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any])
    }

    private func decode(_ json: String) throws -> Preferences {
        try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
    }

    private let deviceID = "780EA089-E76A-43EA-D24B-C1C1D416A7D6"

    // MARK: Preferences

    func testTheBluetoothLightIsOffByDefaultWithNoDeviceAndNoLight() {
        let settings = BluetoothLightSettings()
        XCTAssertFalse(settings.enabled)
        XCTAssertNil(settings.deviceID)
        XCTAssertNil(settings.deviceName)
        XCTAssertNil(settings.fixtureID)
        XCTAssertEqual(Preferences().bluetoothLight, settings)
    }

    func testPreferencesFromBeforeTheBluetoothLightDecodeToDefaultsAndGainNoKeys() throws {
        // preferences.json as written by the build with Listen, its offset and "Energy boost".
        let old = #"""
            {"scene":"pulse","master":0.4,"energy":0.7,"subdivision":"one","startStopSync":false,"beatSource":"audio",
             "xdjDeck":0,"outputEnabled":true,"blackout":false,"audioDeviceUID":"BuiltInSpeakerDevice","audioChannel":1,
             "audioOffsetMs":-35,"audioEnergyAmount":0.75,
             "output":{"driverID":"artnet","sacn":{},"dmxUSBPro":{}}}
            """#
        let p = try decode(old)
        XCTAssertEqual(p.scene, .pulse)
        XCTAssertEqual(p.audioOffsetMs, -35)
        XCTAssertEqual(p.bluetoothLight, BluetoothLightSettings())

        let data = try JSONEncoder().encode(p)
        let written = Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
        let expected: Set<String> = [
            "scene", "master", "energy", "subdivision", "startStopSync", "beatSource", "outputEnabled", "blackout",
            "output", "audioDeviceUID", "audioChannel", "audioOffsetMs", "audioEnergyAmount",
        ]
        XCTAssertEqual(written, expected, "a Bluetooth light that was never touched is not written")
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data), p)
    }

    func testPreferencesWithAutoAndStreamDeckDecodeToDefaultsAndGainNoKeys() throws {
        // preferences.json as written by the build with Auto scenes and the Stream Deck, both changed.
        let old = #"""
            {"scene":"chase","master":0.6,"energy":0.5,"subdivision":"two","startStopSync":true,"beatSource":"audio",
             "xdjDeck":2,"outputEnabled":false,"blackout":true,"preferredNodeIdentity":"00:50:c2:11:22:33","audioOffsetMs":20,
             "autoScenes":true,"autoScenePads":{"quiet":"sunset","medium":"chase","loud":"aurora"},
             "autoThresholds":{"medium":0.45,"drop":0.8},"streamDeckEnabled":false,"streamDeckBrightness":40,
             "output":{"driverID":"artnet","sacn":{},"dmxUSBPro":{}}}
            """#
        let p = try decode(old)
        XCTAssertEqual(p.scene, .chase)
        XCTAssertTrue(p.autoScenes)
        XCTAssertEqual(p.autoScenePads.loud, .aurora)
        XCTAssertFalse(p.streamDeckEnabled)
        XCTAssertEqual(p.streamDeckBrightness, 40)
        XCTAssertEqual(p.bluetoothLight, BluetoothLightSettings())

        let data = try JSONEncoder().encode(p)
        let written = Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
        let source = Set(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(old.utf8)) as? [String: Any]).keys)
        // Thresholds saved as `autoThresholds` were on another scale: that key is left behind.
        // So are `xdjDeck`, which belonged to the Pro DJ Link source, and Art-Net's remembered node.
        XCTAssertEqual(
            written, source.subtracting(["autoThresholds", "xdjDeck", "preferredNodeIdentity"]),
            "the other keys the file had, and no new one")
        XCTAssertFalse(written.contains("bluetoothLight"))
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data), p)
    }

    func testTheBluetoothLightRoundTripsAndDefaultsAreNotWritten() throws {
        let fixture = UUID()
        var settings = BluetoothLightSettings()
        settings.enabled = true
        settings.deviceID = deviceID
        settings.deviceName = "ELK-BLEDOM00"
        settings.fixtureID = fixture
        var p = Preferences()
        p.bluetoothLight = settings

        let json = try keys(p)
        let saved = try XCTUnwrap(json["bluetoothLight"] as? [String: Any])
        XCTAssertEqual(Set(saved.keys), ["enabled", "deviceID", "deviceName", "fixtureID"])
        XCTAssertEqual(saved["enabled"] as? Bool, true)
        XCTAssertEqual(saved["deviceID"] as? String, deviceID)
        XCTAssertEqual(saved["deviceName"] as? String, "ELK-BLEDOM00")
        XCTAssertEqual(saved["fixtureID"] as? String, fixture.uuidString)

        let back = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back, p)
        XCTAssertEqual(back.bluetoothLight, settings)
        XCTAssertEqual(try JSONDecoder().decode(BluetoothLightSettings.self, from: JSONEncoder().encode(settings)), settings)

        p.bluetoothLight = BluetoothLightSettings()
        XCTAssertNil(try keys(p)["bluetoothLight"], "back at the defaults: not written")
        XCTAssertEqual(p, Preferences())
    }

    func testAnyChangedPartOfTheBluetoothLightIsWritten() throws {
        var chosen = Preferences()
        chosen.bluetoothLight.deviceID = deviceID
        let saved = try XCTUnwrap(try keys(chosen)["bluetoothLight"] as? [String: Any])
        XCTAssertEqual(saved["enabled"] as? Bool, false, "a controller can be remembered while the light is off")
        XCTAssertEqual(saved["deviceID"] as? String, deviceID)
        XCTAssertNil(saved["fixtureID"])
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(chosen)), chosen)

        var on = Preferences()
        on.bluetoothLight.enabled = true
        XCTAssertEqual((try keys(on)["bluetoothLight"] as? [String: Any])?["enabled"] as? Bool, true)
        XCTAssertNil(try keys(on)["streamDeckEnabled"], "other keys stay as they were")
    }

    func testAGarbledBluetoothLightFallsBackToDefaultsAndTheFileIsStillRead() throws {
        for bad in [#""yes""#, "7", "true", "[1,2]", "null"] {
            let p = try decode(#"{"scene":"chase","bluetoothLight":\#(bad),"streamDeckBrightness":40}"#)
            XCTAssertEqual(p.scene, .chase, "\(bad): the rest of the file is still read")
            XCTAssertEqual(p.streamDeckBrightness, 40)
            XCTAssertEqual(p.bluetoothLight, BluetoothLightSettings(), bad)
        }
    }

    func testOnlyTheBadPartsOfABluetoothLightAreDropped() throws {
        let fixture = UUID()
        let badFixture = try decode(
            #"{"scene":"chase","bluetoothLight":{"enabled":true,"deviceID":"\#(deviceID)","deviceName":"ELK-BLEDOM00","fixtureID":"the rope"}}"#
        )
        XCTAssertEqual(badFixture.scene, .chase)
        XCTAssertTrue(badFixture.bluetoothLight.enabled)
        XCTAssertEqual(badFixture.bluetoothLight.deviceID, deviceID)
        XCTAssertEqual(badFixture.bluetoothLight.deviceName, "ELK-BLEDOM00")
        XCTAssertNil(badFixture.bluetoothLight.fixtureID, "not a UUID: the light is picked automatically")

        let badRest = try decode(
            #"{"bluetoothLight":{"enabled":"on","deviceID":12,"deviceName":["a"],"fixtureID":"\#(fixture.uuidString)"}}"#)
        XCTAssertFalse(badRest.bluetoothLight.enabled, "anything but true or false is off")
        XCTAssertNil(badRest.bluetoothLight.deviceID)
        XCTAssertNil(badRest.bluetoothLight.deviceName)
        XCTAssertEqual(badRest.bluetoothLight.fixtureID, fixture)

        let partial = try decode(#"{"bluetoothLight":{"deviceName":"ELK-BLEDOM00"}}"#)
        XCTAssertFalse(partial.bluetoothLight.enabled)
        XCTAssertEqual(partial.bluetoothLight.deviceName, "ELK-BLEDOM00")
        let unknown = try decode(#"{"bluetoothLight":{"enabled":true,"a key of a later version":3}}"#)
        XCTAssertTrue(unknown.bluetoothLight.enabled)
        XCTAssertEqual(try decode(#"{"bluetoothLight":{}}"#).bluetoothLight, BluetoothLightSettings())
    }

    // MARK: Which light is mirrored

    private let laserGroup = RigGroupID("laser")

    private func rope(_ label: String = "Rope", profileID: String = "generic.rgb3", address: Int = RopeRig.address) -> PatchedFixture {
        PatchedFixture(label: label, profileID: profileID, universe: 0, address: address, group: RopeRig.group)
    }

    private func laser() -> PatchedFixture {
        PatchedFixture(label: "Laser", profileID: "ehaho.l2600-34ch", universe: 0, address: 1, group: laserGroup)
    }

    private func par(_ label: String = "Par", address: Int = 101, role: FixtureRole = .left) -> PatchedFixture {
        PatchedFixture(label: label, profileID: "generic.rgb3", universe: 0, address: address, role: role)
    }

    private func layout(_ ids: RigGroupID...) -> RigLayout {
        RigLayout(groups: ids.map { RigGroup(id: $0, name: $0.rawValue) })
    }

    private func settings(fixture id: UUID?) -> BluetoothLightSettings {
        var s = BluetoothLightSettings()
        s.fixtureID = id
        return s
    }

    func testTheBundledLaserHasNoRGBChannel() throws {
        let profile = try XCTUnwrap(library.profile(id: "ehaho.l2600-34ch"))
        XCTAssertEqual(profile.rgbSegmentCount, 0)
        XCTAssertEqual(library.profile(id: "generic.rgb3")?.rgbSegmentCount, 1)
    }

    func testTheSavedLightIsMirroredWhenItIsStillPatchedAndHasColour() {
        let ropeLight = rope(), parLight = par()
        let patch = Patch(fixtures: [laser(), ropeLight, parLight], layout: layout(laserGroup, RopeRig.group, .left))
        XCTAssertEqual(patch.validate(library: library), [])
        XCTAssertEqual(settings(fixture: parLight.id).mirroredFixture(in: patch, library: library), parLight.id)
        XCTAssertEqual(settings(fixture: ropeLight.id).mirroredFixture(in: patch, library: library), ropeLight.id)
    }

    func testWithoutASavedLightTheFirstColouredLightOfTheRopeGroupIsMirrored() {
        let first = rope("Rope 1"), second = rope("Rope 2", address: 40)
        let patch = Patch(fixtures: [par(), laser(), first, second], layout: layout(.left, laserGroup, RopeRig.group))
        XCTAssertEqual(BluetoothLightSettings().mirroredFixture(in: patch, library: library), first.id)
        XCTAssertEqual(
            settings(fixture: UUID()).mirroredFixture(in: patch, library: library), first.id,
            "a saved light that left the patch falls back to the rope")
    }

    func testASavedLightWithoutColourFallsBackToTheRope() {
        let laserLight = laser(), ropeLight = rope()
        let patch = Patch(fixtures: [laserLight, ropeLight], layout: layout(laserGroup, RopeRig.group))
        XCTAssertEqual(settings(fixture: laserLight.id).mirroredFixture(in: patch, library: library), ropeLight.id)
        let laserOnly = Patch(fixtures: [laserLight], layout: layout(laserGroup))
        XCTAssertNil(settings(fixture: laserLight.id).mirroredFixture(in: laserOnly, library: library), "a laser is never mirrored")
    }

    /// Setup offers a choice of light only when there is one to make: with the rope as the only light
    /// that has a colour, it just names the rope.
    func testSetupOffersAChoiceOfLightOnlyWhenThereIsOne() {
        let laserLight = laser(), ropeLight = rope(), parLight = par()
        let laserAndRope = Patch(fixtures: [laserLight, ropeLight], layout: layout(laserGroup, RopeRig.group))
        XCTAssertEqual(BluetoothLightSettings.mirrorChoices(in: laserAndRope, library: library).map(\.id), [ropeLight.id])
        XCTAssertFalse(BluetoothLightSettings().offersMirrorChoice(in: laserAndRope, library: library), "one light: nothing to choose")
        XCTAssertFalse(settings(fixture: ropeLight.id).offersMirrorChoice(in: laserAndRope, library: library))

        let withPar = Patch(fixtures: [laserLight, ropeLight, parLight], layout: layout(laserGroup, RopeRig.group, .left))
        XCTAssertEqual(BluetoothLightSettings.mirrorChoices(in: withPar, library: library).map(\.id), [ropeLight.id, parLight.id])
        XCTAssertTrue(BluetoothLightSettings().offersMirrorChoice(in: withPar, library: library), "two lights: a real choice")

        // One light with a colour, outside the rope's group: it is never picked automatically, so it
        // has to be offered.
        let parOnly = Patch(fixtures: [laserLight, parLight], layout: layout(laserGroup, .left))
        XCTAssertNil(BluetoothLightSettings().mirroredFixture(in: parOnly, library: library))
        XCTAssertTrue(BluetoothLightSettings().offersMirrorChoice(in: parOnly, library: library))
        XCTAssertFalse(settings(fixture: parLight.id).offersMirrorChoice(in: parOnly, library: library), "chosen: nothing left to choose")

        let laserOnly = Patch(fixtures: [laserLight], layout: layout(laserGroup))
        XCTAssertEqual(BluetoothLightSettings.mirrorChoices(in: laserOnly, library: library), [])
        XCTAssertFalse(BluetoothLightSettings().offersMirrorChoice(in: laserOnly, library: library), "nothing to mirror: nothing to choose")
    }

    func testALightWithoutColourInTheRopeGroupIsSkipped() {
        var laserInRope = laser()
        laserInRope.group = RopeRig.group
        let ropeLight = rope()
        let patch = Patch(fixtures: [laserInRope, ropeLight], layout: layout(RopeRig.group))
        XCTAssertEqual(BluetoothLightSettings().mirroredFixture(in: patch, library: library), ropeLight.id)
        let unknown = Patch(fixtures: [rope(profileID: "a profile that is not installed")], layout: layout(RopeRig.group))
        XCTAssertNil(BluetoothLightSettings().mirroredFixture(in: unknown, library: library))
    }

    func testWithoutARopeGroupAndWithoutASavedLightNothingIsMirrored() {
        let classic = Patch(fixtures: [par("Left", address: 1), par("Right", address: 10, role: .right)])
        XCTAssertNil(BluetoothLightSettings().mirroredFixture(in: classic, library: library))
        XCTAssertNil(settings(fixture: UUID()).mirroredFixture(in: classic, library: library))
        XCTAssertNil(BluetoothLightSettings().mirroredFixture(in: .empty, library: library))
        XCTAssertNil(settings(fixture: UUID()).mirroredFixture(in: .empty, library: library))
    }

    func testAProfileSavedInsideThePatchCounts() {
        let strip = FixtureProfile(id: "user.strip", name: "Strip", mode: "3 CH", channels: [.init(.red), .init(.green), .init(.blue)])
        let light = rope(profileID: strip.id)
        let patch = Patch(fixtures: [light], customProfiles: [strip], layout: layout(RopeRig.group))
        XCTAssertEqual(BluetoothLightSettings().mirroredFixture(in: patch, library: library), light.id)
        XCTAssertEqual(settings(fixture: light.id).mirroredFixture(in: patch, library: ProfileLibrary()), light.id)
    }

    // MARK: Session

    @MainActor
    func testTheSessionKeepsAndSavesTheBluetoothLight() {
        let name = "BluetoothLightSettingsTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        let defaults = UserDefaults(suiteName: name)!
        let engine = RecordingShowEngine(), store = FakeShowStore(), scheduler = ManualSaveScheduler()
        let session = ShowSession(
            engine: engine, store: store, presets: FakePresetStore(), defaults: defaults, saveScheduler: scheduler,
            preferences: Preferences(), showSettings: ShowSettings())
        var changes = 0
        session.onChange = { changes += 1 }

        var settings = BluetoothLightSettings()
        settings.enabled = true
        settings.deviceID = deviceID
        settings.deviceName = "ELK-BLEDOM00"
        session.setBluetoothLight(settings)
        XCTAssertEqual(session.prefs.bluetoothLight, settings)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(scheduler.scheduled, 1)
        XCTAssertTrue(store.preferences.isEmpty, "saved after the debounce")
        scheduler.fire()
        XCTAssertEqual(store.preferences.last?.bluetoothLight, settings)
        XCTAssertTrue(engine.calls.isEmpty, "the app's Bluetooth service acts on it, not the show")

        session.setBluetoothLight(settings)
        XCTAssertEqual(scheduler.scheduled, 1, "the same settings again save nothing")
        XCTAssertEqual(changes, 1)

        session.setBluetoothLight(BluetoothLightSettings())
        scheduler.fire()
        XCTAssertEqual(store.preferences.last?.bluetoothLight, BluetoothLightSettings())
        XCTAssertEqual(store.preferences.last, Preferences())
    }
}
