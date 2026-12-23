import SidechainCore
import SidechainEngine
import XCTest

/// Beat sources this fork no longer has: "Automatic" and "Console" followed Pioneer consoles over
/// Pro DJ Link, with a deck chosen in `xdjDeck`, and "MIDI Clock" followed a clock on a MIDI input.
/// A `preferences.json` that names one of them must keep loading: the source becomes Listen, the
/// deck is read past, and everything else in the file is still read.
final class RemovedBeatSourcesTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private var directory: URL!
    private var store: ConfigStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("sidechain-removed-sources-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = ConfigStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// `preferences.json` as a build with Pro DJ Link and MIDI Clock wrote it, with most settings changed.
    private func oldFile(beatSource: String) -> String {
        #"""
        {"scene":"chase","master":0.6,"energy":0.7,"subdivision":"one","startStopSync":true,"beatSource":"\#(beatSource)",
         "xdjDeck":2,"outputEnabled":true,"blackout":true,"preferredNodeIdentity":"00:50:c2:11:22:33",
         "audioDeviceUID":"BuiltInSpeakerDevice","audioChannel":1,"audioOffsetMs":-35,"audioEnergyAmount":0.75,
         "autoScenes":true,"autoScenePads":{"quiet":"sunset","medium":"chase","loud":"aurora"},
         "soundThresholds":{"medium":0.5,"drop":0.9},"stillInSilence":false,"streamDeckEnabled":false,
         "streamDeckBrightness":40,"output":{"driverID":"artnet","sacn":{},"dmxUSBPro":{}}}
        """#
    }

    /// Everything in `oldFile` except the beat source and the deck.
    private func assertTheRestIsRead(_ p: Preferences, _ source: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(p.scene, .chase, source, file: file, line: line)
        XCTAssertEqual(p.master, 0.6, source, file: file, line: line)
        XCTAssertEqual(p.energy, 0.7, source, file: file, line: line)
        XCTAssertTrue(p.startStopSync, source, file: file, line: line)
        // The file sent Art-Net, which is gone as well: it loads as the cable, with the lights off.
        XCTAssertFalse(p.outputEnabled, source, file: file, line: line)
        XCTAssertTrue(p.blackout, source, file: file, line: line)
        XCTAssertEqual(p.audioDeviceUID, "BuiltInSpeakerDevice", source, file: file, line: line)
        XCTAssertEqual(p.audioChannel, 1, source, file: file, line: line)
        XCTAssertEqual(p.audioOffsetMs, -35, source, file: file, line: line)
        XCTAssertEqual(p.audioEnergyAmount, 0.75, source, file: file, line: line)
        XCTAssertTrue(p.autoScenes, source, file: file, line: line)
        XCTAssertEqual(p.autoScenePads, AutoScenePads(quiet: .sunset, medium: .chase, loud: .aurora), source, file: file, line: line)
        XCTAssertEqual(p.autoThresholds, AutoThresholds(medium: 0.5, drop: 0.9), source, file: file, line: line)
        XCTAssertFalse(p.stillInSilence, source, file: file, line: line)
        XCTAssertFalse(p.streamDeckEnabled, source, file: file, line: line)
        XCTAssertEqual(p.streamDeckBrightness, 40, source, file: file, line: line)
        XCTAssertEqual(p.output.driverID, "opendmx", source, file: file, line: line)
    }

    func testTheBeatSourcesAreLinkListenAndRekordbox() {
        XCTAssertEqual(BeatSource.allCases, [.link, .audio, .rekordbox])
        XCTAssertEqual(BeatSource.allCases.map(\.rawValue), ["link", "audio", "rekordbox"])
        XCTAssertEqual(Preferences().beatSource, .audio, "a fresh install still starts on Listen")
    }

    func testASavedAutomaticConsoleOrMIDIClockSourceLoadsAsListenAndTheRestOfTheFileIsRead() throws {
        for source in ["auto", "xdj", "midiClock"] {
            XCTAssertNil(BeatSource(rawValue: source), "\(source) is no beat source any more")
            let p = try JSONDecoder().decode(Preferences.self, from: Data(oldFile(beatSource: source).utf8))
            XCTAssertEqual(p.beatSource, .audio, source)
            XCTAssertEqual(p.beatSource, Preferences().beatSource, source)
            assertTheRestIsRead(p, source)
        }
    }

    /// Through the store, as the app loads it: no issue is reported and nothing is copied aside.
    func testTheStoreLoadsSuchAFileWithoutAnIssue() throws {
        for source in ["auto", "xdj", "midiClock"] {
            try Data(oldFile(beatSource: source).utf8).write(to: store.preferencesURL)
            var issue: String?
            let p = store.loadPreferences(issue: &issue)
            XCTAssertNil(issue, source)
            XCTAssertEqual(p.beatSource, .audio, source)
            assertTheRestIsRead(p, source)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["preferences.json"], source)
        }
    }

    /// The deck of the console is read past, whatever is under the key, and is not written back;
    /// the source is written back as Listen.
    func testTheConsoleDeckIsIgnoredAndNotWrittenBack() throws {
        for removed in ["auto", "midiClock"] {
            let p = try JSONDecoder().decode(Preferences.self, from: Data(oldFile(beatSource: removed).utf8))
            let data = try JSONEncoder().encode(p)
            let written = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertNil(written["xdjDeck"], removed)
            XCTAssertEqual(written["beatSource"] as? String, "audio", removed)
            let source = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(oldFile(beatSource: removed).utf8)) as? [String: Any])
            // `preferredNodeIdentity` was Art-Net's remembered node: left behind with it.
            XCTAssertEqual(
                Set(written.keys), Set(source.keys).subtracting(["xdjDeck", "preferredNodeIdentity"]),
                "every other key the file had, and no new one")
            XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data), p, removed)
        }

        for odd in ["9", "-1", #""two""#, "null", "[1, 2]", "{}"] {
            let file = #"{"master":0.4,"beatSource":"rekordbox","xdjDeck":\#(odd)}"#
            let read = try JSONDecoder().decode(Preferences.self, from: Data(file.utf8))
            XCTAssertEqual(read.master, 0.4, odd)
            XCTAssertEqual(read.beatSource, .rekordbox, odd)
        }
    }

    /// `SidechainApp` has no test target, so this reads the source: Setup › Controller offers the sources
    /// that are left, and no window of the app still names a console.
    func testTheAppOffersOnlyTheSourcesThatAreLeft() throws {
        let app = Self.root.appendingPathComponent("Sources/App")
        let controller = try String(contentsOf: app.appendingPathComponent("Setup/ControllerSetup.swift"), encoding: .utf8)
        XCTAssertTrue(controller.contains("options: [BeatSource.link, .audio, .rekordbox],"))
        for listener in ["XDJBeatListener", "MIDIClockListener"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: app.appendingPathComponent("Services/\(listener).swift").path), listener)
        }

        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 20)
        let words = [
            "Pro DJ Link", "Beat Link", "XDJ", "xdj", "\"Console", "the console", "usesProDJLink",
            "MIDI Clock", "midiClock", "MIDIClock",
        ]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for gone in words {
                XCTAssertFalse(text.contains(gone), "\(file.lastPathComponent) still says \(gone)")
            }
        }
    }
}
