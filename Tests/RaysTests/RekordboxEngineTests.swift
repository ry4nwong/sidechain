import XCTest
@testable import RaysTempo
@testable import RaysOutput
@testable import RaysCore
@testable import RaysControl
@testable import RaysEngine

/// The rekordbox beat source in the engine: the saved choice, and Auto fed with a level that
/// rekordbox's bars already decided (no thresholds, no holds).
@MainActor
final class RekordboxEngineTests: XCTestCase {
    private var engine = RecordingShowEngine()
    private var store = FakeShowStore()
    private var presets = FakePresetStore()
    private var scheduler = ManualSaveScheduler()
    /// The beat of the next Listen reading, so every feed continues where the last one ended.
    private var beat = 0.0

    private func makeSession(prefs: Preferences = Preferences()) -> ShowSession {
        let name = "RekordboxEngineTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        let defaults = UserDefaults(suiteName: name)!
        defaults.set("house", forKey: DefaultsKey.sceneBank)
        return ShowSession(
            engine: engine, store: store, presets: presets, defaults: defaults, saveScheduler: scheduler, preferences: prefs,
            showSettings: ShowSettings())
    }

    /// Auto on, with rekordbox on a breakdown: pad 1 plays.
    private func sessionFollowingABreakdown() -> ShowSession {
        let session = makeSession()
        session.setAutoScenes(true)
        session.feedAutoLevel(.quiet, active: true)
        XCTAssertEqual(started, [breakdown])
        XCTAssertTrue(session.prefs.autoScenes)
        return session
    }

    /// The same level for a second, as the listener reports it thirty times a second.
    private func hold(_ session: ShowSession, _ level: AutoLevel?, active: Bool = true) {
        for _ in 0..<30 { session.feedAutoLevel(level, active: active) }
    }

    /// Music at `level` on Listen's meter for `beats` beats, reported ten times a beat.
    private func listen(_ session: ShowSession, _ level: Double, beats: Double) {
        for _ in 0..<Int((beats * 10).rounded()) {
            session.feedAutoScenes(sound: .meter(level), beat: beat, active: true)
            beat += 0.1
        }
    }

    /// The scenes the engine was asked to start, in order.
    private var started: [String] {
        engine.calls.filter { $0.hasPrefix("scene ") || $0.hasPrefix("custom ") || $0.hasPrefix("buildDrop") }
    }

    /// The pads of the House bank that Auto plays: 1, 3 and 6.
    private let breakdown = "scene ambra look=none immediate=false"
    private let build = "scene pulse look=none immediate=false"
    private let drop = "scene respiro look=none immediate=false"

    private func stoppedSnapshot() -> EngineSnapshot {
        var snap = EngineSnapshot()
        snap.stopped = true
        return snap
    }

    private func preferences(_ json: String) throws -> Preferences {
        try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
    }

    // MARK: The beat source and the saved preferences

    func testRekordboxIsTheLastBeatSourceAndNotTheStartingOne() {
        XCTAssertEqual(BeatSource.allCases, [.auto, .link, .xdj, .midiClock, .audio, .rekordbox])
        XCTAssertEqual(BeatSource.rekordbox.rawValue, "rekordbox")
        XCTAssertFalse(BeatSource.rekordbox.usesProDJLink, "rekordbox on this Mac is not a Pro DJ Link console")
        XCTAssertEqual(Preferences().beatSource, .audio, "a fresh install still starts on Listen")
    }

    /// `preferences.json` from before the rekordbox drop lines could be moved has no `rekordboxDrop`:
    /// the standard lines. Moved lines are saved under that key and only then.
    func testTheRekordboxDropLinesAreSavedOnceMovedAndOldFilesStillLoad() throws {
        let old = #"{"scene":"chase","master":0.6,"beatSource":"rekordbox","autoScenes":true,"audioEnergyAmount":0.65}"#
        var p = try preferences(old)
        XCTAssertEqual(p.rekordboxDrop, .standard)
        XCTAssertEqual(p.beatSource, .rekordbox)
        XCTAssertEqual(p.master, 0.6)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
        XCTAssertNil(object["rekordboxDrop"], "nothing is written while the lines are where RAYS starts with them")

        p.rekordboxDrop = RekordboxSections.Settings(lowShare: 0.9, midShare: 0.6)
        let data = try JSONEncoder().encode(p)
        object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["rekordboxDrop"] as? [String: Double], ["bass": 0.9, "mids": 0.6])
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data), p)
        p.rekordboxDrop = .standard
        object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
        XCTAssertNil(object["rekordboxDrop"], "back at the standard lines the key goes")

        // Something else under the key: the standard lines, and the rest of the file is read.
        for odd in ["7", #""strict""#, "[0.9, 0.6]", "null"] {
            let read = try preferences(#"{"master":0.4,"rekordboxDrop":\#(odd)}"#)
            XCTAssertEqual(read.rekordboxDrop, .standard, odd)
            XCTAssertEqual(read.master, 0.4, odd)
        }
        XCTAssertEqual(
            try preferences(#"{"rekordboxDrop":{"bass":0.8}}"#).rekordboxDrop, RekordboxSections.Settings(lowShare: 0.8, midShare: 0.5))
    }

    func testPreferencesSavedWithListenStillDecodeToListen() throws {
        // preferences.json as written before rekordbox was a beat source, with Auto in use.
        let old = #"""
            {"scene":"chase","master":0.6,"energy":0.5,"subdivision":"one","startStopSync":true,"beatSource":"audio",
             "xdjDeck":2,"outputEnabled":false,"blackout":true,"audioDeviceUID":"BuiltInSpeakerDevice","audioChannel":1,
             "audioOffsetMs":-35,"audioEnergyAmount":0.75,"autoScenes":true,
             "autoScenePads":{"quiet":"sunset","medium":"chase","loud":"aurora"},"soundThresholds":{"medium":0.5,"drop":0.9},
             "stillInSilence":false,"streamDeckEnabled":false,"streamDeckBrightness":40,
             "output":{"driverID":"artnet","sacn":{},"dmxUSBPro":{}}}
            """#
        let p = try preferences(old)
        XCTAssertEqual(p.beatSource, .audio)
        XCTAssertEqual(p.scene, .chase)
        XCTAssertEqual(p.xdjDeck, 2)
        XCTAssertTrue(p.blackout)
        XCTAssertEqual(p.audioOffsetMs, -35)
        XCTAssertTrue(p.autoScenes)
        XCTAssertEqual(p.autoScenePads, AutoScenePads(quiet: .sunset, medium: .chase, loud: .aurora))
        XCTAssertEqual(p.autoThresholds, AutoThresholds(medium: 0.5, drop: 0.9))
        XCTAssertFalse(p.stillInSilence)
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p)), p)
    }

    func testASavedRekordboxSourceDecodesAndIsWrittenBackAsTheSameString() throws {
        let saved = #"""
            {"scene":"pulse","master":0.4,"energy":0.7,"subdivision":"one","startStopSync":false,"beatSource":"rekordbox",
             "xdjDeck":0,"outputEnabled":true,"blackout":false,"autoScenes":true,
             "output":{"driverID":"artnet","sacn":{},"dmxUSBPro":{}}}
            """#
        let p = try preferences(saved)
        XCTAssertEqual(p.beatSource, .rekordbox)
        XCTAssertEqual(p.scene, .pulse)
        XCTAssertTrue(p.autoScenes)

        let data = try JSONEncoder().encode(p)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(written["beatSource"] as? String, "rekordbox")
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data), p)
    }

    func testAnUnknownBeatSourceStillFallsBackToListen() throws {
        // A source of a later build, or a hand-edited file: the rest of the file is still read.
        let p = try preferences(#"{"scene":"chase","beatSource":"serato","xdjDeck":2,"autoScenes":true}"#)
        XCTAssertEqual(p.beatSource, .audio)
        XCTAssertEqual(p.beatSource, Preferences().beatSource)
        XCTAssertEqual(p.scene, .chase)
        XCTAssertEqual(p.xdjDeck, 2)
        XCTAssertTrue(p.autoScenes)
        XCTAssertEqual(try preferences(#"{"beatSource":"Rekordbox"}"#).beatSource, .audio, "the saved name is all lower case")
        XCTAssertEqual(try preferences(#"{"beatSource":7}"#).beatSource, .audio)
    }

    // MARK: A level taken from outside (the struct)

    func testTakingALevelSaysWhetherItChanged() {
        var auto = AutoScenes()
        XCTAssertEqual(auto.level, .quiet)
        XCTAssertFalse(auto.take(level: .quiet), "the level it already has")
        XCTAssertTrue(auto.take(level: .loud))
        XCTAssertEqual(auto.level, .loud)
        XCTAssertFalse(auto.take(level: .loud))
        XCTAssertTrue(auto.take(level: .medium))
        XCTAssertEqual(auto.level, .medium)
        XCTAssertTrue(auto.take(level: .quiet), "from any level to any other, with nothing to wait for")
        XCTAssertEqual(auto.level, .quiet)
    }

    func testAfterALevelTakenListenLeavesTheDropAfterItsHold() {
        var auto = AutoScenes()
        XCTAssertTrue(auto.take(level: .loud))
        var left: Double?
        for step in 0..<40 where left == nil {
            let beat = 100 + Double(step) / 10
            if auto.update(sound: .meter(0.3), beat: beat, active: true) == .quiet { left = beat }
        }
        XCTAssertEqual(left, 100 + AutoScenes.leaveLoudBeats, "as after a drop Listen found itself")
        XCTAssertEqual(auto.level, .quiet)
    }

    func testAfterALevelTakenTheBeatsBetweenTwoChangesStartAfresh() {
        var auto = AutoScenes()
        XCTAssertTrue(auto.take(level: .loud))
        XCTAssertTrue(auto.take(level: .quiet))
        // Listen takes over on a build: the change just taken counts from its first reading.
        var rose: Double?
        for step in 0..<200 where rose == nil {
            let beat = 50 + Double(step) / 10
            if auto.update(sound: .meter(0.7), beat: beat, active: true) == .medium { rose = beat }
        }
        XCTAssertEqual(rose, 50 + AutoScenes.minimumBeatsBetweenChanges, "not after the two beats of the hold alone")
    }

    func testALevelTakenForgetsAHoldInProgressAndADropStillStartsAtOnce() {
        var auto = AutoScenes()
        // Listen has heard a build for a beat and a half, half a beat short of its hold.
        for step in 0..<15 { XCTAssertNil(auto.update(sound: .meter(0.7), beat: Double(step) / 10, active: true)) }
        XCTAssertFalse(auto.take(level: .quiet))
        XCTAssertNil(auto.update(sound: .meter(0.7), beat: 1.5, active: true))
        XCTAssertNil(auto.update(sound: .meter(0.7), beat: 2.5, active: true), "the hold started again at beat 1.5")
        XCTAssertEqual(auto.update(sound: .meter(0.7), beat: 3.5, active: true), .medium)

        XCTAssertTrue(auto.take(level: .quiet))
        XCTAssertEqual(auto.update(sound: .meter(0.9), beat: 3.6, active: true), .loud, "a drop is never late")
    }

    // MARK: Auto on: the level given is the level

    func testTheLevelGivenStartsItsPadAtOnceAndOnlyOnce() {
        let session = makeSession()
        session.setAutoScenes(true)
        XCTAssertTrue(started.isEmpty, "rekordbox has said nothing yet")

        session.feedAutoLevel(.loud, active: true)
        XCTAssertEqual(started, [drop], "pad 6, the Drop, with the first report")
        XCTAssertEqual(session.autoLevel, .loud)
        XCTAssertEqual(session.prefs.scene, .respiro)
        hold(session, .loud)
        XCTAssertEqual(started.count, 1, "the same level again starts nothing")

        session.feedAutoLevel(.quiet, active: true)
        XCTAssertEqual(started, [drop, breakdown], "no beat to wait for on the way out of the drop")
        XCTAssertEqual(session.autoLevel, .quiet)
        session.feedAutoLevel(.medium, active: true)
        XCTAssertEqual(started, [drop, breakdown, build], "and none between two changes")
        XCTAssertEqual(session.autoLevel, .medium)
        session.feedAutoLevel(.loud, active: true)
        XCTAssertEqual(started, [drop, breakdown, build, drop])
        hold(session, .loud)
        XCTAssertEqual(started.count, 4)
        XCTAssertTrue(session.prefs.autoScenes, "its own changes never turn Auto off")
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .respiro))
    }

    func testTheLevelGivenStartsAPadLikeAPressDoes() {
        let pressed = makeSession()
        pressed.selectScene(.respiro)
        let pressCalls = engine.calls, pressLooks = engine.laserLooks.map { $0?.name }
        engine = RecordingShowEngine()
        let session = makeSession()
        session.setAutoScenes(true)
        session.feedAutoLevel(.loud, active: true)
        XCTAssertEqual(engine.calls, pressCalls)
        XCTAssertEqual(engine.laserLooks.map { $0?.name }, pressLooks)
        XCTAssertEqual(session.prefs.scene, pressed.prefs.scene)
        XCTAssertEqual(session.laserPad, pressed.laserPad)
    }

    func testAReportThatChangesNothingPublishesNothing() {
        let session = sessionFollowingABreakdown()
        session.feedAutoLevel(.loud, active: true)
        var published = 0
        session.onChange = { published += 1 }
        let calls = engine.calls, looks = engine.laserLooks.count, saves = scheduler.scheduled
        hold(session, .loud)
        hold(session, nil)
        XCTAssertEqual(published, 0, "thirty reports a second must not redraw the app")
        XCTAssertEqual(engine.calls, calls)
        XCTAssertEqual(engine.laserLooks.count, looks)
        XCTAssertEqual(scheduler.scheduled, saves)

        // The same with Auto off, and while the source follows nothing.
        session.setAutoScenes(false)
        published = 0
        hold(session, .loud)
        hold(session, .loud, active: false)
        hold(session, nil, active: false)
        XCTAssertEqual(published, 0)
        XCTAssertEqual(engine.calls, calls)
    }

    func testTheLevelIsReportedOnceWhenItChanges() {
        let session = sessionFollowingABreakdown()
        var levels: [AutoLevel] = []
        session.onChange = { [unowned session] in if levels.last != session.autoLevel { levels.append(session.autoLevel) } }
        hold(session, .loud)
        hold(session, .medium)
        hold(session, .quiet)
        XCTAssertEqual(levels, [.loud, .medium, .quiet])
    }

    func testAutoDoesNotStartAgainThePadThatIsAlreadyPlaying() {
        let session = makeSession()
        session.selectScene(.respiro)
        engine.calls = []
        session.setAutoScenes(true)
        session.feedAutoLevel(.loud, active: true)
        XCTAssertTrue(started.isEmpty, "pad 6 is playing and it is the Drop pad")
        XCTAssertTrue(session.prefs.autoScenes)
        session.feedAutoLevel(.quiet, active: true)
        XCTAssertEqual(started, [breakdown])
    }

    // MARK: Auto off

    func testWithAutoOffTheLevelFollowsAndNothingStarts() {
        let session = makeSession()
        var levels: [AutoLevel] = []
        session.onChange = { [unowned session] in if levels.last != session.autoLevel { levels.append(session.autoLevel) } }
        hold(session, .medium)
        XCTAssertEqual(session.autoLevel, .medium)
        hold(session, .loud)
        XCTAssertEqual(session.autoLevel, .loud)
        XCTAssertEqual(levels, [.medium, .loud], "the screen shows the part of the track also while Auto is off")
        XCTAssertTrue(engine.calls.isEmpty, "and nothing is started")
        XCTAssertFalse(session.prefs.autoScenes)
        XCTAssertEqual(session.prefs.scene, .ambra)
    }

    func testTurningAutoOnWhileRekordboxFollowsATrackStartsThePadOfTheCurrentLevel() {
        let session = makeSession()
        hold(session, .loud)
        session.setAutoScenes(true)
        XCTAssertEqual(started, [drop])
        hold(session, .loud)
        XCTAssertEqual(started.count, 1)
        session.feedAutoLevel(.quiet, active: true)
        XCTAssertEqual(started, [drop, breakdown])
    }

    // MARK: A source that follows no track

    func testAnInactiveSourceStartsNothingEvenWhenTheLevelChanges() {
        let session = sessionFollowingABreakdown()
        hold(session, .loud, active: false)
        XCTAssertEqual(started, [breakdown], "nothing plays in rekordbox: the scene stays")
        XCTAssertEqual(session.autoLevel, .loud, "the level is kept all the same")
        XCTAssertTrue(session.prefs.autoScenes)

        session.feedAutoLevel(.loud, active: true)
        XCTAssertEqual(started, [breakdown, drop], "the pad that waited starts when the source follows a track again")
        hold(session, .loud)
        XCTAssertEqual(started.count, 2)
    }

    func testThePadThatWaitedAlsoStartsOnAReportWithoutALevel() {
        let session = sessionFollowingABreakdown()
        session.feedAutoLevel(.medium, active: false)
        XCTAssertEqual(started, [breakdown])
        session.feedAutoLevel(nil, active: true)
        XCTAssertEqual(started, [breakdown, build])
    }

    func testAutoSwitchedOnWhileTheSourceIsInactiveWaitsForIt() {
        let session = makeSession()
        session.selectScene(.chase)
        engine.calls = []
        hold(session, .loud, active: false)
        session.setAutoScenes(true)
        XCTAssertTrue(started.isEmpty, "rekordbox follows no track: the scene stays")
        hold(session, .loud, active: false)
        XCTAssertTrue(started.isEmpty)
        session.feedAutoLevel(.loud, active: true)
        XCTAssertEqual(started, [drop], "the first report with a track starts the pad, though the level is not new")
    }

    func testASourceThatStopsAndComesBackOnTheSameLevelStartsNothing() {
        let session = sessionFollowingABreakdown()
        session.feedAutoLevel(.loud, active: true)
        hold(session, .loud, active: false)
        hold(session, nil, active: false)
        hold(session, .loud)
        XCTAssertEqual(started, [breakdown, drop], "the Drop pad never stopped playing")
    }

    // MARK: No level

    func testAReportWithoutALevelChangesNothing() {
        let session = sessionFollowingABreakdown()
        session.feedAutoLevel(.loud, active: true)
        hold(session, nil)
        XCTAssertEqual(session.autoLevel, .loud)
        XCTAssertEqual(started, [breakdown, drop])
        XCTAssertTrue(session.prefs.autoScenes)

        let off = makeSession()
        hold(off, nil)
        XCTAssertEqual(off.autoLevel, .quiet)
        XCTAssertFalse(off.prefs.autoScenes)
        XCTAssertEqual(started, [breakdown, drop], "and nothing starts with Auto off either")
    }

    // MARK: The user takes over

    func testAPadPressedByHandStillTurnsAutoOff() {
        let session = sessionFollowingABreakdown()
        session.feedAutoLevel(.loud, active: true)
        session.selectScene(.chase)
        XCTAssertFalse(session.prefs.autoScenes)
        XCTAssertEqual(session.prefs.scene, .chase)
        engine.calls = []
        hold(session, .quiet)
        hold(session, .medium)
        hold(session, .loud)
        XCTAssertTrue(engine.calls.isEmpty, "the pad the user pressed keeps playing through every part of the track")
        XCTAssertEqual(session.autoLevel, .loud, "the level is still read")
        XCTAssertFalse(session.prefs.autoScenes)
        scheduler.fire()
        XCTAssertEqual(store.preferences.last?.autoScenes, false)
    }

    func testAPersonalSceneAndBuildDropTurnAutoOffToo() {
        let session = sessionFollowingABreakdown()
        session.useCustomScene(CustomScene(name: "Mine", base: .pulse))
        XCTAssertFalse(session.prefs.autoScenes)
        engine.calls = []
        hold(session, .loud)
        XCTAssertTrue(engine.calls.isEmpty)

        engine = RecordingShowEngine()
        let held = sessionFollowingABreakdown()
        held.setBuildDropHeld(true)
        XCTAssertFalse(held.prefs.autoScenes)
        held.setBuildDropHeld(false)
        engine.calls = []
        hold(held, .quiet)
        XCTAssertTrue(engine.calls.isEmpty, "the Drop the user released keeps playing")
    }

    // MARK: Stopped, paused, editing, blackout

    func testPauseKeepsAutoOnAndNothingStartsUntilPlay() {
        let session = sessionFollowingABreakdown()
        session.pauseShow()
        XCTAssertEqual(engine.calls.last, "stop")
        // The snapshot still shows the scene for a frame: Auto must not undo the pause.
        session.feedAutoLevel(.loud, active: true)
        XCTAssertEqual(engine.calls.last, "stop")
        session.snapshot = stoppedSnapshot()
        hold(session, .loud)
        hold(session, .medium)
        XCTAssertEqual(engine.calls.last, "stop", "paused stays dark, whatever the track does")
        XCTAssertEqual(started, [breakdown])
        XCTAssertTrue(session.prefs.autoScenes)

        session.play()
        XCTAssertEqual(started, [breakdown, build], "Play starts the pad of the part that plays now")
        XCTAssertTrue(session.prefs.autoScenes)
    }

    func testStopTurnsAutoOffAndNothingStartsAfterIt() {
        let session = sessionFollowingABreakdown()
        session.stopShow()
        XCTAssertFalse(session.prefs.autoScenes)
        XCTAssertEqual(engine.calls.last, "stop")
        session.feedAutoLevel(.loud, active: true)
        session.snapshot = stoppedSnapshot()
        hold(session, .loud)
        hold(session, .quiet)
        XCTAssertEqual(engine.calls.last, "stop")
        XCTAssertEqual(started, [breakdown])
    }

    func testAutoLeftOnStaysDarkAtLaunchUntilPlay() {
        var prefs = Preferences()
        prefs.autoScenes = true
        prefs.scene = .chase
        prefs.beatSource = .rekordbox
        let session = makeSession(prefs: prefs)
        session.applyLaunchState()
        session.holdUntilPlay()
        engine.calls = []
        hold(session, .loud)
        session.snapshot = stoppedSnapshot()
        hold(session, .loud)
        hold(session, .medium)
        XCTAssertTrue(engine.calls.isEmpty, "nothing moves until Play")

        session.play()
        XCTAssertEqual(started, [build], "Auto is on: Play starts with the part that plays")
        XCTAssertTrue(session.prefs.autoScenes)
    }

    func testNothingStartsWhileTheSceneEditorIsOpen() {
        let session = sessionFollowingABreakdown()
        XCTAssertTrue(session.beginEditing())
        engine.calls = []
        hold(session, .loud)
        hold(session, .medium)
        XCTAssertTrue(started.isEmpty, "the editor's preview is not replaced")
        XCTAssertTrue(session.cancelEditing())
        XCTAssertTrue(session.prefs.autoScenes)
        session.feedAutoLevel(.medium, active: true)
        XCTAssertEqual(started, [build], "back in the show, the pad that waited starts")
    }

    func testBlackoutStaysOnWhileTheLevelsChange() {
        let session = sessionFollowingABreakdown()
        session.blackoutOn()
        engine.calls = []
        hold(session, .loud)
        hold(session, .quiet)
        XCTAssertTrue(session.prefs.blackout)
        XCTAssertFalse(engine.calls.contains { $0.hasPrefix("blackout") }, "Auto never touches blackout")
        XCTAssertEqual(started, [drop, breakdown], "the right scene is there when blackout ends")
    }

    // MARK: Back to Listen

    func testAfterALevelGivenListenLeavesTheDropOnlyAfterItsHold() {
        let session = sessionFollowingABreakdown()
        session.feedAutoLevel(.loud, active: true)
        XCTAssertEqual(started, [breakdown, drop])

        XCTAssertEqual(AutoScenes.leaveLoudBeats, 1)
        listen(session, 0.3, beats: 0.9)
        XCTAssertEqual(started.count, 2, "a quiet reading does not end the drop at once")
        XCTAssertEqual(session.autoLevel, .loud)
        listen(session, 0.3, beats: 0.3)
        XCTAssertEqual(started, [breakdown, drop, breakdown], "it ends after one beat, as after a drop Listen found itself")
        XCTAssertEqual(session.autoLevel, .quiet)
        XCTAssertTrue(session.prefs.autoScenes)
    }
}
