import XCTest
@testable import SidechainOutput

final class BluetoothLightPolicyTests: XCTestCase {
    // Intervals that are exact in binary, so "exactly one interval later" is exact in these tests.
    private let gap: TimeInterval = 0.25
    private let repeatGap: TimeInterval = 2

    private let powerOn = ELKBLEDOM.power(on: true)
    private let fullBrightness = ELKBLEDOM.brightness(percent: 100)
    private let pink = RGB8(r: 0xff, g: 0x00, b: 0x8c)
    private let teal = RGB8(r: 0x00, g: 0x80, b: 0x80)

    private func makePolicy() -> BluetoothLightPolicy {
        BluetoothLightPolicy(minInterval: gap, repeatInterval: repeatGap)
    }

    /// Connects and writes the greeting and the first colour, one `gap` apart. `t` ends on the
    /// time of the colour write.
    private func connectAndSettle(_ policy: inout BluetoothLightPolicy, t: inout TimeInterval) {
        policy.connected()
        XCTAssertEqual(policy.next(now: t, ready: true), powerOn)
        t += gap
        XCTAssertEqual(policy.next(now: t, ready: true), fullBrightness)
        t += gap
        XCTAssertNotNil(policy.next(now: t, ready: true))
    }

    func testDefaultIntervals() {
        XCTAssertEqual(BluetoothLightPolicy.defaultMinInterval, 0.02)
        XCTAssertEqual(BluetoothLightPolicy.defaultRepeatInterval, 0.5)
        XCTAssertEqual(
            BluetoothLightPolicy(),
            BluetoothLightPolicy(
                minInterval: BluetoothLightPolicy.defaultMinInterval, repeatInterval: BluetoothLightPolicy.defaultRepeatInterval))
    }

    func testNothingIsWrittenBeforeTheLinkIsUp() {
        var policy = makePolicy()
        var t: TimeInterval = 10
        XCTAssertFalse(policy.isConnected)
        XCTAssertNil(policy.next(now: t, ready: true))
        policy.offer(pink)
        t += repeatGap * 3
        XCTAssertNil(policy.next(now: t, ready: true))
        XCTAssertFalse(policy.isConnected)
    }

    func testGreetingIsPowerOnThenFullBrightnessThenBlackWhenNothingWasOffered() {
        var policy = makePolicy()
        var t: TimeInterval = 10
        policy.connected()
        XCTAssertTrue(policy.isConnected)

        XCTAssertEqual(policy.next(now: t, ready: true), powerOn, "the first frame is never held back")
        XCTAssertNil(policy.next(now: t, ready: true))
        XCTAssertNil(policy.next(now: t + gap / 2, ready: true), "earlier than the shortest gap")
        t += gap
        XCTAssertEqual(policy.next(now: t, ready: true), fullBrightness)
        XCTAssertNil(policy.next(now: t + gap / 2, ready: true))
        t += gap
        XCTAssertEqual(policy.next(now: t, ready: true), ELKBLEDOM.color(.black))
        t += gap
        XCTAssertNil(policy.next(now: t, ready: true), "the greeting is over and the colour did not change")
    }

    func testGreetingEndsWithTheOfferedColour() {
        var policy = makePolicy()
        var t: TimeInterval = 10
        policy.offer(pink)
        policy.connected()

        XCTAssertEqual(policy.next(now: t, ready: true), powerOn)
        t += gap
        XCTAssertEqual(policy.next(now: t, ready: true), fullBrightness)
        t += gap
        XCTAssertEqual(policy.next(now: t, ready: true), ELKBLEDOM.color(pink))
    }

    func testALinkThatIsNotReadyWritesNothingAndKeepsTheGreeting() {
        var policy = makePolicy()
        var t: TimeInterval = 10
        policy.offer(pink)
        policy.connected()

        let untouched = policy
        XCTAssertNil(policy.next(now: t, ready: false))
        t += gap * 4
        XCTAssertNil(policy.next(now: t, ready: false))
        XCTAssertEqual(policy, untouched, "nothing changes while the link cannot take a write")

        XCTAssertEqual(policy.next(now: t, ready: true), powerOn)
        t += gap
        XCTAssertNil(policy.next(now: t, ready: false))
        XCTAssertEqual(policy.next(now: t, ready: true), fullBrightness)
        t += gap
        XCTAssertNil(policy.next(now: t, ready: false))
        XCTAssertEqual(policy.next(now: t, ready: true), ELKBLEDOM.color(pink))
    }

    func testOnlyTheNewestColourIsWrittenOnceTheGapHasPassed() {
        var policy = makePolicy()
        var t: TimeInterval = 10
        connectAndSettle(&policy, t: &t)

        policy.offer(pink)
        XCTAssertNil(policy.next(now: t + gap / 2, ready: true), "a new colour still waits for the shortest gap")
        policy.offer(RGB8(r: 1, g: 2, b: 3))
        policy.offer(teal)
        t += gap
        XCTAssertEqual(policy.next(now: t, ready: true), [0x7e, 0x00, 0x05, 0x03, 0x00, 0x80, 0x80, 0x00, 0xef])
        t += gap
        XCTAssertNil(policy.next(now: t, ready: true), "the colours offered in between are gone")
    }

    func testAnUnchangedColourIsSilentUntilTheRepeatIntervalThenWrittenAgain() {
        var policy = makePolicy()
        var t: TimeInterval = 10
        policy.offer(pink)
        connectAndSettle(&policy, t: &t)
        let written = t

        policy.offer(pink)
        XCTAssertNil(policy.next(now: written + gap, ready: true))
        XCTAssertNil(policy.next(now: written + repeatGap - gap, ready: true))
        XCTAssertEqual(policy.next(now: written + repeatGap, ready: true), ELKBLEDOM.color(pink))
        XCTAssertNil(policy.next(now: written + repeatGap + gap, ready: true))
        XCTAssertNil(policy.next(now: written + repeatGap * 2 - gap, ready: true))
        XCTAssertEqual(policy.next(now: written + repeatGap * 2, ready: true), ELKBLEDOM.color(pink))
    }

    func testBlackIsRepeatedLikeAnyColour() {
        var policy = makePolicy()
        var t: TimeInterval = 10
        policy.offer(pink)
        connectAndSettle(&policy, t: &t)

        policy.offer(.black)
        t += gap
        XCTAssertEqual(policy.next(now: t, ready: true), ELKBLEDOM.color(.black))
        XCTAssertNil(policy.next(now: t + repeatGap - gap, ready: true))
        XCTAssertEqual(policy.next(now: t + repeatGap, ready: true), ELKBLEDOM.color(.black))
    }

    func testNothingIsWrittenWhileTheLinkIsDown() {
        var policy = makePolicy()
        var t: TimeInterval = 10
        connectAndSettle(&policy, t: &t)

        policy.disconnected()
        XCTAssertFalse(policy.isConnected)
        policy.offer(pink)
        t += repeatGap * 3
        XCTAssertNil(policy.next(now: t, ready: true))
    }

    func testReconnectingSendsTheGreetingAndTheUnchangedColourAgain() {
        var policy = makePolicy()
        var t: TimeInterval = 10
        policy.offer(pink)
        connectAndSettle(&policy, t: &t)

        policy.disconnected()
        policy.connected()
        XCTAssertTrue(policy.isConnected)
        XCTAssertEqual(policy.next(now: t, ready: true), powerOn, "the first frame of a new link is never held back")
        t += gap
        XCTAssertEqual(policy.next(now: t, ready: true), fullBrightness)
        t += gap
        XCTAssertEqual(policy.next(now: t, ready: true), ELKBLEDOM.color(pink))
    }

    func testALinkLostInTheGreetingStartsItOverOnTheNextOne() {
        var policy = makePolicy()
        var t: TimeInterval = 10
        policy.connected()
        XCTAssertEqual(policy.next(now: t, ready: true), powerOn)

        policy.disconnected()
        t += gap
        XCTAssertNil(policy.next(now: t, ready: true), "the rest of the greeting is forgotten with the link")
        policy.connected()
        XCTAssertEqual(policy.next(now: t, ready: true), powerOn)
    }

    func testThirtyOffersASecondAreAllWrittenAtTheDefaultIntervals() {
        var policy = BluetoothLightPolicy()
        var t: TimeInterval = 10
        policy.connected()
        for _ in 0..<3 {
            XCTAssertNotNil(policy.next(now: t, ready: true))
            t += 1.0 / 30.0
        }

        var written = 0
        for step in 0..<30 {
            let colour = RGB8(r: UInt8(step + 1), g: UInt8(200 - step), b: 7)
            policy.offer(colour)
            if policy.next(now: t, ready: true) == ELKBLEDOM.color(colour) { written += 1 }
            t += 1.0 / 30.0
        }
        XCTAssertEqual(written, 30, "the default gap never drops an engine frame")
    }

    func testAClockThatJumpsBackDoesNotSilenceTheLight() {
        var policy = makePolicy()
        var t: TimeInterval = 10_000
        policy.offer(pink)
        connectAndSettle(&policy, t: &t)

        // Blackout has to reach the light even when the caller's clock was set back.
        policy.offer(.black)
        t -= 3_600
        XCTAssertEqual(policy.next(now: t, ready: true), ELKBLEDOM.color(.black))
        XCTAssertNil(policy.next(now: t + gap / 2, ready: true), "the gap counts from the new time")
        policy.offer(teal)
        XCTAssertEqual(policy.next(now: t + gap, ready: true), ELKBLEDOM.color(teal))
    }
}
