import XCTest

@testable import SidechainCore
@testable import SidechainEngine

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
        for other in [5, 6] { XCTAssertTrue(mixed.entries(channel: other).isEmpty, "nothing kept for channel \(other)") }
        XCTAssertEqual(try JSONDecoder().decode(LaserNames.self, from: JSONEncoder().encode(mixed)).entries(channel: 4).count, 2)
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
        XCTAssertEqual(settings.looks.first?.name, "Drop")
        XCTAssertEqual(settings.looks.first?.controls, [4: .fixed(7)])
        XCTAssertEqual(settings.assignments["club/respiro"], settings.looks[0].id)
        // Something else under the key: no names, and the rest of the file is read.
        for odd in ["7", "[1,2]", "\"x\"", #"{"ehaho.l2600-34ch":5}"#] {
            let text = String(old.dropLast()) + #","names":\#(odd)}"#
            let read = try JSONDecoder().decode(LaserSettings.self, from: Data(text.utf8))
            XCTAssertTrue(read.names.isEmpty, odd)
            XCTAssertEqual(read.looks.first?.controls, [4: .fixed(7)], odd)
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

    // MARK: Pattern libraries

    /// On the real unit the group channel of the L2600 chooses between two libraries: animations at
    /// 0 and shapes at 240, where patterns 0…127 are shapes.
    func testTheLaserProfileListsItsTwoPatternLibraries() throws {
        let layer = try XCTUnwrap(profile.laser?.layers.first)
        XCTAssertEqual(layer.patternSets.map(\.name), ["Animations", "Shapes"])
        XCTAssertEqual(layer.patternSets.map(\.value), [0, 240])
        XCTAssertEqual(layer.patternSet(group: 0)?.name, "Animations")
        XCTAssertEqual(layer.patternSet(group: 239)?.name, "Animations")
        XCTAssertEqual(layer.patternSet(group: 240)?.name, "Shapes")
        XCTAssertEqual(layer.patternSet(group: 255)?.name, "Shapes")
        XCTAssertEqual(layer.patternSets[0].lastPattern, 255)
        XCTAssertEqual(layer.patternSets[1].lastPattern, 127)
        // The second layer has no group channel, and so no libraries.
        XCTAssertEqual(profile.laser?.layers[1].patternSets, [])
        XCTAssertNil(profile.laser?.layers[1].patternSet(group: 240))
        // A layer map written before libraries existed reads as having none.
        let old = try JSONDecoder().decode(LaserLayerMap.self, from: Data(#"{"power":1,"group":3,"pattern":4}"#.utf8))
        XCTAssertNil(old.sets)
        XCTAssertEqual(old.patternSets, [])
    }

    func testAPatternIsReadInTheLibraryItsGroupChannelHasChosen() throws {
        let layer = try XCTUnwrap(profile.laser?.layers.first), group = try XCTUnwrap(layer.group)
        func context(_ channel: Int, group value: UInt8) -> LaserContext {
            profile.laserContext(channel: channel) { $0 == group ? value : 0 }
        }
        let animations = context(layer.pattern, group: 0), shapes = context(layer.pattern, group: 240)
        XCTAssertEqual(animations.library?.name, "Animations")
        XCTAssertNil(animations.scope, "the first library is where names without a scope belong")
        XCTAssertEqual(animations.lastValue, 255)
        XCTAssertEqual(shapes.library?.name, "Shapes")
        XCTAssertEqual(shapes.scope, 240)
        XCTAssertEqual(shapes.lastValue, 127)
        // Only the pattern channel has a library: the others mean the same whatever the group channel sends.
        XCTAssertEqual(context(try XCTUnwrap(layer.zoom), group: 240), .none)
        XCTAssertEqual(context(group, group: 240), .none)
        XCTAssertEqual(context(try XCTUnwrap(profile.laser?.layers[1].pattern), group: 240), .none)
        XCTAssertEqual(LaserContext.none.lastValue, 255)
    }

    /// The names given while the animations were on belong to them: among the shapes pattern 35 is
    /// "Shapes 35", not a flamingo.
    func testNamesOfOneLibraryDoNotLabelTheOther() throws {
        let pattern = try XCTUnwrap(profile.channel(4))
        var names = LaserNames()
        names.setName("dolphin", channel: 4, value: 0)
        names.setName("flamingo?", channel: 4, value: 31)
        let shapes = LaserContext(library: LaserPatternSet(value: 240, name: "Shapes", patterns: 128), scope: 240)
        let animations = LaserContext(library: LaserPatternSet(value: 0, name: "Animations"), scope: nil)
        XCTAssertEqual(LaserWording.value(35, channel: 4, definition: pattern, names: names, context: animations), "flamingo?")
        XCTAssertEqual(LaserWording.value(35, channel: 4, definition: pattern, names: names, context: shapes), "Shapes 35")
        XCTAssertTrue(names.entries(channel: 4, scope: 240).isEmpty)
        // A shape can have a name of its own, kept apart from the animations'.
        names.setName("row of dots", channel: 4, value: 35, scope: 240)
        XCTAssertEqual(LaserWording.value(35, channel: 4, definition: pattern, names: names, context: shapes), "row of dots")
        XCTAssertEqual(LaserWording.value(35, channel: 4, definition: pattern, names: names, context: animations), "flamingo?")
        XCTAssertEqual(
            LaserWording.value(20, channel: 4, definition: pattern, names: names, context: shapes), "Shapes 20", "under the first name")
        XCTAssertEqual(names.entries(channel: 4).map(\.name), ["dolphin", "flamingo?"], "the names without a scope are as they were")
        names.removeName(channel: 4, value: 40, scope: 240)
        XCTAssertTrue(names.entries(channel: 4, scope: 240).isEmpty)
        XCTAssertEqual(names.entries(channel: 4).count, 2)
    }

    func testScopedNamesSurviveTheFileAndOldFilesReadAsUnscoped() throws {
        var names = LaserNames()
        names.setName("dolphin", channel: 4, value: 0)
        names.setName("row of dots", channel: 4, value: 35, scope: 240)
        let data = try JSONEncoder().encode(names)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["4", "4@240"])
        XCTAssertEqual(try JSONDecoder().decode(LaserNames.self, from: data), names)
        // Keys that are not a channel, alone or with a library's value, are skipped.
        let odd =
            #"{"4@240":[{"value":1,"name":"a"}],"4@":[{"value":1,"name":"b"}],"4@999":[{"value":1,"name":"c"}],"@240":[{"value":1,"name":"d"}],"4@1@2":[{"value":1,"name":"e"}],"0@5":[{"value":1,"name":"f"}]}"#
        let read = try JSONDecoder().decode(LaserNames.self, from: Data(odd.utf8))
        XCTAssertEqual(read.entries(channel: 4, scope: 240).map(\.name), ["a"])
        XCTAssertTrue(read.entries(channel: 4).isEmpty, "none of them without a library")
        XCTAssertEqual(try JSONDecoder().decode(LaserNames.self, from: JSONEncoder().encode(read)), read)
    }

    /// A control with names is walked name by name: one press lands where the next picture starts.
    func testANamedControlIsSteppedFromNameToName() {
        var names = LaserNames()
        for (value, name) in [(0, "dolphin"), (31, "flamingo?"), (48, "winnie the pooh"), (56, "butterfly")] {
            names.setName(name, channel: 4, value: UInt8(value))
        }
        XCTAssertEqual(names.neighbour(of: 0, channel: 4, direction: 1), 31)
        XCTAssertEqual(names.neighbour(of: 12, channel: 4, direction: 1), 31, "from inside a band, on to the next name")
        XCTAssertEqual(names.neighbour(of: 31, channel: 4, direction: 1), 48)
        XCTAssertNil(names.neighbour(of: 56, channel: 4, direction: 1), "nothing after the last name")
        XCTAssertNil(names.neighbour(of: 200, channel: 4, direction: 1))
        XCTAssertEqual(names.neighbour(of: 56, channel: 4, direction: -1), 48)
        XCTAssertEqual(names.neighbour(of: 40, channel: 4, direction: -1), 31, "from inside a band, back to its start")
        XCTAssertEqual(names.neighbour(of: 31, channel: 4, direction: -1), 0)
        XCTAssertNil(names.neighbour(of: 0, channel: 4, direction: -1))
        XCTAssertNil(names.neighbour(of: 10, channel: 5, direction: 1), "a control without names")
        XCTAssertNil(names.neighbour(of: 10, channel: 4, scope: 240, direction: 1), "another library has its own")
    }

    // MARK: Slides

    /// A slide is on each value when its step begins and on the way to the next one in between, back
    /// to the first after the last: a position moves instead of jumping.
    func testASlideMovesInAStraightLineFromEachStopToTheNext() {
        func at(_ beat: Double, _ values: [UInt8] = [0, 100], every: Double = 1) -> UInt8 {
            LaserLook.glideValue(values, beat: beat, everyBeats: every)
        }
        XCTAssertEqual([0, 0.25, 0.5, 0.75].map { at($0) }, [0, 25, 50, 75])
        XCTAssertEqual([1, 1.25, 1.5, 1.75, 2].map { at($0) }, [100, 75, 50, 25, 0], "and back: two stops are there and back")
        XCTAssertEqual(at(0.5, every: 4), 13, "a slower slide: an eighth of the way after half a beat of four")
        XCTAssertEqual([0, 0.5, 1, 1.5, 2, 2.5, 3].map { at($0, [0, 100, 40]) }, [0, 50, 100, 70, 40, 20, 0])
        XCTAssertEqual(at(-0.25), 25, "before beat 0 it is on its way back to the first stop, a quarter short of it")
        // Nothing to slide between, and numbers that are not numbers: the first stop.
        XCTAssertEqual(at(3.7, [42]), 42)
        XCTAssertEqual(LaserLook.glideValue([], beat: 1, everyBeats: 1), 0)
        for bad in [Double.nan, .infinity, 0, -2] { XCTAssertEqual(at(0.5, every: bad), 0) }
        XCTAssertEqual(at(.nan), 0)
        // Thirty frames a second at 140 BPM: no jump of more than a few values between two frames.
        let frames = stride(from: 0.0, to: 8, by: 140.0 / 60 / 30).map { Int(at($0, [0, 127], every: 2)) }
        XCTAssertLessThanOrEqual(zip(frames, frames.dropFirst()).map { abs($0 - $1) }.max()!, 6)
        XCTAssertEqual(Set(frames).count > 60, true, "many positions on the way, not five")
    }

    func testALookRendersASlideAndItSurvivesTheFile() throws {
        var look = LaserLook(name: "Dots", gate: .always)
        look.set(.fixed(240), channel: 3, profile: profile)
        look.set(.fixed(35), channel: 4, profile: profile)
        look.set(.glide(values: [0, 127], everyBeats: 2), channel: 7, profile: profile)
        let bytes = { (beat: Double) in
            look.bytes(profile: self.profile, beat: beat, energy: 0.5, sceneColor: LightColor(1, 1, 1), lit: true)
        }
        XCTAssertEqual(bytes(0)[2], 240)
        XCTAssertEqual(bytes(0)[3], 35)
        XCTAssertEqual([0, 1, 2, 3, 4].map { bytes($0)[6] }, [0, 64, 127, 64, 0])
        let back = try JSONDecoder().decode(LaserLook.self, from: JSONEncoder().encode(look))
        XCTAssertEqual(back, look)
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(look), encoding: .utf8))
        XCTAssertTrue(json.contains("\"glide\""), json)
        // A pace that is missing reads as one beat, as for steps.
        let loose = try JSONDecoder().decode(ControlSetting.self, from: Data(#"{"glide":{"values":[1,9]}}"#.utf8))
        XCTAssertEqual(loose, .glide(values: [1, 9], everyBeats: 1))
    }

    func testTheBenchEditsASlideLikeAListOfSteps() throws {
        let move = try XCTUnwrap(profile.channel(7))
        XCTAssertEqual(ControlSetting.glide(values: [1, 2], everyBeats: 1).mode, .glide)
        XCTAssertEqual(ControlSetting.Mode.allCases, [.fixed, .steps, .glide, .loop, .energy, .sceneColor])
        // From a fixed position: to the end of its range and back.
        XCTAssertEqual(
            ControlSetting.fixed(20).converted(to: .glide, current: 20, channel: move), .glide(values: [20, 127], everyBeats: 1))
        XCTAssertEqual(
            ControlSetting.fixed(127).converted(to: .glide, current: 127, channel: move), .glide(values: [127, 0], everyBeats: 1))
        // Steps and a slide keep their list and pace when one becomes the other.
        let steps = ControlSetting.steps(values: [0, 64, 127], everyBeats: 2)
        XCTAssertEqual(steps.converted(to: .glide, current: 0, channel: move), .glide(values: [0, 64, 127], everyBeats: 2))
        XCTAssertEqual(
            ControlSetting.glide(values: [0, 64, 127], everyBeats: 2).converted(to: .steps, current: 9, channel: move), steps)
        var slide = ControlSetting.glide(values: [0, 127], everyBeats: 1)
        XCTAssertEqual(slide.stepValues, [0, 127])
        slide = slide.settingStep(at: 1, to: 90).withEveryBeats(4)
        XCTAssertEqual(slide, .glide(values: [0, 90], everyBeats: 4))
        slide = slide.addingStep(channel: move)
        XCTAssertEqual(slide.stepValues.count, 3)
        XCTAssertEqual(slide.mode, .glide, "still a slide")
        slide = slide.removingStep(at: 2).removingStep(at: 1).removingStep(at: 0)
        XCTAssertEqual(slide, .glide(values: [0], everyBeats: 4), "the last stop stays")
    }

    func testASlideReadsAsWhereItGoes() throws {
        let move = try XCTUnwrap(profile.channel(7)), pattern = try XCTUnwrap(profile.channel(4))
        var names = LaserNames()
        names.setName("dolphin", channel: 4, value: 0)
        names.setName("star", channel: 4, value: 32)
        // Positions inside one range share its words, so they read as numbers.
        XCTAssertEqual(
            LaserWording.sentence(.glide(values: [0, 127], everyBeats: 1), channel: 7, definition: move, names: names),
            "Slides 0 → 127 · every beat")
        XCTAssertEqual(
            LaserWording.sentence(.glide(values: [0, 40], everyBeats: 4), channel: 4, definition: pattern, names: names),
            "Slides dolphin → star · every bar")
    }

    // MARK: A pattern in a smaller library

    /// Shapes has 128 patterns: a pattern setting brought over from Animations keeps nothing above 127.
    func testASettingIsLimitedToTheValuesItsLibraryHas() {
        XCTAssertEqual(ControlSetting.fixed(200).limited(to: 127), .fixed(0), "back to the first pattern")
        XCTAssertEqual(ControlSetting.fixed(127).limited(to: 127), .fixed(127))
        let steps = ControlSetting.steps(values: [10, 200, 127, 128], everyBeats: 4)
        XCTAssertEqual(steps.limited(to: 127), .steps(values: [10, 0, 127, 0], everyBeats: 4))
        XCTAssertEqual(ControlSetting.glide(values: [0, 255], everyBeats: 2).limited(to: 127), .glide(values: [0, 0], everyBeats: 2))
        XCTAssertEqual(ControlSetting.energy(low: 100, high: 180).limited(to: 127), .energy(low: 100, high: 0))
        XCTAssertEqual(ControlSetting.sceneColor.limited(to: 127), .sceneColor)
        // A library with all 256 changes nothing.
        for setting in [ControlSetting.fixed(255), .steps(values: [0, 255], everyBeats: 1), .energy(low: 128, high: 255)] {
            XCTAssertEqual(setting.limited(to: 255), setting)
        }
    }

    // MARK: A loop

    /// A loop slides like a slide but starts again at the first value instead of sliding back: for an
    /// angle whose two ends are the same direction, a spin that keeps going one way.
    func testALoopRunsToTheLastValueAndStartsAgain() {
        func at(_ beat: Double, _ values: [UInt8] = [0, 127], every: Double = 4) -> UInt8 {
            LaserLook.loopValue(values, beat: beat, everyBeats: every)
        }
        XCTAssertEqual([0.0, 1, 2, 3, 3.99, 4, 5, 8].map { at($0) }, [0, 32, 64, 95, 127, 0, 32, 0])
        XCTAssertEqual(at(-1), 95, "before beat 0 it is on its way as well")
        XCTAssertEqual(at(-4), 0)
        // Downwards turns the other way.
        XCTAssertEqual([0.0, 2, 4].map { at($0, [127, 0]) }, [127, 64, 127])
        // Three values are two slides, then the start again: the round takes two paces.
        XCTAssertEqual([0.0, 0.5, 1, 1.5, 2, 2.5].map { at($0, [0, 100, 20], every: 1) }, [0, 50, 100, 60, 0, 50])
        // One value, no value and broken numbers stand still.
        XCTAssertEqual(at(3, [9]), 9)
        XCTAssertEqual(at(3, []), 0)
        XCTAssertEqual(at(3, [5, 90], every: 0), 5)
        XCTAssertEqual(at(.nan, [5, 90]), 5)
        XCTAssertEqual(at(.infinity, [5, 90]), 5)
    }

    func testALoopIsSavedReadAndSaidInWords() throws {
        let look = LaserLook(name: "Spin", gate: .always, controls: [6: .loop(values: [0, 127], everyBeats: 2)])
        let data = try JSONEncoder().encode(look)
        XCTAssertTrue(try XCTUnwrap(String(data: data, encoding: .utf8)).contains("\"loop\""))
        XCTAssertEqual(try JSONDecoder().decode(LaserLook.self, from: data), look)
        let loose = try JSONDecoder().decode(ControlSetting.self, from: Data(#"{"loop":{"values":[1,9]}}"#.utf8))
        XCTAssertEqual(loose, .loop(values: [1, 9], everyBeats: 1))

        let spin = try XCTUnwrap(profile.channel(6))
        func words(_ setting: ControlSetting) -> String {
            LaserWording.sentence(setting, channel: 6, definition: spin, names: LaserNames())
        }
        XCTAssertEqual(words(.loop(values: [0, 127], everyBeats: 4)), "Loops 0 → 127 · every bar")
        XCTAssertEqual(words(.loop(values: [0, 127], everyBeats: 2)), "Loops 0 → 127 · every 2 beats")
        XCTAssertEqual(words(.loop(values: [0, 60, 127], everyBeats: 2)), "Loops 0 → 60 → 127 · every bar", "the time of the whole round")
        // Stops the user named read by their names, as those of a slide do.
        var names = LaserNames()
        names.setName("upright", channel: 6, value: 0)
        names.setName("on its side", channel: 6, value: 32)
        XCTAssertEqual(
            LaserWording.sentence(.loop(values: [0, 40], everyBeats: 4), channel: 6, definition: spin, names: names),
            "Loops upright → on its side · every bar")
        XCTAssertEqual(
            LaserWording.sentence(.loop(values: [0, 20], everyBeats: 4), channel: 6, definition: spin, names: names),
            "Loops 0 → 20 · every bar", "two stops with one name: the numbers say more")
    }

    func testTheBenchEditsALoopLikeAListAndKeepsItWhenTheWayThroughChanges() throws {
        let spin = try XCTUnwrap(profile.channel(6))
        // From a fixed angle: the whole range of angles, a turn a bar.
        XCTAssertEqual(ControlSetting.fixed(40).converted(to: .loop, current: 40, channel: spin), .loop(values: [0, 127], everyBeats: 4))
        // Steps, a slide and a loop are three ways through one list.
        let loop = ControlSetting.loop(values: [0, 60, 127], everyBeats: 2)
        XCTAssertEqual(loop.converted(to: .glide, current: 0, channel: spin), .glide(values: [0, 60, 127], everyBeats: 2))
        XCTAssertEqual(loop.converted(to: .steps, current: 0, channel: spin), .steps(values: [0, 60, 127], everyBeats: 2))
        XCTAssertEqual(
            ControlSetting.steps(values: [1, 2], everyBeats: 8).converted(to: .loop, current: 1, channel: spin),
            .loop(values: [1, 2], everyBeats: 8))
        XCTAssertEqual(loop.stepValues, [0, 60, 127])
        XCTAssertEqual(loop.removingStep(at: 1), .loop(values: [0, 127], everyBeats: 2))
        XCTAssertEqual(loop.settingStep(at: 2, to: 100), .loop(values: [0, 60, 100], everyBeats: 2))
        XCTAssertEqual(loop.withEveryBeats(8), .loop(values: [0, 60, 127], everyBeats: 8))
        XCTAssertEqual(loop.addingStep(channel: spin).stepValues.count, 4)
        XCTAssertEqual(ControlSetting.loop(values: [0, 200], everyBeats: 1).limited(to: 127), .loop(values: [0, 0], everyBeats: 1))
    }
}
