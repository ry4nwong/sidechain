import XCTest
@testable import SidechainOutput
@testable import SidechainTempo
@testable import SidechainEngine

final class ExtensionRegistryTests: XCTestCase {
    func testBuiltInOutputDriverIsTheCableAndUnknownIDsFallBackToIt() {
        let registry = OutputDriverRegistry.builtIn
        XCTAssertEqual(registry.descriptors.map(\.id), ["opendmx"])
        let driver = registry.make()
        XCTAssertTrue(driver is OpenDMXDriver)
        XCTAssertFalse(driver.isOpen, "building a driver opens nothing")
        XCTAssertTrue(registry.make(id: "missing") is OpenDMXDriver)
        XCTAssertTrue(OutputDriverRegistry().make(id: "missing") is OpenDMXDriver, "also from a registry with no driver at all")
    }

    func testRegisteringADriverReplacesOnlyThatID() {
        var registry = OutputDriverRegistry.builtIn
        let alt = OutputDriverRegistry.Descriptor(id: "alt", name: "Alt") { FakeOutput(id: "alt") }
        registry.register(alt)
        registry.register(alt)
        XCTAssertEqual(registry.descriptors.map(\.id), ["opendmx", "alt"])
        XCTAssertEqual(registry.descriptor(id: "alt")?.name, "Alt")
    }

    func testEngineUsesTheDriverFromTheRegistry() {
        let made = Locked(0)
        var registry = OutputDriverRegistry()
        registry.register(
            .init(id: "probe", name: "Probe") {
                made.withValue { $0 += 1 }
                return FakeOutput(id: "probe")
            })
        _ = LightEngine(
            tempo: LocalTempoClock(),
            runsTimer: false, outputDrivers: registry, outputDriverID: "probe")
        XCTAssertEqual(made.current, 1)
    }

    func testTempoRegistryBuildsTheInternalClockAndRegisteredSources() {
        var registry = TempoSourceRegistry.builtIn
        let clock = registry.make(id: TempoSourceRegistry.internalClockID, bpm: 128)
        XCTAssertTrue(clock is LocalTempoClock)
        XCTAssertEqual(clock.capture().bpm, 128)
        XCTAssertTrue(registry.make(id: "unknown", bpm: 90) is LocalTempoClock)

        registry.register(.init(id: "fixed", name: "Fixed") { DownbeatTempoSource(source: LocalTempoClock(bpm: $0)) })
        let fixed = registry.make(id: "fixed", bpm: 100)
        XCTAssertTrue(fixed is DownbeatTempoSource)
        XCTAssertEqual(fixed.capture().bpm, 100)
    }
}
