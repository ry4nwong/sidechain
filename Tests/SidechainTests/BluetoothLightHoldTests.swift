import XCTest
@testable import SidechainEngine

/// Why a connected Bluetooth light is dark: the reasons match the engine's rules for the mirror and
/// come in the order the user has to deal with them.
final class BluetoothLightHoldTests: XCTestCase {
    /// A show that reaches the light: lights asked for, no DMX interface, a scene playing.
    private func playing() -> EngineSnapshot {
        var s = EngineSnapshot()
        s.readiness = .noDevice
        s.outputRequested = true
        s.master = 0.8
        s.stopped = false
        s.blackout = false
        return s
    }

    func testAPlayingShowWithLightsOnReachesTheLightWithoutAnyDMXInterface() {
        XCTAssertNil(BluetoothLightHold.reason(hasLight: true, snapshot: playing()))
        for readiness in [OutputReadiness.ready, .noDevice, .noMatchingUniverse, .outputUnavailable("closed")] {
            var s = playing()
            s.readiness = readiness
            XCTAssertNil(BluetoothLightHold.reason(hasLight: true, snapshot: s), "\(readiness)")
        }
    }

    func testAnArmedOutputCountsAsLightsOn() {
        var s = playing()
        s.outputRequested = false
        s.armed = true
        XCTAssertNil(BluetoothLightHold.reason(hasLight: true, snapshot: s))
    }

    func testWithoutAMirroredLightThatIsTheReasonWhateverElseIsTrue() {
        XCTAssertEqual(BluetoothLightHold.reason(hasLight: false, snapshot: playing()), .noLight)
        XCTAssertEqual(BluetoothLightHold.reason(hasLight: false, snapshot: EngineSnapshot()), .noLight)
    }

    func testAnEmptyBrokenOrUnconfirmedPatchComesBeforeLightsOff() {
        for readiness in [OutputReadiness.noPatch, .invalidPatch("overlap"), .notConfirmed] {
            var s = playing()
            s.readiness = readiness
            XCTAssertEqual(BluetoothLightHold.reason(hasLight: true, snapshot: s), .lightsNotConfirmed, "\(readiness)")
            s.outputRequested = false
            XCTAssertEqual(BluetoothLightHold.reason(hasLight: true, snapshot: s), .lightsNotConfirmed, "\(readiness)")
        }
    }

    func testLightsOffComesBeforeBlackoutMasterAndStop() {
        var s = playing()
        s.outputRequested = false
        s.blackout = true
        s.master = 0
        s.stopped = true
        XCTAssertEqual(BluetoothLightHold.reason(hasLight: true, snapshot: s), .lightsOff)
    }

    func testBlackoutThenMasterThenStop() {
        var s = playing()
        s.blackout = true
        s.master = 0
        s.stopped = true
        XCTAssertEqual(BluetoothLightHold.reason(hasLight: true, snapshot: s), .blackout)
        s.blackout = false
        XCTAssertEqual(BluetoothLightHold.reason(hasLight: true, snapshot: s), .masterAtZero)
        s.master = 0.01
        XCTAssertEqual(BluetoothLightHold.reason(hasLight: true, snapshot: s), .stopped)
        s.stopped = false
        XCTAssertNil(BluetoothLightHold.reason(hasLight: true, snapshot: s))
    }

    /// A fresh install as the engine reports it: the starting rig unconfirmed, lights off, nothing playing.
    func testAFreshInstallSaysTheLightsAreNotConfirmedOnceARopeIsPatched() {
        var s = EngineSnapshot()
        s.readiness = .notConfirmed
        s.stopped = true
        XCTAssertEqual(BluetoothLightHold.reason(hasLight: true, snapshot: s), .lightsNotConfirmed)
    }
}
