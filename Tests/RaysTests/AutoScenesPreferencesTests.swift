import XCTest
@testable import RaysCore
@testable import RaysControl
@testable import RaysEngine

/// Auto in the saved files: its preference keys, and the MIDI action for Learn.
final class AutoScenesPreferencesTests: XCTestCase {
    private func keys(_ prefs: Preferences) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any])
    }

    func testAutoIsOffByDefaultWithPadsOneThreeAndSix() {
        let p = Preferences()
        XCTAssertFalse(p.autoScenes)
        XCTAssertEqual(p.autoScenePads, AutoScenePads(quiet: .ambra, medium: .pulse, loud: .respiro))
        XCTAssertEqual(p.autoScenePads.quiet, SceneID.allCases[0])
        XCTAssertEqual(p.autoScenePads.medium, SceneID.allCases[2])
        XCTAssertEqual(p.autoScenePads.loud, SceneID.allCases[5])
        XCTAssertEqual(AutoLevel.allCases.map { p.autoScenePads[$0] }, [.ambra, .pulse, .respiro])
        XCTAssertEqual(p.autoThresholds.medium, 0.63)
        XCTAssertEqual(p.autoThresholds.drop, 0.80)
        XCTAssertTrue(p.stillInSilence)
    }

    func testPreferencesFromBeforeAutoDecodeToDefaultsAndGainNoKeys() throws {
        // preferences.json as written by the build with Listen, its offset and "Energy boost".
        let old = #"""
            {"scene":"pulse","master":0.4,"energy":0.7,"subdivision":"one","startStopSync":false,"beatSource":"audio",
             "xdjDeck":0,"outputEnabled":true,"blackout":false,"audioDeviceUID":"BuiltInSpeakerDevice","audioChannel":1,
             "audioOffsetMs":-35,"audioEnergyAmount":0.75,
             "output":{"driverID":"artnet","sacn":{},"dmxUSBPro":{}}}
            """#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(p.scene, .pulse)
        XCTAssertEqual(p.beatSource, .audio)
        XCTAssertEqual(p.audioOffsetMs, -35)
        XCTAssertFalse(p.autoScenes)
        XCTAssertEqual(p.autoScenePads, AutoScenePads())
        XCTAssertEqual(p.autoThresholds, AutoThresholds())
        XCTAssertTrue(p.stillInSilence)

        let data = try JSONEncoder().encode(p)
        let written = Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
        let expected: Set<String> = [
            "scene", "master", "energy", "subdivision", "startStopSync", "beatSource", "outputEnabled", "blackout",
            "output", "audioDeviceUID", "audioChannel", "audioOffsetMs", "audioEnergyAmount",
        ]
        XCTAssertEqual(written, expected, "Auto that was never touched is not written; `xdjDeck` went with Pro DJ Link")
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data), p)
    }

    /// The thresholds used to be on the scale of the bass against its recent peak, saved as
    /// `autoThresholds`. They mean nothing on the meter of the true loudness: a file that has them
    /// still loads, with the new defaults, and the old key is not written back.
    func testThresholdsSavedOnTheOldScaleAreLeftBehind() throws {
        // preferences.json as written by the build with Auto, its pads and its thresholds, all changed.
        let old = #"""
            {"scene":"chase","master":0.6,"energy":0.5,"subdivision":"one","startStopSync":true,"beatSource":"audio",
             "xdjDeck":2,"outputEnabled":false,"blackout":true,"audioOffsetMs":20,"audioEnergyAmount":0.75,
             "autoScenes":true,"autoScenePads":{"quiet":"sunset","medium":"chase","loud":"aurora"},
             "autoThresholds":{"medium":0.45,"drop":0.85},"streamDeckEnabled":false,"streamDeckBrightness":40,
             "output":{"driverID":"artnet","sacn":{},"dmxUSBPro":{}}}
            """#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(p.scene, .chase)
        XCTAssertTrue(p.autoScenes, "Auto stays on")
        XCTAssertEqual(p.autoScenePads, AutoScenePads(quiet: .sunset, medium: .chase, loud: .aurora), "and keeps its pads")
        XCTAssertEqual(p.audioEnergyAmount, 0.75)
        XCTAssertEqual(p.autoThresholds, AutoThresholds(), "the old values are not read")
        XCTAssertEqual(p.autoThresholds.medium, 0.63)
        XCTAssertEqual(p.autoThresholds.drop, 0.80)
        XCTAssertTrue(p.stillInSilence)
        XCTAssertFalse(p.streamDeckEnabled)

        let json = try keys(p)
        let source = Set(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(old.utf8)) as? [String: Any]).keys)
        // `xdjDeck` belonged to the Pro DJ Link source, which is gone: read past, not written back.
        XCTAssertEqual(
            Set(json.keys), source.subtracting(["autoThresholds", "xdjDeck"]), "every other key the file had, and no new one")
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p)), p)

        // Both keys in one file (a newer build wrote it, an older one added its own): the new one counts.
        let both = #"{"autoThresholds":{"medium":0.2,"drop":0.4},"soundThresholds":{"medium":0.5,"drop":0.9}}"#
        let mixed = try JSONDecoder().decode(Preferences.self, from: Data(both.utf8))
        XCTAssertEqual(mixed.autoThresholds, AutoThresholds(medium: 0.5, drop: 0.9))
        XCTAssertNil(try keys(mixed)["autoThresholds"])
    }

    func testAutoRoundTripsAndDefaultsAreNotWritten() throws {
        var p = Preferences()
        p.autoScenes = true
        p.autoScenePads = AutoScenePads(quiet: .sunset, medium: .chase, loud: .aurora)
        p.autoThresholds = AutoThresholds(medium: 0.45, drop: 0.8)
        let json = try keys(p)
        XCTAssertEqual(json["autoScenes"] as? Bool, true)
        XCTAssertEqual(json["autoScenePads"] as? [String: String], ["quiet": "sunset", "medium": "chase", "loud": "aurora"])
        XCTAssertEqual(json["soundThresholds"] as? [String: Double], ["medium": 0.45, "drop": 0.8])
        XCTAssertNil(json["autoThresholds"], "the key of the old scale is never written")
        let back = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back, p)
        XCTAssertTrue(back.autoScenes)
        XCTAssertEqual(back.autoScenePads.loud, .aurora)
        XCTAssertEqual(back.autoThresholds.drop, 0.8)

        p.autoScenes = false
        p.autoScenePads = AutoScenePads()
        p.autoThresholds = AutoThresholds()
        let reset = try keys(p)
        XCTAssertNil(reset["autoScenes"], "off is the default: not written")
        XCTAssertNil(reset["autoScenePads"], "the default pads are not written")
        XCTAssertNil(reset["soundThresholds"], "the default thresholds are not written")
        XCTAssertNil(reset["autoThresholds"])
        XCTAssertEqual(p, Preferences())
    }

    func testOnlyTheChangedPartOfAutoIsWritten() throws {
        var on = Preferences()
        on.autoScenes = true
        XCTAssertNil(try keys(on)["autoScenePads"])
        var pads = Preferences()
        pads.autoScenePads.medium = .sunset
        let json = try keys(pads)
        XCTAssertNil(json["autoScenes"])
        XCTAssertNil(json["soundThresholds"])
        XCTAssertEqual(json["autoScenePads"] as? [String: String], ["quiet": "ambra", "medium": "sunset", "loud": "respiro"])
        var thresholds = Preferences()
        thresholds.autoThresholds.setDrop(0.9)
        let moved = try keys(thresholds)
        XCTAssertNil(moved["autoScenePads"])
        XCTAssertEqual(moved["soundThresholds"] as? [String: Double], ["medium": 0.63, "drop": 0.9])
        // Sliders give values that are not exact: back at 0.63 and 0.80 is still the default.
        thresholds.autoThresholds.setDrop(16 * 0.05)
        thresholds.autoThresholds.setMedium(63 * 0.01)
        XCTAssertNil(try keys(thresholds)["soundThresholds"])
    }

    // MARK: Hold still in silence

    func testHoldingStillInSilenceIsOnAndOnlyWrittenWhenOff() throws {
        var p = Preferences()
        XCTAssertTrue(p.stillInSilence)
        XCTAssertNil(try keys(p)["stillInSilence"], "on is the default: not written")
        p.stillInSilence = false
        XCTAssertEqual(try keys(p)["stillInSilence"] as? Bool, false)
        let back = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        XCTAssertFalse(back.stillInSilence)
        XCTAssertEqual(back, p)
        p.stillInSilence = true
        XCTAssertNil(try keys(p)["stillInSilence"])
        XCTAssertEqual(p, Preferences())
    }

    func testASavedSwitchForSilenceIsReadTolerantly() throws {
        func still(_ json: String) throws -> Bool {
            try JSONDecoder().decode(Preferences.self, from: Data(json.utf8)).stillInSilence
        }
        XCTAssertFalse(try still(#"{"stillInSilence":false}"#))
        XCTAssertTrue(try still(#"{"stillInSilence":true}"#))
        XCTAssertTrue(try still(#"{"scene":"chase"}"#), "a file from before the switch: on")
        XCTAssertTrue(try still(#"{"stillInSilence":"never"}"#), "not a switch: the default")
        XCTAssertTrue(try still(#"{"stillInSilence":null}"#))
        let garbled = try JSONDecoder().decode(Preferences.self, from: Data(#"{"scene":"chase","stillInSilence":[0]}"#.utf8))
        XCTAssertEqual(garbled.scene, .chase, "the rest of the file is still read")
    }

    func testGarbledAutoPreferencesFallBackToDefaults() throws {
        let bad = #"{"scene":"chase","autoScenes":"yes","autoScenePads":[1,2,3],"soundThresholds":"high"}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(bad.utf8))
        XCTAssertEqual(p.scene, .chase, "the rest of the file is still read")
        XCTAssertFalse(p.autoScenes)
        XCTAssertEqual(p.autoScenePads, AutoScenePads())
        XCTAssertEqual(p.autoThresholds, AutoThresholds())
    }

    func testSavedThresholdsAreLimitedLikeMovedOnes() throws {
        func thresholds(_ json: String) throws -> AutoThresholds {
            try JSONDecoder().decode(Preferences.self, from: Data(#"{"soundThresholds":\#(json)}"#.utf8)).autoThresholds
        }
        XCTAssertEqual(try thresholds(#"{"medium":0.5,"drop":0.9}"#), AutoThresholds(medium: 0.5, drop: 0.9))
        XCTAssertEqual(try thresholds(#"{"medium":0.5}"#), AutoThresholds(medium: 0.5, drop: 0.8), "a missing one keeps its default")
        XCTAssertEqual(try thresholds(#"{"medium":"low","drop":0.9}"#), AutoThresholds(medium: 0.63, drop: 0.9))
        let tooClose = try thresholds(#"{"medium":0.6,"drop":0.61}"#)
        XCTAssertEqual(tooClose.medium, 0.6)
        XCTAssertEqual(tooClose.drop, 0.63, "Drop is kept 0.03 above Build")
        let far = try thresholds(#"{"medium":-3,"drop":40}"#)
        XCTAssertEqual(far.medium, 0.05)
        XCTAssertEqual(far.drop, 0.95)
    }

    func testAPadThatIsMissingOrUnknownKeepsItsDefault() throws {
        let partial = #"{"autoScenes":true,"autoScenePads":{"quiet":"sunset","medium":"a scene of a later version","loud":7}}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(partial.utf8))
        XCTAssertTrue(p.autoScenes)
        XCTAssertEqual(p.autoScenePads, AutoScenePads(quiet: .sunset, medium: .pulse, loud: .respiro))
        let one = try JSONDecoder().decode(AutoScenePads.self, from: Data(#"{"loud":"chase"}"#.utf8))
        XCTAssertEqual(one, AutoScenePads(quiet: .ambra, medium: .pulse, loud: .chase))
    }

    // MARK: MIDI

    func testTheMIDIActionKeepsItsSavedNameAndIsAButton() {
        XCTAssertEqual(ControlAction.autoScenes.rawValue, "autoScenes")
        XCTAssertEqual(ControlAction(rawValue: "autoScenes"), .autoScenes)
        XCTAssertFalse(ControlAction.autoScenes.isContinuous)
        XCTAssertFalse(ControlAction.autoScenes.isMomentary)
        XCTAssertNil(ControlAction.autoScenes.sceneIndex)
        XCTAssertEqual(ControlAction.autoScenes.label, "Auto scenes")
        XCTAssertEqual(ControlAction.autoScenes.setupGroup, .scenes)
        XCTAssertTrue(ControlGroup.scenes.actions.contains(.autoScenes))
    }

    func testALearnedButtonTogglesAutoOncePerPress() {
        var router = MIDIRouter()
        let pad = MIDIControl(.note, channel: 0, number: 60)
        router.learning = .autoScenes
        XCTAssertEqual(router.handle(MIDIEvent(control: pad, value: 127, isNoteOn: true)), .learned(.autoScenes, pad))
        XCTAssertEqual(router.handle(MIDIEvent(control: pad, value: 0, isNoteOn: false)), MIDIRouter.Result.none)
        XCTAssertEqual(router.handle(MIDIEvent(control: pad, value: 127, isNoteOn: true)), .command(.toggleAutoScenes))
        XCTAssertEqual(router.handle(MIDIEvent(control: pad, value: 0, isNoteOn: false)), MIDIRouter.Result.none, "release does nothing")
        XCTAssertEqual(router.handle(MIDIEvent(control: pad, value: 127, isNoteOn: true)), .command(.toggleAutoScenes))
    }

    func testALearnedAutoButtonSurvivesTheMIDIFile() throws {
        var map = MIDIMap()
        map.bind(.autoScenes, to: MIDIControl(.cc, channel: 2, number: 14))
        let back = try JSONDecoder().decode(MIDIMap.self, from: JSONEncoder().encode(map))
        XCTAssertEqual(back, map)
        XCTAssertEqual(back.control(for: .autoScenes), MIDIControl(.cc, channel: 2, number: 14))
    }

    func testAMIDIFileFromBeforeAutoStillDecodes() throws {
        let old = #"""
            {"bindings":[{"action":"blackout","control":{"kind":"note","channel":14,"number":27}}],"k2Preset":true,"k2Layout":"liveV2"}
            """#
        let map = try JSONDecoder().decode(MIDIMap.self, from: Data(old.utf8))
        XCTAssertEqual(map.bindings.count, 1)
        XCTAssertNil(map.control(for: .autoScenes))
        XCTAssertEqual(try JSONDecoder().decode(MIDIMap.self, from: JSONEncoder().encode(map)), map)
    }

    func testTheAutoPadLightsGreenWhileAutoIsOn() {
        var state = K2FeedbackState(scene: .ambra)
        XCTAssertEqual(K2Feedback.color(.autoScenes, state), .off)
        state.autoScenes = true
        XCTAssertEqual(K2Feedback.color(.autoScenes, state), .green)
    }

    // MARK: Status words

    func testStatusSaysWhatAutoIsDoing() {
        XCTAssertEqual(AutoScenesStatus(on: false, listening: true, hearing: true, level: .loud), .off)
        XCTAssertEqual(AutoScenesStatus(on: true, listening: false, hearing: false, level: .loud), .needsListen)
        XCTAssertEqual(AutoScenesStatus(on: true, listening: false, hearing: true, level: .loud), .needsListen)
        XCTAssertEqual(AutoScenesStatus(on: true, listening: true, hearing: false, level: .loud), .waiting)
        XCTAssertEqual(AutoScenesStatus(on: true, listening: true, hearing: true, level: .medium), .following(.medium))
        XCTAssertEqual(AutoScenesStatus.off.label, "Off")
        XCTAssertEqual(AutoScenesStatus.needsListen.label, "Needs Listen")
        XCTAssertEqual(AutoScenesStatus.waiting.label, "Waiting for music")
        XCTAssertEqual(AutoLevel.allCases.map { AutoScenesStatus.following($0).label }, ["Breakdown", "Build", "Drop"])
    }

    func testTheLevelsAreNamedAfterThePartsOfATrackAndKeepTheirNumbers() {
        XCTAssertEqual(AutoLevel.allCases.map(\.label), ["Breakdown", "Build", "Drop"])
        XCTAssertEqual(AutoLevel.allCases.map(\.rawValue), [0, 1, 2])
        XCTAssertEqual(AutoLevel(rawValue: 0), .quiet)
        XCTAssertEqual(AutoLevel(rawValue: 2), .loud)
    }

    func testTheLevelNamesHaveAnItalianLine() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Localization/it.lproj/Localizable.strings"))
        let table = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
        for level in AutoLevel.allCases {
            XCTAssertFalse((table[level.label] ?? "").isEmpty, "no Italian line for \(level.label)")
        }
    }
}
