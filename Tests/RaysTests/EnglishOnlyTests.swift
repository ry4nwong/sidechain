import XCTest

/// RAYS is English only: the Italian translation and the language choice in Setup › Advanced are gone.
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
            "NSLocalNetworkUsageDescription": "RAYS uses the local network to find your DMX interface",
            "NSAudioCaptureUsageDescription": "RAYS listens to the music this Mac is playing",
            "NSBluetoothAlwaysUsageDescription": "RAYS uses Bluetooth to send colours to an LED strip controller",
        ]
        for (key, start) in texts {
            XCTAssertTrue(script.contains("<key>\(key)</key>\n  <string>\(start)"), "\(key) is no longer written in English")
        }
    }

    func testNoLanguageChoiceIsLeftAndASavedOneIsNeverRead() throws {
        let advanced = try text("Sources/RaysApp/Setup/AdvancedSetup.swift")
        XCTAssertTrue(advanced.contains(#"SectionLabel("Ableton Link")"#), "Advanced starts with Ableton Link")
        for (path, source) in try swiftSources() {
            for word in ["AppleLanguages", "LanguageSetup", "InterfaceLanguage", "Restart now", "--rays-replaces-process"] {
                XCTAssertFalse(source.contains(word), "\(path) still has \(word)")
            }
        }
    }
}
