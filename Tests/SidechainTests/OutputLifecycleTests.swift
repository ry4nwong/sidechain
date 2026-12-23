import XCTest
@testable import SidechainOutput
@testable import SidechainTempo
@testable import SidechainCore
@testable import SidechainEngine

final class OutputLifecycleTests: XCTestCase {
    /// How long after a failed open the engine tries again, with a little to spare.
    private let retry = FakeOutput().reopenInterval + 0.1

    private func rig(universes: [Int] = [0]) -> (LightEngine, FakeOutput, ManualClock) {
        let output = FakeOutput()
        let clock = ManualClock()
        let source = LocalTempoClock(bpm: 120, now: { clock.now })
        let engine = LightEngine(tempo: source, output: output, clock: { clock.now }, runsTimer: false)
        var patch = Patch(
            fixtures: universes.map {
                .init(label: "Test U\($0)", profileID: "generic.rgb3", universe: $0, address: 1)
            })
        patch.setConfirmed(true, library: ProfileLibrary())
        engine.start(); engine.setPatch(patch); engine.setMaster(1)
        return (engine, output, clock)
    }

    private func state(_ engine: LightEngine) -> EngineSnapshot {
        var snapshot = EngineSnapshot()
        engine.onSnapshot = { snapshot = $0 }
        engine.stepForTesting()
        return snapshot
    }

    private func isBlack(_ frame: FakeOutput.Frame?) -> Bool { frame?.bytes.allSatisfy { $0 == 0 } ?? false }

    func testDiagnosticUsesValidatedOutputAndAutomaticallyBlacksOut() {
        let (engine, output, clock) = rig()
        engine.runDiagnostic(.init(1, 0, 0), duration: 5)
        let test = state(engine)
        XCTAssertTrue(test.armed)
        XCTAssertTrue(test.isTesting)
        XCTAssertEqual(Array(output.frames.last!.bytes[0..<3]), [255, 0, 0])
        clock.now += 5.1
        let done = state(engine)
        XCTAssertFalse(done.armed)
        XCTAssertFalse(done.isTesting)
        XCTAssertTrue(output.frames.suffix(3).allSatisfy(isBlack))
    }

    func testBlackoutImmediatelyCancelsDiagnostic() {
        let (engine, output, _) = rig()
        engine.runDiagnostic(.init(0, 1, 0))
        XCTAssertTrue(state(engine).isTesting)
        engine.setBlackout(true)
        let black = state(engine)
        XCTAssertTrue(black.blackout)
        XCTAssertFalse(black.isTesting)
        XCTAssertFalse(black.armed, "Cancelling a diagnostic must preserve the original off state")
        XCTAssertTrue(isBlack(output.frames.last))
        engine.setBlackout(false)
        XCTAssertFalse(state(engine).armed, "Clearing blackout must not arm a cancelled diagnostic")
    }

    func testDiagnosticIsIgnoredDuringBlackout() {
        let (engine, output, clock) = rig()
        engine.setArmed(true)
        engine.setBlackout(true)
        XCTAssertTrue(state(engine).blackout)
        engine.runDiagnostic(.init(1, 1, 1), duration: 5)
        let during = state(engine)
        XCTAssertTrue(during.blackout, "A diagnostic must never clear blackout")
        XCTAssertFalse(during.isTesting)
        XCTAssertTrue(isBlack(output.frames.last))
        clock.now += 5.1
        let after = state(engine)
        XCTAssertTrue(after.blackout)
        XCTAssertTrue(after.armed, "The output the user turned on stays on, still blacked out")
        XCTAssertTrue(isBlack(output.frames.last))
    }

    func testDiagnosticIsIgnoredDuringBlackoutWithOutputOff() {
        let (engine, output, _) = rig()
        engine.setBlackout(true)
        let sentBefore = output.frames.count
        engine.runDiagnostic(.init(1, 0, 0))
        let s = state(engine)
        XCTAssertTrue(s.blackout)
        XCTAssertFalse(s.armed, "A diagnostic during blackout must not arm the output")
        XCTAssertFalse(s.isTesting)
        XCTAssertTrue(output.frames.dropFirst(sentBefore).allSatisfy(isBlack))
    }

    func testAnUnpluggedCablePausesTheOutputAndKeepsTheRequest() {
        let (engine, output, clock) = rig()
        engine.setArmed(true)
        XCTAssertTrue(state(engine).armed)
        engine.sync { output.unplug() }
        let lost = state(engine)
        XCTAssertFalse(lost.armed)
        XCTAssertTrue(lost.outputRequested, "A temporary outage must retain the user's output request")
        XCTAssertEqual(lost.readiness, .outputUnavailable("Output closed"))
        let paused = output.frames.count
        clock.now += retry
        let retried = state(engine)
        XCTAssertEqual(retried.readiness, .outputUnavailable("No cable"), "the failed attempt to reopen says why")
        XCTAssertTrue(retried.outputRequested)
        XCTAssertEqual(output.frames.count, paused, "Nothing is sent while the cable is out")
    }

    func testAnOpenCableWithNowhereToSendPausesToo() {
        let (engine, output, _) = rig()
        engine.setArmed(true)
        XCTAssertTrue(state(engine).isLive)
        engine.sync { output.connected = false }
        let lost = state(engine)
        XCTAssertFalse(lost.armed)
        XCTAssertTrue(lost.outputRequested)
        XCTAssertEqual(lost.readiness, .noDevice)
        engine.sync { output.connected = true }
        XCTAssertTrue(state(engine).isLive)
    }

    func testAReturningCableResumesByItself() {
        let (engine, output, clock) = rig()
        engine.setArmed(true)
        XCTAssertTrue(state(engine).isLive)
        engine.sync { output.unplug() }
        XCTAssertFalse(state(engine).isLive)
        engine.sync { output.plugIn() }
        clock.now += retry
        XCTAssertTrue(state(engine).isLive)
        XCTAssertFalse(isBlack(output.frames.last), "the show is back on the lights")
    }

    func testExplicitOffDuringOutageCancelsReconnection() {
        let (engine, output, clock) = rig()
        engine.setArmed(true)
        XCTAssertTrue(state(engine).isLive)
        engine.sync { output.unplug() }
        XCTAssertFalse(state(engine).armed)
        engine.setOutputRequested(false)
        engine.sync { output.plugIn() }
        clock.now += retry
        let count = output.frames.count
        let off = state(engine)
        XCTAssertFalse(off.outputRequested)
        XCTAssertFalse(off.armed)
        XCTAssertEqual(output.frames.count, count)
    }

    func testSavedRequestWaitsForTheCableWithoutNeedingAButton() {
        let (engine, output, clock) = rig()
        engine.sync { output.unplug() }
        engine.setOutputRequested(true)
        let pending = state(engine)
        XCTAssertTrue(pending.outputRequested)
        XCTAssertFalse(pending.armed)
        XCTAssertTrue(output.frames.isEmpty)
        engine.sync { output.plugIn() }
        clock.now += retry
        XCTAssertTrue(state(engine).isLive)
    }

    func testReconnectionDoesNotClearBlackoutOrSendDiagnosticColor() {
        let (engine, output, clock) = rig()
        engine.setArmed(true)
        engine.runDiagnostic(.init(1, 0, 0), duration: 10)
        XCTAssertTrue(state(engine).isTesting)
        engine.sync { output.unplug() }
        _ = state(engine)
        engine.setBlackout(true)
        engine.sync { output.plugIn() }
        clock.now += retry
        let resumed = state(engine)
        XCTAssertTrue(resumed.isLive)
        XCTAssertTrue(resumed.blackout)
        XCTAssertFalse(resumed.isTesting)
        XCTAssertTrue(isBlack(output.frames.last))
    }

    func testPatchChangeCancelsPendingOutputRequest() {
        let (engine, output, clock) = rig()
        engine.setArmed(true)
        _ = state(engine)
        engine.sync { output.unplug() }
        _ = state(engine)
        engine.setPatch(.empty)
        engine.sync { output.plugIn() }
        clock.now += retry
        let count = output.frames.count
        let off = state(engine)
        XCTAssertFalse(off.outputRequested)
        XCTAssertFalse(off.armed)
        XCTAssertEqual(off.readiness, .noPatch)
        XCTAssertEqual(output.frames.count, count)
    }

    func testAFailedOpenRetriesWithoutBusyLoopAndRecovers() {
        let (engine, output, clock) = rig()
        engine.shutdown()
        engine.sync { output.refusal = "No cable" }
        engine.start()
        engine.setOutputRequested(true)
        let offline = state(engine)
        XCTAssertFalse(offline.armed)
        XCTAssertEqual(offline.output.openError, "No cable")
        XCTAssertEqual(offline.output.diagnosis, ["No cable"], "Setup shows why")
        let opens = engine.sync { output.opens }
        engine.sync { output.refusal = nil }
        clock.now += 1
        _ = state(engine)
        engine.sync {
            XCTAssertFalse(output.isOpen, "Retry at most once per reopen interval")
            XCTAssertEqual(output.opens, opens)
        }
        clock.now += retry
        let recovered = state(engine)
        engine.sync { XCTAssertTrue(output.isOpen) }
        XCTAssertNil(recovered.output.openError)
        XCTAssertTrue(recovered.isLive)
    }

    func testAFrameTheCableRefusesIsReportedAndOutputGoesOnWhenItTakesFramesAgain() {
        let (engine, output, _) = rig()
        engine.setArmed(true)
        XCTAssertTrue(state(engine).isLive)
        engine.sync { output.sendRefusal = "write failed" }
        let failing = state(engine)
        XCTAssertTrue(failing.armed)
        XCTAssertFalse(failing.sending)
        XCTAssertFalse(failing.isLive)
        XCTAssertEqual(failing.output.sendError, "write failed")
        engine.sync { output.sendRefusal = nil }
        let back = state(engine)
        XCTAssertTrue(back.isLive)
        XCTAssertNil(back.output.sendError)
    }

    func testSleepClosesTheOutputAndWakeResumesIt() {
        let (engine, output, clock) = rig()
        engine.setArmed(true)
        XCTAssertTrue(state(engine).isLive)
        let before = engine.sync { output.frames.count }
        engine.suspend()
        engine.sync {
            XCTAssertFalse(output.isOpen)
            XCTAssertTrue(output.frames.dropFirst(before).allSatisfy(isBlack), "the lights go dark before the Mac sleeps")
            XCTAssertFalse(output.frames.dropFirst(before).isEmpty)
        }
        clock.now += 30
        engine.resume()
        XCTAssertTrue(state(engine).isLive, "the output the user turned on comes back by itself")
    }

    func testDiagnosticFromOffDoesNotCreateAReconnectionRequest() {
        let (engine, output, clock) = rig()
        engine.runDiagnostic(.init(1, 0, 0))
        XCTAssertFalse(state(engine).outputRequested)
        engine.sync { output.unplug() }
        _ = state(engine)
        engine.sync { output.plugIn() }
        clock.now += retry
        XCTAssertFalse(state(engine).armed)
        XCTAssertFalse(state(engine).outputRequested)
    }

    func testOutputIntentPersistsAndOlderPreferencesStillDecode() throws {
        let old = try JSONDecoder().decode(Preferences.self, from: Data(#"{"scene":"pulse"}"#.utf8))
        XCTAssertFalse(old.outputEnabled)
        XCTAssertFalse(old.blackout)
        var prefs = old
        prefs.outputEnabled = true
        prefs.blackout = true
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs)), prefs)
        prefs.outputEnabled = false
        XCTAssertFalse(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs)).outputEnabled)
    }

    /// The cable carries one universe: lights patched on another keep the output off.
    func testEveryPatchedUniverseMustBeOnTheOutput() throws {
        let (engine, output, _) = rig(universes: [0, 1])
        engine.sync { output.universes = [PortAddress(0)!] }
        engine.setArmed(true)
        let snapshot = state(engine)
        XCTAssertFalse(snapshot.armed)
        XCTAssertEqual(snapshot.readiness, .noMatchingUniverse)
        XCTAssertTrue(output.frames.isEmpty)
    }
}

final class OutputSettingsTests: XCTestCase {
    /// Preferences without an `output` key (written before drivers could be chosen) get the
    /// default settings: the Open DMX cable. A file that names Art-Net, which is gone, loads as
    /// the cable too, with the lights off.
    func testOldPreferencesGetTheDefaultOutputAndSettingsRoundTrip() throws {
        let old = #"{"master":0.4,"outputEnabled":true}"#
        let prefs = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(prefs.output.driverID, "opendmx")
        XCTAssertEqual(prefs.output, OutputSettings())
        let artNet = #"{"master":0.4,"outputEnabled":true,"output":{"driverID":"artnet","sacn":{},"dmxUSBPro":{}}}"#
        let moved = try JSONDecoder().decode(Preferences.self, from: Data(artNet.utf8))
        XCTAssertEqual(moved.output.driverID, "opendmx")
        XCTAssertFalse(moved.outputEnabled)
        XCTAssertEqual(moved.master, 0.4, "the rest of the file is kept")
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(moved)), moved)
        XCTAssertEqual(Preferences(), Preferences(), "defaults must stay comparable")

        var s = OutputSettings()
        s.openDMX.devicePath = "/dev/cu.usbserial-X"
        var p = Preferences(); p.output = s
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p)).output, s)

        let partial = #"{"output":{"driverID":"opendmx","openDMX":{"universe":"seven"}}}"#
        let q = try JSONDecoder().decode(Preferences.self, from: Data(partial.utf8))
        XCTAssertEqual(q.output.driverID, "opendmx")
        XCTAssertNil(q.output.openDMX.universe, "an unreadable value falls back to the default")
        XCTAssertNil(q.output.openDMX.devicePath)
    }

    func testRegistryFromSettingsBuildsTheCableAlsoForAnUnknownID() {
        let r = OutputSettings().registry
        XCTAssertEqual(r.descriptors.map(\.id), ["opendmx"])
        XCTAssertTrue(r.make(id: "opendmx") is OpenDMXDriver)
        XCTAssertEqual(r.descriptor(id: "opendmx")?.name, "Open DMX cable")
        XCTAssertTrue(r.make(id: "nope") is OpenDMXDriver)
    }

    /// Preferences written before the Open DMX driver existed still decode. They carry the
    /// settings of the drivers that are gone, which are read past and not written back.
    func testPreferencesFromBeforeOpenDMXStillDecode() throws {
        let old =
            #"{"output":{"driverID":"artnet","sacn":{"mode":"unicast","priority":120},"dmxUSBPro":{"devicePath":"/dev/cu.usbserial-X","universe":1}}}"#
        let prefs = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(prefs.output.driverID, "opendmx")
        XCTAssertEqual(prefs.output.openDMX, OpenDMXDriver.Configuration(), "no key: the cable settings are the defaults")

        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs.output)) as? [String: Any]
        XCTAssertEqual(Set(try XCTUnwrap(saved).keys), ["driverID"], "untouched settings gain no key")
        let fresh = try JSONSerialization.jsonObject(with: JSONEncoder().encode(OutputSettings())) as? [String: Any]
        XCTAssertEqual(Set(try XCTUnwrap(fresh).keys), ["driverID"])
        XCTAssertEqual(try JSONDecoder().decode(OutputSettings.self, from: JSONEncoder().encode(prefs.output)), prefs.output)
    }

    /// A driver id this build doesn't know (another build wrote it) is kept as it is and the
    /// engine builds the cable for it; the rest of the file still decodes.
    func testUnknownDriverIDStillDecodesAndFallsBackToTheCable() throws {
        let unknown = #"{"master":0.4,"output":{"driverID":"laserlink","openDMX":"nonsense"}}"#
        let prefs = try JSONDecoder().decode(Preferences.self, from: Data(unknown.utf8))
        XCTAssertEqual(prefs.master, 0.4)
        XCTAssertEqual(prefs.output.driverID, "laserlink")
        XCTAssertEqual(prefs.output.openDMX, OpenDMXDriver.Configuration(), "an unreadable value falls back to the defaults")
        XCTAssertTrue(prefs.output.registry.make(id: prefs.output.driverID) is OpenDMXDriver)
    }

    func testOpenDMXSettingsRoundTripAndConfigureTheDriver() throws {
        var s = OutputSettings()
        s.driverID = OpenDMXDriver.driverID
        s.openDMX.devicePath = "/dev/cu.usbserial-B"
        s.openDMX.universe = 1
        var p = Preferences(); p.output = s
        let decoded = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(decoded.output, s)

        let driver = s.registry.make(id: s.driverID)
        let cable = try XCTUnwrap(driver as? OpenDMXDriver)
        XCTAssertEqual(cable.configuration, s.openDMX)
        XCTAssertFalse(cable.isOpen, "building a driver opens nothing")

        let partial = #"{"output":{"driverID":"opendmx","openDMX":{"universe":0}}}"#
        let q = try JSONDecoder().decode(Preferences.self, from: Data(partial.utf8))
        XCTAssertEqual(q.output.driverID, "opendmx")
        XCTAssertEqual(q.output.openDMX.universe, 0)
        XCTAssertNil(q.output.openDMX.devicePath)
    }

    /// Choosing another device rebuilds the driver: the lights go dark on the old one first, and
    /// the new one never starts lit.
    func testReplacingTheDriverDisarmsAndSendsBlackOnTheOldOne() throws {
        let old = FakeOutput(), new = FakeOutput(id: "other")
        let clock = ManualClock()
        let engine = LightEngine(tempo: LocalTempoClock(), output: old, clock: { clock.now }, runsTimer: false)
        var patch = Patch(fixtures: [.init(label: "Test", profileID: "generic.rgb3", universe: 0, address: 1)])
        patch.setConfirmed(true, library: ProfileLibrary())
        var snapshot = EngineSnapshot()
        engine.onSnapshot = { snapshot = $0 }
        engine.start(); engine.setPatch(patch); engine.setMaster(1)
        engine.setArmed(true)
        engine.stepForTesting()
        XCTAssertTrue(snapshot.isLive)
        XCTAssertEqual(engine.outputDriverID, "fake")

        engine.useOutputDriver(new.driverID, registry: new.registry)
        XCTAssertEqual(engine.outputDriverID, "other")
        engine.stepForTesting()
        XCTAssertTrue(old.frames.suffix(3).allSatisfy { $0.bytes.allSatisfy { $0 == 0 } }, "the old driver ends on black")
        XCTAssertFalse(old.isOpen, "and is closed")
        XCTAssertTrue(new.isOpen, "the new driver is opened while the engine runs")
        XCTAssertFalse(snapshot.armed)
        XCTAssertFalse(snapshot.outputRequested, "the lights stay off until they are turned on again")
        XCTAssertTrue(new.frames.isEmpty)
        engine.shutdown()
    }
}
