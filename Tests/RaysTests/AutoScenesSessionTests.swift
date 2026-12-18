import XCTest
@testable import RaysOutput
@testable import RaysCore
@testable import RaysControl
@testable import RaysEngine

/// Auto in the session: the music starts the pads, the user takes over with a pad and hands the
/// choice back with the Auto control.
@MainActor
final class AutoScenesSessionTests: XCTestCase {
    private var engine = RecordingShowEngine()
    private var store = FakeShowStore()
    private var presets = FakePresetStore()
    private var scheduler = ManualSaveScheduler()
    /// The beat of the next reading, so every feed continues where the last one ended.
    private var beat = 0.0

    private func makeSession(bank: String = "house", prefs: Preferences = Preferences()) -> ShowSession {
        let name = "AutoScenesSessionTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        let defaults = UserDefaults(suiteName: name)!
        defaults.set(bank, forKey: DefaultsKey.sceneBank)
        return ShowSession(
            engine: engine, store: store, presets: presets, defaults: defaults, saveScheduler: scheduler, preferences: prefs,
            showSettings: ShowSettings())
    }

    /// Music at `level` on the meter (with bass, unless `bass` is false) for `beats` beats, reported
    /// ten times a beat.
    private func music(_ session: ShowSession, _ level: Double, bass: Bool = true, beats: Double = 0.1, active: Bool = true) {
        for _ in 0..<Int((beats * 10).rounded()) {
            session.feedAutoScenes(sound: .meter(level, bass: bass), beat: beat, active: active)
            beat += 0.1
        }
    }

    /// Nothing plays for `beats` beats. The listener's reading stays where the music left it, marked
    /// silent, and the app reports that it hears nothing.
    private func silence(_ session: ShowSession, after level: Double, beats: Double) {
        for _ in 0..<Int((beats * 10).rounded()) {
            session.feedAutoScenes(sound: .meter(level, silent: true), beat: beat, active: false)
            beat += 0.1
        }
    }

    /// The scenes the engine was asked to start, in order.
    private var started: [String] {
        engine.calls.filter { $0.hasPrefix("scene ") || $0.hasPrefix("custom ") || $0.hasPrefix("buildDrop") }
    }

    private func stoppedSnapshot() -> EngineSnapshot {
        var snap = EngineSnapshot()
        snap.stopped = true
        return snap
    }

    // MARK: On and off

    func testAutoIsOffByDefaultAndTheMusicStartsNothing() {
        let session = makeSession()
        XCTAssertFalse(session.prefs.autoScenes)
        music(session, 0.9, beats: 16)
        XCTAssertTrue(engine.calls.isEmpty)
        XCTAssertEqual(session.prefs.scene, .ambra)
    }

    func testTurningAutoOnPlaysThePadOfTheCurrentLevelAtOnce() {
        let session = makeSession()
        music(session, 0.9)
        session.setAutoScenes(true)
        XCTAssertTrue(session.prefs.autoScenes)
        XCTAssertEqual(session.autoLevel, .loud)
        XCTAssertEqual(started, ["scene respiro look=none immediate=false"], "pad 6, the Drop, with no two beats to wait")
        XCTAssertEqual(session.prefs.scene, .respiro)
    }

    func testTurningAutoOnDuringAQuietPartPlaysPadOne() {
        let session = makeSession()
        session.selectScene(.chase)
        engine.calls = []
        music(session, 0.3)
        session.setAutoScenes(true)
        XCTAssertEqual(session.autoLevel, .quiet)
        XCTAssertEqual(started, ["scene ambra look=none immediate=false"])
    }

    func testAutoIsSavedWithThePreferences() {
        let session = makeSession()
        session.setAutoScenes(true)
        scheduler.fire()
        XCTAssertEqual(store.preferences.last?.autoScenes, true)
        session.setAutoScenes(false)
        scheduler.fire()
        XCTAssertEqual(store.preferences.last?.autoScenes, false)
        XCTAssertFalse(session.prefs.autoScenes)
    }

    func testSettingAutoToWhatItAlreadyIsDoesNothing() {
        let session = makeSession()
        music(session, 0.9)
        session.setAutoScenes(true)
        engine.calls = []
        let saves = scheduler.scheduled
        session.setAutoScenes(true)
        XCTAssertTrue(engine.calls.isEmpty, "the pad is not started again")
        XCTAssertEqual(scheduler.scheduled, saves)
    }

    // MARK: Following the music

    func testAutoFollowsTheMusicAndStaysOn() {
        let session = makeSession()
        music(session, 0.3)
        session.setAutoScenes(true)
        XCTAssertEqual(started, ["scene ambra look=none immediate=false"])

        music(session, 0.3, beats: 16)
        XCTAssertEqual(started.count, 1, "nothing changes while the music stays quiet")

        music(session, 0.9)
        XCTAssertEqual(started.last, "scene respiro look=none immediate=false", "the drop starts with the first loud reading")
        XCTAssertEqual(session.autoLevel, .loud)

        music(session, 0.3, beats: 0.9)
        XCTAssertEqual(started.count, 2, "the drop is left after one beat")
        music(session, 0.3, beats: 0.3)
        XCTAssertEqual(started.last, "scene ambra look=none immediate=false")
        XCTAssertEqual(session.autoLevel, .quiet)

        music(session, 0.7, beats: 6)
        XCTAssertEqual(started.count, 3, "eight beats between two changes")
        music(session, 0.7, beats: 3)
        XCTAssertEqual(started.last, "scene pulse look=none immediate=false", "pad 3 for the medium parts")
        XCTAssertEqual(session.autoLevel, .medium)
        XCTAssertEqual(started.count, 4)
        XCTAssertTrue(session.prefs.autoScenes, "its own changes never turn Auto off")
        XCTAssertEqual(session.prefs.scene, .pulse)
    }

    func testWithoutMusicAutoLeavesTheSceneAlone() {
        let session = makeSession()
        music(session, 0.3)
        session.setAutoScenes(true)
        engine.calls = []
        music(session, 0.9, beats: 32, active: false)
        XCTAssertTrue(engine.calls.isEmpty, "no sound: nothing changes")
        XCTAssertTrue(session.prefs.autoScenes)
        XCTAssertEqual(session.autoLevel, .quiet)
    }

    func testSilenceLeavesTheSceneAndTheLevelAlone() {
        let session = makeSession()
        music(session, 0.9)
        session.setAutoScenes(true)
        XCTAssertEqual(started, ["scene respiro look=none immediate=false"])
        // The music is cut in the drop: the reading holds, marked silent.
        silence(session, after: 0.9, beats: 32)
        XCTAssertEqual(started.count, 1, "silence is not a quiet part")
        XCTAssertEqual(session.autoLevel, .loud)
        // A reading marked silent changes nothing either, whatever the app says about hearing.
        for _ in 0..<160 {
            session.feedAutoScenes(sound: .meter(0.2, silent: true), beat: beat, active: true)
            beat += 0.1
        }
        XCTAssertEqual(started.count, 1)
        XCTAssertEqual(session.autoLevel, .loud)
        XCTAssertTrue(session.prefs.autoScenes)

        music(session, 0.9, beats: 8)
        XCTAssertEqual(started.count, 1, "the drop comes back: its pad is still the one playing")
        music(session, 0.3, beats: 1.2)
        XCTAssertEqual(started.last, "scene ambra look=none immediate=false", "and the music is followed as before")
    }

    func testALoudBuildWithoutBassPlaysTheMediumPadAndTheBassStartsTheDrop() {
        let session = makeSession()
        music(session, 0.3)
        session.setAutoScenes(true)
        XCTAssertEqual(started, ["scene ambra look=none immediate=false"])
        music(session, 0.9, bass: false, beats: 1.9)
        XCTAssertEqual(started.count, 1)
        music(session, 0.9, bass: false, beats: 0.3)
        XCTAssertEqual(started.last, "scene pulse look=none immediate=false", "loud without bass is the build")
        XCTAssertEqual(session.autoLevel, .medium)
        music(session, 0.9, bass: false, beats: 32)
        XCTAssertEqual(started.count, 2)

        music(session, 0.9)
        XCTAssertEqual(started.last, "scene respiro look=none immediate=false", "the first reading with bass is the drop")
        music(session, 0.9, bass: false, beats: 0.9)
        XCTAssertEqual(started.count, 3)
        music(session, 0.9, bass: false, beats: 0.3)
        XCTAssertEqual(started.last, "scene pulse look=none immediate=false", "the bass is killed: back to the build after one beat")
        XCTAssertTrue(session.prefs.autoScenes)
    }

    func testAMomentWithoutMusicDoesNotMakeAutoPickAgain() {
        let session = makeSession()
        music(session, 0.9)
        session.setAutoScenes(true)
        XCTAssertEqual(started.count, 1)
        // The sound is lost for a moment while the reading is between the levels.
        music(session, 0.75, beats: 1)
        music(session, 0.75, beats: 1, active: false)
        music(session, 0.75, beats: 16)
        XCTAssertEqual(started.count, 1, "0.75 is still loud on the way down; a new start would have picked medium")
        XCTAssertEqual(session.autoLevel, .loud)
    }

    func testTurningAutoOnWithoutMusicWaitsAndPicksWhenTheMusicArrives() {
        let session = makeSession()
        session.selectScene(.chase)
        engine.calls = []
        session.setAutoScenes(true)
        XCTAssertTrue(session.prefs.autoScenes)
        XCTAssertTrue(started.isEmpty, "nothing is known about the music: the scene stays")
        music(session, 0.9, beats: 4, active: false)
        XCTAssertTrue(started.isEmpty)

        music(session, 0.7)
        XCTAssertEqual(started, ["scene pulse look=none immediate=false"], "the first reading of music picks, with no hold")
        XCTAssertEqual(session.autoLevel, .medium)
    }

    func testAutoDoesNotStartAgainThePadThatIsAlreadyPlaying() {
        let session = makeSession()
        session.selectScene(.ambra)
        engine.calls = []
        music(session, 0.3)
        session.setAutoScenes(true)
        XCTAssertTrue(started.isEmpty, "pad 1 is playing and it is the quiet pad")
        XCTAssertTrue(session.prefs.autoScenes)
        music(session, 0.9)
        XCTAssertEqual(started, ["scene respiro look=none immediate=false"])
    }

    func testTheLevelIsReadAndReportedAlsoWhileAutoIsOff() {
        let session = makeSession()
        var levels: [AutoLevel] = []
        session.onChange = { [unowned session] in if levels.last != session.autoLevel { levels.append(session.autoLevel) } }
        music(session, 0.9)
        music(session, 0.9, beats: 8)
        music(session, 0.3, beats: 12)
        XCTAssertEqual(levels, [.loud, .quiet], "the meter in Setup shows what Auto would do")
        XCTAssertTrue(engine.calls.isEmpty, "and nothing is started")
        XCTAssertFalse(session.prefs.autoScenes)
    }

    func testTheLevelIsReportedWhenItChanges() {
        let session = makeSession()
        music(session, 0.3)
        session.setAutoScenes(true)
        var levels: [AutoLevel] = []
        session.onChange = { [unowned session] in if levels.last != session.autoLevel { levels.append(session.autoLevel) } }
        music(session, 0.9)
        music(session, 0.9, beats: 8)
        music(session, 0.3, beats: 12)
        XCTAssertEqual(levels, [.loud, .quiet])
    }

    // MARK: The same path as a pad press

    func testAutoStartsAPadLikeAPressDoes() {
        // What a press of pad 6 asks of the engine and leaves in the session…
        let pressed = makeSession()
        pressed.selectScene(.respiro)
        let pressCalls = engine.calls, pressLooks = engine.laserLooks.map { $0?.name }
        // …is what Auto asks for a drop.
        engine = RecordingShowEngine()
        let session = makeSession()
        session.setAutoScenes(true)
        music(session, 0.9)
        XCTAssertEqual(engine.calls, pressCalls)
        XCTAssertEqual(engine.laserLooks.map { $0?.name }, pressLooks)
        XCTAssertEqual(session.prefs.scene, pressed.prefs.scene)
        XCTAssertEqual(session.prefs.subdivision, pressed.prefs.subdivision)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .respiro))
        XCTAssertEqual(session.laserPad, pressed.laserPad)
    }

    func testTheLaserLookOfThePadFollows() {
        let session = makeSession()
        session.applyLaunchState()
        let looks = session.laserSettings
        let drop = looks.look(for: LaserPad(bank: .house, slot: .respiro))
        let quiet = looks.look(for: LaserPad(bank: .house, slot: .ambra))
        XCTAssertNotNil(drop)
        XCTAssertNotEqual(drop?.id, quiet?.id, "the two pads have different looks, so the test proves the switch")
        music(session, 0.3)
        session.setAutoScenes(true)
        music(session, 0.9)
        XCTAssertEqual(engine.laserLooks.last??.id, drop?.id)
        music(session, 0.3, beats: 12)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .ambra))
        XCTAssertEqual(engine.laserLooks.last??.id, quiet?.id)
    }

    func testAutoPlaysTheEditedLookOfAPad() {
        let edit = presets.upsert(CustomScene(name: "My drop", presetSlot: .respiro, presetBank: .house, base: .respiro, energy: 0.9))
        let session = makeSession()
        session.setAutoScenes(true)
        music(session, 0.9)
        XCTAssertEqual(session.activeCustomSceneID, edit.id)
        XCTAssertEqual(started, ["scene respiro look=My drop immediate=false"])
        XCTAssertEqual(session.prefs.energy, 0.9, "the edit's own Energy, as when the pad is pressed")
    }

    func testAutoPlaysThePadsOfTheSelectedBank() {
        let session = makeSession(bank: "club")
        session.setAutoScenes(true)
        music(session, 0.9)
        XCTAssertEqual(session.activeCustomSceneID, ClubSceneBank.scene(for: .respiro).id, "the Club Drop, not the House one")
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: .respiro))

        session.setSceneBank(.house)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: .respiro), "choosing a bank starts nothing")
        XCTAssertTrue(session.prefs.autoScenes)
        music(session, 0.3, beats: 12)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .ambra), "the next change takes the pad of the bank shown")
        XCTAssertNil(session.activeCustomSceneID)
    }

    // MARK: A bank that shows fewer pads

    /// The six slots in on-screen order: slot 1 is `ambra`, slot 6 is `respiro`.
    private func slot(_ number: Int) -> SceneID { SceneID.allCases[number - 1] }

    func testInTheEDMBankEverySlotStartsOneOfItsFourPads() {
        let session = makeSession(bank: "club")
        XCTAssertEqual(session.sceneBankInfo.pads, [slot(1), slot(5), slot(6), slot(4)])
        // Slots 2 and 3 are not shown: they start pads 1 and 5.
        for (asked, pad) in [(1, 1), (2, 1), (3, 5), (4, 4), (5, 5), (6, 6)] {
            session.selectScene(slot(asked))
            XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: slot(pad)), "slot \(asked)")
            XCTAssertEqual(session.activeCustomSceneID, FactoryScenes.scene(for: slot(pad), in: .club).id, "slot \(asked)")
            XCTAssertEqual(session.prefs.scene, FactoryScenes.scene(for: slot(pad), in: .club).base, "slot \(asked)")
            XCTAssertEqual(engine.looks.last??.presetSlot, slot(pad), "slot \(asked)")
        }
        session.perform(.scene(slot(3)))
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: slot(5)), "a MIDI pad or a key is a slot too")
        session.perform(.scene(slot(4)))
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: slot(4)), "slot 4 is Drop 2")
        XCTAssertEqual(session.activeCustomSceneID, ClubSceneBank.scene(for: .chase).id)
    }

    func testInTheHouseBankEverySlotStartsItself() {
        let session = makeSession()
        XCTAssertEqual(session.sceneBankInfo.pads, SceneID.allCases)
        for asked in SceneID.allCases {
            session.selectScene(asked)
            XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: asked))
            XCTAssertEqual(session.prefs.scene, asked)
            XCTAssertEqual(started.last, "scene \(asked) look=none immediate=false")
        }
    }

    func testAutosSavedPadsStartBreakdownBuildAndDropInTheEDMBank() {
        // Pads 1, 3 and 6, as saved before the bank had three pads.
        let session = makeSession(bank: "club")
        XCTAssertEqual(session.prefs.autoScenePads, AutoScenePads(quiet: slot(1), medium: slot(3), loud: slot(6)))
        music(session, 0.3)
        session.setAutoScenes(true)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: slot(1)), "Breakdown")
        music(session, 0.7, beats: 3)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: slot(5)), "pad 3 is not shown: Build stands in")
        XCTAssertEqual(session.activeCustomSceneID, FactoryScenes.scene(for: slot(5), in: .club).id)
        music(session, 0.9)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: slot(6)), "Drop")
        XCTAssertEqual(session.prefs.autoScenePads, AutoScenePads(), "the saved pads are not rewritten")
        XCTAssertTrue(session.prefs.autoScenes)
    }

    func testAutoDoesNotStartAgainAPadThatStandsInForTwoLevels() {
        var prefs = Preferences()
        prefs.autoScenePads = AutoScenePads(quiet: slot(5), medium: slot(3), loud: slot(6))
        let session = makeSession(bank: "club", prefs: prefs)
        music(session, 0.3)
        session.setAutoScenes(true)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: slot(5)))
        let count = started.count
        music(session, 0.7, beats: 12)
        XCTAssertEqual(session.autoLevel, .medium)
        XCTAssertEqual(started.count, count, "slots 5 and 3 are both Build: it keeps playing")
        var pads = session.prefs.autoScenePads
        pads.medium = slot(5)
        session.setAutoScenePads(pads)
        XCTAssertEqual(started.count, count, "and choosing Build by its own slot starts nothing either")
    }

    func testABankOfTheUserMadeFromTheEDMBankShowsTheSamePads() throws {
        let bank = try XCTUnwrap(presets.addSceneBank(name: "Mine", origin: .club))
        let session = makeSession(bank: bank.id.rawValue)
        XCTAssertEqual(session.sceneBank, bank.id)
        session.selectScene(slot(2))
        XCTAssertEqual(session.laserPad, LaserPad(bank: bank.id, slot: slot(1)))
        XCTAssertEqual(session.activeCustomSceneID, FactoryScenes.scene(for: slot(1), in: bank).id)
        session.setAutoScenes(true)
        music(session, 0.7)
        XCTAssertEqual(session.laserPad, LaserPad(bank: bank.id, slot: slot(5)))
    }

    func testPlayInTheEDMBankStartsThePadThatStandsInForTheSavedSlot() {
        var prefs = Preferences()
        prefs.scene = slot(3)
        let session = makeSession(bank: "club", prefs: prefs)
        session.applyLaunchState()
        session.holdUntilPlay()
        session.snapshot = stoppedSnapshot()
        session.play()
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: slot(5)))
        XCTAssertEqual(session.prefs.scene, FactoryScenes.scene(for: slot(5), in: .club).base)
    }

    func testEditingAndCopyingASlotOfTheEDMBankWorkOnThePadThatStandsIn() {
        let session = makeSession(bank: "club")
        for (asked, pad) in [(2, 1), (3, 5), (4, 4)] {
            let original = FactoryScenes.scene(for: slot(pad), in: .club)
            XCTAssertEqual(session.factoryScene(slot(asked)), original, "slot \(asked)")
            XCTAssertEqual(session.presetScene(slot(asked)), original, "slot \(asked)")
            XCTAssertEqual(session.presetLook(slot(asked)), original, "slot \(asked)")
            XCTAssertEqual(session.presetDraft(slot(asked)), original, "slot \(asked)")
            XCTAssertEqual(session.sceneTitle(slot(asked)), original.name, "slot \(asked)")
            let copy = session.presetCopyDraft(slot(asked))
            XCTAssertEqual(copy.program, original.program, "slot \(asked)")
            XCTAssertNil(copy.presetSlot)
        }

        // An edit of Build is what slots 3 and 5 show and play, and what "Restore original" removes.
        var draft = session.presetDraft(slot(3))
        XCTAssertEqual(draft.presetSlot, slot(5))
        draft.name = "My build"
        XCTAssertTrue(session.beginEditing())
        XCTAssertTrue(session.finishEditing(draft))
        XCTAssertEqual(presets.preset(slot(5), bank: .club)?.name, "My build")
        XCTAssertNil(presets.preset(slot(3), bank: .club), "nothing is saved on a slot the bank does not show")
        for asked in [3, 5] {
            XCTAssertEqual(session.sceneTitle(slot(asked)), "My build")
            XCTAssertEqual(session.presetLook(slot(asked))?.name, "My build")
        }
        XCTAssertEqual(session.sceneTitle(slot(4)), "Drop 2", "slot 4 is a pad of its own")
        session.selectScene(slot(1))
        session.selectScene(slot(3))
        XCTAssertEqual(started.last, "scene \(draft.base) look=My build immediate=false")
        session.resetPreset(slot(3))
        XCTAssertNil(presets.preset(slot(5), bank: .club), "the edit is gone")
        XCTAssertEqual(session.activeCustomSceneID, FactoryScenes.scene(for: slot(5), in: .club).id, "and the original took over")
    }

    func testAnEditSavedOnASlotTheEDMBankNoLongerShowsIsKeptAndNotPlayed() {
        // Saved when the bank had six pads.
        let old = presets.upsert(CustomScene(name: "Old pad 3", presetSlot: slot(3), presetBank: .club, base: slot(3)))
        let session = makeSession(bank: "club")
        session.selectScene(slot(3))
        XCTAssertEqual(session.activeCustomSceneID, FactoryScenes.scene(for: slot(5), in: .club).id, "Build plays, not the old pad")
        session.resetPreset(slot(3))
        XCTAssertEqual(presets.scene(id: old.id)?.name, "Old pad 3", "the file still holds it")
    }

    func testAnEditOfASlotTheEDMBankNoLongerShowsIsNotBroughtBackAtLaunch() {
        // The edit of pad 3 was playing when an older build quit.
        let old = presets.upsert(CustomScene(name: "Old pad 3", presetSlot: slot(3), presetBank: .club, base: slot(3)))
        let shown = presets.upsert(CustomScene(name: "My drop", presetSlot: slot(6), presetBank: .club, base: slot(6)))
        func relaunched(playing id: UUID) -> ShowSession {
            let name = "AutoScenesSessionTests.restore.\(UUID().uuidString)"
            addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
            let defaults = UserDefaults(suiteName: name)!
            defaults.set("club", forKey: DefaultsKey.sceneBank)
            defaults.set(id.uuidString, forKey: DefaultsKey.customScene)
            let session = ShowSession(
                engine: engine, store: store, presets: presets, defaults: defaults, saveScheduler: scheduler,
                preferences: Preferences(), showSettings: ShowSettings())
            session.applyLaunchState()
            session.restoreLastCustomScene()
            return session
        }
        let session = relaunched(playing: old.id)
        XCTAssertNil(session.activeCustomSceneID, "the bank has no pad 3 any more")
        XCTAssertNotEqual(session.laserPad, LaserPad(bank: .club, slot: slot(3)))
        XCTAssertEqual(presets.scene(id: old.id)?.name, "Old pad 3", "the file still holds it")

        let kept = relaunched(playing: shown.id)
        XCTAssertEqual(kept.activeCustomSceneID, shown.id, "an edit of a pad the bank shows comes back as before")
        XCTAssertEqual(kept.laserPad, LaserPad(bank: .club, slot: slot(6)))
    }

    func testALaserLookGivenToASlotOfTheEDMBankGoesToThePadThatStandsIn() throws {
        let session = makeSession(bank: "club")
        let look = try XCTUnwrap(session.laserSettings.looks.last)
        session.assignLaserLook(look.id, toBank: .club, slot: slot(3))
        XCTAssertEqual(session.laserSettings.look(for: LaserPad(bank: .club, slot: slot(5)))?.id, look.id)
        session.selectScene(slot(3))
        XCTAssertEqual(session.laserLook?.id, look.id, "slot 3 plays Build with Build's look")
        XCTAssertEqual(engine.laserLooks.last??.id, look.id)

        // The House bank is selected by name, whatever bank is shown: its slots stay themselves.
        var expected = session.laserSettings
        expected.assign(look.id, bank: .house, slot: slot(3))
        session.assignLaserLook(look.id, toBank: .house, slot: slot(3))
        XCTAssertEqual(session.laserSettings, expected)
        XCTAssertEqual(session.laserSettings.look(for: LaserPad(bank: .house, slot: slot(3)))?.id, look.id)
    }

    // MARK: Pads and thresholds

    func testThePadsOfTheLevelsCanBeChosen() {
        let session = makeSession()
        session.setAutoScenePads(AutoScenePads(quiet: .sunset, medium: .chase, loud: .aurora))
        XCTAssertEqual(session.prefs.autoScenePads.medium, .chase)
        scheduler.fire()
        XCTAssertEqual(store.preferences.last?.autoScenePads, AutoScenePads(quiet: .sunset, medium: .chase, loud: .aurora))
        XCTAssertTrue(started.isEmpty, "Auto is off: choosing pads starts nothing")

        music(session, 0.3)
        session.setAutoScenes(true)
        XCTAssertEqual(started.last, "scene sunset look=none immediate=false")
        music(session, 0.9)
        XCTAssertEqual(started.last, "scene aurora look=none immediate=false")
    }

    func testChoosingAnotherPadForTheLevelThatPlaysSwitchesAtOnce() {
        let session = makeSession()
        music(session, 0.3)
        session.setAutoScenes(true)
        XCTAssertEqual(started, ["scene ambra look=none immediate=false"])
        var pads = session.prefs.autoScenePads
        pads.loud = .chase
        session.setAutoScenePads(pads)
        XCTAssertEqual(started.count, 1, "the loud pad is not the one playing")
        pads.quiet = .sunset
        session.setAutoScenePads(pads)
        XCTAssertEqual(started.last, "scene sunset look=none immediate=false")
        XCTAssertTrue(session.prefs.autoScenes)
    }

    func testMovedThresholdsAreSavedAndUsed() {
        let session = makeSession()
        session.setAutoThresholds(AutoThresholds(medium: 0.5, drop: 0.9))
        XCTAssertEqual(session.prefs.autoThresholds, AutoThresholds(medium: 0.5, drop: 0.9))
        scheduler.fire()
        XCTAssertEqual(store.preferences.last?.autoThresholds, AutoThresholds(medium: 0.5, drop: 0.9))

        music(session, 0.3)
        session.setAutoScenes(true)
        music(session, 0.85, beats: 6)
        XCTAssertEqual(session.autoLevel, .medium, "0.85 was a drop with the defaults")
        XCTAssertEqual(started.last, "scene pulse look=none immediate=false")
        music(session, 0.92)
        XCTAssertEqual(session.autoLevel, .loud)
    }

    func testSavedThresholdsAreUsedFromTheStart() {
        var prefs = Preferences()
        prefs.autoThresholds = AutoThresholds(medium: 0.1, drop: 0.3)
        let session = makeSession(prefs: prefs)
        music(session, 0.35)
        XCTAssertEqual(session.autoLevel, .loud, "0.35 is a quiet part with the defaults")
    }

    func testMovingAThresholdStartsNothingByItself() {
        let session = makeSession()
        music(session, 0.75)
        session.setAutoScenes(true)
        XCTAssertEqual(session.autoLevel, .medium)
        engine.calls = []
        var moved = session.prefs.autoThresholds
        moved.setDrop(0.7)
        session.setAutoThresholds(moved)
        XCTAssertTrue(started.isEmpty, "dragging a marker is not a reading of the music")
        music(session, 0.75)
        XCTAssertEqual(started, ["scene respiro look=none immediate=false"], "the next reading is judged with it")
    }

    // MARK: What turns Auto off

    private func sessionWithAutoOn() -> ShowSession {
        let session = makeSession()
        music(session, 0.3)
        session.setAutoScenes(true)
        XCTAssertTrue(session.prefs.autoScenes)
        return session
    }

    func testAScenePadTurnsAutoOff() {
        let session = sessionWithAutoOn()
        session.selectScene(.chase)
        XCTAssertFalse(session.prefs.autoScenes)
        XCTAssertEqual(session.prefs.scene, .chase)
        engine.calls = []
        music(session, 0.9, beats: 16)
        XCTAssertTrue(engine.calls.isEmpty, "the pad the user pressed keeps playing through a drop")
        scheduler.fire()
        XCTAssertEqual(store.preferences.last?.autoScenes, false)
    }

    func testThePadThatAutoIsPlayingTurnsAutoOffToo() {
        let session = sessionWithAutoOn()
        session.selectScene(.ambra)
        XCTAssertFalse(session.prefs.autoScenes)
    }

    func testAMIDIScenePadTurnsAutoOff() {
        let session = sessionWithAutoOn()
        session.perform(.scene(.sunset))
        XCTAssertFalse(session.prefs.autoScenes)
    }

    func testAPersonalSceneTurnsAutoOff() {
        let session = sessionWithAutoOn()
        session.useCustomScene(CustomScene(name: "Mine", base: .pulse))
        XCTAssertFalse(session.prefs.autoScenes)
    }

    func testStopTurnsAutoOff() {
        let session = sessionWithAutoOn()
        session.stopShow()
        XCTAssertFalse(session.prefs.autoScenes)
        XCTAssertEqual(engine.calls.last, "stop")
        scheduler.fire()
        XCTAssertEqual(store.preferences.last?.autoScenes, false)

        let byMIDI = sessionWithAutoOn()
        byMIDI.perform(.stop)
        XCTAssertFalse(byMIDI.prefs.autoScenes)
    }

    func testBuildDropTurnsAutoOff() {
        let session = sessionWithAutoOn()
        session.setBuildDropHeld(true)
        XCTAssertFalse(session.prefs.autoScenes)
        session.setBuildDropHeld(false)
        engine.calls = []
        music(session, 0.3, beats: 16)
        XCTAssertTrue(engine.calls.isEmpty, "the Drop the user released keeps playing")

        let byMIDI = sessionWithAutoOn()
        byMIDI.perform(.buildHold(true))
        XCTAssertFalse(byMIDI.prefs.autoScenes)
    }

    func testAReleaseWithoutAHoldDoesNotTurnAutoOff() {
        let session = sessionWithAutoOn()
        session.setBuildDropHeld(false)
        XCTAssertTrue(session.prefs.autoScenes)
    }

    // MARK: What does not

    func testBlackoutLevelsAndTheOtherControlsLeaveAutoOn() {
        let session = sessionWithAutoOn()
        session.toggleBlackout()
        session.blackoutOn()
        session.perform(.toggleBlackout)
        session.setMaster(0.9)
        session.setEnergy(0.3)
        session.perform(.master(0.5))
        session.perform(.energy(0.5))
        session.setLevel(.left, 0.4)
        session.setWhiteLevel(0.2)
        session.setAccentLevel(0.7)
        session.perform(.accent(true))
        session.perform(.accent(false))
        session.setSubdivision(.two)
        session.toggleOutput()
        session.setSceneBank(.club)
        session.perform(.bank(.house))
        session.perform(.sceneFirstBeat)
        session.setStartStopSync(true)
        XCTAssertTrue(session.prefs.autoScenes)
        XCTAssertEqual(started.count, 1, "none of them started a scene")
    }

    func testAutoKeepsChangingScenesUnderBlackout() {
        let session = sessionWithAutoOn()
        session.blackoutOn()
        music(session, 0.9)
        XCTAssertEqual(started.last, "scene respiro look=none immediate=false", "the right scene is there when blackout ends")
        XCTAssertTrue(session.prefs.blackout)
    }

    func testPauseKeepsAutoOnAndPlayResumesWithTheMusic() {
        let session = sessionWithAutoOn()
        session.pauseShow()
        XCTAssertEqual(engine.calls.last, "stop")
        XCTAssertTrue(session.prefs.autoScenes)

        // The snapshot still shows the scene for a frame: Auto must not undo the pause.
        music(session, 0.9)
        XCTAssertEqual(engine.calls.last, "stop")
        session.snapshot = stoppedSnapshot()
        music(session, 0.9, beats: 16)
        XCTAssertEqual(engine.calls.last, "stop", "paused stays dark, whatever the music does")

        session.play()
        XCTAssertEqual(started.last, "scene respiro look=none immediate=false", "Play starts the pad of the music now")
        XCTAssertEqual(session.autoLevel, .loud)
        XCTAssertTrue(session.prefs.autoScenes)
    }

    func testPlayWithoutMusicStartsTheSceneThatWasPlaying() {
        let session = sessionWithAutoOn()
        music(session, 0.9)
        XCTAssertEqual(session.prefs.scene, .respiro)
        session.pauseShow()
        session.snapshot = stoppedSnapshot()
        music(session, 0.3, active: false)
        session.play()
        XCTAssertEqual(started.last, "scene respiro look=none immediate=false")
        XCTAssertEqual(started.count, 3)
        XCTAssertTrue(session.prefs.autoScenes)
    }

    func testPlayAfterStopStartsTheSameSceneAndAutoStaysOff() {
        let session = sessionWithAutoOn()
        music(session, 0.7, beats: 12)
        XCTAssertEqual(session.prefs.scene, .pulse)
        session.stopShow()
        session.snapshot = stoppedSnapshot()
        music(session, 0.9)
        session.play()
        XCTAssertEqual(started.last, "scene pulse look=none immediate=false")
        XCTAssertFalse(session.prefs.autoScenes)
    }

    func testTurningAutoOnWhileStoppedStartsTheShowLikeAPadDoes() {
        let session = makeSession()
        session.stopShow()
        session.snapshot = stoppedSnapshot()
        music(session, 0.9)
        engine.calls = []
        session.setAutoScenes(true)
        XCTAssertEqual(started, ["scene respiro look=none immediate=false"])
    }

    // MARK: Launch

    func testAutoLeftOnStaysDarkUntilPlay() {
        var prefs = Preferences()
        prefs.autoScenes = true
        prefs.scene = .chase
        let session = makeSession(prefs: prefs)
        session.applyLaunchState()
        session.holdUntilPlay()
        engine.calls = []
        music(session, 0.9, beats: 4)
        session.snapshot = stoppedSnapshot()
        music(session, 0.9, beats: 16)
        XCTAssertTrue(engine.calls.isEmpty, "nothing moves until Play")

        session.play()
        XCTAssertEqual(started, ["scene respiro look=none immediate=false"], "Auto is on: Play starts with the music")
        XCTAssertTrue(session.prefs.autoScenes)
    }

    func testAutoLeftOnPicksAfterPlayOnceTheMusicIsHeard() {
        var prefs = Preferences()
        prefs.autoScenes = true
        prefs.scene = .chase
        let session = makeSession(prefs: prefs)
        session.applyLaunchState()
        session.holdUntilPlay()
        session.snapshot = stoppedSnapshot()
        engine.calls = []
        session.play()
        XCTAssertEqual(started, ["scene chase look=none immediate=false"], "no music yet: the saved scene")
        session.snapshot = EngineSnapshot()
        music(session, 0.7)
        XCTAssertEqual(started.last, "scene pulse look=none immediate=false")
    }

    func testRestoringTheLastPersonalSceneAtLaunchKeepsAuto() {
        var prefs = Preferences()
        prefs.autoScenes = true
        let mine = presets.upsert(CustomScene(name: "Mine", base: .pulse))
        let name = "AutoScenesSessionTests.restore.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        let defaults = UserDefaults(suiteName: name)!
        defaults.set(mine.id.uuidString, forKey: DefaultsKey.customScene)
        let relaunched = ShowSession(
            engine: engine, store: store, presets: presets, defaults: defaults, saveScheduler: scheduler, preferences: prefs,
            showSettings: ShowSettings())
        relaunched.restoreLastCustomScene()
        XCTAssertEqual(relaunched.activeCustomSceneID, mine.id)
        XCTAssertTrue(relaunched.prefs.autoScenes, "restored by the app, not chosen now")
    }

    // MARK: Editor

    func testAutoWaitsWhileTheSceneEditorIsOpen() {
        let session = sessionWithAutoOn()
        XCTAssertTrue(session.beginEditing())
        engine.calls = []
        music(session, 0.9, beats: 16)
        XCTAssertTrue(started.isEmpty, "the editor's preview is not replaced")
        XCTAssertTrue(session.cancelEditing())
        XCTAssertTrue(session.prefs.autoScenes)
        music(session, 0.9)
        XCTAssertEqual(started.last, "scene respiro look=none immediate=false", "back in the show, Auto goes on")
    }

    func testSavingAnEditKeepsAutoOn() {
        let session = sessionWithAutoOn()
        XCTAssertTrue(session.beginEditing())
        let draft = session.presetDraft(.chase)
        session.previewCustomScene(draft)
        XCTAssertTrue(session.finishEditing(draft))
        XCTAssertTrue(session.prefs.autoScenes)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .chase), "the saved pad keeps playing")
        music(session, 0.9)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .respiro), "until the music asks for another level")
    }

    func testResettingTheEditOfThePadAutoPlaysKeepsAutoOn() {
        let edit = presets.upsert(CustomScene(name: "My amber", presetSlot: .ambra, presetBank: .house, base: .ambra))
        let session = sessionWithAutoOn()
        XCTAssertEqual(session.activeCustomSceneID, edit.id)
        session.resetPreset(.ambra)
        XCTAssertNil(session.activeCustomSceneID, "the plain pad took over")
        XCTAssertTrue(session.prefs.autoScenes)
    }

    // MARK: MIDI

    func testTheMIDIActionTogglesAuto() {
        let session = makeSession()
        music(session, 0.9)
        session.perform(.toggleAutoScenes)
        XCTAssertTrue(session.prefs.autoScenes)
        XCTAssertEqual(started, ["scene respiro look=none immediate=false"])
        session.perform(.toggleAutoScenes)
        XCTAssertFalse(session.prefs.autoScenes)
        XCTAssertEqual(started.count, 1, "turning Auto off leaves the scene playing")
    }

    func testTheMIDIActionWithTheEditorOpenWaitsForTheEditorToClose() {
        let session = makeSession()
        music(session, 0.9)
        XCTAssertTrue(session.beginEditing())
        engine.calls = []
        session.perform(.toggleAutoScenes)
        XCTAssertTrue(session.prefs.autoScenes)
        music(session, 0.9, beats: 4)
        XCTAssertTrue(started.isEmpty)
        XCTAssertTrue(session.cancelEditing())
        music(session, 0.9)
        XCTAssertEqual(started.last, "scene respiro look=none immediate=false")
    }
}
