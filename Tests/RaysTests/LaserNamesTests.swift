import XCTest

@testable import RaysCore
@testable import RaysEngine

/// What the simpler laser bench stands on: the user's names for what a channel's values show, the
/// walk through the values, the plain controls of a layer and a setting said in words.
final class LaserNamesTests: XCTestCase {
    /// The laser the app ships a profile for, read from the bundled `Profiles/`.
    private let profile: FixtureProfile = {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Profiles", isDirectory: true)
        return ProfileLibrary.loadProfiles(in: directory).profiles.first { $0.id == "ehaho.l2600-34ch" }!
    }()

    // MARK: Names

    func testANameCoversItsValueUpToTheNextName() {
        var names = LaserNames()
        XCTAssertTrue(names.isEmpty)
        XCTAssertNil(names.name(channel: 4, value: 10))
        names.setName("Dolphin", channel: 4, value: 0)
        names.setName("Tunnel", channel: 4, value: 64)
        names.setName("Star", channel: 4, value: 32)
        XCTAssertEqual(names.entries(channel: 4).map(\.value), [0, 32, 64], "kept in order, whatever order they were given in")
        XCTAssertEqual(names.name(channel: 4, value: 0), "Dolphin")
        XCTAssertEqual(names.name(channel: 4, value: 31), "Dolphin")
        XCTAssertEqual(names.name(channel: 4, value: 32), "Star")
        XCTAssertEqual(names.name(channel: 4, value: 63), "Star")
        XCTAssertEqual(names.name(channel: 4, value: 255), "Tunnel", "the last name runs to the end")
        XCTAssertEqual(names.band(channel: 4, value: 40), 32...63)
        XCTAssertEqual(names.band(channel: 4, value: 200), 64...255)
        XCTAssertEqual(names.entry(channel: 4, value: 40), LaserNames.Entry(value: 32, name: "Star"))
        // Another channel has its own names.
        XCTAssertNil(names.name(channel: 5, value: 40))
        XCTAssertEqual(names.entries(channel: 5), [])
    }

    func testValuesUnderTheFirstNameHaveNone() {
        var names = LaserNames()
        names.setName("Star", channel: 4, value: 32)
        XCTAssertNil(names.name(channel: 4, value: 31))
        XCTAssertNil(names.band(channel: 4, value: 0))
        XCTAssertEqual(names.band(channel: 4, value: 32), 32...255)
    }

    func testNamingAValueAgainRenamesItsBandAndAnEmptyNameRemovesIt() {
        var names = LaserNames()
        names.setName("Dolphin", channel: 4, value: 0)
        names.setName("Star", channel: 4, value: 32)
        names.setName("  Big   star \n", channel: 4, value: 32)
        XCTAssertEqual(names.entries(channel: 4).map(\.name), ["Dolphin", "Big star"], "one name per value, cleaned")
        names.setName("   ", channel: 4, value: 32)
        XCTAssertEqual(names.entries(channel: 4).map(\.name), ["Dolphin"])
        XCTAssertEqual(names.name(channel: 4, value: 40), "Dolphin", "the values go back to the name before")
        // Removing from anywhere inside a band.
        names.setName("Star", channel: 4, value: 32)
        names.removeName(channel: 4, value: 50)
        XCTAssertEqual(names.entries(channel: 4).map(\.name), ["Dolphin"])
        names.removeName(channel: 4, value: 9)
        XCTAssertTrue(names.isEmpty, "a channel without names is not kept")
        names.removeName(channel: 4, value: 9)
        XCTAssertTrue(names.isEmpty)
        // A name is one short line.
        names.setName(String(repeating: "x", count: 80), channel: 4, value: 1)
        XCTAssertEqual(names.name(channel: 4, value: 1)?.count, LaserNames.maxNameLength)
        names.setName("Nowhere", channel: 0, value: 1)
        XCTAssertNil(names.name(channel: 0, value: 1), "channels count from 1")
    }

    /// The same name given value after value is one band, as if it had been given once: a list
    /// named one value at a time reads the same and stays short.
    func testTheSameNameInARowIsOneBand() throws {
        var names = LaserNames()
        for value in 0...30 { names.setName("dolphin", channel: 4, value: UInt8(value)) }
        for value in 31...47 { names.setName("flamingo?", channel: 4, value: UInt8(value)) }
        names.setName("butterfly", channel: 4, value: 56)
        XCTAssertEqual(
            names.entries(channel: 4),
            [.init(value: 0, name: "dolphin"), .init(value: 31, name: "flamingo?"), .init(value: 56, name: "butterfly")])
        XCTAssertEqual(names.band(channel: 4, value: 12), 0...30)
        XCTAssertEqual(names.band(channel: 4, value: 40), 31...55)
        // Naming a value what it is already called changes nothing.
        let before = names
        names.setName("dolphin", channel: 4, value: 17)
        XCTAssertEqual(names, before)
        // A band renamed to its neighbour's name joins it; removing the band between two of the same name joins them.
        names.setName("dolphin", channel: 4, value: 31)
        XCTAssertEqual(names.entries(channel: 4).map(\.value), [0, 56])
        names.setName("dolphin", channel: 4, value: 80)
        names.removeName(channel: 4, value: 60)
        XCTAssertEqual(names.entries(channel: 4), [.init(value: 0, name: "dolphin")])
        // A file written one value at a time loads as its bands.
        let saved =
            #"{"4":[{"value":0,"name":"a"},{"value":1,"name":"a"},{"value":2,"name":"a"},{"value":3,"name":"b"},{"value":4,"name":"b"},{"value":9,"name":"a"}]}"#
        let loaded = try JSONDecoder().decode(LaserNames.self, from: Data(saved.utf8))
        XCTAssertEqual(loaded.entries(channel: 4), [.init(value: 0, name: "a"), .init(value: 3, name: "b"), .init(value: 9, name: "a")])
        for value in 0...12 {
            let plain: String? = value < 3 ? "a" : (value < 9 ? "b" : "a")
            XCTAssertEqual(loaded.name(channel: 4, value: UInt8(value)), plain, "value \(value) reads as it was named")
        }
    }

    func testNamesSurviveTheSettingsFile() throws {
        var names = LaserNames()
        names.setName("Dolphin", channel: 4, value: 0)
        names.setName("Star", channel: 4, value: 32)
        names.setName("Red", channel: 12, value: 8)
        let data = try JSONEncoder().encode(names)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["4", "12"], "saved by channel number")
        XCTAssertEqual(try JSONDecoder().decode(LaserNames.self, from: data), names)
    }

    func testOddSavedNamesStillLoad() throws {
        func decode(_ json: String) throws -> LaserNames { try JSONDecoder().decode(LaserNames.self, from: Data(json.utf8)) }
        // A channel that is not a number, a list that is not one and a broken entry are skipped.
        let mixed = try decode(
            #"{"4":[{"value":32,"name":"Star"},{"value":"x","name":"Bad"},{"value":0,"name":"Dolphin"},{"name":"No value"}],"pattern":[{"value":1,"name":"A"}],"5":7,"6":[{"value":9,"name":"  "}]}"#
        )
        XCTAssertEqual(mixed.entries(channel: 4), [.init(value: 0, name: "Dolphin"), .init(value: 32, name: "Star")])
        XCTAssertEqual(Set(mixed.channels.keys), [4], "nothing kept for the others")
        for bad in ["7", "[]", "\"names\"", "null"] { XCTAssertTrue(try decode(bad).isEmpty, bad) }
        // The same value twice: the last one written wins.
        let twice = try decode(#"{"4":[{"value":3,"name":"First"},{"value":3,"name":"Second"}]}"#)
        XCTAssertEqual(twice.entries(channel: 4).count, 1)
    }

    // MARK: The laser settings file

    func testLaserSettingsKeepNamesByProfileAndOnlyWriteThemOnceThereAreSome() throws {
        var settings = LaserSettings()
        XCTAssertTrue(settings.names(profile: profile.id).isEmpty)
        let untouched = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        XCTAssertNil(untouched["names"], "a file of a user who named nothing stays as it was")

        var names = LaserNames()
        names.setName("Dolphin", channel: 4, value: 0)
        settings.setNames(names, profile: profile.id)
        XCTAssertEqual(settings.names(profile: profile.id), names)
        XCTAssertTrue(settings.names(profile: "another.laser").isEmpty)
        let back = try JSONDecoder().decode(LaserSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(back, settings)
        XCTAssertEqual(back.names(profile: profile.id).name(channel: 4, value: 20), "Dolphin")

        settings.setNames(LaserNames(), profile: profile.id)
        XCTAssertTrue(settings.names.isEmpty, "no names left: the profile's entry goes")
        settings.setNames(names, profile: "")
        XCTAssertTrue(settings.names.isEmpty, "a profile without an id keeps nothing")
    }

    func testALaserFileSavedBeforeNamesExistedStillLoads() throws {
        // laser.json as written before the bench could name anything.
        let old =
            #"{"looks":[{"id":"1A5E0000-0000-4000-8000-000000000003","name":"Drop","gate":"always","controls":{"4":{"fixed":7}}}],"assignments":{"club/respiro":"1A5E0000-0000-4000-8000-000000000003"},"defaultLook":"1A5E0000-0000-4000-8000-000000000003"}"#
        let settings = try JSONDecoder().decode(LaserSettings.self, from: Data(old.utf8))
        XCTAssertTrue(settings.names.isEmpty)
        XCTAssertEqual(settings.looks.map(\.name), ["Drop"])
        XCTAssertEqual(settings.assignments["club/respiro"], settings.looks[0].id)
        // Something else under the key: no names, and the rest of the file is read.
        for odd in ["7", "[1,2]", "\"x\"", #"{"ehaho.l2600-34ch":5}"#] {
            let text = String(old.dropLast()) + #","names":\#(odd)}"#
            let read = try JSONDecoder().decode(LaserSettings.self, from: Data(text.utf8))
            XCTAssertTrue(read.names.isEmpty, odd)
            XCTAssertEqual(read.looks.map(\.name), ["Drop"], odd)
        }
    }

    // MARK: Walking

    func testTheWalkMovesByItsStepAndStopsAtTheEdges() {
        XCTAssertEqual(LaserWalk.value(10, movedBy: 1), 11)
        XCTAssertEqual(LaserWalk.value(10, movedBy: -1), 9)
        XCTAssertEqual(LaserWalk.value(10, movedBy: 16), 26)
        XCTAssertEqual(LaserWalk.value(250, movedBy: 16), 255, "no wrap: the walk ends at the top")
        XCTAssertEqual(LaserWalk.value(3, movedBy: -10), 0)
        XCTAssertTrue(LaserWalk.isAtEnd(255, step: 1))
        XCTAssertFalse(LaserWalk.isAtEnd(254, step: 1))
        XCTAssertTrue(LaserWalk.isAtEnd(0, step: -4))
        XCTAssertFalse(LaserWalk.isAtEnd(255, step: -4))
        XCTAssertEqual(LaserWalk.stepOptions.first, 1, "one value at a time is there")
        XCTAssertTrue(LaserWalk.secondOptions.allSatisfy { $0 >= 1 }, "never faster than can be seen")
    }

    // MARK: The plain controls

    func testALayerShowsItsPlainControlsWithoutItsSwitch() throws {
        let layer = try XCTUnwrap(profile.laser?.layers.first)
        let controls = profile.laserSimpleControls(layer: 0)
        let roles: [LaserLayerMap.Role] = [.group, .pattern, .color, .zoom, .rotation, .moveX, .moveY]
        XCTAssertEqual(controls.map(\.role), roles)
        XCTAssertEqual(controls.map(\.channel), roles.compactMap { layer.channel($0) })
        XCTAssertEqual(controls.count, 7, "the L2600 has all seven")
        XCTAssertFalse(controls.contains { $0.channel == layer.power }, "on/off is the section's switch")
        XCTAssertEqual(
            controls.map(\.role.title), ["Pattern set", "Pattern", "Colour", "Size", "Spin", "Move sideways", "Move up and down"])
        XCTAssertTrue(profile.laserSimpleControls(layer: 9).isEmpty)
        XCTAssertTrue(profile.laserSimpleControls(layer: -1).isEmpty)
        // A channel's role, and none for a channel that is no main control.
        let pattern = try XCTUnwrap(layer.pattern)
        XCTAssertEqual(profile.laserRole(channel: pattern)?.role, .pattern)
        XCTAssertEqual(profile.laserRole(channel: pattern)?.layer, 0)
        XCTAssertNil(profile.laserRole(channel: 2), "boundary and size is not one of them")
        XCTAssertNil(profile.laserRole(channel: 99))
    }

    // MARK: Words

    func testAValueReadsAsTheUsersNameAndElseAsTheProfileSaysIt() throws {
        let rotation = try XCTUnwrap(profile.channel(6)), pattern = try XCTUnwrap(profile.channel(4))
        var names = LaserNames()
        XCTAssertEqual(LaserWording.value(0, channel: 6, definition: rotation, names: names), "Static angle")
        XCTAssertEqual(LaserWording.value(40, channel: 4, definition: pattern, names: names), "One pattern per value")
        names.setName("Star", channel: 4, value: 32)
        XCTAssertEqual(LaserWording.value(40, channel: 4, definition: pattern, names: names), "Star")
        XCTAssertEqual(
            LaserWording.value(3, channel: 4, definition: pattern, names: names), "One pattern per value", "under the first name")
    }

    func testASettingReadsAsOneLine() throws {
        let pattern = try XCTUnwrap(profile.channel(4)), rotation = try XCTUnwrap(profile.channel(6))
        var names = LaserNames()
        names.setName("Dolphin", channel: 4, value: 0)
        names.setName("Star", channel: 4, value: 32)
        names.setName("Tunnel", channel: 4, value: 64)
        func line(_ setting: ControlSetting, _ number: Int = 4) -> String {
            LaserWording.sentence(setting, channel: number, definition: number == 4 ? pattern : rotation, names: names)
        }
        XCTAssertEqual(line(.fixed(40)), "Star")
        XCTAssertEqual(line(.steps(values: [1, 40, 70], everyBeats: 4)), "Dolphin → Star → Tunnel · every bar")
        XCTAssertEqual(
            line(.steps(values: [1, 5, 9, 40], everyBeats: 1)), "Dolphin → Star · every beat", "the same thing twice in a row reads once")
        XCTAssertEqual(line(.steps(values: [1, 40, 2], everyBeats: 8)), "Dolphin → Star → Dolphin · every 2 bars")
        XCTAssertEqual(line(.energy(low: 192, high: 223), 6), "Clockwise, slow to fast as Energy rises", "one thing at two speeds")
        XCTAssertEqual(line(.energy(low: 0, high: 223), 6), "From Static angle to Clockwise, fast as Energy rises")
        XCTAssertEqual(line(.energy(low: 1, high: 70)), "From Dolphin to Tunnel as Energy rises")
        XCTAssertEqual(line(.sceneColor, 6), "The scene's colour")
        XCTAssertEqual(
            [0.25, 0.5, 1, 2, 4, 8, 16].map(LaserWording.pace(everyBeats:)),
            ["four times a beat", "twice a beat", "every beat", "every 2 beats", "every bar", "every 2 bars", "every 4 bars"])
    }

    // MARK: The starter looks

    /// One pattern per beat could not be seen: the Drop look keeps each pattern for a bar.
    func testTheStarterDropLookKeepsAPatternForABar() throws {
        let drop = try XCTUnwrap(LaserLook.starters.first { $0.name == "Drop" })
        guard case .steps(let values, let everyBeats) = try XCTUnwrap(drop.controls[4]) else { return XCTFail("the pattern steps") }
        XCTAssertEqual(everyBeats, 4)
        XCTAssertEqual(values.count, 8)
        XCTAssertEqual(drop.gate, .always)
    }
}
