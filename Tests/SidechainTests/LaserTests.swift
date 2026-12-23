import CoreGraphics
import XCTest
@testable import SidechainCore
import SidechainOutput

/// Laser support in SidechainCore: `control` channels, the 34-channel L2600 profile, looks and the preview decode.
final class LaserTests: XCTestCase {
    private var profilesDirectory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Profiles", isDirectory: true)
    }

    private func bundled(_ id: String) throws -> FixtureProfile {
        let loaded = ProfileLibrary.loadProfiles(in: profilesDirectory)
        XCTAssertEqual(loaded.errors, [])
        return try XCTUnwrap(loaded.profiles.first { $0.id == id }, id)
    }

    private func l2600() throws -> FixtureProfile { try bundled("ehaho.l2600-34ch") }

    private func object<T: Encodable>(_ value: T) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    private static let colors = [
        LaserColorOption(value: 8, name: "Red", r: 1, g: 0, b: 0),
        LaserColorOption(value: 16, name: "Yellow", r: 1, g: 1, b: 0),
        LaserColorOption(value: 24, name: "Green", r: 0, g: 1, b: 0),
        LaserColorOption(value: 32, name: "Cyan", r: 0, g: 1, b: 1),
        LaserColorOption(value: 40, name: "Blue", r: 0, g: 0, b: 1),
        LaserColorOption(value: 48, name: "Pink", r: 1, g: 0, b: 1),
        LaserColorOption(value: 56, name: "White", r: 1, g: 1, b: 1),
    ]

    /// A small laser: 1 on/off (gate), 2 pattern, 3 zoom, 4 rotation, 5 colour, 6 an ordinary red channel.
    private func mini(colors: [LaserColorOption] = LaserTests.colors) -> FixtureProfile {
        FixtureProfile(
            id: "test.laser", name: "Test laser", mode: "6",
            channels: [
                ChannelDefinition(.control, value: 225, name: "On/off", gate: true),
                ChannelDefinition(.control, value: 7, name: "Pattern"),
                ChannelDefinition(.control, value: 64, name: "Zoom"),
                ChannelDefinition(.control, value: 0, name: "Rotation"),
                ChannelDefinition(.control, value: 3, name: "Colour"),
                ChannelDefinition(.red),
            ],
            visual: FixtureAppearance(kind: .laser),
            laser: LaserMap(layers: [LaserLayerMap(power: 1, pattern: 2, zoom: 3, rotation: 4, color: 5)], colors: colors))
    }

    private func look(_ controls: [Int: ControlSetting], gate: LaserGate = .always) -> LaserLook {
        LaserLook(name: "T", gate: gate, controls: controls)
    }

    private func render(
        _ controls: [Int: ControlSetting], gate: LaserGate = .always, profile: FixtureProfile? = nil, beat: Double = 0,
        energy: Double = 0, color: LightColor = .black, lit: Bool = true
    ) -> [UInt8] {
        look(controls, gate: gate).bytes(profile: profile ?? mini(), beat: beat, energy: energy, sceneColor: color, lit: lit)
    }

    // MARK: Profile model

    func testControlIsAChannelKindAndCountsAsALightChannel() {
        XCTAssertTrue(ChannelKind.allCases.contains(.control))
        XCTAssertEqual(ChannelKind.control.rawValue, "control")
        XCTAssertFalse(ChannelKind.control.label.isEmpty)
        let onlyControls = FixtureProfile(id: "c", name: "C", channels: [ChannelDefinition(.control, value: 10)])
        XCTAssertEqual(onlyControls.problems, [])
        XCTAssertTrue(onlyControls.hasControls)
        XCTAssertEqual(onlyControls.channelSegments, [nil], "a control channel has no segment")
        XCTAssertEqual(onlyControls.rgbSegmentCount, 0)
        XCTAssertEqual(onlyControls.cobCount, 0)
        XCTAssertFalse(FixtureProfile(id: "r", name: "R", channels: [.init(.red), .init(.ignore)]).hasControls)
        XCTAssertFalse(FixtureProfile(id: "i", name: "I", channels: [.init(.ignore)]).problems.isEmpty)
    }

    func testChannelNameRangesAndGateRoundTrip() throws {
        let channel = ChannelDefinition(
            .control, value: 225, name: "On/off",
            ranges: [ChannelRange(from: 0, to: 0, label: "Off"), ChannelRange(from: 1, to: 255, label: "On")],
            gate: true)
        let json = try object(channel)
        XCTAssertEqual(Set(json.keys), ["kind", "value", "name", "ranges", "gate"])
        XCTAssertEqual(json["kind"] as? String, "control")
        XCTAssertEqual(json["gate"] as? Bool, true)
        XCTAssertEqual((json["ranges"] as? [[String: Any]])?.first?["label"] as? String, "Off")
        XCTAssertEqual(try JSONDecoder().decode(ChannelDefinition.self, from: JSONEncoder().encode(channel)), channel)

        let plain = try JSONDecoder().decode(ChannelDefinition.self, from: Data(#"{ "kind" : "control", "value" : 64 }"#.utf8))
        XCTAssertEqual(plain, ChannelDefinition(.control, value: 64))
        XCTAssertNil(plain.name)
        XCTAssertNil(plain.ranges)
        XCTAssertNil(plain.gate)
        XCTAssertEqual(Set(try object(plain).keys), ["kind", "value"])
    }

    /// Profiles written before this change decode as before and re-encode without any of the new keys.
    func testOldProfilesDecodeAndReencodeWithoutTheNewKeys() throws {
        let sixChannel = try Data(contentsOf: profilesDirectory.appendingPathComponent("ehaho.l2600-6ch.json"))
        let rgb = Data(
            #"""
            {
              "id" : "acme.rgb", "name" : "RGB", "manufacturer" : "Acme", "mode" : "3 CH", "isGeneric" : false,
              "isVerified" : false, "notes" : "",
              "channels" : [ { "kind" : "red", "value" : 0 }, { "kind" : "green", "value" : 0 }, { "kind" : "blue", "value" : 0, "segment" : 0 } ]
            }
            """#.utf8)
        for (data, footprint, hasVisual) in [(sixChannel, 6, true), (rgb, 3, false)] {
            let profile = try JSONDecoder().decode(FixtureProfile.self, from: data)
            XCTAssertEqual(profile.footprint, footprint)
            XCTAssertNil(profile.laser)
            XCTAssertFalse(profile.hasControls)
            XCTAssertTrue(profile.channels.allSatisfy { $0.name == nil && $0.ranges == nil && $0.gate == nil })
            let encoded = try object(profile)
            let before = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(Set(encoded.keys), Set(before.keys), "no new top-level keys")
            XCTAssertNil(encoded["laser"])
            XCTAssertEqual(encoded["visual"] != nil, hasVisual)
            let channels = try XCTUnwrap(encoded["channels"] as? [[String: Any]])
            let original = try XCTUnwrap(before["channels"] as? [[String: Any]])
            XCTAssertEqual(channels.map { Set($0.keys) }, original.map { Set($0.keys) }, "no new channel keys")
            for channel in channels {
                XCTAssertNil(channel["name"])
                XCTAssertNil(channel["ranges"])
                XCTAssertNil(channel["gate"])
            }
            XCTAssertEqual(try JSONDecoder().decode(FixtureProfile.self, from: JSONEncoder().encode(profile)), profile)
        }
    }

    func testTheSixChannelStarterProfileStillWorks() throws {
        let profile = try bundled("ehaho.l2600-6ch")
        XCTAssertEqual(profile.channels.map(\.kind), [.dimmer, .ignore, .ignore, .ignore, .ignore, .constant])
        XCTAssertEqual(DMXComposer.channelValues(profile: profile, color: .black, master: 1), [255, 0, 0, 0, 0, 100])
        XCTAssertEqual(DMXComposer.channelValues(profile: profile, color: .black, master: 0), [0, 0, 0, 0, 0, 100])
    }

    func testLaserMapRoundTripsAndAMalformedOneIsDropped() throws {
        let profile = mini()
        let encoded = try object(profile)
        let laser = try XCTUnwrap(encoded["laser"] as? [String: Any])
        let layer = try XCTUnwrap((laser["layers"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(layer.keys), ["power", "pattern", "zoom", "rotation", "color"], "absent channels are omitted")
        XCTAssertEqual(try JSONDecoder().decode(FixtureProfile.self, from: JSONEncoder().encode(profile)), profile)

        var broken = encoded
        broken["laser"] = ["layers": "none"]
        let decoded = try JSONDecoder().decode(FixtureProfile.self, from: JSONSerialization.data(withJSONObject: broken))
        XCTAssertNil(decoded.laser, "a malformed laser map is dropped, the profile still loads")
        XCTAssertEqual(decoded.channels, profile.channels)
    }

    func testFingerprintIgnoresTheLaserMapButNotTheChannelMap() {
        func fingerprint(_ profile: FixtureProfile) -> String {
            let fixture = PatchedFixture(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, label: "Laser", profileID: profile.id, universe: 1,
                address: 1)
            return Patch(fixtures: [fixture], customProfiles: [profile]).fingerprint(library: ProfileLibrary())
        }
        let base = mini()
        var edited = base
        edited.laser = nil
        edited.visual = nil
        XCTAssertEqual(fingerprint(edited), fingerprint(base), "the preview map never changes a DMX value")

        var gate = base
        gate.channels[0].gate = nil
        XCTAssertNotEqual(fingerprint(gate), fingerprint(base), "the gate flag changes what is sent")
        var value = base
        value.channels[2].value = 65
        XCTAssertNotEqual(fingerprint(value), fingerprint(base))
        var kind = base
        kind.channels[5] = ChannelDefinition(.green)
        XCTAssertNotEqual(fingerprint(kind), fingerprint(base))

        // A profile from before this change hashes the same bytes as ever: no new key appears in its channels.
        let plain = FixtureProfile(id: "p", name: "P", channels: [.init(.dimmer), .init(.red, segment: 0), .init(.constant, value: 9)])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let channels = String(decoding: (try? encoder.encode(plain.fingerprinted.channels)) ?? Data(), as: UTF8.self)
        XCTAssertEqual(
            channels, #"[{"kind":"dimmer","value":0},{"kind":"red","segment":0,"value":0},{"kind":"constant","value":9}]"#)
    }

    // MARK: The bundled 34-channel profile

    func testL2600ProfessionalProfile() throws {
        let profile = try l2600()
        XCTAssertEqual(profile.problems, [])
        XCTAssertEqual(profile.footprint, 34)
        XCTAssertEqual(profile.manufacturer, "Ehaho")
        XCTAssertFalse(profile.isVerified)
        XCTAssertFalse(profile.isGeneric)
        XCTAssertTrue(profile.hasControls)
        XCTAssertTrue(profile.channels.allSatisfy { $0.kind == .control })
        XCTAssertEqual(profile.appearance, FixtureAppearance(kind: .laser))
        for (index, channel) in profile.channels.enumerated() {
            XCTAssertFalse((channel.name ?? "").isEmpty, "CH\(index + 1) has a name")
            let ranges = try XCTUnwrap(channel.ranges, "CH\(index + 1) has ranges")
            XCTAssertFalse(ranges.isEmpty, "CH\(index + 1)")
            XCTAssertEqual(ranges.first?.from, 0, "CH\(index + 1) ranges start at 0")
            XCTAssertEqual(ranges.last?.to, 255, "CH\(index + 1) ranges end at 255")
            for range in ranges {
                XCTAssertLessThanOrEqual(range.from, range.to, "CH\(index + 1) \(range.label)")
                XCTAssertFalse(range.label.isEmpty, "CH\(index + 1)")
            }
            for (a, b) in zip(ranges, ranges.dropFirst()) {
                XCTAssertEqual(Int(a.to) + 1, Int(b.from), "CH\(index + 1): ranges are contiguous")
            }
        }
        XCTAssertEqual(Set(profile.channels.compactMap(\.name)).count, 34, "names are unique")

        // Gates and defaults: layer A in manual mode, layer B off, a medium static size, everything else 0.
        XCTAssertEqual(profile.channels.enumerated().filter { $0.element.gate == true }.map { $0.offset + 1 }, [1, 18])
        var defaults = [UInt8](repeating: 0, count: 34)
        defaults[0] = 225
        defaults[4] = 64
        defaults[21] = 64
        XCTAssertEqual(profile.channels.map(\.value), defaults)

        // Assumptions and reconstructions are labelled.
        func label(_ channel: Int, _ value: UInt8) -> String? {
            profile.channels[channel - 1].ranges?.first { $0.from <= value && value <= $0.to }?.label
        }
        XCTAssertEqual(label(1, 225), "Manual (assumed; manual says 'Saving')")
        XCTAssertEqual(label(18, 225), "Manual (assumed; manual says 'Saving')")
        XCTAssertEqual(label(5, 64), "Static size")
        XCTAssertEqual(label(5, 128), "Zoom out, slow to fast")
        XCTAssertEqual(label(22, 64), "Static size")
        for channel in [12, 29] {
            let white = try XCTUnwrap(profile.channels[channel - 1].ranges?.first { $0.from == 56 })
            XCTAssertEqual(white.to, 63)
            XCTAssertTrue(white.label.hasPrefix("White"), white.label)
            XCTAssertTrue(white.label.contains("(unclear in manual)"), white.label)
            XCTAssertEqual(label(channel, 8), "Red")
            XCTAssertEqual(label(channel, 160)?.hasPrefix("Seven colours"), true)
        }
        for channel in [3, 17, 34] {
            let ranges = try XCTUnwrap(profile.channels[channel - 1].ranges)
            XCTAssertGreaterThan(ranges.count, 2, "CH\(channel)")
            XCTAssertTrue(ranges.allSatisfy { $0.label.contains("(unclear in manual)") }, "CH\(channel)")
        }
        for phrase in ["Class 3B", "never aim", "Saving", "CH3", "CH17", "CH34", "Not verified on hardware"] {
            XCTAssertTrue(profile.notes.contains(phrase), phrase)
        }
    }

    func testL2600LaserMapAndColourTable() throws {
        let profile = try l2600()
        let map = try XCTUnwrap(profile.laser)
        XCTAssertEqual(
            map.layers,
            [
                // The two pattern libraries the group channel chooses between, as found on the real unit.
                LaserLayerMap(
                    power: 1, group: 3, pattern: 4, zoom: 5, rotation: 6, moveX: 7, moveY: 8, color: 12,
                    sets: [LaserPatternSet(value: 0, name: "Animations"), LaserPatternSet(value: 240, name: "Shapes", patterns: 128)]),
                LaserLayerMap(power: 18, pattern: 21, zoom: 22, rotation: 23, moveX: 24, moveY: 25, color: 29),
            ])
        XCTAssertEqual(map.colors.map(\.value), [8, 16, 24, 32, 40, 48, 56])
        XCTAssertEqual(map.colors.map { $0.name.lowercased() }, ["red", "yellow", "green", "cyan", "blue", "pink", "white"])
        XCTAssertEqual(
            map.colors.map { [$0.r, $0.g, $0.b] }, [[1, 0, 0], [1, 1, 0], [0, 1, 0], [0, 1, 1], [0, 0, 1], [1, 0, 1], [1, 1, 1]])
        for layer in map.layers {
            for channel in [layer.power, layer.group, layer.pattern, layer.zoom, layer.rotation, layer.moveX, layer.moveY, layer.color]
                .compactMap({ $0 })
            {
                XCTAssertTrue((1...34).contains(channel))
            }
        }
        // The defaults show layer A only, still and centred in size.
        let states = map.states(bytes: profile.channels.map(\.value))
        XCTAssertEqual(states.count, 2)
        XCTAssertTrue(states[0].on)
        XCTAssertFalse(states[1].on)
        XCTAssertEqual(states[0].size, 64.0 / 127, accuracy: 1e-9)
        XCTAssertEqual(states[0].spin, 0)
        XCTAssertNil(states[0].color, "0 = original colours")
    }

    // MARK: Composer

    func testOrdinaryProfilesAreByteIdenticalWithAndWithoutControls() {
        let levels = FixtureLevels(rgb: [LightColor(1, 0.5, 0.25)], cob: [0.7])
        for profile in ProfileLibrary.builtIn {
            for scale in [0, 0.4, 1] {
                let plain = DMXComposer.channelValues(profile: profile, levels: levels, scale: scale)
                XCTAssertEqual(DMXComposer.channelValues(profile: profile, levels: levels, scale: scale, controls: nil), plain, profile.id)
                let noise = [UInt8](repeating: 99, count: profile.footprint)
                XCTAssertEqual(
                    DMXComposer.channelValues(profile: profile, levels: levels, scale: scale, controls: noise), plain, profile.id)
            }
        }
        let rgb = ProfileLibrary().profile(id: "generic.rgb3")!
        let colourOnly = FixtureLevels(rgb: [LightColor(1, 0.5, 0.25)], cob: [])
        XCTAssertEqual(DMXComposer.channelValues(profile: rgb, levels: colourOnly, scale: 1, controls: [1, 2, 3]), [255, 128, 64])
    }

    func testControlChannelsSendTheirDefaultsWithoutControls() {
        let profile = mini()
        let levels = FixtureLevels(uniform: LightColor(1, 0, 0))
        XCTAssertEqual(DMXComposer.channelValues(profile: profile, levels: levels, scale: 1), [225, 7, 64, 0, 3, 255])
        XCTAssertEqual(
            DMXComposer.channelValues(profile: profile, levels: levels, scale: 0.5), [225, 7, 64, 0, 3, 128], "controls are not dimmed")
        XCTAssertEqual(
            DMXComposer.channelValues(profile: profile, levels: levels, scale: 0), [0, 7, 64, 0, 3, 0], "the gate closes at scale 0")
        XCTAssertEqual(DMXComposer.channelValues(profile: profile, levels: levels, scale: -1), [0, 7, 64, 0, 3, 0])
        XCTAssertEqual(DMXComposer.channelValues(profile: profile, levels: levels, scale: .nan), [0, 7, 64, 0, 3, 0])
    }

    func testControlsReplaceTheDefaultsAndTheGateStillFollowsTheScale() {
        let profile = mini()
        let levels = FixtureLevels(uniform: LightColor(0, 0, 0))
        let controls: [UInt8] = [240, 12, 100, 200, 16, 77]
        XCTAssertEqual(
            DMXComposer.channelValues(profile: profile, levels: levels, scale: 1, controls: controls), [240, 12, 100, 200, 16, 0],
            "the byte of a non-control channel is ignored")
        XCTAssertEqual(DMXComposer.channelValues(profile: profile, levels: levels, scale: 0, controls: controls), [0, 12, 100, 200, 16, 0])
        XCTAssertEqual(
            DMXComposer.channelValues(profile: profile, levels: levels, scale: 1, controls: [0, 12]), [0, 12, 64, 0, 3, 0],
            "a look may switch the gate off; missing bytes fall back to the defaults")
        XCTAssertEqual(DMXComposer.channelValues(profile: profile, levels: levels, scale: 1, controls: []), [225, 7, 64, 0, 3, 0])
    }

    func testComposeTakesControlsPerFixtureAndBlackoutStillZeroesEverything() throws {
        let laser = mini()
        let patch = Patch(
            fixtures: [
                PatchedFixture(label: "Par", profileID: "generic.rgb3", universe: 1, address: 1),
                PatchedFixture(label: "Laser", profileID: laser.id, universe: 1, address: 10),
                PatchedFixture(label: "Laser 2", profileID: laser.id, universe: 1, address: 20),
            ], customProfiles: [laser])
        let levels = Array(repeating: FixtureLevels(uniform: LightColor(1, 0, 0)), count: 3)
        let universe = try XCTUnwrap(PortAddress(1))
        let controls: [[UInt8]?] = [nil, [230, 9, 80, 196, 24, 0]]

        let plain = try XCTUnwrap(
            DMXComposer.compose(patch: patch, library: ProfileLibrary(), levels: levels, scales: [1, 1, 1], blackout: false)[universe])
        XCTAssertEqual(Array(plain[0..<3]), [255, 0, 0])
        XCTAssertEqual(Array(plain[9..<15]), [225, 7, 64, 0, 3, 255], "defaults without controls")
        XCTAssertEqual(Array(plain[19..<25]), [225, 7, 64, 0, 3, 255])

        let live = try XCTUnwrap(
            DMXComposer.compose(
                patch: patch, library: ProfileLibrary(), levels: levels, scales: [1, 1, 0], controls: controls, blackout: false)[universe])
        XCTAssertEqual(Array(live[0..<3]), [255, 0, 0], "ordinary fixtures are untouched")
        XCTAssertEqual(Array(live[9..<15]), [230, 9, 80, 196, 24, 255], "index-aligned with the patch")
        XCTAssertEqual(Array(live[19..<25]), [0, 7, 64, 0, 3, 0], "a shorter controls list means defaults; scale 0 closes the gate")

        let dark = try XCTUnwrap(
            DMXComposer.compose(
                patch: patch, library: ProfileLibrary(), levels: levels, scales: [1, 1, 1], controls: controls, blackout: true)[universe])
        XCTAssertEqual(dark, [UInt8](repeating: 0, count: 512), "blackout always wins")
    }

    func testL2600ComposesItsDefaultsAndGoesDarkWithTheScale() throws {
        let profile = try l2600()
        let on = DMXComposer.channelValues(profile: profile, levels: .off, scale: 1)
        XCTAssertEqual(on, profile.channels.map(\.value))
        let off = DMXComposer.channelValues(profile: profile, levels: .off, scale: 0)
        XCTAssertEqual(off[0], 0)
        XCTAssertEqual(off[17], 0)
        let all = [UInt8](repeating: 255, count: 34)
        let forced = DMXComposer.channelValues(profile: profile, levels: .off, scale: 0, controls: all)
        XCTAssertEqual(forced.enumerated().filter { $0.element == 0 }.map { $0.offset + 1 }, [1, 18], "both layers are switched off")
    }

    // MARK: Looks

    func testBytesUseTheProfileDefaultsForUnmentionedChannels() {
        XCTAssertEqual(render([:]), [225, 7, 64, 0, 3, 0], "one byte per channel; non-control channels are 0")
        XCTAssertEqual(render([:], profile: FixtureProfile(id: "e", name: "E", channels: [])), [])
        XCTAssertEqual(
            render([0: .fixed(9), 7: .fixed(9), -3: .fixed(9), 6: .fixed(9)]), [225, 7, 64, 0, 3, 0], "other channels are ignored")
    }

    func testFixedSetting() {
        XCTAssertEqual(render([2: .fixed(200), 4: .fixed(1)]), [225, 200, 64, 1, 3, 0])
    }

    func testStepsFollowTheBeat() {
        let steps: [Int: ControlSetting] = [2: .steps(values: [10, 20, 30], everyBeats: 4)]
        XCTAssertEqual(render(steps, beat: 0)[1], 10)
        XCTAssertEqual(render(steps, beat: 3.99)[1], 10)
        XCTAssertEqual(render(steps, beat: 4)[1], 20)
        XCTAssertEqual(render(steps, beat: 8.5)[1], 30)
        XCTAssertEqual(render(steps, beat: 12)[1], 10, "wraps")
        XCTAssertEqual(render(steps, beat: -0.5)[1], 30, "negative beats count backwards")
        XCTAssertEqual(render(steps, beat: -4)[1], 30)
        XCTAssertEqual(render(steps, beat: -4.01)[1], 20)
        XCTAssertEqual(render(steps, beat: -12)[1], 10)
        let half: [Int: ControlSetting] = [2: .steps(values: [1, 2], everyBeats: 0.5)]
        XCTAssertEqual([0, 0.5, 1, 1.5].map { render(half, beat: $0)[1] }, [1, 2, 1, 2])
    }

    func testStepsAreSafeForEmptyListsAndOddNumbers() {
        XCTAssertEqual(render([2: .steps(values: [], everyBeats: 1)], beat: 5)[1], 7, "an empty list keeps the default")
        XCTAssertEqual(render([2: .steps(values: [10, 20], everyBeats: 0)], beat: 5)[1], 10)
        XCTAssertEqual(render([2: .steps(values: [10, 20], everyBeats: -2)], beat: 5)[1], 10)
        XCTAssertEqual(render([2: .steps(values: [10, 20], everyBeats: .nan)], beat: 5)[1], 10)
        XCTAssertEqual(render([2: .steps(values: [10, 20], everyBeats: 1)], beat: .nan)[1], 10)
        XCTAssertEqual(render([2: .steps(values: [10, 20], everyBeats: 1)], beat: .infinity)[1], 10)
        XCTAssertEqual(render([2: .steps(values: [10, 20], everyBeats: 1e-300)], beat: 1e300)[1], 10)
    }

    func testEnergyInterpolates() {
        let rising: [Int: ControlSetting] = [4: .energy(low: 192, high: 223)]
        XCTAssertEqual(render(rising, energy: 0)[3], 192)
        XCTAssertEqual(render(rising, energy: 1)[3], 223)
        XCTAssertEqual(render(rising, energy: 0.5)[3], 208)
        XCTAssertEqual(render(rising, energy: 7)[3], 223, "clamped")
        XCTAssertEqual(render(rising, energy: -1)[3], 192)
        XCTAssertEqual(render(rising, energy: .nan)[3], 192)
        let falling: [Int: ControlSetting] = [4: .energy(low: 100, high: 0)]
        XCTAssertEqual(render(falling, energy: 0.25)[3], 75)
        XCTAssertEqual(render([4: .energy(low: 0, high: 255)], energy: 1)[3], 255)
    }

    func testSceneColourPicksTheNearestTableEntry() {
        let follow: [Int: ControlSetting] = [5: .sceneColor]
        func value(_ color: LightColor) -> UInt8 { render(follow, color: color)[4] }
        XCTAssertEqual(value(LightColor(1, 0, 0)), 8)
        XCTAssertEqual(value(LightColor(1, 0.1, 0.05)), 8)
        XCTAssertEqual(value(LightColor(1, 0.9, 0)), 16)
        XCTAssertEqual(value(LightColor(0, 1, 0.1)), 24)
        XCTAssertEqual(value(LightColor(0.1, 0.9, 1)), 32)
        XCTAssertEqual(value(LightColor(0, 0.1, 1)), 40)
        XCTAssertEqual(value(LightColor(1, 0, 0.8)), 48)
        XCTAssertEqual(value(LightColor(0.9, 0.95, 1)), 56)
        XCTAssertEqual(value(LightColor(0.2, 0.2, 0)), 16, "a dim colour is matched by its hue")
        XCTAssertEqual(value(LightColor(0, 0, 0.05)), 40)
        XCTAssertEqual(value(LightColor(0, 0, 0, 1)), 56, "the white emitter counts as white")
        XCTAssertEqual(value(.black), 3, "no colour to follow: the channel default")
        XCTAssertEqual(value(LightColor(.nan, 0, 0)), 3)
        XCTAssertEqual(render(follow, profile: mini(colors: []), color: LightColor(1, 0, 0))[4], 3, "no table: the channel default")
        var noMap = mini()
        noMap.laser = nil
        XCTAssertEqual(render(follow, profile: noMap, color: LightColor(1, 0, 0))[4], 3)
    }

    func testGateChannelsCloseWhenNotLitOrWhenTheLookIsOff() {
        let controls: [Int: ControlSetting] = [1: .fixed(240), 2: .fixed(9)]
        XCTAssertEqual(render(controls, gate: .always, lit: true), [240, 9, 64, 0, 3, 0])
        XCTAssertEqual(render(controls, gate: .followScene, lit: true), [240, 9, 64, 0, 3, 0])
        XCTAssertEqual(render(controls, gate: .always, lit: false), [0, 9, 64, 0, 3, 0])
        XCTAssertEqual(render(controls, gate: .followScene, lit: false), [0, 9, 64, 0, 3, 0])
        XCTAssertEqual(render(controls, gate: .off, lit: true), [0, 9, 64, 0, 3, 0])
        XCTAssertEqual(render([:], gate: .off, lit: true)[0], 0)
        XCTAssertEqual(render([1: .steps(values: [200, 0], everyBeats: 1)], beat: 1)[0], 0, "a look may blink the gate itself")
    }

    func testEveryLookClosesBothLayersOfTheL2600WhenDark() throws {
        let profile = try l2600()
        for look in LaserLook.starters {
            let dark = look.bytes(profile: profile, beat: 3, energy: 1, sceneColor: LightColor(1, 0, 0), lit: false)
            XCTAssertEqual(dark.count, 34)
            XCTAssertEqual(dark[0], 0, look.name)
            XCTAssertEqual(dark[17], 0, look.name)
        }
    }

    // MARK: Look JSON

    func testLookRoundTripsAndUsesSmallTaggedObjects() throws {
        let look = LaserLook(
            id: UUID(uuidString: "11111111-2222-4333-8444-555555555555")!, name: "Mine", gate: .followScene,
            controls: [
                4: .fixed(200), 6: .steps(values: [1, 2, 3], everyBeats: 4), 5: .energy(low: 128, high: 159), 12: .sceneColor,
            ])
        let json = try object(look)
        XCTAssertEqual(Set(json.keys), ["id", "name", "gate", "controls"])
        XCTAssertEqual(json["id"] as? String, "11111111-2222-4333-8444-555555555555")
        XCTAssertEqual(json["gate"] as? String, "followScene")
        let controls = try XCTUnwrap(json["controls"] as? [String: [String: Any]])
        XCTAssertEqual(Set(controls.keys), ["4", "5", "6", "12"], "channel numbers are string keys")
        XCTAssertEqual(controls["4"]?["fixed"] as? Int, 200)
        XCTAssertEqual((controls["6"]?["steps"] as? [String: Any])?["values"] as? [Int], [1, 2, 3])
        XCTAssertEqual((controls["6"]?["steps"] as? [String: Any])?["everyBeats"] as? Double, 4)
        XCTAssertEqual((controls["5"]?["energy"] as? [String: Any])?["low"] as? Int, 128)
        XCTAssertEqual((controls["5"]?["energy"] as? [String: Any])?["high"] as? Int, 159)
        XCTAssertEqual(controls["12"]?["sceneColor"] as? Bool, true)
        for (_, setting) in controls { XCTAssertEqual(setting.count, 1, "one tag per setting") }
        XCTAssertEqual(try JSONDecoder().decode(LaserLook.self, from: JSONEncoder().encode(look)), look)
        XCTAssertEqual(try JSONDecoder().decode([LaserLook].self, from: JSONEncoder().encode(LaserLook.starters)), LaserLook.starters)
    }

    func testLookDecodingSkipsBadEntriesInsteadOfFailing() throws {
        let json = #"""
            {
              "id" : "11111111-2222-4333-8444-555555555555",
              "name" : "Odd",
              "gate" : "strobe",
              "future" : 1,
              "controls" : {
                "4" : { "fixed" : 200 },
                "5" : { "fixed" : 900 },
                "6" : { "wobble" : { "amount" : 3 } },
                "7" : "fast",
                "8" : { "steps" : { "values" : [ 1, 2 ] } },
                "9" : { "energy" : { "low" : 10 } },
                "10" : { "sceneColor" : true },
                "11" : { "steps" : { "values" : "all", "everyBeats" : 1 } },
                "x" : { "fixed" : 1 },
                "0" : { "fixed" : 1 },
                "-2" : { "fixed" : 1 },
                "900" : { "fixed" : 1 },
                "12" : { "sceneColor" : false },
                "13" : { "energy" : { "low" : 128, "high" : 159 } }
              }
            }
            """#
        let look = try JSONDecoder().decode(LaserLook.self, from: Data(json.utf8))
        XCTAssertEqual(look.name, "Odd")
        XCTAssertEqual(look.gate, .followScene, "an unknown gate falls back to following the scene")
        XCTAssertEqual(
            look.controls,
            [4: .fixed(200), 8: .steps(values: [1, 2], everyBeats: 1), 10: .sceneColor, 13: .energy(low: 128, high: 159)])

        let minimal = try JSONDecoder().decode(LaserLook.self, from: Data(#"{ "id" : "11111111-2222-4333-8444-555555555555" }"#.utf8))
        XCTAssertEqual(
            minimal, LaserLook(id: UUID(uuidString: "11111111-2222-4333-8444-555555555555")!, name: "", gate: .followScene, controls: [:]))
        let odd = #"{ "id" : "11111111-2222-4333-8444-555555555555", "name" : 4, "controls" : [ 1, 2 ] }"#
        XCTAssertEqual(try JSONDecoder().decode(LaserLook.self, from: Data(odd.utf8)), minimal)
        XCTAssertThrowsError(try JSONDecoder().decode(LaserLook.self, from: Data(#"{ "name" : "No id" }"#.utf8)))
    }

    func testControlSettingDecodesEachTag() throws {
        func decode(_ json: String) throws -> ControlSetting { try JSONDecoder().decode(ControlSetting.self, from: Data(json.utf8)) }
        XCTAssertEqual(try decode(#"{ "fixed" : 0 }"#), .fixed(0))
        XCTAssertEqual(try decode(#"{ "steps" : { "values" : [ 5 ], "everyBeats" : 0.5 } }"#), .steps(values: [5], everyBeats: 0.5))
        XCTAssertEqual(try decode(#"{ "energy" : { "low" : 255, "high" : 0 } }"#), .energy(low: 255, high: 0))
        XCTAssertEqual(try decode(#"{ "sceneColor" : true }"#), .sceneColor)
        XCTAssertThrowsError(try decode("{}"))
        XCTAssertThrowsError(try decode(#"{ "fixed" : -1 }"#))
        XCTAssertThrowsError(try decode(#"{ "fixed" : 1.5 }"#))
        for setting in [ControlSetting.fixed(3), .steps(values: [], everyBeats: 2), .energy(low: 1, high: 2), .sceneColor] {
            XCTAssertEqual(try JSONDecoder().decode(ControlSetting.self, from: JSONEncoder().encode(setting)), setting)
        }
    }

    // MARK: Starter looks

    func testStarterLooksAreCalmGrooveDropOffAndFiveMoreForADropWithFixedIDs() throws {
        let starters = LaserLook.starters
        XCTAssertEqual(
            starters.map(\.name),
            ["Calm", "Groove", "Drop", "Off", "Dots sweep", "Dots run", "Shape spin", "Shape sweep", "Shape pulse"])
        XCTAssertEqual(starters.map(\.id.uuidString), (1...9).map { "1A5E0000-0000-4000-8000-00000000000\($0)" })
        XCTAssertEqual(LaserLook.starters, starters, "stable")
        XCTAssertEqual(starters.map(\.gate), [.followScene, .followScene, .always, .off] + Array(repeating: .always, count: 5))
        XCTAssertEqual(LaserLook.addedStarters, Array(starters[4...]))
        XCTAssertEqual(Set(starters.map(\.name)).count, starters.count, "a name says which look it is in a list")

        let profile = try l2600()
        for look in starters where look.gate != .off {
            XCTAssertFalse(look.controls.isEmpty, look.name)
            for channel in look.controls.keys {
                XCTAssertTrue((1...34).contains(channel), "\(look.name) CH\(channel)")
                XCTAssertNotEqual(profile.channels[channel - 1].gate, true, "\(look.name) leaves the on/off channels to the gate")
            }
            let bytes = look.bytes(profile: profile, beat: 0, energy: 0.5, sceneColor: LightColor(0, 0, 1), lit: true)
            XCTAssertEqual(bytes[0], 225, "\(look.name): layer A in manual mode")
            XCTAssertEqual(bytes[17], 0, "\(look.name): layer B stays off")
            XCTAssertTrue(
                (1...99).contains(bytes[0]) == false && (100...199).contains(bytes[0]) == false, "never an auto or sound programme")
        }
    }

    /// What was found on the real unit: CH3 at 240 is its library of shapes, of which 20 and 35 (a row of
    /// dots) are known; the cartoons of the other library are too slow for a drop.
    func testEveryLitStarterLookDrawsAKnownShapeAndNeverMovesUpOrDown() throws {
        let profile = try l2600()
        let layer = try XCTUnwrap(profile.laser?.layers.first)
        let shapes = try XCTUnwrap(layer.patternSets.first { $0.name == "Shapes" })
        let group = try XCTUnwrap(layer.group), pattern = try XCTUnwrap(layer.pattern), moveY = try XCTUnwrap(layer.moveY)
        for look in LaserLook.starters where look.gate != .off {
            XCTAssertNil(look.controls[moveY], "\(look.name): the picture keeps its height")
            for beat in stride(from: 0.0, to: 32, by: 0.5) {
                let bytes = look.bytes(profile: profile, beat: beat, energy: 0.7, sceneColor: LightColor(1, 0, 0), lit: true)
                XCTAssertEqual(bytes[group - 1], shapes.value, "\(look.name): the Shapes library")
                XCTAssertTrue([20, 35].contains(bytes[pattern - 1]), "\(look.name) at beat \(beat): shape \(bytes[pattern - 1])")
                XCTAssertEqual(bytes[moveY - 1], profile.channels[moveY - 1].value, look.name)
            }
        }
    }

    /// A drop needs movement, and the real unit moves nothing by itself: the values above 127 that the
    /// manual gives for turning, zooming and moving leave the picture standing. So every look that is
    /// always on changes its angle, size or position from frame to frame, and none sends such a value.
    func testEveryDropLookMovesWithoutTheUnitsOwnMovement() throws {
        let profile = try l2600()
        let layer = try XCTUnwrap(profile.laser?.layers.first)
        let moving = [try XCTUnwrap(layer.zoom), try XCTUnwrap(layer.rotation), try XCTUnwrap(layer.moveX), try XCTUnwrap(layer.moveY)]
        for look in LaserLook.starters where look.gate != .off {
            func frame(_ beat: Double) -> [UInt8] {
                look.bytes(profile: profile, beat: beat, energy: 1, sceneColor: LightColor(1, 0, 0), lit: true)
            }
            var seen = Set<[UInt8]>()
            // Four bars, a frame every twelfth of a beat (30 frames a second at 150 BPM).
            for step in 0..<192 {
                let bytes = frame(Double(step) / 12)
                seen.insert(moving.map { bytes[$0 - 1] })
                for channel in moving {
                    XCTAssertLessThanOrEqual(bytes[channel - 1], 127, "\(look.name) CH\(channel): the unit has no movement of its own")
                }
            }
            XCTAssertGreaterThanOrEqual(seen.count, 12, "\(look.name) stands still")
            for (channel, setting) in look.controls {
                if case .energy = setting { XCTFail("\(look.name) CH\(channel) follows Energy: there is nothing on the unit to speed up") }
            }
        }
    }

    /// 0…127 of the angle is one full turn on the real unit, so a loop over it is a spin that never
    /// jumps: after 127 comes 0, which is the same angle.
    func testTheSpinsTurnSteadilyOneWay() throws {
        let profile = try l2600()
        let rotation = try XCTUnwrap(profile.laser?.layers.first?.rotation)
        for (name, beatsARound) in [("Calm", 16.0), ("Groove", 8), ("Drop", 2), ("Shape spin", 2), ("Shape pulse", 8)] {
            let look = try XCTUnwrap(LaserLook.starters.first { $0.name == name })
            XCTAssertEqual(look.controls[rotation], .loop(values: [0, 127], everyBeats: beatsARound), name)
            let frames = (0...Int(beatsARound * 24)).map { frame in
                let bytes = look.bytes(profile: profile, beat: Double(frame) / 12, energy: 0, sceneColor: LightColor(1, 0, 0), lit: true)
                return Int(bytes[rotation - 1])
            }
            XCTAssertEqual(frames.first, 0, name)
            XCTAssertEqual(frames[Int(beatsARound * 12)], 0, "\(name): round once, at the start again")
            XCTAssertEqual(frames[Int(beatsARound * 6)], 64, "\(name): half way round at half time")
            for (before, after) in zip(frames, frames.dropFirst()) {
                // Onwards, or from the end of the turn to its start; never back.
                XCTAssertTrue(after >= before || after <= 6 && before >= 121, "\(name): \(before) then \(after)")
            }
        }
    }

    /// Dots run goes one way: across, then from the start again. Shape pulse is large on the beat.
    func testTheRunAndThePulse() throws {
        let profile = try l2600()
        let layer = try XCTUnwrap(profile.laser?.layers.first)
        let moveX = try XCTUnwrap(layer.moveX), zoom = try XCTUnwrap(layer.zoom)
        let run = try XCTUnwrap(LaserLook.starters.first { $0.name == "Dots run" })
        let pulse = try XCTUnwrap(LaserLook.starters.first { $0.name == "Shape pulse" })
        func byte(_ look: LaserLook, _ channel: Int, _ beat: Double) -> UInt8 {
            look.bytes(profile: profile, beat: beat, energy: 0.5, sceneColor: LightColor(1, 0, 0), lit: true)[channel - 1]
        }
        XCTAssertEqual([0.0, 0.5, 1, 1.5, 2, 2.5, 3.5].map { byte(run, moveX, $0) }, [0, 32, 64, 95, 0, 32, 95])
        XCTAssertEqual([0.0, 0.25, 0.5, 0.75, 1, 1.5, 2].map { byte(pulse, zoom, $0) }, [110, 70, 30, 70, 110, 30, 110])
    }

    /// A slide is sent as many small moves, not one jump a beat: at 30 frames a second and 150 BPM a
    /// frame is 1/12 of a beat.
    func testTheSweepsSlideInSmallMovesAndComeBack() throws {
        let profile = try l2600()
        let moveX = try XCTUnwrap(profile.laser?.layers.first?.moveX)
        for name in ["Drop", "Dots sweep", "Shape sweep"] {
            let look = try XCTUnwrap(LaserLook.starters.first { $0.name == name })
            guard case .glide(let stops, let everyBeats) = try XCTUnwrap(look.controls[moveX]) else { return XCTFail("\(name) slides") }
            XCTAssertEqual(stops, [0, 127], "\(name): the whole width, there and back")
            XCTAssertLessThanOrEqual(everyBeats, 2, "\(name): a crossing in two beats at most")
            let frames = (0...Int(everyBeats * 24)).map { frame in
                let bytes = look.bytes(profile: profile, beat: Double(frame) / 12, energy: 1, sceneColor: LightColor(1, 0, 0), lit: true)
                return Int(bytes[moveX - 1])
            }
            let jumps = zip(frames, frames.dropFirst()).map { abs($1 - $0) }
            XCTAssertLessThanOrEqual(jumps.max() ?? 255, 12, "\(name): no jump across the wall")
            XCTAssertGreaterThan(jumps.min() ?? 0, 0, "\(name): never at rest")
            XCTAssertEqual(frames.max(), 127, name)
            XCTAssertEqual(frames.first, 0, name)
            XCTAssertEqual(frames.last, 0, "\(name): back where it began")
        }
    }

    /// The looks earlier versions saved are kept to recognise an untouched one: same ids, other content.
    func testTheEarlierStarterLooksAreNotTodaysLooks() {
        let now = LaserLook.starters
        XCTAssertTrue(Set(LaserLook.earlierStarters.map(\.id)).isSubset(of: Set(now.map(\.id))))
        XCTAssertFalse(LaserLook.earlierStarters.contains { $0.gate == .off })
        for old in LaserLook.earlierStarters { XCTAssertFalse(now.contains(old), old.name) }
    }

    func testTheOffLookNeverOpensTheLaser() throws {
        let profile = try l2600()
        let off = LaserLook.starters[3]
        XCTAssertEqual(off.gate, .off)
        XCTAssertTrue(off.controls.isEmpty)
        for lit in [false, true] {
            let bytes = off.bytes(profile: profile, beat: 2, energy: 1, sceneColor: LightColor(1, 0, 0), lit: lit)
            XCTAssertEqual(bytes[0], 0)
            XCTAssertEqual(bytes[17], 0)
        }
    }

    func testStarterLooksBehaveAsDescribed() throws {
        let profile = try l2600()
        let map = try XCTUnwrap(profile.laser)
        let calm = LaserLook.starters[0], groove = LaserLook.starters[1], drop = LaserLook.starters[2]
        func frame(_ look: LaserLook, beat: Double, energy: Double, color: LightColor = LightColor(0, 1, 0)) -> [UInt8] {
            look.bytes(profile: profile, beat: beat, energy: energy, sceneColor: color, lit: true)
        }
        func state(_ look: LaserLook, beat: Double, energy: Double) -> LaserLayerState {
            map.states(bytes: frame(look, beat: beat, energy: energy))[0]
        }

        // Calm: one shape, the scene's colour, a slow turn that does not depend on the energy.
        XCTAssertEqual(Set(stride(from: 0.0, to: 32, by: 1).map { frame(calm, beat: $0, energy: 0.2)[3] }), [20])
        XCTAssertEqual(frame(calm, beat: 0, energy: 0)[11], 24, "green scene, green laser")
        XCTAssertEqual(frame(calm, beat: 0, energy: 0, color: LightColor(1, 0, 0))[11], 8)
        XCTAssertEqual([0.0, 4, 8, 12, 16].map { frame(calm, beat: $0, energy: 0)[5] }, [0, 32, 64, 95, 0], "once round in four bars")
        XCTAssertEqual(frame(calm, beat: 9, energy: 0)[5], frame(calm, beat: 9, energy: 1)[5])
        XCTAssertEqual(state(calm, beat: 8, energy: 0).angle, 64.0 / 127, accuracy: 1e-9)
        XCTAssertEqual(state(calm, beat: 8, energy: 0).spin, 0, "the app turns it; the unit's own spin is not used")

        // Groove: the shape and the dots in turn, a bar each, the scene's colour, once round in two bars.
        let groovePatterns = stride(from: 0.0, to: 16, by: 1).map { frame(groove, beat: $0, energy: 0.5)[3] }
        XCTAssertEqual(groovePatterns, [20, 20, 20, 20, 35, 35, 35, 35, 20, 20, 20, 20, 35, 35, 35, 35])
        XCTAssertEqual(frame(groove, beat: 0, energy: 0)[11], 24)
        XCTAssertEqual([0.0, 2, 4, 8].map { frame(groove, beat: $0, energy: 0)[5] }, [0, 32, 64, 0])

        // Drop: one shape that spins once every two beats and slides across and back in a bar, in
        // seven colours. (It used to step through patterns a beat or a bar at a time, which on the
        // unit was one cartoon standing still, and then to leave the spin to the unit, which has none.)
        XCTAssertEqual(Set(stride(from: 0.0, to: 32, by: 0.25).map { frame(drop, beat: $0, energy: 1)[3] }), [20])
        XCTAssertTrue((160...191).contains(frame(drop, beat: 0, energy: 1)[11]), "the seven-colour band of CH12")
        XCTAssertNil(state(drop, beat: 0, energy: 1).color)
        XCTAssertEqual([0.0, 0.5, 1, 1.5, 2].map { frame(drop, beat: $0, energy: 1)[5] }, [0, 32, 64, 95, 0], "a turn in two beats")
        XCTAssertEqual([0.0, 1, 2, 3, 4].map { frame(drop, beat: $0, energy: 1)[6] }, [0, 64, 127, 64, 0], "across in two beats and back")
    }

    // MARK: Preview decode

    /// Layer on channels 1–8 (power, group, pattern, zoom, rotation, x, y, colour) and a second one on 9–11.
    private static let map = LaserMap(
        layers: [
            LaserLayerMap(power: 1, group: 2, pattern: 3, zoom: 4, rotation: 5, moveX: 6, moveY: 7, color: 8),
            LaserLayerMap(power: 9, pattern: 10, color: 11),
        ], colors: colors)

    private func first(_ bytes: [UInt8]) -> LaserLayerState { LaserTests.map.states(bytes: bytes + [0, 0, 0])[0] }

    func testStatesReadPowerGroupPatternAndColour() {
        let states = LaserTests.map.states(bytes: [225, 16, 42, 127, 0, 0, 0, 40, 255, 9, 60])
        XCTAssertEqual(states.count, 2)
        XCTAssertTrue(states[0].on == false, "255 on a later layer switches the first one off")
        XCTAssertEqual(states[0].group, 2)
        XCTAssertEqual(states[0].pattern, 42)
        XCTAssertEqual(states[0].color, LightColor(0, 0, 1))
        XCTAssertEqual(states[0].size, 1)
        XCTAssertTrue(states[1].on)
        XCTAssertEqual(states[1].group, 0, "no group channel")
        XCTAssertEqual(states[1].pattern, 9)
        XCTAssertEqual(states[1].color, LightColor(1, 1, 1), "56–63 is white")
        XCTAssertEqual(states[1].size, 0.5, "no zoom channel: medium")
        XCTAssertEqual(states[1].sizeSpeed, 0)
        XCTAssertEqual(
            [states[1].angle, states[1].spin, states[1].x, states[1].y, states[1].driftX, states[1].driftY], [0, 0, 0, 0, 0, 0])

        XCTAssertTrue(first([1, 0, 0, 0, 0, 0, 0, 0]).on)
        XCTAssertTrue(first([254, 0, 0, 0, 0, 0, 0, 0]).on)
        XCTAssertFalse(first([0, 0, 0, 0, 0, 0, 0, 0]).on)
        XCTAssertFalse(first([255, 0, 0, 0, 0, 0, 0, 0]).on, "255 on the first layer is off")
        let both = LaserTests.map.states(bytes: [225, 0, 0, 0, 0, 0, 0, 0, 225, 0, 0])
        XCTAssertEqual(both.map(\.on), [true, true])

        XCTAssertEqual([0, 15, 16, 223, 224, 255].map { first([225, $0, 0, 0, 0, 0, 0, 0]).group }, [1, 1, 2, 14, 0, 0])
        func color(_ value: UInt8) -> LightColor? { first([225, 0, 0, 0, 0, 0, 0, value]).color }
        XCTAssertNil(color(0), "original colours")
        XCTAssertNil(color(7))
        XCTAssertEqual(color(8), LightColor(1, 0, 0))
        XCTAssertEqual(color(15), LightColor(1, 0, 0))
        XCTAssertEqual(color(16), LightColor(1, 1, 0))
        XCTAssertEqual(color(63), LightColor(1, 1, 1))
        XCTAssertNil(color(64), "colour effects are multicolour")
        XCTAssertNil(color(200))
    }

    func testStatesMapStaticValuesAndTheFourDynamicBands() {
        func zoom(_ v: UInt8) -> LaserLayerState { first([225, 0, 0, v, 0, 0, 0, 0]) }
        XCTAssertEqual(zoom(0).size, 0)
        XCTAssertEqual(zoom(127).size, 1)
        XCTAssertEqual(zoom(64).size, 64.0 / 127, accuracy: 1e-12)
        XCTAssertEqual(zoom(64).sizeSpeed, 0)
        for band in 0..<4 {
            let low = zoom(UInt8(128 + band * 32)), high = zoom(UInt8(159 + band * 32))
            XCTAssertEqual(low.sizeSpeed, 1.0 / 32, accuracy: 1e-12, "band \(band) starts slow")
            XCTAssertEqual(high.sizeSpeed, 1, accuracy: 1e-12, "band \(band) ends fast")
            XCTAssertEqual(low.size, 0.5, "animated sizes swing around the middle")
        }

        func rotation(_ v: UInt8) -> LaserLayerState { first([225, 0, 0, 0, v, 0, 0, 0]) }
        XCTAssertEqual(rotation(0).angle, 0)
        XCTAssertEqual(rotation(127).angle, 1)
        XCTAssertEqual(rotation(100).spin, 0)
        XCTAssertEqual(rotation(192).spin, 1.0 / 32, accuracy: 1e-12, "192–223 clockwise")
        XCTAssertEqual(rotation(223).spin, 1, accuracy: 1e-12)
        XCTAssertEqual(rotation(224).spin, -1.0 / 32, accuracy: 1e-12, "224–255 counter-clockwise")
        XCTAssertEqual(rotation(255).spin, -1, accuracy: 1e-12)
        XCTAssertEqual(rotation(159).spin, 1, accuracy: 1e-12, "128–159 swings both ways: drawn clockwise")
        XCTAssertEqual(rotation(191).spin, 0.5, accuracy: 1e-12, "160–191 swings half as far: drawn at half speed")
        XCTAssertEqual(rotation(200).angle, 0, "no static angle while spinning")

        func move(x: UInt8, y: UInt8) -> LaserLayerState { first([225, 0, 0, 0, 0, x, y, 0]) }
        XCTAssertEqual(move(x: 0, y: 0).x, 0)
        XCTAssertEqual(move(x: 127, y: 0).x, 1)
        XCTAssertEqual(move(x: 0, y: 127).y, 1)
        XCTAssertEqual(move(x: 50, y: 0).driftX, 0)
        // X channel: 128–159 wave up, 160–191 wave down, 192–223 left, 224–255 right.
        XCTAssertEqual(move(x: 159, y: 0).driftY, 1, accuracy: 1e-12)
        XCTAssertEqual(move(x: 191, y: 0).driftY, -1, accuracy: 1e-12)
        XCTAssertEqual(move(x: 223, y: 0).driftX, -1, accuracy: 1e-12)
        XCTAssertEqual(move(x: 255, y: 0).driftX, 1, accuracy: 1e-12)
        XCTAssertEqual(move(x: 224, y: 0).driftX, 1.0 / 32, accuracy: 1e-12)
        XCTAssertEqual(move(x: 255, y: 0).x, 0, "no static offset while moving")
        // Y channel: 128–159 wave right, 160–191 wave left, 192–223 down, 224–255 up.
        XCTAssertEqual(move(x: 0, y: 159).driftX, 1, accuracy: 1e-12)
        XCTAssertEqual(move(x: 0, y: 191).driftX, -1, accuracy: 1e-12)
        XCTAssertEqual(move(x: 0, y: 223).driftY, -1, accuracy: 1e-12)
        XCTAssertEqual(move(x: 0, y: 255).driftY, 1, accuracy: 1e-12)
        // Both channels moving the same way stay inside −1…1.
        XCTAssertEqual(move(x: 255, y: 159).driftX, 1, accuracy: 1e-12)
        XCTAssertEqual(move(x: 223, y: 159).driftX, 0, accuracy: 1e-12)
    }

    func testStatesAreSafeForShortBytesAndOddMaps() {
        XCTAssertEqual(LaserTests.map.states(bytes: []).map(\.on), [false, false])
        XCTAssertEqual(LaserTests.map.states(bytes: [225]).map(\.on), [true, false])
        XCTAssertEqual(LaserMap(layers: [], colors: []).states(bytes: [1, 2, 3]), [])
        let odd = LaserMap(layers: [LaserLayerMap(power: 0, pattern: -4, zoom: 900, color: 2)], colors: [])
        let state = odd.states(bytes: [225, 40])[0]
        XCTAssertFalse(state.on)
        XCTAssertEqual(state.pattern, 0)
        XCTAssertEqual(state.size, 0.5)
        XCTAssertNil(state.color, "no table")
    }

    // MARK: Shape

    func testLaserIsAShapeAndUnknownShapesStillDecodeAsGeneric() throws {
        XCTAssertTrue(FixtureShape.allCases.contains(.laser))
        func decode(_ json: String) throws -> FixtureAppearance { try JSONDecoder().decode(FixtureAppearance.self, from: Data(json.utf8)) }
        XCTAssertEqual(try decode(#"{ "kind" : "laser" }"#), FixtureAppearance(kind: .laser))
        XCTAssertEqual(try decode(#"{ "kind" : "hologram" }"#).kind, .generic)
        let group = try JSONDecoder().decode(RigGroup.self, from: Data(#"{ "id" : "l", "shape" : "laser" }"#.utf8))
        XCTAssertEqual(group.shape, .laser)
        XCTAssertEqual(try object(FixtureAppearance(kind: .laser))["kind"] as? String, "laser")
    }

    func testLaserIsDrawnAsASmallBoxWithOneRoundAperture() throws {
        let size = CGSize(width: 900, height: 460)
        let specs = [
            StageFixtureSpec(profile: try l2600()), StageFixtureSpec(appearance: FixtureAppearance(kind: .par), zones: 1, cobs: 0),
        ]
        XCTAssertEqual(specs[0].appearance.kind, .laser)
        XCTAssertEqual(specs[0].zones, 0)
        let layout = StageLayout(size: size, specs: specs)
        let laser = layout.fixtures[0], par = layout.fixtures[1]
        XCTAssertEqual(laser.kind, .laser)
        XCTAssertEqual(laser.outline.count, 4, "a box")
        XCTAssertEqual(laser.facets.count, 1, "one aperture")
        XCTAssertGreaterThan(laser.facets[0].points.count, 12, "round")
        XCTAssertEqual(laser.facets[0].segment, 0)
        XCTAssertNil(laser.facets[0].cob)
        XCTAssertTrue(laser.strips.isEmpty)
        XCTAssertLessThan(laser.height, par.height, "smaller than a PAR")
        XCTAssertGreaterThan(laser.width, laser.height, "wider than tall")
        XCTAssertEqual(
            StageLayout.distance(StageLayout.centroid(laser.facets[0].points), toPolygon: laser.outline), 0, "the aperture is on the box")
        for point in laser.facets[0].points { XCTAssertEqual(StageLayout.distance(point, toPolygon: laser.outline), 0, accuracy: 1e-9) }
        XCTAssertEqual(layout.fixtureIndex(at: laser.center), 0)
        XCTAssertEqual(laser.outline.map(\.y).max()!, layout.floor, accuracy: 0.001)
        XCTAssertEqual(StageLayout.defaultZones(.laser, zones: 1), .radial)
    }

    func testLaserPlaceholderIsAnRGBOnlyStandIn() {
        let profile = PatchRig.placeholder(for: .laser)
        XCTAssertEqual(profile.id, "preview.laser")
        XCTAssertEqual(profile.channels.map(\.kind), [.red, .green, .blue])
        XCTAssertEqual(profile.appearance, FixtureAppearance(kind: .laser))
        XCTAssertFalse(profile.hasControls)
        XCTAssertNil(profile.laser)
        XCTAssertEqual(profile.problems, [])
    }
}
