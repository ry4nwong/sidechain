import RaysCore
import RaysEngine
import XCTest

/// Hardware MIDI controllers are gone from this fork: the Xone:K2 and Akai APC40 mkII layouts, the
/// layouts in `Controllers/`, Learn and the saved MIDI map (`midi.json`). The Stream Deck and the
/// keyboard are what is left. A `midi.json` and a `Controllers/` folder that an older build left
/// in Application Support stay where they are: nothing reads them, nothing writes them, and a
/// damaged one is no longer reported.
final class RemovedMIDIControllersTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private var directory: URL!
    private var store: ConfigStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("rays-removed-midi-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = ConfigStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// `midi.json` as a build with MIDI controllers wrote it: a learned button and fader, the K2
    /// preset on its Live v2 layout, and every input listened to for Learn.
    private static let oldMIDIMap = #"""
        {"bindings":[{"action":"blackout","control":{"kind":"note","channel":14,"number":27}},
                     {"action":"master","control":{"kind":"cc","channel":0,"number":7},"relative":true},
                     {"action":"autoScenes","control":{"kind":"note","channel":0,"number":60}}],
         "k2Preset":true,"k2Channel":14,"k2Layout":"liveV2","learnFromAllInputs":true}
        """#

    /// A layout a user copied into `Controllers/`.
    private static let oldLayout = #"""
        {"id":"mine.pad","name":"My pads","manufacturer":"Me","portNamePattern":"my pads","midiChannel":1,
         "bindings":[{"action":"scene1","type":"note","number":36}]}
        """#

    /// What the app does with the store between launch and quit.
    private func launchAndSave() throws -> [String] {
        var issues: [String] = []
        var issue: String?
        var prefs = store.loadPreferences(issue: &issue)
        if let issue { issues.append(issue) }
        let launch = store.launchPatch(library: ProfileLibrary())
        issues += launch.errors
        var laserIssue: String?
        let laser = store.loadLaserSettings(issue: &laserIssue)
        if let laserIssue { issues.append(laserIssue) }
        let show = store.loadShowSettings()
        prefs.master = 0.5
        try store.savePreferences(prefs)
        try store.savePatch(launch.patch)
        try store.saveShowSettings(show)
        try store.saveLaserSettings(laser)
        return issues
    }

    private func files() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
    }

    func testASavedMIDIMapAndLayoutsAreLeftAloneAndNeverRead() throws {
        let map = Data(Self.oldMIDIMap.utf8), layout = Data(Self.oldLayout.utf8)
        let mapURL = directory.appendingPathComponent("midi.json")
        let layouts = directory.appendingPathComponent("Controllers", isDirectory: true)
        try map.write(to: mapURL)
        try FileManager.default.createDirectory(at: layouts, withIntermediateDirectories: true)
        try layout.write(to: layouts.appendingPathComponent("my-pads.json"))
        let stamp = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: mapURL.path)[.modificationDate] as? Date)

        XCTAssertEqual(try launchAndSave(), [])
        XCTAssertEqual(try Data(contentsOf: mapURL), map)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: mapURL.path)[.modificationDate] as? Date, stamp, "not rewritten")
        XCTAssertEqual(try Data(contentsOf: layouts.appendingPathComponent("my-pads.json")), layout)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: layouts.path), ["my-pads.json"])
        XCTAssertEqual(try files(), ["midi.json", "Controllers", "preferences.json", "patch.json", "show.json", "laser.json"])
        XCTAssertEqual(store.loadPreferences().master, 0.5, "the files that are left load and save as before")
    }

    /// A damaged `midi.json` used to be reported and copied aside as `midi.unreadable.json`. Nothing
    /// opens it now, so there is nothing to report and no copy.
    func testADamagedMIDIMapIsNotReportedOrCopied() throws {
        let damaged = Data("{\"bindings\": [ this is not JSON".utf8)
        let mapURL = directory.appendingPathComponent("midi.json")
        try damaged.write(to: mapURL)
        try Data("not a layout".utf8).write(to: directory.appendingPathComponent("Controllers"))

        XCTAssertEqual(try launchAndSave(), [])
        XCTAssertEqual(try Data(contentsOf: mapURL), damaged)
        XCTAssertFalse(try files().contains { $0.contains("unreadable") })
    }

    /// Nothing of a MIDI map is in the files the app still writes.
    func testTheFilesThatAreWrittenNameNoMIDI() throws {
        _ = try launchAndSave()
        for name in ["preferences.json", "show.json", "laser.json", "patch.json"] {
            let text = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8).lowercased()
            for gone in ["midi", "k2", "learn", "controller"] {
                XCTAssertFalse(text.contains(gone), "\(name) names \(gone)")
            }
        }
    }

    /// `RaysApp` has no test target, so this reads the tree: the MIDI files and the layouts are gone,
    /// no source names MIDI, and the app bundle is assembled without a `Controllers` folder.
    func testNoSourceNamesMIDIAndNoLayoutIsBundled() throws {
        let gone = [
            "Sources/RaysApp/Services/MIDIService.swift", "Sources/RaysControl/MIDIMapping.swift",
            "Sources/RaysControl/ControllerProfile.swift", "Sources/RaysControl/ControlGroup.swift",
            "Sources/RaysApp/Setup/ProfileGuide.swift", "Controllers", "docs/adding-a-controller.md",
        ]
        for path in gone {
            XCTAssertFalse(FileManager.default.fileExists(atPath: Self.root.appendingPathComponent(path).path), path)
        }

        let sources = Self.root.appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
            .filter { ["swift", "h", "cpp"].contains($0.pathExtension) }
        XCTAssertGreaterThan(files.count, 60)
        let words = [
            "CoreMIDI", "MIDI", "midi.json", "Xone", "K2Feedback", "APC40", "ControllerProfile", "ControllerLibrary", "ControlAction",
            "ControlGroup", "learnFromAllInputs", "k2Layout", "k2Preset", "\"Learn\"", "Assign controls", "akeover", "controllersDirectory",
        ]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in words {
                XCTAssertFalse(text.contains(word), "\(file.lastPathComponent) still says \(word)")
            }
        }

        let script = try String(contentsOf: Self.root.appendingPathComponent("Scripts/build-app.sh"), encoding: .utf8)
        XCTAssertFalse(script.contains("Controllers"), "build-app.sh still bundles controller layouts")
        XCTAssertTrue(script.contains("Resources/Profiles"), "the fixture profiles are still bundled")
    }

    /// What is left on Setup › Controller: the Stream Deck, the beat source and Auto. And the app
    /// still wires the Stream Deck and the keyboard to its own actions.
    func testSetupControllerKeepsTheStreamDeckTheBeatSourceAndAuto() throws {
        let app = Self.root.appendingPathComponent("Sources/RaysApp")
        let controller = try String(contentsOf: app.appendingPathComponent("Setup/ControllerSetup.swift"), encoding: .utf8)
        for kept in ["StreamDeckSetup()", "SectionLabel(\"Beat source\")", "AutoScenesSetup(tap: model.audioTap)", "RekordboxAutoSetup()"] {
            XCTAssertTrue(controller.contains(kept), "Setup › Controller no longer shows \(kept)")
        }
        let tabs = try String(contentsOf: app.appendingPathComponent("Setup/SetupView.swift"), encoding: .utf8)
        XCTAssertTrue(tabs.contains(#"case .controller: return String(localized: "Controller")"#), "the tab keeps its name")
        XCTAssertTrue(tabs.contains("case .controller: ControllerSetup()"))

        let model = try String(contentsOf: app.appendingPathComponent("Services/AppModel.swift"), encoding: .utf8)
        for kept in ["streamDeck.host = self", "streamDeck.start()", "installKeyMonitor()", "if ch == \"r\"", "sceneBankInfo.pad(key: n)"] {
            XCTAssertTrue(model.contains(kept), "AppModel no longer has \(kept)")
        }
    }
}
