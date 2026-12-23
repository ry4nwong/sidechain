import XCTest
@testable import RaysTempo
@testable import RaysEngine

final class BeatSourceCompatibilityTests: XCTestCase {
    func testUnknownSourcesFallBackToTheDefault() throws {
        XCTAssertEqual(Preferences().beatSource, .audio, "this fork starts on Listen")
        let p = try JSONDecoder().decode(Preferences.self, from: Data(#"{"beatSource":"midiClock"}"#.utf8))
        XCTAssertEqual(p.beatSource, .audio, "MIDI Clock is gone: it loads as Listen")
        let future = try JSONDecoder().decode(Preferences.self, from: Data(#"{"beatSource":"something-new"}"#.utf8))
        XCTAssertEqual(future.beatSource, Preferences().beatSource, "an unknown source falls back to the default")
        XCTAssertEqual(future.beatSource, .audio)
        let automatic = try JSONDecoder().decode(Preferences.self, from: Data(#"{"beatSource":"auto"}"#.utf8))
        XCTAssertEqual(automatic.beatSource, .audio, "the former default went with Pro DJ Link: it loads as Listen")
    }

    func testListenIsTheStartingSourceAndDecodes() throws {
        XCTAssertEqual(Preferences().beatSource, .audio)
        XCTAssertEqual(BeatSource.audio.rawValue, "audio")
        let p = try JSONDecoder().decode(Preferences.self, from: Data(#"{"beatSource":"audio"}"#.utf8))
        XCTAssertEqual(p.beatSource, .audio)
        XCTAssertNil(p.audioDeviceUID, "no saved device: follow the system output")
        XCTAssertEqual(p.audioChannel, 0, "channels 1–2")
    }

    func testOldPreferencesKeepDecodingAndGainNoAudioKeys() throws {
        // preferences.json as written before "Listen" existed, by a build that followed a console.
        let old = #"""
            {"scene":"pulse","master":0.4,"energy":0.7,"subdivision":"one","startStopSync":true,"beatSource":"xdj",
             "xdjDeck":2,"outputEnabled":true,"blackout":false,"manualIP":"10.0.0.7"}
            """#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(p.beatSource, .audio, "the console source is gone: Listen")
        XCTAssertEqual(p.master, 0.4)
        XCTAssertEqual(p.manualIP, "10.0.0.7")
        XCTAssertNil(p.audioDeviceUID)
        XCTAssertEqual(p.audioChannel, 0)

        let data = try JSONEncoder().encode(p)
        let keys = Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
        XCTAssertFalse(keys.contains("audioDeviceUID"), "untouched preferences gain no new keys")
        XCTAssertFalse(keys.contains("audioChannel"), "untouched preferences gain no new keys")
        let always: Set<String> = [
            "scene", "master", "energy", "subdivision", "startStopSync", "beatSource", "outputEnabled", "blackout",
            "output", "manualIP",
        ]
        XCTAssertEqual(keys, always, "the same keys as before Listen existed, without the console's `xdjDeck`")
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

    // MARK: Listen tuning (offset and "Energy boost")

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
            "scene", "master", "energy", "subdivision", "startStopSync", "beatSource", "outputEnabled", "blackout",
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
