import XCTest
@testable import RaysEngine
@testable import RaysOutput

final class SetupLayoutTests: XCTestCase {
    private func target(verified: Bool, fresh: Bool) -> OutputTarget {
        OutputTarget(ip: IPv4Address(192, 168, 0, 10), name: "ODE", universes: [], verified: verified, fresh: fresh)
    }

    func testOutputIsReadyOnlyWithALiveTarget() {
        var network = NetworkStatus()
        XCTAssertFalse(SetupProgress(network: network, lightsReady: true).outputReady)
        network.target = target(verified: true, fresh: false)
        XCTAssertFalse(SetupProgress(network: network, lightsReady: true).outputReady)
        network.target = target(verified: true, fresh: true)
        XCTAssertTrue(SetupProgress(network: network, lightsReady: true).outputReady)
        network.target = target(verified: false, fresh: false)
        XCTAssertTrue(
            SetupProgress(network: network, lightsReady: true).outputReady,
            "manual IP and USB cable targets have no discovery to verify them")
        network.socketError = "closed"
        XCTAssertFalse(SetupProgress(network: network, lightsReady: true).outputReady)
    }

    func testSetupOpensOnTheFirstRequiredStepStillOpen() {
        XCTAssertEqual(SetupProgress(outputReady: false, lightsReady: false).firstOpenStep, .output)
        XCTAssertEqual(SetupProgress(outputReady: true, lightsReady: false).firstOpenStep, .lights)
        XCTAssertEqual(SetupProgress(outputReady: true, lightsReady: true).firstOpenStep, .output)
    }

    /// Output and Lights have something to complete, and show it with a dot. The Controller tab
    /// (Stream Deck, beat source, Auto) and Advanced have nothing that must be done: no dot.
    func testOnlyOutputAndLightsHaveAStepToComplete() {
        let open = SetupProgress(outputReady: false, lightsReady: false)
        XCTAssertEqual(open.isDone(.output), false)
        XCTAssertEqual(open.isDone(.lights), false)
        let done = SetupProgress(outputReady: true, lightsReady: true)
        XCTAssertEqual(done.isDone(.output), true)
        XCTAssertEqual(done.isDone(.lights), true)
        for progress in [open, done] {
            XCTAssertNil(progress.isDone(.controller))
            XCTAssertNil(progress.isDone(.advanced))
        }
        XCTAssertEqual(SetupStep.allCases, [.output, .lights, .controller, .advanced], "the Controller tab stays")
    }
}
