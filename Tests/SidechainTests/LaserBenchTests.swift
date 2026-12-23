import XCTest
@testable import SidechainCore
@testable import SidechainEngine

/// The pure logic behind the Laser panel and the laser bench: range labels, the readout in words,
/// the per-channel editing helpers and the look names.
final class LaserBenchTests: XCTestCase {
    private let profile: FixtureProfile = {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Profiles", isDirectory: true)
        return ProfileLibrary.loadProfiles(in: directory).profiles.first { $0.id == "ehaho.l2600-34ch" }!
    }()

    /// The profile's defaults with some channels (1-based) changed.
    private func bytes(_ changes: [Int: UInt8] = [:]) -> [UInt8] {
        var out = profile.channels.map(\.value)
        for (channel, value) in changes { out[channel - 1] = value }
        return out
    }

    // MARK: Ranges

    func testRangeLookupFindsTheSpanAValueFallsIn() throws {
        let rotation = try XCTUnwrap(profile.channel(6))
        XCTAssertEqual(rotation.range(for: 0)?.label, "Static angle")
        XCTAssertEqual(rotation.range(for: 127)?.label, "Static angle")
        XCTAssertEqual(rotation.range(for: 128)?.from, 128)
        XCTAssertEqual(rotation.range(for: 223)?.label, "Clockwise, slow to fast")
        XCTAssertEqual(rotation.range(for: 255)?.label, "Counter-clockwise, slow to fast")
        XCTAssertEqual(rotation.label(for: 200), "Clockwise, slow to fast")

        let gaps = ChannelDefinition(
            .control, ranges: [ChannelRange(from: 10, to: 20, label: "A"), ChannelRange(from: 40, to: 30, label: "B")])
        XCTAssertNil(gaps.range(for: 5))
        XCTAssertEqual(gaps.label(for: 5), "")
        XCTAssertEqual(gaps.range(for: 15)?.label, "A")
        XCTAssertEqual(gaps.range(for: 35)?.label, "B", "a range written backwards still matches")
        XCTAssertNil(ChannelDefinition(.control).range(for: 0))
        XCTAssertNil(profile.channel(0))
        XCTAssertNil(profile.channel(35))
    }

    func testDescribeTurnsARangeIntoWordsWithASpeed() throws {
        let rotation = try XCTUnwrap(profile.channel(6))
        XCTAssertEqual(LaserReadout.describe(rotation, value: 192), "Clockwise, slow")
        XCTAssertEqual(LaserReadout.describe(rotation, value: 207), "Clockwise, medium")
        XCTAssertEqual(LaserReadout.describe(rotation, value: 223), "Clockwise, fast")
        XCTAssertEqual(LaserReadout.describe(rotation, value: 240), "Counter-clockwise, medium")
        XCTAssertEqual(LaserReadout.describe(rotation, value: 30), "Static angle")
        let colour = try XCTUnwrap(profile.channel(12))
        XCTAssertEqual(LaserReadout.describe(colour, value: 8), "Red")
        XCTAssertEqual(LaserReadout.describe(colour, value: 60), "White", "notes in brackets are left out")
        XCTAssertEqual(LaserReadout.describe(colour, value: 159), "Whole pattern cycles seven colours, fast")
        XCTAssertEqual(LaserReadout.describe(ChannelDefinition(.control), value: 7), "Value 7")
    }

    func testSpeedWordsSplitARangeInThirds() {
        XCTAssertEqual(LaserSpeed(fraction: 0), .slow)
        XCTAssertEqual(LaserSpeed(fraction: 0.33), .slow)
        XCTAssertEqual(LaserSpeed(fraction: 0.34), .medium)
        XCTAssertEqual(LaserSpeed(fraction: 0.66), .medium)
        XCTAssertEqual(LaserSpeed(fraction: 0.67), .fast)
        XCTAssertEqual(LaserSpeed(fraction: 1), .fast)
        XCTAssertEqual(LaserSpeed(fraction: .nan), .slow)
        XCTAssertEqual(LaserSpeed.fast.word, "fast")
    }

    // MARK: Readout

    func testReadoutOfTheDefaultsIsOneStillLayer() {
        let readout = LaserReadout(profile: profile, bytes: bytes())
        XCTAssertEqual(readout.layers.count, 1, "layer B is off by default")
        let a = readout.layers[0]
        XCTAssertEqual(a.title, "Layer A")
        XCTAssertEqual(a.mode, "Manual")
        XCTAssertEqual(a.pattern, "Pattern 0 · group 1")
        XCTAssertEqual(a.color, "Original colour")
        XCTAssertEqual(a.motion.map(\.name), ["Zoom", "Rotation", "Move X", "Move Y"])
        XCTAssertEqual(a.motion.map(\.text), ["static size", "static angle", "static X position", "static Y position"])
    }

    func testReadoutNamesPatternColourAndSpeeds() {
        let readout = LaserReadout(profile: profile, bytes: bytes([3: 40, 4: 13, 5: 200, 6: 255, 7: 224, 12: 24]))
        let a = readout.layers[0]
        XCTAssertEqual(a.pattern, "Pattern 13 · group 3")
        XCTAssertEqual(a.color, "Green")
        XCTAssertEqual(a.motion[0], LaserReadout.Item(name: "Zoom", text: "zoom in and out, slow"))
        XCTAssertEqual(a.motion[1], LaserReadout.Item(name: "Rotation", text: "counter-clockwise, fast"))
        XCTAssertEqual(a.motion[2], LaserReadout.Item(name: "Move X", text: "moving right, slow"))
    }

    func testReadoutListsOnlyLitLayers() {
        XCTAssertTrue(LaserReadout(profile: profile, bytes: bytes([1: 0])).layers.isEmpty, "gate closed")
        XCTAssertTrue(LaserReadout(profile: profile, bytes: [UInt8](repeating: 0, count: 34)).layers.isEmpty, "blackout")
        XCTAssertTrue(LaserReadout(profile: profile, bytes: []).layers.isEmpty, "no bytes yet")

        let both = LaserReadout(profile: profile, bytes: bytes([18: 225, 21: 9, 29: 40]))
        XCTAssertEqual(both.layers.map(\.title), ["Layer A", "Layer B"])
        XCTAssertEqual(both.layers[1].pattern, "Pattern 9", "layer B has no group channel")
        XCTAssertEqual(both.layers[1].color, "Blue")

        let onlyB = LaserReadout(profile: profile, bytes: bytes([18: 255]))
        XCTAssertEqual(onlyB.layers.map(\.title), ["Layer B"], "255 on layer B switches layer A off")

        let auto = LaserReadout(profile: profile, bytes: bytes([1: 50]))
        XCTAssertEqual(auto.layers.first?.mode, "Auto program")
    }

    func testReadoutOfAProfileWithoutALaserMapIsEmpty() {
        let plain = FixtureProfile(id: "x", name: "X", channels: [.init(.control, value: 200)])
        XCTAssertTrue(LaserReadout(profile: plain, bytes: [200]).layers.isEmpty)
        XCTAssertEqual(LaserReadout.empty.layers, [])
    }

    // MARK: Bench sections

    func testMainControlsComeFirstAndTheRestFollows() {
        XCTAssertEqual(profile.laserMainChannels(layer: 0), [1, 3, 4, 12, 5, 6, 7, 8])
        XCTAssertEqual(profile.laserMainChannels(layer: 1), [18, 21, 29, 22, 23, 24, 25])
        XCTAssertEqual(profile.laserMainChannels(layer: 2), [])
        XCTAssertEqual(profile.laserMainChannels(layer: -1), [])
        let rest = profile.laserOtherChannels
        XCTAssertEqual(rest.count, 34 - 15)
        XCTAssertEqual(rest.first, 2)
        XCTAssertFalse(rest.contains(4))
        XCTAssertEqual(rest, rest.sorted())
        XCTAssertEqual(profile.laserColorChannels, [12, 29])

        // Channels the map names but the profile lacks, and channels that are not controls, are left out.
        let odd = FixtureProfile(
            id: "x", name: "X", channels: [.init(.control), .init(.red), .init(.control)],
            laser: LaserMap(layers: [LaserLayerMap(power: 1, pattern: 2, zoom: 9, color: 3)], colors: []))
        XCTAssertEqual(odd.laserMainChannels(layer: 0), [1, 3])
        XCTAssertEqual(odd.laserOtherChannels, [])
        XCTAssertEqual(odd.laserColorChannels, [3])
    }

    func testTheOnValueOfAGateChannel() {
        XCTAssertEqual(profile.gateOnValue(channel: 1), 225, "its own default")
        XCTAssertEqual(profile.gateOnValue(channel: 18), 225, "layer B defaults to off: it borrows layer A's on value")
        XCTAssertEqual(profile.channel(18)?.label(for: profile.gateOnValue(channel: 18)), "Manual (assumed; manual says 'Saving')")
        let bare = FixtureProfile(id: "x", name: "X", channels: [.init(.control, gate: true)])
        XCTAssertEqual(bare.gateOnValue(channel: 1), 255)
    }

    // MARK: Editing a setting

    func testModeOfASetting() {
        XCTAssertEqual(ControlSetting.fixed(3).mode, .fixed)
        XCTAssertEqual(ControlSetting.steps(values: [1], everyBeats: 1).mode, .steps)
        XCTAssertEqual(ControlSetting.energy(low: 1, high: 2).mode, .energy)
        XCTAssertEqual(ControlSetting.sceneColor.mode, .sceneColor)
        XCTAssertEqual(ControlSetting.glide(values: [1, 2], everyBeats: 1).mode, .glide)
        XCTAssertEqual(ControlSetting.loop(values: [1, 2], everyBeats: 1).mode, .loop)
        XCTAssertEqual(ControlSetting.Mode.allCases, [.fixed, .steps, .glide, .loop, .energy, .sceneColor])
    }

    func testChangingModeKeepsWhatTheChannelSendsNow() throws {
        let pattern = try XCTUnwrap(profile.channel(4))
        let rotation = try XCTUnwrap(profile.channel(6))
        let group = try XCTUnwrap(profile.channel(3))

        // Fixed → steps: the current value and the next one, a step every beat.
        XCTAssertEqual(
            ControlSetting.fixed(12).converted(to: .steps, current: 12, channel: pattern), .steps(values: [12, 13], everyBeats: 1))
        XCTAssertEqual(
            ControlSetting.fixed(20).converted(to: .steps, current: 20, channel: group), .steps(values: [20, 32], everyBeats: 1),
            "the next group, not the next value of the same group")
        // Fixed → energy: from the current value to the end of its range (faster on the drop).
        XCTAssertEqual(ControlSetting.fixed(196).converted(to: .energy, current: 196, channel: rotation), .energy(low: 196, high: 223))
        XCTAssertEqual(ControlSetting.fixed(223).converted(to: .energy, current: 223, channel: rotation), .energy(low: 192, high: 223))
        // Back to fixed: what it sends now.
        XCTAssertEqual(ControlSetting.energy(low: 196, high: 223).converted(to: .fixed, current: 210, channel: rotation), .fixed(210))
        XCTAssertEqual(ControlSetting.fixed(8).converted(to: .sceneColor, current: 8, channel: pattern), .sceneColor)
        // The same mode changes nothing.
        let steps = ControlSetting.steps(values: [1, 2, 3], everyBeats: 4)
        XCTAssertEqual(steps.converted(to: .steps, current: 2, channel: pattern), steps)
    }

    func testNextStepValue() throws {
        let pattern = try XCTUnwrap(profile.channel(4))
        let group = try XCTUnwrap(profile.channel(3))
        let colour = try XCTUnwrap(profile.channel(12))
        XCTAssertEqual(pattern.nextStepValue(after: 5), 6, "one pattern per value")
        XCTAssertEqual(pattern.nextStepValue(after: 255), 0, "wraps around")
        XCTAssertEqual(group.nextStepValue(after: 3), 16)
        XCTAssertEqual(group.nextStepValue(after: 240), 0, "after the last range comes the first")
        XCTAssertEqual(colour.nextStepValue(after: 8), 16)
        XCTAssertEqual(ChannelDefinition(.control).nextStepValue(after: 9), 10)
    }

    func testEditingTheStepList() throws {
        let pattern = try XCTUnwrap(profile.channel(4))
        var setting = ControlSetting.steps(values: [1, 5], everyBeats: 1)
        setting = setting.addingStep(channel: pattern)
        XCTAssertEqual(setting, .steps(values: [1, 5, 6], everyBeats: 1))
        setting = setting.settingStep(at: 1, to: 300)
        XCTAssertEqual(setting, .steps(values: [1, 255, 6], everyBeats: 1), "values stay inside 0–255")
        setting = setting.settingStep(at: 9, to: 4)
        XCTAssertEqual(setting, .steps(values: [1, 255, 6], everyBeats: 1), "an index outside the list changes nothing")
        setting = setting.settingStep(at: 0, to: -3)
        XCTAssertEqual(setting, .steps(values: [0, 255, 6], everyBeats: 1))
        setting = setting.removingStep(at: 1)
        XCTAssertEqual(setting, .steps(values: [0, 6], everyBeats: 1))
        setting = setting.removingStep(at: 0).removingStep(at: 0)
        XCTAssertEqual(setting, .steps(values: [6], everyBeats: 1), "the last step stays")
        setting = setting.withEveryBeats(4)
        XCTAssertEqual(setting, .steps(values: [6], everyBeats: 4))
        XCTAssertEqual(setting.withEveryBeats(0), setting, "a length that is not positive is ignored")
        XCTAssertEqual(setting.withEveryBeats(.nan), setting)

        var full = ControlSetting.steps(values: Array(repeating: 1, count: ControlSetting.maxSteps), everyBeats: 1)
        full = full.addingStep(channel: pattern)
        XCTAssertEqual(full.stepValues.count, ControlSetting.maxSteps, "the list has a maximum length")
        XCTAssertEqual(ControlSetting.steps(values: [], everyBeats: 1).addingStep(channel: pattern).stepValues, [0])

        // The helpers leave the other modes alone.
        XCTAssertEqual(ControlSetting.fixed(3).addingStep(channel: pattern), .fixed(3))
        XCTAssertEqual(ControlSetting.fixed(3).removingStep(at: 0), .fixed(3))
        XCTAssertEqual(ControlSetting.fixed(3).settingStep(at: 0, to: 1), .fixed(3))
        XCTAssertEqual(ControlSetting.fixed(3).withEveryBeats(2), .fixed(3))
        XCTAssertEqual(ControlSetting.fixed(3).stepValues, [])
    }

    func testBeatLengthsAndTheirLabels() {
        XCTAssertEqual(ControlSetting.beatOptions, [0.25, 0.5, 1, 2, 4, 8, 16])
        XCTAssertEqual(ControlSetting.beatOptions.map(ControlSetting.beatLabel), ["¼", "½", "1", "2", "4", "8", "16"])
        XCTAssertEqual(ControlSetting.beatLabel(3), "3")
        XCTAssertEqual(ControlSetting.beatLabel(1.5), "1.5")
        XCTAssertEqual(ControlSetting.nearestBeatOption(1), 1)
        XCTAssertEqual(ControlSetting.nearestBeatOption(3), 2, "a length from a hand-written file shows as the nearest choice")
        XCTAssertEqual(ControlSetting.nearestBeatOption(100), 16)
        XCTAssertEqual(ControlSetting.nearestBeatOption(.nan), 1)
    }

    // MARK: Editing a look

    func testTheBenchReadsAndWritesALooksChannels() {
        var look = LaserLook(name: "Test", controls: [6: .fixed(200)])
        XCTAssertEqual(look.setting(channel: 6, profile: profile), .fixed(200))
        XCTAssertEqual(look.setting(channel: 5, profile: profile), .fixed(64), "a channel the look does not mention sends its default")
        XCTAssertEqual(look.setting(channel: 99, profile: profile), .fixed(0))

        look.set(.energy(low: 192, high: 223), channel: 6, profile: profile)
        XCTAssertEqual(look.controls[6], .energy(low: 192, high: 223))
        look.set(.fixed(0), channel: 6, profile: profile)
        XCTAssertNil(look.controls[6], "fixed at the profile default needs no entry")
        look.set(.fixed(64), channel: 5, profile: profile)
        XCTAssertNil(look.controls[5])
        look.set(.fixed(65), channel: 5, profile: profile)
        XCTAssertEqual(look.controls[5], .fixed(65))
        look.set(.fixed(1), channel: 99, profile: profile)
        XCTAssertNil(look.controls[99], "a channel the profile lacks is not stored")
    }

    func testBenchBytesAlwaysOpenTheGate() {
        let off = LaserLook(
            name: "Off", gate: .off, controls: [4: .steps(values: [3, 7], everyBeats: 1), 6: .energy(low: 192, high: 223)])
        XCTAssertEqual(off.bytes(profile: profile, beat: 0, energy: 0, sceneColor: .black, lit: true)[0], 0, "the look itself stays dark")
        let first = off.benchBytes(profile: profile, beat: 0, energy: 0)
        XCTAssertEqual(first[0], 225, "the bench shows a look whatever its gate")
        XCTAssertEqual(first[3], 3)
        XCTAssertEqual(first[5], 192)
        let later = off.benchBytes(profile: profile, beat: 1.5, energy: 1)
        XCTAssertEqual(later[3], 7, "steps follow the beat")
        XCTAssertEqual(later[5], 223, "and the Energy")
        // A look that switches a layer off by hand stays off on the bench too.
        let manualOff = LaserLook(name: "A off", gate: .always, controls: [1: .fixed(0)])
        XCTAssertEqual(manualOff.benchBytes(profile: profile, beat: 0, energy: 0)[0], 0)
        // Scene colour on the bench is white.
        let colour = LaserLook(name: "C", controls: [12: .sceneColor])
        XCTAssertEqual(colour.benchBytes(profile: profile, beat: 0, energy: 0)[11], 56)
    }

    // MARK: Names

    func testNewLooksGetANameOfTheirOwn() {
        let settings = LaserSettings()
        XCTAssertEqual(settings.uniqueLookName("Strobe tunnel"), "Strobe tunnel")
        XCTAssertEqual(settings.uniqueLookName("Drop"), "Drop 2")
        XCTAssertEqual(settings.uniqueLookName("  drop "), "drop 2", "names are compared without case and outer spaces")
        var more = settings
        more.upsert(LaserLook(name: "Drop 2"))
        XCTAssertEqual(more.uniqueLookName("Drop"), "Drop 3")
        XCTAssertEqual(settings.uniqueLookName(""), "Look")
        let long = String(repeating: "x", count: 60)
        XCTAssertLessThanOrEqual(settings.uniqueLookName(long).count, LaserSettings.maxNameLength)
        var crowded = settings
        crowded.upsert(LaserLook(name: String(repeating: "x", count: LaserSettings.maxNameLength)))
        let next = crowded.uniqueLookName(long)
        XCTAssertLessThanOrEqual(next.count, LaserSettings.maxNameLength)
        XCTAssertFalse(crowded.looks.contains { $0.name == next })
    }
}

/// The session tells the UI when the pad whose laser look plays changes, so the Laser panel follows it.
@MainActor
final class LaserPanelSessionTests: XCTestCase {
    private func makeSession() -> ShowSession {
        let name = "LaserPanelSessionTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        let defaults = UserDefaults(suiteName: name)!
        defaults.set("house", forKey: DefaultsKey.sceneBank)
        return ShowSession(
            engine: RecordingShowEngine(), store: FakeShowStore(), presets: FakePresetStore(), defaults: defaults,
            saveScheduler: ManualSaveScheduler(), preferences: Preferences(), showSettings: ShowSettings(),
            laserSettings: LaserSettings())
    }

    func testAPadChangeIsReportedWithTheNewPadAlreadyInPlace() {
        let session = makeSession()
        session.applyLaunchState()
        var seen: [LaserPad?] = []
        session.onChange = { [unowned session] in seen.append(session.laserPad) }

        session.selectScene(.respiro)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .respiro))
        XCTAssertEqual(seen.last, LaserPad(bank: .house, slot: .respiro), "the last report already carries the new pad")

        // Starting the same pad again reports no pad change.
        seen = []
        session.selectScene(.respiro)
        XCTAssertFalse(seen.contains { $0 != LaserPad(bank: .house, slot: .respiro) })

        // A personal scene has no pad: the report carries nil.
        seen = []
        session.useCustomScene(CustomScene(name: "Mine", base: .pulse))
        XCTAssertNil(session.laserPad)
        XCTAssertEqual(seen.last, .some(nil))
    }
}
