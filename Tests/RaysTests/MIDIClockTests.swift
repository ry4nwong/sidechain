import XCTest
@testable import RaysTempo
@testable import RaysEngine

final class MIDIClockTests: XCTestCase {
    /// Sends `count` clock ticks at `bpm` starting at `t`; returns the events and the next time.
    private func ticks(
        _ p: inout MIDIClockParser, _ count: Int, bpm: Double, from t: TimeInterval
    ) -> ([MIDIClockParser.Event], TimeInterval) {
        let dt = 60 / bpm / 24
        var events: [MIDIClockParser.Event] = []
        var time = t
        for _ in 0..<count { events += p.receive([0xF8], at: time); time += dt }
        return (events, time)
    }

    func testTempoFrom24PPQNAndBeatsCountedFromStart() throws {
        var p = MIDIClockParser()
        var (events, t) = ticks(&p, 30, bpm: 128, from: 10)
        XCTAssertEqual(events, [], "no beats before Start")
        XCTAssertEqual(try XCTUnwrap(p.bpm), 128, accuracy: 0.01)
        XCTAssertEqual(p.receive([0xFA], at: t), [.start])
        (events, t) = ticks(&p, 24 * 5, bpm: 128, from: t)
        XCTAssertEqual(events.count, 5)
        XCTAssertEqual(events.map { if case let .beat(_, b) = $0 { return b } else { return 0 } }, [1, 2, 3, 4, 1])
        if case let .beat(bpm, _) = events[0] { XCTAssertEqual(try XCTUnwrap(bpm), 128, accuracy: 0.01) }
        XCTAssertEqual(p.receive([0xFC], at: t), [.stop])
        (events, _) = ticks(&p, 48, bpm: 128, from: t)
        XCTAssertEqual(events, [], "stopped")
    }

    func testContinueSongPositionAndInterleavedRealtime() {
        var p = MIDIClockParser()
        // Song Position Pointer = 16 sixteenths (one bar) -> next tick is beat 1 of bar 2.
        XCTAssertEqual(p.receive([0xF2, 16, 0], at: 0), [])
        XCTAssertTrue(p.running)
        XCTAssertEqual(p.ticks, 96)
        var (events, t) = ticks(&p, 1, bpm: 120, from: 0)
        XCTAssertEqual(events, [.beat(bpm: nil, beatInBar: 1)])
        // Six sixteenths = beat 2 of 4 (ticks 36): realtime bytes inside an SPP are ignored by SPP parsing.
        XCTAssertEqual(p.receive([0xF2, 0xFE, 6, 0], at: t), [])
        XCTAssertEqual(p.ticks, 36)
        (events, t) = ticks(&p, 13, bpm: 120, from: t)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first, .beat(bpm: p.bpm, beatInBar: 3))
        XCTAssertEqual(p.receive([0xFC, 0xFB], at: t), [.stop])
        XCTAssertTrue(p.running, "Continue resumes without resetting the position")
    }

    func testGapsResetTheTempoEstimateAndOutOfRangeIsIgnored() {
        var p = MIDIClockParser()
        _ = ticks(&p, 30, bpm: 100, from: 0)
        XCTAssertNotNil(p.bpm)
        _ = p.receive([0xF8], at: 100)
        XCTAssertNil(p.bpm, "a long gap restarts estimation")
        var q = MIDIClockParser()
        _ = ticks(&q, 30, bpm: 1000, from: 0)
        XCTAssertNil(q.bpm, "above 400 BPM is rejected")
    }

    func testTempoSourceSnapshotFollowsTheClock() {
        var now: TimeInterval = 0
        let source = MIDIClockTempoSource(bpm: 90, now: { now })
        XCTAssertEqual(source.capture().bpm, 90)
        XCTAssertFalse(source.capture().isPlaying)
        XCTAssertEqual(source.capture().kind, .midiClock)
        source.receive([0xFA], at: 0)
        let dt = 60.0 / 140 / 24
        for i in 0..<48 { now = Double(i) * dt; source.receive([0xF8], at: now) }
        let s = source.capture()
        XCTAssertTrue(s.isPlaying)
        XCTAssertTrue(s.externalClock)
        XCTAssertEqual(s.bpm, 140, accuracy: 0.05)
        XCTAssertEqual(s.beat, 47.0 / 24, accuracy: 1e-9)
        now += 5
        XCTAssertFalse(source.capture().isPlaying, "stale clock")
        source.setTempo(77)
        XCTAssertEqual(source.capture().bpm, 140, accuracy: 0.05, "the clock keeps owning the tempo")
        XCTAssertTrue(TempoSourceRegistry.builtIn.make(id: "midiclock", bpm: 1) is LocalTempoClock, "not built in: off by default")
        var r = TempoSourceRegistry.builtIn
        r.register(MIDIClockTempoSource.descriptor)
        XCTAssertTrue(r.make(id: "midiclock", bpm: 100) is MIDIClockTempoSource)
    }
}

final class BeatSourceCompatibilityTests: XCTestCase {
    func testMIDIClockIsOptInAndUnknownSourcesFallBackToTheDefault() throws {
        XCTAssertEqual(Preferences().beatSource, .audio, "this fork starts on Listen")
        XCTAssertFalse(BeatSource.midiClock.usesProDJLink)
        XCTAssertTrue(BeatSource.auto.usesProDJLink)
        XCTAssertTrue(BeatSource.xdj.usesProDJLink)
        XCTAssertFalse(BeatSource.link.usesProDJLink)
        let p = try JSONDecoder().decode(Preferences.self, from: Data(#"{"beatSource":"midiClock"}"#.utf8))
        XCTAssertEqual(p.beatSource, .midiClock)
        let future = try JSONDecoder().decode(Preferences.self, from: Data(#"{"beatSource":"something-new"}"#.utf8))
        XCTAssertEqual(future.beatSource, Preferences().beatSource, "an unknown source falls back to the default")
        XCTAssertEqual(future.beatSource, .audio)
        let automatic = try JSONDecoder().decode(Preferences.self, from: Data(#"{"beatSource":"auto"}"#.utf8))
        XCTAssertEqual(automatic.beatSource, .auto, "the former default is still a choice that is kept")
    }

    func testListenIsTheStartingSourceAndDecodes() throws {
        XCTAssertEqual(Preferences().beatSource, .audio)
        XCTAssertFalse(BeatSource.audio.usesProDJLink)
        XCTAssertEqual(BeatSource.audio.rawValue, "audio")
        let p = try JSONDecoder().decode(Preferences.self, from: Data(#"{"beatSource":"audio"}"#.utf8))
        XCTAssertEqual(p.beatSource, .audio)
        XCTAssertNil(p.audioDeviceUID, "no saved device: follow the system output")
        XCTAssertEqual(p.audioChannel, 0, "channels 1–2")
    }

    func testOldPreferencesKeepDecodingAndGainNoAudioKeys() throws {
        // preferences.json as written before "Listen" existed.
        let old = #"""
            {"scene":"pulse","master":0.4,"energy":0.7,"subdivision":"one","startStopSync":true,"beatSource":"xdj",
             "xdjDeck":2,"outputEnabled":true,"blackout":false,"manualIP":"10.0.0.7"}
            """#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(p.beatSource, .xdj)
        XCTAssertEqual(p.xdjDeck, 2)
        XCTAssertEqual(p.master, 0.4)
        XCTAssertEqual(p.manualIP, "10.0.0.7")
        XCTAssertNil(p.audioDeviceUID)
        XCTAssertEqual(p.audioChannel, 0)

        let data = try JSONEncoder().encode(p)
        let keys = Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
        XCTAssertFalse(keys.contains("audioDeviceUID"), "untouched preferences gain no new keys")
        XCTAssertFalse(keys.contains("audioChannel"), "untouched preferences gain no new keys")
        let always: Set<String> = [
            "scene", "master", "energy", "subdivision", "startStopSync", "beatSource", "xdjDeck", "outputEnabled", "blackout",
            "output", "manualIP",
        ]
        XCTAssertEqual(keys, always, "the same keys as before Listen existed")
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data), p)
    }

    func testAudioDeviceAndChannelRoundTrip() throws {
        var p = Preferences()
        p.beatSource = .audio
        p.audioDeviceUID = "AppleUSBAudioEngine:Pioneer:DDJ-FLX4:1234"
        p.audioChannel = 1
        let data = try JSONEncoder().encode(p)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["audioDeviceUID"] as? String, "AppleUSBAudioEngine:Pioneer:DDJ-FLX4:1234")
        XCTAssertEqual(json["audioChannel"] as? Int, 1)
        let back = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(back, p)
        XCTAssertEqual(back.audioChannel, 1)

        p.audioChannel = 0
        let reset = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
        XCTAssertNil(reset["audioChannel"], "channels 1–2 is the default and is not written")
    }

    func testGarbledAudioPreferencesFallBackToDefaults() throws {
        let bad = #"{"beatSource":"audio","audioDeviceUID":42,"audioChannel":"three"}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(bad.utf8))
        XCTAssertEqual(p.beatSource, .audio)
        XCTAssertNil(p.audioDeviceUID)
        XCTAssertEqual(p.audioChannel, 0)
        for outOfRange in [-1, 64, 1_000_000] {
            let q = try JSONDecoder().decode(Preferences.self, from: Data(#"{"audioChannel":\#(outOfRange)}"#.utf8))
            XCTAssertEqual(q.audioChannel, 0, "\(outOfRange) is not a channel pair")
        }
        var r = Preferences()
        r.audioChannel = -5
        XCTAssertEqual(r.audioChannel, 0)
        r.audioChannel = 3
        XCTAssertEqual(r.audioChannel, 3)
        let empty = try JSONDecoder().decode(Preferences.self, from: Data(#"{"audioDeviceUID":""}"#.utf8))
        XCTAssertNil(empty.audioDeviceUID, "an empty identifier means the system output")
    }

    // MARK: Listen tuning (offset and "Music drives Energy")

    func testListenTuningDefaults() {
        let p = Preferences()
        XCTAssertEqual(p.audioOffsetMs, 0, "lights exactly on the beats heard")
        XCTAssertEqual(p.audioEnergyAmount, 0.4)
    }

    func testPreferencesFromBeforeListenTuningDecodeAndGainNoKeys() throws {
        // preferences.json as written by the build that could only show the level.
        let old = #"""
            {"scene":"pulse","master":0.4,"energy":0.7,"subdivision":"one","startStopSync":false,"beatSource":"audio",
             "xdjDeck":0,"outputEnabled":false,"blackout":false,"audioDeviceUID":"BuiltInSpeakerDevice","audioChannel":1}
            """#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(p.beatSource, .audio)
        XCTAssertEqual(p.audioDeviceUID, "BuiltInSpeakerDevice")
        XCTAssertEqual(p.audioChannel, 1)
        XCTAssertEqual(p.audioOffsetMs, 0)
        XCTAssertEqual(p.audioEnergyAmount, 0.4)

        let data = try JSONEncoder().encode(p)
        let keys = Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
        let expected: Set<String> = [
            "scene", "master", "energy", "subdivision", "startStopSync", "beatSource", "xdjDeck", "outputEnabled", "blackout",
            "output", "audioDeviceUID", "audioChannel",
        ]
        XCTAssertEqual(keys, expected, "untouched tuning is not written")
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data), p)
    }

    func testListenTuningRoundTripsAndDefaultsAreNotWritten() throws {
        var p = Preferences()
        p.audioOffsetMs = -35
        p.audioEnergyAmount = 0.75
        let data = try JSONEncoder().encode(p)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["audioOffsetMs"] as? Double, -35)
        XCTAssertEqual(json["audioEnergyAmount"] as? Double, 0.75)
        let back = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(back, p)
        XCTAssertEqual(back.audioOffsetMs, -35)
        XCTAssertEqual(back.audioEnergyAmount, 0.75)

        // "Off" is a choice, not the default: it is written.
        p.audioEnergyAmount = 0
        let off = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
        XCTAssertEqual(off["audioEnergyAmount"] as? Double, 0)
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p)).audioEnergyAmount, 0)

        p.audioOffsetMs = 0
        p.audioEnergyAmount = 0.4
        let reset = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
        XCTAssertNil(reset["audioOffsetMs"], "back at the default: not written")
        XCTAssertNil(reset["audioEnergyAmount"], "back at the default: not written")
        XCTAssertEqual(p, Preferences())
    }

    func testListenTuningIsLimited() {
        var p = Preferences()
        p.audioOffsetMs = 400
        XCTAssertEqual(p.audioOffsetMs, 150)
        p.audioOffsetMs = -400
        XCTAssertEqual(p.audioOffsetMs, -150)
        p.audioOffsetMs = .nan
        XCTAssertEqual(p.audioOffsetMs, 0)
        p.audioEnergyAmount = 3
        XCTAssertEqual(p.audioEnergyAmount, 1)
        p.audioEnergyAmount = -1
        XCTAssertEqual(p.audioEnergyAmount, 0)
        p.audioEnergyAmount = .infinity
        XCTAssertEqual(p.audioEnergyAmount, 0.4, "not a number: the default")
        XCTAssertEqual(Preferences.audioOffsetRange, AudioBeatFollower.offsetRange, "the follower applies the same limits")
    }

    func testGarbledListenTuningFallsBackToDefaults() throws {
        let bad = #"{"beatSource":"audio","audioOffsetMs":"late","audioEnergyAmount":[1]}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(bad.utf8))
        XCTAssertEqual(p.beatSource, .audio)
        XCTAssertEqual(p.audioOffsetMs, 0)
        XCTAssertEqual(p.audioEnergyAmount, 0.4)
        let far = try JSONDecoder().decode(Preferences.self, from: Data(#"{"audioOffsetMs":9000,"audioEnergyAmount":-2}"#.utf8))
        XCTAssertEqual(far.audioOffsetMs, 150)
        XCTAssertEqual(far.audioEnergyAmount, 0)
    }
}
