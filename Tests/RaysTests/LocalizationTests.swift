import XCTest

/// English is the source language; translations live in `Localization/<lang>.lproj` and are
/// copied into the app by `Scripts/build-app.sh`. A broken file or a lost placeholder would
/// show raw keys or crash `String(format:)`, so every translation is checked here.
final class LocalizationTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func table(_ language: String, _ name: String = "Localizable") throws -> [String: String] {
        let url = Self.root.appendingPathComponent("Localization/\(language).lproj/\(name).strings")
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(plist as? [String: String], "\(url.lastPathComponent) must be a flat strings table")
    }

    /// Format placeholders in order of their argument, with `%1$@`-style positions resolved.
    static func placeholders(_ s: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: #"%(?:(\d+)\$)?([-+ 0#]*\d*(?:\.\d+)?(?:ll|l|h)?[@dDuUxXoOfeEgGcCsSpaA])|%%"#)
        var numbered: [(Int, String)] = []
        var next = 1
        for m in pattern.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard m.range(at: 2).location != NSNotFound, let spec = Range(m.range(at: 2), in: s) else { continue }
            let position = Range(m.range(at: 1), in: s).flatMap { Int(s[$0]) } ?? next
            next = position + 1
            numbered.append((position, String(s[spec])))
        }
        return numbered.sorted { $0.0 < $1.0 }.map(\.1)
    }

    func testPlaceholderParsing() {
        XCTAssertEqual(Self.placeholders("%@ of %.1f, 100%%"), ["@", ".1f"])
        XCTAssertEqual(Self.placeholders("%2$@ prima di %1$@"), ["@", "@"])
        XCTAssertEqual(Self.placeholders("deck %d · %.1f BPM"), ["d", ".1f"])
    }

    func testItalianTranslationIsCompleteAndKeepsEveryPlaceholder() throws {
        let it = try table("it")
        XCTAssertGreaterThan(it.count, 500)
        for (key, value) in it {
            XCTAssertFalse(value.trimmingCharacters(in: .whitespaces).isEmpty, "empty translation for \(key)")
            XCTAssertEqual(Self.placeholders(value), Self.placeholders(key), "placeholders differ for \(key)")
        }
    }

    func testEnglishTableAndInfoPlistStringsParse() throws {
        XCTAssertNoThrow(try table("en"))
        let info = try table("it", "InfoPlist")
        XCTAssertNotNil(info["NSLocalNetworkUsageDescription"])
    }

    /// "Listen" captures the audio this Mac plays. Without the usage text in Info.plist macOS
    /// refuses the capture, so the build script must write it and every language must translate it.
    func testAudioCaptureUsageTextIsInTheBundleAndTranslated() throws {
        let key = "NSAudioCaptureUsageDescription"
        let script = try String(contentsOf: Self.root.appendingPathComponent("Scripts/build-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("<key>\(key)</key>"), "build-app.sh must write \(key) into Info.plist")
        let italian = try XCTUnwrap(try table("it", "InfoPlist")[key])
        XCTAssertFalse(italian.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// The Bluetooth light talks to an LED controller. Without the usage text in Info.plist macOS
    /// ends the app the moment it reaches for Bluetooth, so the build script must write it and every
    /// language must translate it.
    func testBluetoothUsageTextIsInTheBundleAndTranslated() throws {
        let key = "NSBluetoothAlwaysUsageDescription"
        let script = try String(contentsOf: Self.root.appendingPathComponent("Scripts/build-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("<key>\(key)</key>"), "build-app.sh must write \(key) into Info.plist")
        let italian = try XCTUnwrap(try table("it", "InfoPlist")[key])
        XCTAssertFalse(italian.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// The Bluetooth light's panel in Setup › DMX output: its texts are translated, and it carries
    /// the title the rope's ready-made rigs send the user to.
    func testTheBluetoothLightPanelIsTranslated() throws {
        let it = try table("it")
        let panel = try String(
            contentsOf: Self.root.appendingPathComponent("Sources/RaysApp/Setup/BluetoothLightSetup.swift"), encoding: .utf8)
        XCTAssertTrue(panel.contains(#"SectionLabel("Bluetooth light")"#))
        let keys = [
            "Bluetooth light", "Mirror a light over Bluetooth", "Off", "Bluetooth is switched off on this Mac",
            "For an LED strip or rope with an ELK-BLEDOM Bluetooth controller (the kind the duoCo Strip and Lotus Lantern phone apps use). It shows the colour of one light of the rig, with or without a DMX interface.",
            "RAYS is not allowed to use Bluetooth: allow it in System Settings › Privacy & Security › Bluetooth",
            "Bluetooth is not available on this Mac", "Choose your controller below",
            "Looking for %@… (close the phone app if it is connected)",
            "Looking for the controller… (close the phone app if it is connected)", "Connected", "Connected to %@", "Find", "Use",
            "In use", "The strongest one is usually the one in the room.",
            "No controller heard. Plug the light in, close its phone app and press Find again.", "Shows the colour of",
            "Shows the colour of %@", "Automatic", "Automatic (%@)",
            "No light to mirror yet: load “Rope only” in Setup › Lights, or choose a light above.",
            "Test", "2 seconds each", "Red", "Green", "Blue", "Blackout on",
            "Close the phone app while RAYS uses the light: the controller accepts one connection at a time.",
            "If Bluetooth drops, the light keeps its last colour until RAYS reconnects. Blackout cannot reach it during that time.",
            "The light follows Lights on, Blackout, Stop and the faders like every other light.",
            "The show is on the light.",
            "Dark: no light of the rig is mirrored. Load “Laser + rope” or “Rope only” in Setup › Lights.",
            "Dark until the lights are confirmed: tick the confirmation in Setup › Lights and save.",
            "Dark because Lights are off: close Setup and press Space.", "Dark because Blackout is on.",
            "Dark because the master fader is at zero.", "Dark because no scene is playing: press a pad or Play.",
        ]
        for key in keys {
            XCTAssertNotNil(it[key], "no Italian line for \(key)")
            // An interpolated name is written `\(name)` in the source and `%@` in the table.
            let source = key.replacingOccurrences(of: "%@", with: #"\(name)"#)
            XCTAssertTrue(panel.contains("\"\(source)\""), "the panel no longer shows: \(key)")
        }
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Auto, its loudness meter and "Hold still when the music stops" in Setup › Controller, the Auto
    /// button and the note on the stage: every text is translated and still shown, in the words the
    /// design uses (Breakdown, Build, Drop), with none of the words of the old ratio meter left.
    func testAutoTheLoudnessMeterAndHoldStillAreTranslated() throws {
        let it = try table("it")
        let shown =
            try source("Sources/RaysApp/Setup/AutoScenesSetup.swift") + source("Sources/RaysApp/Setup/ControllerSetup.swift")
            + source("Sources/RaysApp/Live/AutoScenesButton.swift") + source("Sources/RaysApp/Live/ContentView.swift")
            + source("Sources/RaysEngine/SoundLevelWording.swift") + source("Sources/RaysEngine/AutoScenes.swift")
        let keys = [
            "Auto scenes", "Needs Listen", "Waiting for music", "Auto: the music picks the scene",
            "Auto: the music picks the scene. Breakdowns, builds and drops each play a pad of the selected bank. Choose the pads in Setup › Controller. Needs the Listen beat source.",
            "Auto is on, but it needs the Listen beat source to hear the music. Choose Listen in Setup › Controller. Until then the scene stays as it is.",
            "Auto is on and waiting for music. Until it hears some, the scene stays as it is.",
            "Auto is on: the music picks the scene. Press a scene pad, Stop or Build → Drop to take over. Press Auto again to hand the choice back to the music.",
            "Breakdown", "Build", "Drop", "Breakdown plays", "Build plays", "Drop plays",
            "With Auto on, breakdowns, builds and drops each start the pad you choose here, from the bank selected in the main window. Press a scene pad, Stop or Build → Drop to take over; the Auto button in the top bar hands the choice back to the music.",
            "Build starts at", "Drop starts at", "Reset thresholds", "Puts both markers back where RAYS starts with them.",
            "The meter shows how loud the music really is: 100 % is the loudest a track can be (0 dB), 0 % is 30 dB below that. Move the two markers so breakdowns sit left of the first one and drops sit right of the second. A drop also needs bass: loud music without it counts as a build. If your music never reaches a marker, move the marker left. It works with Auto off too, so you can watch a track first.",
            "Bass", "Lit while the music has bass: a kick or a bass line. A drop needs it. Loud music without bass counts as a build.",
            "Loudness for Auto", "Still · no sound", "No sound", "Energy boost",
            "Loud music pushes Energy up by itself: nothing in a breakdown, all of this amount in a drop. Your Energy fader stays where you put it. Off: only the fader counts.",
            "Hold still when the music stops",
            "When you cut the music or a track ends, the lights ease to a dim, still glow and the laser goes dark, instead of flashing on with no sound. Turn it off to try scenes without music.",
            "No sound · lights hold still",
            "Listen hears no music, so the lights hold a dim, still glow. Play a track, or turn off “Hold still when the music stops” in Setup › Controller to try scenes without music.",
        ]
        for key in keys {
            XCTAssertNotNil(it[key], "no Italian line for \(key)")
            XCTAssertTrue(shown.contains("\"\(key)\""), "no longer shown: \(key)")
        }
        // An interpolated value is written `\(name)` in the source and `%@` in the table.
        let interpolated = [
            ("%@ percent, %@", #"\(percent) percent, \(reading.label)"#),
            ("Up to +%@ · +%@ now", #"Up to +\(amount) · +\(now) now"#),
        ]
        for (key, pattern) in interpolated {
            XCTAssertNotNil(it[key], "no Italian line for \(key)")
            XCTAssertTrue(shown.contains(pattern), "no longer shown: \(key)")
        }
        let panel = try source("Sources/RaysApp/Setup/AutoScenesSetup.swift") + source("Sources/RaysApp/Live/AutoScenesButton.swift")
        for old in ["Quiet", "\"Medium", "Medium starts", "Medium plays", "medium parts", "quiet parts", "steady beat", "Bass level"] {
            XCTAssertFalse(panel.contains(old), "the old meter's word is still there: \(old)")
        }
    }

    /// Auto's settings are shown under the rekordbox source as well as under Listen: the switch, the
    /// pad of each part and the Energy boost, each wired to the same setting of the app. `RaysApp`
    /// has no test target, so this reads the source: the block is there for rekordbox, it hands the
    /// three settings on, and every text it shows is translated.
    func testAutoIsSetUnderTheRekordboxSourceToo() throws {
        let it = try table("it")
        let controller = try source("Sources/RaysApp/Setup/ControllerSetup.swift")
        let auto = try source("Sources/RaysApp/Setup/AutoScenesSetup.swift")

        // Under the beat source choice: Listen's block for Listen, rekordbox's for rekordbox.
        let listen = try XCTUnwrap(controller.range(of: "AutoScenesSetup(tap: model.audioTap)"))
        let rekordbox = try XCTUnwrap(controller.range(of: "RekordboxAutoSetup()"))
        let branch = try XCTUnwrap(controller.range(of: "else if model.prefs.beatSource == .rekordbox {"))
        XCTAssertLessThan(listen.lowerBound, branch.lowerBound)
        XCTAssertLessThan(branch.lowerBound, rekordbox.lowerBound)
        XCTAssertLessThan(controller.distance(from: branch.upperBound, to: rekordbox.lowerBound), 80, "the block is what that branch shows")

        // The wrapper hands the app's three settings to the panel, and the panel shows a control for each.
        let wrapper = try XCTUnwrap(auto.range(of: "struct RekordboxAutoSetup: View {"))
        let panel = try XCTUnwrap(auto.range(of: "struct RekordboxAutoPanel<Strip: View>: View {"))
        let notes = try XCTUnwrap(auto.range(of: "struct AutoScenesNotes: View {"))
        let wiring = String(auto[wrapper.lowerBound..<panel.lowerBound])
        let calls = [
            "model.setAutoScenes($0)", "model.setAutoScenePads(pads)", "model.setAudioEnergyAmount($0)", "model.prefs.autoScenePads[level]",
            "RekordboxStripSetup(listener: model.rekordbox)",
        ]
        for call in calls {
            XCTAssertTrue(wiring.contains(call), "the rekordbox block no longer sets \(call)")
        }
        let drawn = String(auto[panel.lowerBound..<notes.lowerBound])
        let controls = [
            "Toggle(isOn: Binding(get: { auto }, set: setAuto))", "AutoPadChoices(pads: pads, padName: padName, pad: pad, setPad: setPad)",
            "set: setEnergy)", "strip()",
        ]
        for control in controls {
            XCTAssertTrue(drawn.contains(control), "the rekordbox block no longer shows \(control)")
        }
        // One list of pads for both sources.
        XCTAssertEqual(auto.components(separatedBy: "AutoPadChoices(pads: pads, padName: padName, pad: pad, setPad: setPad)").count - 1, 2)

        let keys = [
            "Auto scenes", "Breakdown plays", "Build plays", "Drop plays", "Energy boost", "Off",
            "rekordbox says which part of the track plays, bar by bar: a drop is where bass and mids are both strong, the eight bars before it are the build.",
            "Energy boost: nothing in a breakdown, half of this amount in a build, all of it in a drop.",
        ]
        for key in keys {
            XCTAssertNotNil(it[key], "no Italian line for \(key)")
            XCTAssertTrue(auto.contains("\"\(key)\""), "no longer shown: \(key)")
        }
        XCTAssertNotNil(it["Up to +%@"])
    }

    /// The strip of the loaded track under Auto, with the two lines that are dragged: it reads the
    /// bars from rekordbox's listener and the lines from the preferences, saves a moved line through
    /// the app, and every text it shows is translated.
    func testTheRekordboxStripIsWiredAndTranslated() throws {
        let it = try table("it")
        let strip = try source("Sources/RaysApp/Setup/RekordboxStrip.swift")
        let wiring = [
            "bars: listener.bars", "settings: model.prefs.rekordboxDrop", "model.setRekordboxDrop($0)",
            "RekordboxSections.Settings(lowShare: $0, midShare: settings.midShare)",
            "RekordboxSections.Settings(lowShare: settings.lowShare, midShare: $0)", "set(.standard)",
        ]
        for piece in wiring { XCTAssertTrue(strip.contains(piece), "the strip no longer has \(piece)") }
        let model = try source("Sources/RaysApp/Services/AppModel.swift")
        XCTAssertTrue(model.contains("session.updatePreferences { $0.rekordboxDrop = settings }"))
        XCTAssertTrue(model.contains("rekordbox.dropSettings = settings"))
        XCTAssertTrue(model.contains("rekordbox.dropSettings = session.prefs.rekordboxDrop"), "the saved lines are used from the start")

        let keys = [
            "Bass", "Mids", "Breakdown", "Build", "Drop", "Reset lines", "Load a track in rekordbox to see its bars.",
            "Puts both lines back where RAYS starts with them.",
            "A bar counts towards a drop when it reaches both lines. Drag a line up if the laser comes on too early.",
            "Drag the line up or down: how much a bar needs to count towards a drop.",
        ]
        for key in keys {
            XCTAssertNotNil(it[key], "no Italian line for \(key)")
            XCTAssertTrue(strip.contains("\"\(key)\""), "no longer shown: \(key)")
        }
        XCTAssertNotNil(it["%@ needed for a drop"])
        XCTAssertTrue(strip.contains(#""\(title) needed for a drop""#))
    }

    /// The rekordbox beat source: the Tempo pill, the line and the notes in Setup › Controller, "Light
    /// timing" (shown for Listen and for rekordbox) and the Auto button's help. Every text is
    /// translated and still shown.
    func testTheRekordboxSourceIsTranslated() throws {
        let it = try table("it")
        let shown =
            try source("Sources/RaysEngine/RekordboxWording.swift") + source("Sources/RaysApp/Setup/RekordboxSetup.swift")
            + source("Sources/RaysApp/Setup/ControllerSetup.swift") + source("Sources/RaysApp/Live/AutoScenesButton.swift")
        let keys = [
            "rekordbox", "rekordbox · off", "rekordbox · not running", "rekordbox · version not supported",
            "rekordbox · re-sign needed", "rekordbox · no track", "rekordbox · no analysis", "rekordbox · paused",
            "rekordbox · %.1f BPM", "rekordbox is not followed.", "rekordbox is not running. Open it on this Mac.",
            "RAYS cannot read rekordbox yet. Quit rekordbox, run Scripts/resign-rekordbox.sh once, then open it again.",
            "No track on the master deck.", "No analysis found for this track. Analyse it in rekordbox, then load it again.",
            "a track without a title",
            "rekordbox must be re-signed once: quit it and run Scripts/resign-rekordbox.sh (see docs/rekordbox.md).",
            "The scene follows the bass and the mids of each bar, and only while Auto is on.",
            "Auto: the music picks the scene. Breakdowns, builds and drops each play a pad of the selected bank. rekordbox says which part plays.",
            "Light timing", "On the beat",
        ]
        for key in keys {
            XCTAssertNotNil(it[key], "no Italian line for \(key)")
            XCTAssertTrue(shown.contains("\"\(key)\""), "no longer shown: \(key)")
        }
        // An interpolated value is written `\(name)` in the source and `%@` in the table.
        let interpolated = [
            ("rekordbox · %@ not supported", #"rekordbox · \(name) not supported"#),
            ("This rekordbox is not supported yet. RAYS reads rekordbox %@.", #"RAYS reads rekordbox \(supported)."#),
            (
                "rekordbox %@ is not supported yet. RAYS reads rekordbox %@.",
                #"rekordbox \(name) is not supported yet. RAYS reads rekordbox \(supported)."#
            ),
            (
                "No analysis found for %@. Analyse the track in rekordbox, then load it again.",
                #"No analysis found for \(title). Analyse the track in rekordbox, then load it again."#
            ),
            ("%@ by %@", #"\(title) by \(info.artist)"#), ("Following %@", #"Following \(track)"#),
            ("Paused on %@", #"Paused on \(track)"#), ("bar %@, beat %@", #"bar \(number), beat \(String(beat))"#),
            ("bar %@", #"bar \(number)""#), ("%@ in 1 bar", #"\(name) in 1 bar"#),
            ("%@ in %@ bars", #"\(name) in \(String(bars)) bars"#),
            ("Needs rekordbox %@ open on this Mac.", #"Needs rekordbox \(RekordboxWording.supportedVersions) open on this Mac."#),
            ("%@ ms earlier", #"\(size) ms earlier"#), ("%@ ms later", #"\(size) ms later"#),
        ]
        for (key, pattern) in interpolated {
            XCTAssertNotNil(it[key], "no Italian line for \(key)")
            XCTAssertTrue(shown.contains(pattern), "no longer shown: \(key)")
        }
    }

    /// The bank that was "Club 130–138" is "EDM" wherever the app names it, and texts that count
    /// keys or pads take the number from the bank, which shows three pads or six.
    func testNoTextNamesTheClubBankOrCountsSixPads() throws {
        let it = try table("it")
        for (key, value) in it {
            XCTAssertFalse(key.contains("Club"), "the bank is called EDM: \(key)")
            XCTAssertFalse(value.contains("Club"), "the bank is called EDM: \(value)")
            XCTAssertFalse(key.contains("1–6"), "the keys follow the bank: \(key)")
            XCTAssertFalse(key.contains("six pads") || key.contains("six scenes"), "the pads follow the bank: \(key)")
        }
        for key in [
            "EDM bank", "EDM preset · key %@", "the EDM bank",
            "Keys %@ play its scenes. Edit each pad with the pencil.",
            "Its pads and their edits will be removed. Your personal scenes stay.",
            "New bank: its pads start from the House or EDM scenes and you edit them as you like.",
            "⌘S · Saves to the same key (%@, Build → Drop included).",
        ] {
            XCTAssertNotNil(it[key], "no Italian line for \(key)")
        }
        let sources = [
            "Sources/RaysControl/MIDIMapping.swift", "Sources/RaysApp/Setup/ControllerSetup.swift",
            "Sources/RaysApp/Live/ContentView.swift",
            "Sources/RaysApp/Editor/SceneEditorView.swift", "Sources/RaysApp/Editor/SceneEditorSession.swift",
            "Sources/RaysApp/Setup/AdvancedSetup.swift", "Controllers/xone-k2-live-v2.json",
        ]
        for path in sources {
            let text = try source(path)
            // `bankClub` and `.club` are identifiers and saved ids: they stay.
            let words = text.replacingOccurrences(of: "bankClub", with: "").replacingOccurrences(of: "ClubSceneBank", with: "")
            XCTAssertFalse(words.contains("Club"), "\(path) still says Club")
            XCTAssertFalse(text.contains("1–6"), "\(path) still counts keys 1–6")
        }
    }
}
