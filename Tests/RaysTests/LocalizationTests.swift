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
            "No controller heard. Plug the light in, close its phone app and press Find again.", "Light to mirror",
            "Automatic (the rope)", "No light to mirror yet: load “Rope only” in Setup › Lights, or choose a light above.",
            "Test for 2 seconds", "Red", "Green", "Blue", "Blackout on",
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
}
