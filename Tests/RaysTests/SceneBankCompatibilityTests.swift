import XCTest
@testable import RaysCore
@testable import RaysControl
@testable import RaysEngine

final class SceneBankCompatibilityTests: XCTestCase {
    func testExistingPresetEditsStayInHouseAndBothBanksRoundTripIndependently() throws {
        let old = Data("{\"version\":1,\"scenes\":[{\"name\":\"Pulse mia\",\"presetSlot\":\"pulse\",\"base\":\"pulse\"}]}".utf8)
        let house = try XCTUnwrap(CustomSceneDocument.decode(old).first)
        XCTAssertEqual(house.presetBank, .house)
        var club = house
        club.id = UUID(); club.presetBank = .club; club.name = "Jack mio"
        club.program = SceneProgram(tracks: [ProgramTrack(target: .sides)])
        let loaded = try CustomSceneDocument.decode(CustomSceneDocument.encode([house, club]))
        XCTAssertEqual(loaded, [house, club])
        XCTAssertEqual(loaded.filter { $0.presetBank == .house }.first?.id, house.id)
        XCTAssertEqual(loaded.filter { $0.presetBank == .club }.first?.id, club.id)
        XCTAssertNotEqual(house.id, club.id)
    }

    /// `custom-scenes.json` as written while the bank was "Club 130–138" with six pads: an edit of each
    /// of its pads (two with their tracks) and a bank of the user's that started from it.
    static let sixPadClubScenesFile = #"""
        {"version":1,
         "scenes":[
          {"id":"13013800-0000-4000-8000-000000000001","presetSlot":"ambra","presetBank":"club","name":"Pocket","base":"ambra",
           "colors":[{"r":0,"g":0.78,"b":0.72},{"r":1,"g":0.52,"b":0.04},{"r":0.52,"g":0.12,"b":1}],
           "energy":0.85,"subdivision":1,"warmth":1,"leftLevel":1,"centerLevel":0.9,"rightLevel":1,
           "program":{"version":1,"baseLevel":0,"tracks":[
            {"id":"13013800-0000-4000-8001-000000000001","name":"Cassa","sound":"kick","enabled":true,"stepsPerBeat":1,
             "lengthBeats":4,"steps":[1,1,1,1],"offset":0,
             "target":{"left":false,"center":true,"right":false,"color":true,"warm":false,
                       "segments":[false,true,true,true,true,false],"cobs":[true,true,true]},
             "motion":"together","direction":"center","spread":0.05,"attack":0.04,"hold":0.1,"release":0.55,
             "floor":0.1,"peak":1,"color":"first","blend":"max","softFollowsEnergy":true,"riseBeats":0},
            {"id":"13013800-0000-4000-8001-000000000003","name":"Levare swing","sound":"hat","enabled":true,"stepsPerBeat":2,
             "lengthBeats":1,"steps":[0,1],"offset":0.05,
             "target":{"left":true,"center":false,"right":true,"color":true,"warm":false,
                       "segments":[true,true,true,true,true,true],"cobs":[true,true,true]},
             "motion":"together","direction":"forward","spread":0,"attack":0.05,"hold":0.08,"release":0.32,
             "floor":0.12,"peak":1,"color":"third","blend":"max","softFollowsEnergy":true,"riseBeats":0}]}},
          {"id":"13013800-0000-4000-8000-000000000002","presetSlot":"sunset","presetBank":"club","name":"Shuffle mio","base":"sunset"},
          {"id":"13013800-0000-4000-8000-000000000003","presetSlot":"pulse","presetBank":"club","name":"Jack mio","base":"pulse",
           "energy":0.9},
          {"id":"13013800-0000-4000-8000-000000000004","presetSlot":"chase","presetBank":"club","name":"Drive","base":"chase"},
          {"id":"13013800-0000-4000-8000-000000000005","presetSlot":"aurora","presetBank":"club","name":"Build +","base":"aurora",
           "colors":[{"r":0,"g":0.72,"b":1},{"r":1,"g":0.08,"b":0.62},{"r":1,"g":0.72,"b":0.2}],
           "energy":0.7,"subdivision":1,"warmth":1,"leftLevel":1,"centerLevel":1,"rightLevel":1,
           "program":{"version":1,"baseLevel":0,"tracks":[
            {"id":"13013800-0000-4000-8005-000000000002","name":"Onda su","sound":"kick","enabled":true,"stepsPerBeat":1,
             "lengthBeats":4,"steps":[1,1,1,1],"offset":0,
             "target":{"left":false,"center":true,"right":false,"color":true,"warm":false,
                       "segments":[true,true,true,true,true,true],"cobs":[true,true,true]},
             "motion":"together","direction":"center","spread":0.12,"attack":0.04,"hold":0.08,"release":0.45,
             "floor":0,"peak":1,"color":"cycle","blend":"max","softFollowsEnergy":true,"riseBeats":8}]}},
          {"id":"13013800-0000-4000-8000-000000000006","presetSlot":"respiro","presetBank":"club","name":"Drop +","base":"respiro"},
          {"id":"5C3A1E00-0000-4000-8000-000000000001","presetSlot":"chase","presetBank":"user-techno","name":"Peak drive","base":"chase"}
         ],
         "banks":[{"id":"user-techno","name":"Techno","origin":"club"}]}
        """#

    func testAScenesFileSavedWithTheSixPadClubBankStillLoads() throws {
        let library = try CustomSceneDocument.decodeLibrary(Data(Self.sixPadClubScenesFile.utf8))
        XCTAssertEqual(
            library.scenes.map(\.name), ["Pocket", "Shuffle mio", "Jack mio", "Drive", "Build +", "Drop +", "Peak drive"],
            "every edit is kept, also those of the pads the bank no longer shows")
        XCTAssertEqual(library.scenes.prefix(6).map(\.presetSlot), SceneID.allCases)
        XCTAssertTrue(library.scenes.prefix(6).allSatisfy { $0.presetBank == .club })
        for (n, scene) in library.scenes.prefix(6).enumerated() {
            XCTAssertEqual(scene.id, UUID(uuidString: "13013800-0000-4000-8000-00000000000\(n + 1)"))
            XCTAssertEqual(library.preset(scene.presetSlot!, bank: .club), scene)
        }

        // The edits keep what was saved in them.
        let pocket = library.scenes[0]
        XCTAssertEqual(pocket.energy, 0.85); XCTAssertEqual(pocket.centerLevel, 0.9)
        XCTAssertEqual(pocket.program?.tracks.map(\.name), ["Cassa", "Levare swing"])
        XCTAssertEqual(pocket.program?.tracks[0].target.segments, [false, true, true, true, true, false])
        XCTAssertEqual(pocket.program?.tracks[1].target.zone, .sides)
        XCTAssertEqual(pocket.program?.tracks[1].offset, 0.05)
        XCTAssertEqual(library.scenes[2].energy, 0.9)
        XCTAssertEqual(library.scenes[4].program?.tracks.first?.riseBeats, 8, "an edited Build keeps its one-shot rise")
        XCTAssertEqual(library.scenes[4].program?.tracks.first?.color, .cycle)
        // They still play.
        let frame = SceneLook(pocket).render(.ambra, SceneContext(beat: 4, energy: 0.7))
        XCTAssertEqual(frame.center.rgb[2].peak, 1, accuracy: 1e-6)
        XCTAssertTrue(frame.isFinite)

        // The bank is the same bank under its new name; the user's bank still starts from it.
        XCTAssertEqual(library.allBanks.map(\.id.rawValue), ["house", "club", "user-techno"])
        XCTAssertEqual(library.bank(.club)?.name, "EDM")
        let techno = try XCTUnwrap(library.banks.first)
        XCTAssertEqual(techno.name, "Techno"); XCTAssertEqual(techno.origin, .club)
        XCTAssertEqual(techno.pads, [.ambra, .aurora, .respiro, .chase])
        XCTAssertEqual(library.preset(.chase, bank: techno.id)?.name, "Peak drive")
        XCTAssertEqual(FactoryScenes.scene(for: .chase, in: techno).name, "Drop 2", "its unedited pads are the new scenes")
        XCTAssertEqual(FactoryScenes.scene(for: .pulse, in: techno).name, "Build")

        // Saved again, everything is still there.
        XCTAssertEqual(try CustomSceneDocument.decodeLibrary(CustomSceneDocument.encode(library)), library)
    }

    /// The scene that played at quit is saved by id. The ids of the pads the EDM bank no longer has
    /// find the pad that stands in for them, in the bank itself and in a bank that started from it.
    func testTheIdsOfTheRemovedClubPadsFindThePadThatStandsIn() throws {
        let techno = SceneBankInfo(id: try XCTUnwrap(SceneBank(rawValue: "user-techno")), name: "Techno", origin: .club)
        let houseCopy = SceneBankInfo(id: try XCTUnwrap(SceneBank(rawValue: "user-house")), name: "Mine", origin: .house)
        let banks = SceneBankInfo.builtIn + [techno, houseCopy]
        let standIn: [(Int, SceneID, SceneID)] = [(2, .sunset, .ambra), (3, .pulse, .aurora)]
        for (number, slot, pad) in standIn {
            let former = try XCTUnwrap(UUID(uuidString: "13013800-0000-4000-8000-00000000000\(number)"))
            XCTAssertEqual(FactoryScenes.scene(id: former, banks: banks), ClubSceneBank.scene(for: pad), slot.rawValue)
            XCTAssertNil(ClubSceneBank.scene(id: former), "the bank itself has no scene for this slot")
            let formerUser = FactoryScenes.derivedID(techno.id, slot)
            XCTAssertEqual(FactoryScenes.scene(id: formerUser, banks: banks), FactoryScenes.scene(for: pad, in: techno))
            // A bank that shows all six slots is found by the slot's own id, as before.
            let house = FactoryScenes.scene(for: slot, in: houseCopy)
            XCTAssertEqual(house.presetSlot, slot)
            XCTAssertEqual(FactoryScenes.scene(id: house.id, banks: banks), house)
        }
        XCTAssertNil(FactoryScenes.scene(id: UUID(), banks: banks))
        XCTAssertNil(FactoryScenes.scene(id: FactoryScenes.derivedID(techno.id, .pulse), banks: SceneBankInfo.builtIn), "a deleted bank")
    }

    /// Slot 4 has a scene again (Drop 2) under the id it always had: that id is a pad, not a removed one.
    func testTheIdOfClubPadFourIsTheDropTwoPad() throws {
        let techno = SceneBankInfo(id: try XCTUnwrap(SceneBank(rawValue: "user-techno")), name: "Techno", origin: .club)
        let banks = SceneBankInfo.builtIn + [techno]
        let four = try XCTUnwrap(UUID(uuidString: "13013800-0000-4000-8000-000000000004"))
        let dropTwo = ClubSceneBank.scene(for: .chase)
        XCTAssertEqual(dropTwo.name, "Drop 2")
        XCTAssertEqual(dropTwo.id, four)
        XCTAssertEqual(dropTwo.presetSlot, .chase)
        XCTAssertEqual(ClubSceneBank.scene(id: four), dropTwo)
        XCTAssertEqual(FactoryScenes.scene(id: four, banks: banks), dropTwo)
        XCTAssertNil(FactoryScenes.formerID(of: .chase, in: .club), "a pad the bank shows has no former id")
        XCTAssertNil(FactoryScenes.formerID(of: .chase, in: techno))
        let user = FactoryScenes.scene(for: .chase, in: techno)
        XCTAssertEqual(user.id, FactoryScenes.derivedID(techno.id, .chase))
        XCTAssertEqual(user.name, "Drop 2")
        XCTAssertEqual(FactoryScenes.scene(id: user.id, banks: banks), user)
    }

    /// `custom-scenes.json` with an edit of Club pad 4 from the six-pad bank (it was "Drive"). The edit
    /// still decodes and is the user's edit of the pad that slot shows now, Drop 2: it plays as saved
    /// until "Restore original" brings the factory scene.
    func testAnEditOfClubPadFourFromTheSixPadBankStillDecodes() throws {
        let old = #"""
            {"version":1,
             "scenes":[
              {"id":"13013800-0000-4000-8000-000000000004","presetSlot":"chase","presetBank":"club","name":"Drive mio","base":"chase",
               "colors":[{"r":1,"g":0.1,"b":0.1},{"r":0.1,"g":0.3,"b":1},{"r":1,"g":0.8,"b":0.4}],
               "energy":0.9,"subdivision":1,"warmth":0.5,"leftLevel":1,"centerLevel":0.8,"rightLevel":1,
               "program":{"version":1,"baseLevel":0,"tracks":[
                {"id":"13013800-0000-4000-8004-000000000001","name":"Cassa","sound":"kick","enabled":true,"stepsPerBeat":1,
                 "lengthBeats":4,"steps":[1,1,1,1],"offset":0,
                 "target":{"left":true,"center":true,"right":true,"color":true,"warm":false,
                           "segments":[true,true,true,true,true,true],"cobs":[true,true,true]},
                 "motion":"together","direction":"forward","spread":0,"attack":0.04,"hold":0.1,"release":0.5,
                 "floor":0.1,"peak":1,"color":"cycle","blend":"max","softFollowsEnergy":true,"riseBeats":0}]}}
             ]}
            """#
        let library = try CustomSceneDocument.decodeLibrary(Data(old.utf8))
        XCTAssertEqual(library.scenes.count, 1)
        let edit = try XCTUnwrap(library.preset(.chase, bank: .club))
        XCTAssertEqual(edit.id, UUID(uuidString: "13013800-0000-4000-8000-000000000004"))
        XCTAssertEqual(edit.name, "Drive mio")
        XCTAssertEqual(edit.energy, 0.9); XCTAssertEqual(edit.warmth, 0.5); XCTAssertEqual(edit.centerLevel, 0.8)
        XCTAssertEqual(edit.program?.tracks.map(\.name), ["Cassa"])
        XCTAssertEqual(edit.program?.tracks.first?.color, .cycle)
        XCTAssertEqual(edit.program?.tracks.first?.id, UUID(uuidString: "13013800-0000-4000-8004-000000000001"))
        // It still plays.
        let frame = SceneLook(edit).render(.chase, SceneContext(beat: 4, energy: 0.7))
        XCTAssertTrue(frame.isFinite)
        XCTAssertEqual(frame.left.rgb[0].peak, 1, accuracy: 1e-6)
        // The pad it belongs to is shown again, and its original is Drop 2.
        let bank = try XCTUnwrap(library.bank(.club))
        XCTAssertTrue(bank.pads.contains(.chase))
        XCTAssertEqual(bank.pad(for: .chase), .chase)
        XCTAssertEqual(FactoryScenes.scene(for: .chase, in: bank).name, "Drop 2")
        XCTAssertEqual(FactoryScenes.scene(for: .chase, in: bank).id, edit.id, "an edit keeps the identity of its pad")
        // Saved again, it is still there.
        XCTAssertEqual(try CustomSceneDocument.decodeLibrary(CustomSceneDocument.encode(library)), library)
    }

    /// Preferences and the saved bank from the six-pad Club bank: the bank id and every slot still read,
    /// and a slot the EDM bank no longer shows names the pad that plays for it.
    func testPreferencesSavedWithTheSixPadClubBankStillLoad() throws {
        let old = #"""
            {"scene":"chase","master":0.4,"energy":0.7,"subdivision":1,"startStopSync":false,"beatSource":"audio",
             "xdjDeck":0,"outputEnabled":true,"blackout":false,"autoScenes":true,
             "autoScenePads":{"quiet":"sunset","medium":"pulse","loud":"respiro"},
             "output":{"driverID":"artnet","sacn":{},"dmxUSBPro":{}}}
            """#
        let prefs = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(prefs.scene, .chase)
        XCTAssertTrue(prefs.autoScenes)
        XCTAssertEqual(prefs.autoScenePads, AutoScenePads(quiet: .sunset, medium: .pulse, loud: .respiro))
        // The bank is saved by its id, which did not change with its name.
        let bank = try XCTUnwrap(SceneBank(rawValue: "club"))
        XCTAssertEqual(bank, .club)
        let info = try XCTUnwrap(SceneLibrary().bank(bank))
        XCTAssertEqual(info.name, "EDM")
        XCTAssertEqual(info.pad(for: prefs.scene), .chase)
        XCTAssertEqual(FactoryScenes.scene(for: prefs.scene, in: info).name, "Drop 2")
        let autoPads = [prefs.autoScenePads.quiet, prefs.autoScenePads.medium, prefs.autoScenePads.loud]
        XCTAssertEqual(autoPads.map { FactoryScenes.scene(for: $0, in: info).name }, ["Breakdown", "Build", "Drop"])
        XCTAssertEqual(
            SceneID.allCases.map { FactoryScenes.scene(for: $0, in: info).name },
            ["Breakdown", "Breakdown", "Build", "Drop 2", "Build", "Drop"], "every key and MIDI pad still plays something")
    }

    func testAnotherBankInTheSameSlotWaitsForItsBeatAndKeepsOutgoingLook() {
        let red = CustomScene(
            presetSlot: .pulse, base: .pulse,
            colors: Array(repeating: SceneRGB(r: 1, g: 0, b: 0), count: 3),
            program: SceneProgram(tracks: [ProgramTrack(target: .all, floor: 1, peak: 1)]))
        var green = red
        green.id = UUID(); green.presetBank = .club
        green.colors = Array(repeating: SceneRGB(r: 0, g: 1, b: 0), count: 3)
        var seq = SceneSequencer(scene: .pulse)
        seq.setLook(SceneLook(red))
        seq.advance(beat: 0.2, bpm: 134, now: 0, gridTrusted: true)
        seq.request(.pulse, look: SceneLook(green), beat: 0.2, now: 0, gridTrusted: true)
        XCTAssertEqual(seq.pendingScene, .pulse, "Sharing a MIDI slot must not replace the running bank instantly")
        let before = seq.render(beat: 0.2, energy: 1, now: 0)
        XCTAssertTrue(before.center.rgb.allSatisfy { $0 == LightColor(1, 0, 0) })
        seq.advance(beat: 4.2, bpm: 134, now: 4 * 60 / 134, gridTrusted: true)
        let after = seq.render(beat: 4.2, energy: 1, now: 4 * 60 / 134)
        XCTAssertTrue(after.center.rgb.allSatisfy { $0 == LightColor(0, 1, 0) })
        XCTAssertNil(seq.pendingScene)
    }

    func testEditingTheSameSceneIdentityDoesNotRestartOrQuantiseIt() {
        var scene = CustomScene(presetSlot: .pulse, base: .pulse)
        var seq = SceneSequencer(scene: .pulse)
        seq.setLook(SceneLook(scene))
        scene.energy = 0.9
        seq.request(.pulse, look: SceneLook(scene), beat: 0.2, now: 0, gridTrusted: true)
        XCTAssertNil(seq.pendingScene)
        XCTAssertEqual(seq.look?.source.energy, 0.9)
    }

    func testXoneSceneLEDsDoNotMisidentifyAnotherBanksPlayingScene() {
        var state = K2FeedbackState(scene: .pulse)
        state.live = true; state.armed = true
        XCTAssertEqual(K2Feedback.color(.scene3, state), .green)
        state.sceneInBank = false
        state.pendingScene = .chase; state.blinkOn = true
        for action in [ControlAction.scene1, .scene2, .scene3, .scene4, .scene5, .scene6] {
            XCTAssertEqual(K2Feedback.color(action, state), .off)
        }
        XCTAssertEqual(K2Feedback.color(.output, state), .green, "Browsing banks must preserve real output feedback")
        state.blackout = true
        XCTAssertEqual(K2Feedback.color(.blackout, state), .red)
    }
}
