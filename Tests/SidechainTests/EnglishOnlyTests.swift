import XCTest

@testable import SidechainCore
@testable import SidechainOutput
@testable import SidechainTempo

/// Sidechain is English only. The Italian translation and the language choice in Setup › Advanced are
/// gone, and the words that were Italian without ever being translated (the generic profiles, the
/// tracks a preset starts from in the editor, the labels of new lights) are English.
///
/// The language choice was saved as `AppleLanguages` in the app's own defaults, the entry macOS reads
/// at launch. Nothing reads or writes it any more. One that an older build left behind is harmless:
/// the app ships English alone, so macOS has no other language to give it.
final class EnglishOnlyTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func text(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    private func swiftSources() throws -> [(path: String, text: String)] {
        let sources = Self.root.appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        return try files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.map {
            ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8))
        }
    }

    // MARK: - One language

    func testEnglishIsTheOnlyLanguageInTheRepositoryAndInTheBundle() throws {
        let folder = Self.root.appendingPathComponent("Localization")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["en.lproj"])
        let table = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: folder.appendingPathComponent("en.lproj/Localizable.strings")), format: nil)
        XCTAssertEqual(table as? [String: String], [:], "English comes from the code: the table stays empty")

        let script = try text("Scripts/build-app.sh")
        XCTAssertTrue(script.contains(#"cp -R "$ROOT/Localization/en.lproj" "$APP/Contents/Resources/""#))
        XCTAssertTrue(script.contains("<key>CFBundleLocalizations</key><array><string>en</string></array>"))
        XCTAssertTrue(script.contains("<key>CFBundleDevelopmentRegion</key><string>en</string>"))
        XCTAssertFalse(script.contains("*.lproj"), "no other language folder is picked up")
    }

    /// The texts of the three permission prompts are written into Info.plist in English, where the
    /// Italian `InfoPlist.strings` used to stand in for them.
    func testThePermissionTextsAreWrittenInEnglish() throws {
        let script = try text("Scripts/build-app.sh")
        let texts = [
            "NSLocalNetworkUsageDescription": "Sidechain uses the local network to stay in time with other apps through Ableton Link.",
            "NSAudioCaptureUsageDescription": "Sidechain listens to the music this Mac is playing",
            "NSBluetoothAlwaysUsageDescription": "Sidechain uses Bluetooth to send colours to an LED strip controller",
        ]
        for (key, start) in texts {
            XCTAssertTrue(script.contains("<key>\(key)</key>\n  <string>\(start)"), "\(key) is no longer written in English")
        }
    }

    func testNoLanguageChoiceIsLeftAndASavedOneIsNeverRead() throws {
        let advanced = try text("Sources/App/Setup/AdvancedSetup.swift")
        XCTAssertTrue(advanced.contains(#"SectionLabel("Ableton Link")"#), "Advanced starts with Ableton Link")
        for (path, source) in try swiftSources() {
            for word in ["AppleLanguages", "LanguageSetup", "InterfaceLanguage", "Restart now", "--rays-replaces-process"] {
                XCTAssertFalse(source.contains(word), "\(path) still has \(word)")
            }
        }
    }

    // MARK: - Words that were Italian

    func testTheInternalClockHasAnEnglishName() {
        XCTAssertEqual(TempoSourceRegistry.builtIn.descriptor(id: TempoSourceRegistry.internalClockID)?.name, "Internal clock")
    }

    func testThePresetsStartFromTracksWithEnglishNames() {
        let names = Dictionary(uniqueKeysWithValues: SceneID.allCases.map { ($0, SceneProgram.starter(for: $0).tracks.map(\.name)) })
        XCTAssertEqual(names[.ambra], ["Breath", "Kick", "Warm wave"])
        XCTAssertEqual(names[.sunset], ["Background", "Kick", "Offbeat", "Clap"])
        XCTAssertEqual(names[.pulse], ["UV background", "Hits 3+3+2", "Hi-hat", "White 1"])
        XCTAssertEqual(names[.chase], ["Run", "Snare", "White"])
        XCTAssertEqual(names[.aurora], ["Rise", "Roll", "White"])
        XCTAssertEqual(names[.respiro], ["Impact", "Kick", "Offbeat", "Clap"])
    }

    func testNewLightsAndTheReferenceRigAreLabelledInEnglish() throws {
        let library = ProfileLibrary()
        var patch = Patch()
        patch.addGroup(profile: try XCTUnwrap(library.profile(id: "generic.rgb3")), count: 2, startAddress: 1, universe: 0)
        XCTAssertEqual(patch.fixtures.map(\.label), ["Light 1", "Light 2"])
        XCTAssertEqual(VarytecRig.referenceRig().fixtures.map(\.label), ["TRI 180 · left", "TRI 380 · center", "TRI 180 · right"])
    }

    /// The scene editor writes beats and levels with a decimal point ("0.10"); a typed comma is
    /// still read.
    func testTheEditorWritesADecimalPoint() throws {
        let editor = try text("Sources/App/Editor/EditorComponents.swift")
        let function = "func decimalText(_ v: Double, digits: Int = 2) -> String {\n    String(format: \"%.\\(digits)f\", v)\n}"
        XCTAssertTrue(editor.contains(function))
        XCTAssertTrue(editor.contains(#"text.replacingOccurrences(of: ",", with: ".")"#))
    }

    /// The tab of a track that shifts it early or late is "Timing", the name the editor's help texts
    /// send the user to. It was "Tempo", the Italian word for it.
    func testTheTimingTabOfATrackIsCalledTiming() throws {
        let inspector = try text("Sources/App/Editor/TrackInspector.swift")
        XCTAssertTrue(inspector.contains(#"case .timing: return String(localized: "Timing")"#))
        XCTAssertTrue(try text("Sources/App/Editor/RhythmToolbar.swift").contains("For finer shifts use Timing."))
        XCTAssertTrue(try text("Sources/App/Editor/RhythmMatrix.swift").contains(#""Track offset in beats (Timing)""#))
    }

    // MARK: - The generic profiles

    private func shippedLibrary() -> ProfileLibrary {
        ProfileLibrary(extra: ProfileLibrary.loadProfiles(in: Self.root.appendingPathComponent("Profiles")).profiles)
    }

    func testTheGenericProfilesAreNamedInEnglish() throws {
        let library = shippedLibrary()
        let shown = try ["generic.rgb3", "generic.rgbw4", "generic.drgb4", "generic.drgbw5", "community.generic.rope-arch-rgb-3ch"].map {
            let profile = try XCTUnwrap(library.profile(id: $0))
            return "\(profile.manufacturer) \(profile.displayName)"
        }
        XCTAssertEqual(
            shown,
            [
                "Generic Generic RGB · 3 CH", "Generic Generic RGBW · 4 CH", "Generic Generic Dimmer+RGB · 4 CH",
                "Generic Generic Dimmer+RGBW · 5 CH", "Generic LED rope as an arch, RGB · 3 CH",
            ])
        for profile in library.profiles {
            XCTAssertNotEqual(profile.manufacturer, "Generico", profile.id)
            XCTAssertFalse(profile.name.contains("Generico") || profile.mode.contains("canali"), profile.id)
        }
        XCTAssertEqual(FixtureProfile(id: "mine", name: "Mine", channels: [.init(.red)]).manufacturer, "Generic")
    }

    /// A rig is confirmed by a fingerprint that hashes the text of its profiles too. These are the
    /// fingerprints of one light of each generic profile as they were while the profiles said
    /// "Generico" (and "Generico RGB", "3 canali" for the built-in four): the English names must not
    /// un-confirm a rig that was ticked then.
    /// Three shipped profiles name the app in their notes, which the fingerprint hashes. They say
    /// Sidechain now; a rig confirmed while they said RAYS is still confirmed.
    func testARigConfirmedWhileTheNotesSaidRAYSStaysConfirmed() throws {
        let confirmed = [
            "varytec.pad7-rgbwa-5ch": "9c5eebed8e7d0832",
            "varytec.pad7-rgbwauv-6ch": "3af4eb56e31ab318",
            "community.generic.par-drgbwauv-7ch": "488199c97b51fe52",
        ]
        let library = shippedLibrary()
        let id = try XCTUnwrap(UUID(uuidString: "B0DC4F2C-E823-43C0-AB87-232DE4A330D1"))
        for (profile, fingerprint) in confirmed {
            let notes = try XCTUnwrap(library.profile(id: profile)?.notes)
            XCTAssertTrue(notes.contains("Sidechain"), profile)
            XCTAssertFalse(notes.contains("RAYS"), profile)
            let patch = Patch(fixtures: [PatchedFixture(id: id, label: "Light", profileID: profile, universe: 0, address: 1)])
            XCTAssertEqual(patch.fingerprint(library: library), fingerprint, profile)
        }

        // Only those three. A profile of the user's own whose notes change by that one word is an
        // edited profile like any other: the rig has to be confirmed again.
        func fingerprint(notes: String) -> String {
            let own = FixtureProfile(
                id: "user.own-par", name: "Own par", manufacturer: "Own", mode: "3 CH", notes: notes,
                channels: [ChannelDefinition(.red), ChannelDefinition(.green), ChannelDefinition(.blue)])
            let patch = Patch(fixtures: [PatchedFixture(id: id, label: "Light", profileID: own.id, universe: 0, address: 1)])
            return patch.fingerprint(library: ProfileLibrary(extra: [own]))
        }
        XCTAssertNotEqual(fingerprint(notes: "RAYS keeps UV at 0."), fingerprint(notes: "Sidechain keeps UV at 0."))
    }

    func testARigConfirmedWithTheItalianNamesStaysConfirmed() throws {
        let confirmed = [
            "generic.rgb3": "f59c8437a3a7db6d",
            "generic.rgbw4": "3416f8beb28691da",
            "generic.drgb4": "011bee2a317133fa",
            "generic.drgbw5": "7b488ac13c06f935",
            "community.generic.bar-2zone-rgb-6ch": "1d5cb1b6f36a16a6",
            "community.generic.par-drgba-5ch": "310199138e8d1e87",
            "community.generic.par-drgbwa-6ch": "e1d87c82f3fe175a",
            "community.generic.par-drgbwauv-7ch": "488199c97b51fe52",
            "community.generic.par-rgba-4ch": "d216fe7ec340c558",
            "community.generic.par-rgbw-6ch": "d6c06713de3c3168",
            "community.generic.par-rgbwa-5ch": "da2ebc12e1481941",
            "community.generic.rope-arch-rgb-3ch": "e404e834076d12c7",
            "community.generic.strip-rgb-3ch": "6bdd6fea49788186",
        ]
        let library = shippedLibrary()
        let generic = library.profiles.filter { $0.manufacturer == "Generic" }.map(\.id)
        XCTAssertEqual(Set(generic), Set(confirmed.keys), "a generic profile without a pinned fingerprint")
        let id = try XCTUnwrap(UUID(uuidString: "B0DC4F2C-E823-43C0-AB87-232DE4A330D1"))
        for (profile, fingerprint) in confirmed {
            var patch = Patch(fixtures: [PatchedFixture(id: id, label: "Light", profileID: profile, universe: 0, address: 1)])
            XCTAssertEqual(patch.fingerprint(library: library), fingerprint, profile)
            patch.confirmedFingerprint = fingerprint
            XCTAssertTrue(patch.isConfirmed(library: library), profile)
        }
    }

    /// Only the shipped generic profiles are hashed with their first words. A profile of the user's
    /// own is hashed as it is written, whatever its manufacturer says.
    func testAProfileOfTheUsersOwnIsHashedAsWritten() throws {
        func fingerprint(_ manufacturer: String) throws -> String {
            let profile = FixtureProfile(id: "mine.par", name: "My PAR", manufacturer: manufacturer, mode: "3 CH", channels: [.init(.red)])
            let id = try XCTUnwrap(UUID(uuidString: "B0DC4F2C-E823-43C0-AB87-232DE4A330D1"))
            let fixture = PatchedFixture(id: id, label: "Light", profileID: profile.id, universe: 0, address: 1)
            return Patch(fixtures: [fixture], customProfiles: [profile]).fingerprint(library: ProfileLibrary())
        }
        XCTAssertNotEqual(try fingerprint("Generic"), try fingerprint("Generico"))
    }
}
