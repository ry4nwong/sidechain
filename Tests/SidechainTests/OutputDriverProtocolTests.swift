import XCTest
@testable import SidechainOutput
@testable import SidechainTempo
@testable import SidechainCore
@testable import SidechainEngine

/// The smallest driver the protocol allows: only the core members, the rest comes from the
/// defaults in `OutputDriver`'s extension.
final class CoreOnlyDriver: OutputDriver {
    static let id = "core-only"
    var driverID: String { Self.id }
    private(set) var isOpen = false
    private(set) var frames: [[PortAddress: [UInt8]]] = []
    var openError: String? { nil }
    var sendError: String? { nil }

    func open() { isOpen = true }
    func close() { isOpen = false }

    func target(patchUniverses: [PortAddress]) -> OutputTarget? {
        guard isOpen else { return nil }
        return OutputTarget(name: "Core only", endpoint: "core", universes: patchUniverses)
    }

    @discardableResult
    func sendDMX(_ frames: [PortAddress: [UInt8]], to target: OutputTarget) -> Bool {
        self.frames.append(frames)
        return true
    }

    func diagnosis() -> [String] { [] }
}

final class OutputDriverProtocolTests: XCTestCase {
    func testACoreOnlyDriverGetsInertDefaults() {
        let d: OutputDriver = CoreOnlyDriver()
        XCTAssertEqual(d.reopenInterval, 2)
        d.pollIfDue(now: 0)
        d.forcePoll(now: 0)
        XCTAssertFalse(d.isOpen, "looking after a device that isn't there opens nothing")
    }

    func testRegistryBuildsACoreOnlyDriver() {
        var registry = OutputDriverRegistry.builtIn
        registry.register(.init(id: CoreOnlyDriver.id, name: "Core only") { CoreOnlyDriver() })
        let driver = registry.make(id: CoreOnlyDriver.id)
        XCTAssertTrue(driver is CoreOnlyDriver)
        XCTAssertEqual(driver.driverID, CoreOnlyDriver.id)
    }

    func testEngineDrivesACoreOnlyDriverEndToEnd() throws {
        let driver = CoreOnlyDriver()
        var registry = OutputDriverRegistry()
        registry.register(.init(id: CoreOnlyDriver.id, name: "Core only") { driver })
        let clock = ManualClock()
        let engine = LightEngine(
            tempo: LocalTempoClock(bpm: 120, now: { clock.now }),
            clock: { clock.now }, runsTimer: false, outputDrivers: registry, outputDriverID: CoreOnlyDriver.id)
        var patch = Patch(fixtures: [.init(label: "Test", profileID: "generic.rgb3", universe: 0, address: 1)])
        patch.setConfirmed(true, library: ProfileLibrary())
        engine.start(); engine.setPatch(patch); engine.setMaster(1)
        var snapshot = EngineSnapshot()
        engine.onSnapshot = { snapshot = $0 }
        engine.stepForTesting()
        XCTAssertEqual(engine.outputDriverID, CoreOnlyDriver.id)
        XCTAssertTrue(engine.sync { driver.isOpen })
        XCTAssertEqual(engine.sync { driver.frames.count }, 0, "output never turns on by itself")
        XCTAssertEqual(snapshot.readiness, .ready)

        engine.setArmed(true)
        engine.stepForTesting()
        XCTAssertTrue(snapshot.armed)
        XCTAssertGreaterThan(engine.sync { driver.frames.count }, 0)

        engine.setArmed(false)
        engine.shutdown()
        XCTAssertFalse(driver.isOpen)
        let u0 = try XCTUnwrap(PortAddress(0))
        let last = try XCTUnwrap(driver.frames.last?[u0])
        XCTAssertTrue(last.allSatisfy { $0 == 0 }, "disarm ends on black")
    }
}
