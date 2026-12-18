import XCTest
@testable import RaysCore
@testable import RaysControl
@testable import RaysEngine

/// Auto in the saved files: the two preference keys, and the MIDI action for Learn.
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
        XCTAssertEqual(p.autoThresholds.medium, 0.35)
        XCTAssertEqual(p.autoThresholds.drop, 0.70)
    }

    func testPreferencesFromBeforeAutoDecodeToDefaultsAndGainNoKeys() throws {
        // preferences.json as written by the build with Listen, its offset and "Music drives Energy".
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

        let data = try JSONEncoder().encode(p)
        let written = Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
        let expected: Set<String> = [
            "scene", "master", "energy", "subdivision", "startStopSync", "beatSource", "xdjDeck", "outputEnabled", "blackout",
            "output", "audioDeviceUID", "audioChannel", "audioOffsetMs", "audioEnergyAmount",
        ]
        XCTAssertEqual(written, expected, "Auto that was never touched is not written")
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data), p)
    }

    func testAutoRoundTripsAndDefaultsAreNotWritten() throws {
        var p = Preferences()
        p.autoScenes = true
        p.autoScenePads = AutoScenePads(quiet: .sunset, medium: .chase, loud: .aurora)
        p.autoThresholds = AutoThresholds(medium: 0.45, drop: 0.8)
        let json = try keys(p)
        XCTAssertEqual(json["autoScenes"] as? Bool, true)
        XCTAssertEqual(json["autoScenePads"] as? [String: String], ["quiet": "sunset", "medium": "chase", "loud": "aurora"])
        XCTAssertEqual(json["autoThresholds"] as? [String: Double], ["medium": 0.45, "drop": 0.8])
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
        XCTAssertNil(reset["autoThresholds"], "the default thresholds are not written")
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
        XCTAssertNil(json["autoThresholds"])
        XCTAssertEqual(json["autoScenePads"] as? [String: String], ["quiet": "ambra", "medium": "sunset", "loud": "respiro"])
        var thresholds = Preferences()
        thresholds.autoThresholds.setDrop(0.6)
        let moved = try keys(thresholds)
        XCTAssertNil(moved["autoScenePads"])
        XCTAssertEqual(moved["autoThresholds"] as? [String: Double], ["medium": 0.35, "drop": 0.6])
        // Sliders move in steps of 0.05, which are not exact: back at 0.35 and 0.70 is still the default.
        thresholds.autoThresholds.setDrop(14 * 0.05)
        thresholds.autoThresholds.setMedium(7 * 0.05)
        XCTAssertNil(try keys(thresholds)["autoThresholds"])
    }

    func testGarbledAutoPreferencesFallBackToDefaults() throws {
        let bad = #"{"scene":"chase","autoScenes":"yes","autoScenePads":[1,2,3],"autoThresholds":"high"}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(bad.utf8))
        XCTAssertEqual(p.scene, .chase, "the rest of the file is still read")
        XCTAssertFalse(p.autoScenes)
        XCTAssertEqual(p.autoScenePads, AutoScenePads())
        XCTAssertEqual(p.autoThresholds, AutoThresholds())
    }

    func testSavedThresholdsAreLimitedLikeMovedOnes() throws {
        func thresholds(_ json: String) throws -> AutoThresholds {
            try JSONDecoder().decode(Preferences.self, from: Data(#"{"autoThresholds":\#(json)}"#.utf8)).autoThresholds
        }
        XCTAssertEqual(try thresholds(#"{"medium":0.5,"drop":0.9}"#), AutoThresholds(medium: 0.5, drop: 0.9))
        XCTAssertEqual(try thresholds(#"{"medium":0.5}"#), AutoThresholds(medium: 0.5, drop: 0.7), "a missing one keeps its default")
        XCTAssertEqual(try thresholds(#"{"medium":"low","drop":0.5}"#), AutoThresholds(medium: 0.35, drop: 0.5))
        let tooClose = try thresholds(#"{"medium":0.6,"drop":0.62}"#)
        XCTAssertEqual(tooClose.medium, 0.6)
        XCTAssertEqual(tooClose.drop, 0.7, "Drop is kept 0.10 above Medium")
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
        XCTAssertEqual(AutoLevel.allCases.map { AutoScenesStatus.following($0).label }, ["Quiet", "Medium", "Loud"])
    }
}
