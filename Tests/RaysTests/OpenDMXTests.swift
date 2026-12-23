import XCTest
import Darwin
@testable import RaysOutput
@testable import RaysTempo
@testable import RaysCore
@testable import RaysEngine

/// Records every frame the driver hands to the cable. Thread-safe: the driver's writer queue
/// sends (and repeats) frames while the test looks at them.
final class FakeOpenDMXPort: OpenDMXPort, @unchecked Sendable {
    private let condition = NSCondition()
    private var open = false
    private var paths: [String] = []
    private var sent: [[UInt8]] = []
    private var refusesOpen = false, refusesSend = false

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        condition.lock(); defer { condition.unlock() }
        return try body()
    }

    var isOpen: Bool { locked { open } }
    var openedPaths: [String] { locked { paths } }
    var frames: [[UInt8]] { locked { sent } }
    var failOpen: Bool {
        get { locked { refusesOpen } }
        set { locked { refusesOpen = newValue } }
    }
    var failSend: Bool {
        get { locked { refusesSend } }
        set { locked { refusesSend = newValue } }
    }

    func open(path: String) throws {
        try locked {
            if refusesOpen { throw SocketError(operation: "open", code: ENOENT) }
            paths.append(path); open = true
            condition.broadcast()
        }
    }
    func send(frame: [UInt8]) throws {
        try locked {
            if refusesSend { throw SocketError(operation: "write", code: ENXIO) }
            sent.append(frame)
            condition.broadcast()
        }
    }
    func close() {
        locked {
            open = false
            condition.broadcast()
        }
    }

    /// Waits until `predicate` holds for the frames sent so far and the open state. It returns
    /// as soon as that is true, so tests don't depend on how fast the machine is.
    func wait(timeout: TimeInterval = 10, until predicate: ([[UInt8]], Bool) -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock(); defer { condition.unlock() }
        while !predicate(sent, open) {
            if !condition.wait(until: deadline) { return predicate(sent, open) }
        }
        return true
    }
}

/// A cable that is slow to take a frame: one send (the first unless told otherwise) waits until
/// `release` is signalled.
final class BlockingOpenDMXPort: OpenDMXPort, @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [[UInt8]] = []
    private var attempts = 0
    private let heldAttempt: Int

    init(holdingSend number: Int = 1) { heldAttempt = number }
    private(set) var isOpen = false
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)

    var frames: [[UInt8]] {
        lock.lock(); defer { lock.unlock() }
        return sent
    }
    func open(path: String) throws { isOpen = true }
    func send(frame: [UInt8]) throws {
        lock.lock()
        attempts += 1
        let hold = attempts == heldAttempt
        lock.unlock()
        if hold {
            entered.signal()
            release.wait()
        }
        lock.lock(); sent.append(frame); lock.unlock()
    }
    func close() { isOpen = false }
}

/// Open DMX (FTDI cable without a processor): the computer makes the DMX512 frame itself.
final class OpenDMXTests: XCTestCase {
    private let queue = DispatchQueue(label: "t")

    // MARK: Framing and constants

    func testFrameIsStartCodeFollowedByExactly512Slots() {
        let slots = (0..<512).map { UInt8($0 & 0xFF) }
        let full = OpenDMX.frame(slots)
        XCTAssertEqual(full.count, 513)
        XCTAssertEqual(full[0], 0x00, "DMX start code")
        XCTAssertEqual(Array(full[1...]), slots)

        let short = OpenDMX.frame([255, 128])
        XCTAssertEqual(short.count, 513, "short frames are padded to a full universe")
        XCTAssertEqual(Array(short[0..<3]), [0, 255, 128])
        XCTAssertTrue(short[3...].allSatisfy { $0 == 0 })

        let long = OpenDMX.frame([UInt8](repeating: 7, count: 600))
        XCTAssertEqual(long.count, 513, "more than 512 slots are truncated")
        XCTAssertEqual(long[0], 0)
        XCTAssertTrue(long[1...].allSatisfy { $0 == 7 })

        XCTAssertEqual(OpenDMX.frame([]), [UInt8](repeating: 0, count: 513))
    }

    /// The ioctl request numbers are computed in Swift (function-like C macros are not imported).
    /// The expected values were printed from <sys/ttycom.h> and <IOKit/serial/ioss.h> by a C
    /// program, for arm64 and x86_64.
    func testIoctlRequestNumbersMatchTheSystemHeaders() {
        XCTAssertEqual(MemoryLayout<speed_t>.size, 8, "IOSSIOSPEED encodes sizeof(speed_t)")
        XCTAssertEqual(OpenDMX.Ioctl.setSpeed, 0x8008_5402, "IOSSIOSPEED = _IOW('T', 2, speed_t)")
        XCTAssertEqual(OpenDMX.Ioctl.setBreak, 0x2000_747B, "TIOCSBRK = _IO('t', 123)")
        XCTAssertEqual(OpenDMX.Ioctl.clearBreak, 0x2000_747A, "TIOCCBRK = _IO('t', 122)")
        XCTAssertEqual(OpenDMX.Ioctl.outputQueue, 0x4004_7473, "TIOCOUTQ = _IOR('t', 115, int)")
        XCTAssertEqual(OpenDMX.Ioctl.clearModemBits, 0x8004_746B, "TIOCMBIC = _IOW('t', 107, int)")
        // Swift's Darwin module spells out the tty requests itself: they must agree.
        XCTAssertEqual(OpenDMX.Ioctl.setBreak, TIOCSBRK)
        XCTAssertEqual(OpenDMX.Ioctl.clearBreak, TIOCCBRK)
        XCTAssertEqual(OpenDMX.Ioctl.outputQueue, TIOCOUTQ)
        XCTAssertEqual(OpenDMX.Ioctl.clearModemBits, TIOCMBIC)
    }

    func testTimingRespectsTheDMX512Minimums() {
        XCTAssertEqual(OpenDMX.baudRate, 250_000)
        XCTAssertEqual(OpenDMX.slotMicroseconds, 44, "1 start bit + 8 data bits + 2 stop bits at 4 µs")
        XCTAssertGreaterThanOrEqual(OpenDMX.breakMicroseconds, 176, "twice the 88 µs receivers must accept")
        XCTAssertGreaterThanOrEqual(OpenDMX.markAfterBreakMicroseconds, 12)
        XCTAssertEqual(OpenDMX.wireMicroseconds(bytes: 513), 22_572)
        let slowestFrame = OpenDMX.wireMicroseconds(bytes: 513) + OpenDMX.lineGuardMicroseconds + OpenDMX.breakMicroseconds
        XCTAssertLessThan(Double(slowestFrame) / 1e6, OpenDMX.frameTimeout, "a healthy frame fits the budget several times")
        XCTAssertLessThanOrEqual(OpenDMX.frameTimeout, 0.1, "blackout and shutdown never wait longer than this per frame")
        XCTAssertGreaterThanOrEqual(1 / OpenDMX.repeatInterval, 25, "the last frame is repeated at 25 to 38 frames a second")
        XCTAssertLessThanOrEqual(1 / OpenDMX.repeatInterval, 38)
        XCTAssertGreaterThan(OpenDMX.repeatInterval, 1.0 / 30, "longer than an engine frame: no repeats while the engine sends")
        XCTAssertGreaterThan(OpenDMX.repeatInterval, Double(slowestFrame) / 1e6, "never faster than the wire allows")
    }

    // MARK: Driver

    func testDriverOpensFirstDeviceSendsLowestPatchUniverseAndReopensAfterUnplug() throws {
        let port = FakeOpenDMXPort()
        let d = OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-A", "/dev/cu.usbserial-B"] }, repeatInterval: nil)
        XCTAssertEqual(d.driverID, "opendmx")
        let u0 = try XCTUnwrap(PortAddress(0)), u3 = try XCTUnwrap(PortAddress(3))
        XCTAssertNil(d.target(now: 0, patchUniverses: [u0]), "closed")
        d.open(queue: queue, now: { 0 })
        XCTAssertEqual(port.openedPaths, ["/dev/cu.usbserial-A"])
        XCTAssertNil(d.socketError)
        let target = try XCTUnwrap(d.target(now: 0, patchUniverses: [u3, u0]))
        XCTAssertEqual(target.universes, [u0])
        XCTAssertEqual(target.name, "Open DMX")
        XCTAssertEqual(target.displayAddress, "/dev/cu.usbserial-A")
        XCTAssertFalse(target.verified, "the cable can't confirm anything")
        XCTAssertTrue(d.sendDMX([u0: [10, 20], u3: [99]], to: target))
        d.waitForPendingWrites()
        XCTAssertEqual(port.frames, [OpenDMX.frame([10, 20])])

        port.failSend = true
        XCTAssertTrue(d.sendDMX([u0: [1]], to: target), "queued: the error is only known once the writer tried")
        d.waitForPendingWrites()
        XCTAssertFalse(port.isOpen, "the writer closes the port on a write error")
        XCTAssertFalse(d.sendDMX([u0: [2]], to: target), "the next frame reports the error")
        XCTAssertFalse(d.isOpen)
        XCTAssertNotNil(d.sendError)
        XCTAssertNil(d.target(now: 0, patchUniverses: [u0]))

        port.failSend = false
        d.open(queue: queue, now: { 0 })
        XCTAssertTrue(d.isOpen, "replugged: the engine's next open works again")
        XCTAssertTrue(d.sendDMX([u0: [3]], to: try XCTUnwrap(d.target(now: 0, patchUniverses: [u0]))))
        d.waitForPendingWrites()
        XCTAssertEqual(port.frames.last, OpenDMX.frame([3]))
        XCTAssertNil(d.sendError)
    }

    /// Opening a driver must not turn lights on: nothing reaches the cable before `sendDMX`.
    func testOpeningSendsNothingUntilSendDMX() throws {
        let port = FakeOpenDMXPort()
        let d = OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-A"] }, repeatInterval: nil)
        d.open(queue: queue, now: { 0 })
        let u0 = try XCTUnwrap(PortAddress(0)), u1 = try XCTUnwrap(PortAddress(1))
        let target = try XCTUnwrap(d.target(now: 0, patchUniverses: [u0]))
        d.pollIfDue(now: 10)
        d.forcePoll(now: 20)
        _ = d.diagnosis(now: 20)
        d.waitForPendingWrites()
        XCTAssertEqual(port.frames, [])
        XCTAssertTrue(d.sendDMX([u1: [5]], to: target), "no frame for this cable's universe: nothing to send")
        d.waitForPendingWrites()
        XCTAssertEqual(port.frames, [])
        d.close()
        XCTAssertEqual(port.frames, [], "closing without a queued frame sends nothing either")
    }

    /// The engine queue never waits for the cable: frames queue on the driver's writer, and a
    /// frame the cable has not taken yet is replaced by the newest one. A full frame takes about
    /// 23 ms on the wire, so this is what keeps a 30 Hz engine from building a backlog.
    func testSendNeverWaitsForTheCableAndKeepsOnlyTheNewestFrame() throws {
        let port = BlockingOpenDMXPort()
        let d = OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-A"] }, repeatInterval: nil)
        d.open(queue: queue, now: { 0 })
        let u0 = try XCTUnwrap(PortAddress(0))
        let target = try XCTUnwrap(d.target(now: 0, patchUniverses: [u0]))
        XCTAssertTrue(d.sendDMX([u0: [1]], to: target))
        XCTAssertEqual(port.entered.wait(timeout: .now() + 10), .success, "the writer is now stuck inside frame 1")
        // The port is still blocked: these calls can only return because they don't touch it.
        XCTAssertTrue(d.sendDMX([u0: [2]], to: target))
        XCTAssertTrue(d.sendDMX([u0: [3]], to: target))
        XCTAssertEqual(port.frames, [], "nothing has reached the cable yet")
        port.release.signal()
        d.waitForPendingWrites()
        XCTAssertEqual(port.frames.map { $0[1] }, [1, 3], "frame 2 was replaced by the newer frame 3")
    }

    /// Blackout always wins: the black frames sent on disarm are written before the port closes,
    /// even when the cable is still busy with the previous frame.
    func testCloseWritesTheLastQueuedBlackFrameBeforeClosingThePort() throws {
        let port = BlockingOpenDMXPort()
        let d = OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-A"] }, repeatInterval: nil)
        d.open(queue: queue, now: { 0 })
        let u0 = try XCTUnwrap(PortAddress(0))
        let target = try XCTUnwrap(d.target(now: 0, patchUniverses: [u0]))
        d.sendDMX([u0: [UInt8](repeating: 255, count: 512)], to: target)
        XCTAssertEqual(port.entered.wait(timeout: .now() + 10), .success)
        let black = [UInt8](repeating: 0, count: 512)
        for _ in 0..<3 { d.sendDMX([u0: black], to: target) }
        port.release.signal()
        d.close()
        XCTAssertFalse(port.isOpen)
        XCTAssertFalse(d.isOpen)
        XCTAssertEqual(port.frames.count, 2)
        XCTAssertEqual(port.frames.last, OpenDMX.frame(black))
        XCTAssertFalse(d.sendDMX([u0: [9]], to: target), "nothing is sent after close")
        d.waitForPendingWrites()
        XCTAssertEqual(port.frames.count, 2)
    }

    /// End to end through the engine, like `OutputDriverProtocolTests`: nothing before the user
    /// turns output on, frames while it is on, and a black frame last.
    func testEngineDrivesOpenDMXAndEndsOnABlackFrame() throws {
        let port = FakeOpenDMXPort()
        var registry = OutputDriverRegistry()
        registry.register(
            .init(id: OpenDMXDriver.driverID, name: "Open DMX") { _, _ in
                OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-T"] }, repeatInterval: nil)
            })
        let clock = ManualClock()
        let engine = LightEngine(
            tempo: LocalTempoClock(bpm: 120, now: { clock.now }), transport: FakeTransport(), interfaces: { [] },
            clock: { clock.now }, runsTimer: false, outputDrivers: registry, outputDriverID: OpenDMXDriver.driverID)
        var patch = Patch(fixtures: [.init(label: "Test", profileID: "generic.rgb3", universe: 0, address: 1)])
        patch.setConfirmed(true, library: ProfileLibrary())
        engine.start(); engine.setPatch(patch); engine.setMaster(1)
        var snapshot = EngineSnapshot()
        engine.onSnapshot = { snapshot = $0 }
        engine.stepForTesting()
        XCTAssertEqual(engine.outputDriverID, OpenDMXDriver.driverID)
        XCTAssertEqual(snapshot.readiness, .ready)
        XCTAssertEqual(port.openedPaths, ["/dev/cu.usbserial-T"])

        engine.runDiagnostic(.init(1, 0, 0), duration: 5)
        engine.stepForTesting()
        XCTAssertTrue(snapshot.armed)
        engine.setArmed(false)
        engine.shutdown()
        // `shutdown` closed the driver, which waited for its writer queue: the port is quiet now.
        XCTAssertFalse(port.isOpen)
        XCTAssertFalse(port.frames.isEmpty)
        XCTAssertTrue(port.frames.allSatisfy { $0.count == 513 && $0[0] == 0 })
        XCTAssertTrue(port.frames.contains { Array($0[1...3]) == [255, 0, 0] }, "the red test frame went out")
        let last = try XCTUnwrap(port.frames.last)
        XCTAssertTrue(last.allSatisfy { $0 == 0 }, "the last frame on the wire is black")
    }

    func testEngineSendsNothingOverOpenDMXWhileOutputIsOff() throws {
        let port = FakeOpenDMXPort()
        var registry = OutputDriverRegistry()
        registry.register(
            .init(id: OpenDMXDriver.driverID, name: "Open DMX") { _, _ in
                OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-T"] }, repeatInterval: nil)
            })
        let clock = ManualClock()
        let engine = LightEngine(
            tempo: LocalTempoClock(bpm: 120, now: { clock.now }), transport: FakeTransport(), interfaces: { [] },
            clock: { clock.now }, runsTimer: false, outputDrivers: registry, outputDriverID: OpenDMXDriver.driverID)
        var patch = Patch(fixtures: [.init(label: "Test", profileID: "generic.rgb3", universe: 0, address: 1)])
        patch.setConfirmed(true, library: ProfileLibrary())
        engine.start(); engine.setPatch(patch); engine.setMaster(1)
        for _ in 0..<5 { engine.stepForTesting() }
        engine.shutdown()
        XCTAssertEqual(port.openedPaths, ["/dev/cu.usbserial-T"])
        XCTAssertEqual(port.frames, [], "output never turns on by itself")
    }

    func testConfiguredDeviceAndUniverseAndMissingDevice() throws {
        var config = OpenDMXDriver.Configuration()
        config.devicePath = "/dev/cu.usbserial-B"
        config.universe = 3
        let port = FakeOpenDMXPort()
        let d = OpenDMXDriver(port: port, devices: { [] }, configuration: config, repeatInterval: nil)
        d.open(queue: queue, now: { 0 })
        XCTAssertEqual(port.openedPaths, ["/dev/cu.usbserial-B"])
        let u0 = try XCTUnwrap(PortAddress(0)), u3 = try XCTUnwrap(PortAddress(3))
        let target = try XCTUnwrap(d.target(now: 0, patchUniverses: [u0]))
        XCTAssertEqual(target.universes, [u3])
        XCTAssertTrue(d.sendDMX([u0: [1], u3: [42]], to: target))
        d.waitForPendingWrites()
        XCTAssertEqual(port.frames, [OpenDMX.frame([42])], "only the chosen universe goes to the cable")

        let empty = OpenDMXDriver(port: FakeOpenDMXPort(), devices: { [] }, repeatInterval: nil)
        empty.open(queue: queue, now: { 0 })
        XCTAssertFalse(empty.isOpen)
        XCTAssertNotNil(empty.socketError)
        XCTAssertNil(empty.target(now: 0, patchUniverses: [u0]))

        let broken = FakeOpenDMXPort()
        broken.failOpen = true
        let refused = OpenDMXDriver(port: broken, devices: { ["/dev/cu.usbserial-A"] }, repeatInterval: nil)
        refused.open(queue: queue, now: { 0 })
        XCTAssertFalse(refused.isOpen)
        XCTAssertNotNil(refused.socketError)
    }

    func testCandidateDevicesListsOnlyUSBSerialCallouts() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["cu.usbserial-EN123", "tty.usbserial-EN123", "cu.Bluetooth-Incoming-Port", "cu.usbserial-A1"] {
            FileManager.default.createFile(atPath: dir.appendingPathComponent(name).path, contents: nil)
        }
        XCTAssertEqual(OpenDMX.candidateDevices(in: dir.path), ["\(dir.path)/cu.usbserial-A1", "\(dir.path)/cu.usbserial-EN123"])
    }

    func testDeviceSelectionThroughTheProtocolClosesSoTheEngineReopens() throws {
        let port = FakeOpenDMXPort()
        let driver = OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-A", "/dev/cu.usbserial-B"] }, repeatInterval: nil)
        let d: OutputDriver = driver
        XCTAssertEqual(d.reopenInterval, 2)
        d.preferredIdentity = "/dev/cu.usbserial-B"
        XCTAssertEqual(d.preferredIdentity, "/dev/cu.usbserial-B", "the driver's own member wins over the protocol default")
        d.open(queue: queue, now: { 0 })
        XCTAssertEqual(port.openedPaths, ["/dev/cu.usbserial-B"])
        d.select(identity: "/dev/cu.usbserial-B")
        XCTAssertTrue(d.isOpen, "same device: nothing to do")
        d.select(identity: nil)
        XCTAssertFalse(d.isOpen)
        XCTAssertFalse(port.isOpen)
        d.open(queue: queue, now: { 0 })
        XCTAssertEqual(port.openedPaths, ["/dev/cu.usbserial-B", "/dev/cu.usbserial-A"])

        var scans = 0
        let scanning = OpenDMXDriver(
            port: FakeOpenDMXPort(),
            devices: {
                scans += 1
                return ["/dev/cu.usbserial-A"]
            })
        scanning.pollIfDue(now: 0)
        scanning.pollIfDue(now: 1)
        XCTAssertEqual(scans, 1, "the device list is rescanned every 2 s at most")
        scanning.pollIfDue(now: 2.5)
        scanning.forcePoll(now: 2.6)
        XCTAssertEqual(scans, 3)
        XCTAssertEqual(scanning.availableDevices, ["/dev/cu.usbserial-A"])
    }

    /// Setup shows these lines: why the cable could not be opened, and why a frame was not sent
    /// (with an untested cable that reason is what the user needs to see).
    func testDiagnosisExplainsWhatIsWrong() throws {
        let none = OpenDMXDriver(port: FakeOpenDMXPort(), devices: { [] }, repeatInterval: nil)
        none.open(queue: queue, now: { 0 })
        let lines = none.diagnosis(now: 0)
        XCTAssertEqual(lines.first, none.socketError, "why it could not open comes first")
        XCTAssertTrue(lines.contains { $0.contains("/dev/cu.usbserial-*") })

        let port = FakeOpenDMXPort()
        let found = OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-A"] }, repeatInterval: nil)
        found.open(queue: queue, now: { 0 })
        XCTAssertEqual(found.diagnosis(now: 0).count, 1, "only the standing note about the cable")
        let u0 = try XCTUnwrap(PortAddress(0))
        let target = try XCTUnwrap(found.target(now: 0, patchUniverses: [u0]))
        port.failSend = true
        found.sendDMX([u0: [1]], to: target)
        found.waitForPendingWrites()
        XCTAssertFalse(found.sendDMX([u0: [2]], to: target))
        let reason = try XCTUnwrap(found.sendError)
        XCTAssertTrue(found.diagnosis(now: 0).contains { $0.contains(reason) }, "the send error is shown in Setup")
    }

    func testConfigurationDecodesTolerantly() throws {
        let decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(OpenDMXDriver.Configuration.self, from: Data("{}".utf8)), OpenDMXDriver.Configuration())
        let odd = #"{"devicePath":7,"universe":"two","future":true}"#
        XCTAssertEqual(try decoder.decode(OpenDMXDriver.Configuration.self, from: Data(odd.utf8)), OpenDMXDriver.Configuration())
        var config = OpenDMXDriver.Configuration()
        config.devicePath = "/dev/cu.usbserial-B"
        config.universe = 1
        XCTAssertEqual(try decoder.decode(OpenDMXDriver.Configuration.self, from: JSONEncoder().encode(config)), config)
    }

    // MARK: Keep-alive (the cable has no memory: the last frame is repeated while the port is open)

    /// Short enough that a test sees many repeats in a few milliseconds. The tests wait for
    /// frames to arrive (never for a fixed time) whenever they expect some.
    private let fastRepeat: TimeInterval = 0.002
    /// Ten fast repeat intervals: used only to look for frames that must never come.
    private func pauseForStrayFrames() { usleep(20_000) }

    /// When the engine stops calling `sendDMX` (output turned off) the line must not go silent: a
    /// laser without DMX may start its own programme. The newest frame is repeated, so the black
    /// frame sent on disarm keeps the fixtures dark for as long as RAYS runs.
    func testLastFrameKeepsBeingRepeatedAndBlackStaysBlack() throws {
        let port = FakeOpenDMXPort()
        let d = OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-A"] }, repeatInterval: fastRepeat)
        d.open(queue: queue, now: { 0 })
        let u0 = try XCTUnwrap(PortAddress(0))
        let target = try XCTUnwrap(d.target(now: 0, patchUniverses: [u0]))
        let lit = OpenDMX.frame([1, 2, 3]), black = OpenDMX.frame([])
        XCTAssertTrue(d.sendDMX([u0: [1, 2, 3]], to: target))
        XCTAssertTrue(port.wait { frames, _ in frames.count >= 5 }, "frames keep arriving after the last sendDMX")
        XCTAssertTrue(d.isRepeatingLastFrame)

        // Disarm: the engine sends three black frames and then stops calling.
        for _ in 0..<3 { XCTAssertTrue(d.sendDMX([u0: [UInt8](repeating: 0, count: 512)], to: target)) }
        d.waitForPendingWrites()
        let afterDisarm = port.frames.count
        XCTAssertTrue(port.wait { frames, _ in frames.count >= afterDisarm + 5 }, "the black frame is repeated")
        d.close()
        let all = port.frames
        let firstBlack = try XCTUnwrap(all.firstIndex(of: black))
        XCTAssertGreaterThanOrEqual(firstBlack, 5)
        XCTAssertTrue(all[..<firstBlack].allSatisfy { $0 == lit }, "repeats are identical to the last frame submitted")
        XCTAssertTrue(all[firstBlack...].allSatisfy { $0 == black }, "after black was submitted nothing else is ever sent")
        XCTAssertGreaterThanOrEqual(all.count - firstBlack, 5)

        XCTAssertFalse(port.isOpen)
        XCTAssertFalse(d.isRepeatingLastFrame)
        pauseForStrayFrames()
        XCTAssertEqual(port.frames.count, all.count, "nothing is sent after close")
    }

    /// Opening must not turn anything on, repeat or not.
    func testNothingIsRepeatedBeforeTheFirstSendDMX() throws {
        let port = FakeOpenDMXPort()
        let d = OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-A"] }, repeatInterval: fastRepeat)
        d.open(queue: queue, now: { 0 })
        let u0 = try XCTUnwrap(PortAddress(0)), u1 = try XCTUnwrap(PortAddress(1))
        let target = try XCTUnwrap(d.target(now: 0, patchUniverses: [u0]))
        XCTAssertTrue(d.sendDMX([u1: [5]], to: target), "a frame for another universe is not a frame for this cable")
        d.pollIfDue(now: 0)
        XCTAssertFalse(d.isRepeatingLastFrame)
        pauseForStrayFrames()
        XCTAssertEqual(port.frames, [])
        d.close()
        pauseForStrayFrames()
        XCTAssertEqual(port.frames, [])
    }

    /// While the engine sends faster than the repeat interval, the cable carries the engine's
    /// frames and nothing else.
    func testNoRepeatsAreAddedWhileTheEngineKeepsSending() throws {
        let port = FakeOpenDMXPort()
        let d = OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-A"] }, repeatInterval: 30)
        d.open(queue: queue, now: { 0 })
        let u0 = try XCTUnwrap(PortAddress(0))
        let target = try XCTUnwrap(d.target(now: 0, patchUniverses: [u0]))
        for value in 1...5 {
            XCTAssertTrue(d.sendDMX([u0: [UInt8(value)]], to: target))
            d.waitForPendingWrites()
        }
        XCTAssertEqual(port.frames.map { $0[1] }, [1, 2, 3, 4, 5])
        XCTAssertTrue(d.isRepeatingLastFrame, "the repeat is armed, just not due")
        d.close()
        XCTAssertEqual(port.frames.count, 5)
    }

    /// A failed repeat (cable unplugged while output is off) stops the repeat with the port. The
    /// engine hears about it on its next tick, reopens, and the line stays silent until the next
    /// `sendDMX`: reopening is opening, and opening sends nothing.
    func testRepeatStopsAfterAnErrorAndReopeningStartsSilent() throws {
        let port = FakeOpenDMXPort()
        let d = OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-A"] }, repeatInterval: fastRepeat)
        d.open(queue: queue, now: { 0 })
        let u0 = try XCTUnwrap(PortAddress(0))
        let target = try XCTUnwrap(d.target(now: 0, patchUniverses: [u0]))
        XCTAssertTrue(d.sendDMX([u0: [7]], to: target))
        XCTAssertTrue(port.wait { frames, _ in frames.count >= 2 })
        port.failSend = true
        XCTAssertTrue(port.wait { _, open in !open }, "the next repeat fails and the writer closes the port")
        let sent = port.frames.count
        XCTAssertFalse(d.isRepeatingLastFrame)
        pauseForStrayFrames()
        XCTAssertEqual(port.frames.count, sent, "no repeats after the error")

        XCTAssertTrue(d.isOpen, "nobody has called the driver since")
        d.pollIfDue(now: 0)  // the engine calls this every tick, output on or off
        XCTAssertFalse(d.isOpen, "so the engine reopens it on its retry interval")
        XCTAssertNotNil(d.sendError)
        XCTAssertNil(d.target(now: 0, patchUniverses: [u0]))

        port.failSend = false
        d.open(queue: queue, now: { 0 })
        XCTAssertTrue(d.isOpen)
        XCTAssertFalse(d.isRepeatingLastFrame)
        pauseForStrayFrames()
        XCTAssertEqual(port.frames.count, sent, "reopening sends nothing")
        XCTAssertTrue(d.sendDMX([u0: [9]], to: try XCTUnwrap(d.target(now: 0, patchUniverses: [u0]))))
        XCTAssertTrue(port.wait { frames, _ in frames.count >= sent + 3 }, "the repeat starts again with the next frame")
        d.close()
        XCTAssertTrue(port.frames[sent...].allSatisfy { $0 == OpenDMX.frame([9]) })
    }

    /// A cable that is slow for many repeat intervals: `sendDMX` still returns at once, nothing
    /// piles up behind the frame in flight, and close sends exactly that frame and the newest one.
    func testRepeatNeverQueuesBehindASlowCableAndCloseStaysBounded() throws {
        let port = BlockingOpenDMXPort()
        let d = OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-A"] }, repeatInterval: 0.001)
        d.open(queue: queue, now: { 0 })
        let u0 = try XCTUnwrap(PortAddress(0))
        let target = try XCTUnwrap(d.target(now: 0, patchUniverses: [u0]))
        XCTAssertTrue(d.sendDMX([u0: [1]], to: target))
        XCTAssertEqual(port.entered.wait(timeout: .now() + 10), .success, "the writer is now stuck inside frame 1")
        for value in 2...50 {
            XCTAssertTrue(d.sendDMX([u0: [UInt8(value)]], to: target))
            if value % 10 == 0 { usleep(5_000) }  // 25 repeat intervals go by in all
        }
        XCTAssertEqual(port.frames, [], "nothing has reached the cable yet")

        // Shutdown arrives while the cable is still stuck. `close` waits for the writer, so it
        // runs on another thread; the cable is released once close has announced itself.
        let closed = expectation(description: "close returned")
        DispatchQueue.global().async {
            d.close()
            closed.fulfill()
        }
        let deadline = Date().addingTimeInterval(10)
        while !d.isWriterStopping, Date() < deadline { usleep(200) }
        XCTAssertTrue(d.isWriterStopping)
        port.release.signal()
        wait(for: [closed], timeout: 10)
        XCTAssertEqual(port.frames.map { $0[1] }, [1, 50], "the frame in flight, then the newest: no repeats, no backlog")
        XCTAssertFalse(port.isOpen)
        pauseForStrayFrames()
        XCTAssertEqual(port.frames.count, 2, "nothing is sent after close")
    }

    /// The bound on close holds with the repeat running: a repeat that came due while a frame
    /// was being sent is dropped once close has been called, so close waits for the frame in
    /// flight (and a queued one, if any) and for nothing else.
    func testARepeatThatIsDueDoesNotMakeCloseWaitForAnotherFrame() throws {
        let port = BlockingOpenDMXPort(holdingSend: 3)
        // No timer of its own: the test says exactly when the repeat comes due.
        let d = OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-A"] }, repeatInterval: nil)
        d.open(queue: queue, now: { 0 })
        let u0 = try XCTUnwrap(PortAddress(0))
        let target = try XCTUnwrap(d.target(now: 0, patchUniverses: [u0]))
        XCTAssertTrue(d.sendDMX([u0: [1]], to: target))
        d.fireRepeatTimerForTesting()
        d.waitForPendingWrites()
        XCTAssertEqual(port.frames.map { $0[1] }, [1, 1], "a repeat that comes due sends the last frame again")

        XCTAssertTrue(d.sendDMX([u0: [2]], to: target))
        XCTAssertEqual(port.entered.wait(timeout: .now() + 10), .success, "the writer is now stuck inside frame 2")
        d.fireRepeatTimerForTesting()  // due while frame 2 is still on its way
        let closed = expectation(description: "close returned")
        DispatchQueue.global().async {
            d.close()
            closed.fulfill()
        }
        let deadline = Date().addingTimeInterval(10)
        while !d.isWriterStopping, Date() < deadline { usleep(200) }
        XCTAssertTrue(d.isWriterStopping)
        port.release.signal()
        wait(for: [closed], timeout: 10)
        XCTAssertEqual(port.frames.map { $0[1] }, [1, 1, 2], "close waited for frame 2 only: the due repeat was dropped")
        XCTAssertFalse(port.isOpen)
    }

    /// Through the engine: turning output off leaves the cable repeating a black frame, and
    /// shutdown stops it.
    func testEngineLeavesTheCableRepeatingBlackAfterDisarm() throws {
        let port = FakeOpenDMXPort()
        let interval = fastRepeat
        var registry = OutputDriverRegistry()
        registry.register(
            .init(id: OpenDMXDriver.driverID, name: "Open DMX") { _, _ in
                OpenDMXDriver(port: port, devices: { ["/dev/cu.usbserial-T"] }, repeatInterval: interval)
            })
        let clock = ManualClock()
        let engine = LightEngine(
            tempo: LocalTempoClock(bpm: 120, now: { clock.now }), transport: FakeTransport(), interfaces: { [] },
            clock: { clock.now }, runsTimer: false, outputDrivers: registry, outputDriverID: OpenDMXDriver.driverID)
        var patch = Patch(fixtures: [.init(label: "Test", profileID: "generic.rgb3", universe: 0, address: 1)])
        patch.setConfirmed(true, library: ProfileLibrary())
        engine.start(); engine.setPatch(patch); engine.setMaster(1)
        engine.stepForTesting()
        pauseForStrayFrames()
        XCTAssertEqual(port.frames, [], "open, output off, nothing sent yet: the line is silent")

        engine.runDiagnostic(.init(1, 0, 0), duration: 5)
        engine.stepForTesting()
        let red = OpenDMX.frame([255, 0, 0]), black = OpenDMX.frame([])
        XCTAssertTrue(port.wait { frames, _ in frames.filter { $0 == red }.count >= 3 }, "one engine frame, repeated")

        engine.setArmed(false)
        engine.sync {}  // the three black frames are queued; the engine stops calling sendDMX here
        XCTAssertTrue(
            port.wait { frames, _ in frames.count >= 5 && frames.suffix(5).allSatisfy { $0 == black } },
            "the black frame keeps going out while output is off")
        let firstBlack = try XCTUnwrap(port.frames.firstIndex(of: black))
        XCTAssertTrue(port.wait { frames, _ in frames.count >= firstBlack + 10 })

        engine.shutdown()
        let all = port.frames
        XCTAssertTrue(all[firstBlack...].allSatisfy { $0 == black }, "nothing but black after disarm")
        XCTAssertFalse(port.isOpen)
        pauseForStrayFrames()
        XCTAssertEqual(port.frames.count, all.count, "shutdown stops the repeat")
    }

    // MARK: POSIX port (pseudo-terminals and pipes stand in for the cable)

    private func pseudoTerminal() throws -> (master: Int32, slave: Int32, path: String) {
        var master: Int32 = -1, slave: Int32 = -1
        var name = [CChar](repeating: 0, count: 128)
        guard openpty(&master, &slave, &name, nil, nil) == 0 else { throw XCTSkip("openpty unavailable") }
        return (master, slave, String(cString: name))
    }

    private func read(_ count: Int, from descriptor: Int32, within seconds: TimeInterval = 2) -> [UInt8] {
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        var received: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 1024)
        let deadline = Date().addingTimeInterval(seconds)
        while received.count < count, Date() < deadline {
            let n = Darwin.read(descriptor, &buffer, buffer.count)
            if n > 0 { received += buffer[0..<n] } else { usleep(500) }
        }
        return received
    }

    func testLineSettingsAreRawEightDataBitsNoParityTwoStopBits() throws {
        let pty = try pseudoTerminal()
        defer { Darwin.close(pty.master); Darwin.close(pty.slave) }
        try POSIXOpenDMXPort.applyLineSettings(pty.slave)
        var t = termios()
        XCTAssertEqual(tcgetattr(pty.slave, &t), 0)
        XCTAssertEqual(t.c_cflag & tcflag_t(CSIZE), tcflag_t(CS8), "8 data bits")
        XCTAssertNotEqual(t.c_cflag & tcflag_t(CSTOPB), 0, "two stop bits")
        XCTAssertEqual(t.c_cflag & tcflag_t(PARENB), 0, "no parity")
        XCTAssertEqual(t.c_cflag & tcflag_t(CRTSCTS), 0, "no hardware flow control")
        XCTAssertNotEqual(t.c_cflag & tcflag_t(CLOCAL), 0)
        XCTAssertEqual(t.c_iflag & tcflag_t(IXON | IXOFF), 0, "no software flow control")
        XCTAssertEqual(t.c_oflag & tcflag_t(OPOST), 0, "bytes go out untouched")
        XCTAssertEqual(t.c_lflag & tcflag_t(ICANON | ECHO), 0)
    }

    /// The real break, mark-after-break and bounded write path: the frame arrives byte-exact.
    func testPOSIXPortSendsWholeFramesAndLeavesTheLineTimeToEmptyBetweenThem() throws {
        let pty = try pseudoTerminal()
        defer { Darwin.close(pty.master) }
        try POSIXOpenDMXPort.applyLineSettings(pty.slave)
        let port = POSIXOpenDMXPort(adopting: pty.slave)
        defer { port.close() }
        XCTAssertTrue(port.isOpen)
        // Bytes a terminal would translate or swallow (CR, LF, XON, XOFF, EOF, DEL) must pass.
        let first = OpenDMX.frame([0x0A, 0x0D, 0x11, 0x13, 0x04, 0x7F, 0xFF])
        let second = OpenDMX.frame([UInt8](repeating: 0xAA, count: 512))
        try port.send(frame: first)
        let firstDone = DispatchTime.now().uptimeNanoseconds
        XCTAssertEqual(read(513, from: pty.master), first)
        try port.send(frame: second)
        let secondDone = DispatchTime.now().uptimeNanoseconds
        XCTAssertEqual(read(513, from: pty.master), second)
        let gap = Double(secondDone - firstDone) / 1e9
        XCTAssertGreaterThanOrEqual(
            gap, Double(OpenDMX.wireMicroseconds(bytes: 513)) / 1e6,
            "the next break must not cut into a frame that is still leaving the cable")
    }

    /// A cable that stops taking data (here: nobody reads the pseudo-terminal) fails within the
    /// frame budget instead of hanging the writer queue.
    func testStalledCableFailsWithinTheFrameBudget() throws {
        let pty = try pseudoTerminal()
        defer { Darwin.close(pty.master) }
        try POSIXOpenDMXPort.applyLineSettings(pty.slave)
        let port = POSIXOpenDMXPort(adopting: pty.slave, frameTimeout: 0.05)
        try port.send(frame: OpenDMX.frame([1]))
        let started = Date()
        XCTAssertThrowsError(try port.send(frame: OpenDMX.frame([2]))) { error in
            XCTAssertEqual((error as? SocketError)?.code, ETIMEDOUT)
        }
        let waited = Date().timeIntervalSince(started)
        XCTAssertGreaterThanOrEqual(waited, 0.04, "it did wait for the first frame to leave")
        XCTAssertLessThan(waited, 1, "but not for long")
        let closing = Date()
        port.close()
        XCTAssertLessThan(Date().timeIntervalSince(closing), 0.04, "a failed line is closed at once")
        XCTAssertFalse(port.isOpen)
        XCTAssertThrowsError(try port.send(frame: OpenDMX.frame([3])), "closed")
    }

    /// Closing gives the last frame (the blackout frame) the time it needs on the wire: a
    /// non-blocking descriptor would otherwise drop it.
    func testCloseWaitsForTheLastFrameToLeaveButNeverLongerThanTheBudget() throws {
        let pty = try pseudoTerminal()
        defer { Darwin.close(pty.master) }
        try POSIXOpenDMXPort.applyLineSettings(pty.slave)
        // A generous budget: on a busy test machine the reader below may start late.
        let port = POSIXOpenDMXPort(adopting: pty.slave, frameTimeout: 1)
        let black = OpenDMX.frame([])
        try port.send(frame: black)
        let master = pty.master
        let received = expectation(description: "the frame was read before the port closed")
        DispatchQueue.global().async { [self] in
            if read(513, from: master) == black { received.fulfill() }
        }
        let started = Date()
        port.close()
        let waited = Date().timeIntervalSince(started)
        wait(for: [received], timeout: 2)
        XCTAssertGreaterThanOrEqual(waited, 0.015, "close waited for the frame's time on the wire")
        XCTAssertFalse(port.isOpen)

        // Nobody reads this one: close gives up after the budget.
        let stuck = try pseudoTerminal()
        defer { Darwin.close(stuck.master) }
        let stalled = POSIXOpenDMXPort(adopting: stuck.slave, frameTimeout: 0.05)
        try stalled.send(frame: black)
        let stalledStart = Date()
        stalled.close()
        XCTAssertLessThan(Date().timeIntervalSince(stalledStart), 1)
        XCTAssertFalse(stalled.isOpen)
    }

    /// The writer's keep-alive through the real port, at the real interval: every frame arrives
    /// whole, and the repeats are spaced by the repeat interval, never closer.
    func testKeepAliveThroughThePOSIXPortRepeatsWholeFramesAtTheRepeatInterval() throws {
        let pty = try pseudoTerminal()
        defer { Darwin.close(pty.master) }
        try POSIXOpenDMXPort.applyLineSettings(pty.slave)
        let writer = OpenDMXFrameWriter(port: POSIXOpenDMXPort(adopting: pty.slave))
        let frame = OpenDMX.frame([9, 8, 7])
        let started = DispatchTime.now().uptimeNanoseconds
        writer.submit([9, 8, 7])
        let received = read(5 * 513, from: pty.master, within: 10)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e9
        writer.close()
        XCTAssertEqual(received.count, 5 * 513)
        for index in 0..<(received.count / 513) {
            XCTAssertEqual(Array(received[(index * 513)..<((index + 1) * 513)]), frame, "frame \(index)")
        }
        // Five frames are four repeat intervals (less the timer's 1 ms leeway each).
        XCTAssertGreaterThanOrEqual(elapsed, 4 * (OpenDMX.repeatInterval - 0.002), "no more than about 26 frames a second")
        XCTAssertNil(writer.takeFailure())
    }

    /// A device that can't send a break (a pipe is not a serial line) is an error, not silence.
    func testDeviceWithoutBreakSupportIsReported() throws {
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(pipe(&fds), 0)
        defer { Darwin.close(fds[0]) }
        let port = POSIXOpenDMXPort(adopting: fds[1])
        defer { port.close() }
        XCTAssertThrowsError(try port.send(frame: OpenDMX.frame([1]))) { error in
            XCTAssertEqual((error as? SocketError)?.code, ENOTTY)
        }
        var buffer = [UInt8](repeating: 0, count: 16)
        _ = fcntl(fds[0], F_SETFL, fcntl(fds[0], F_GETFL) | O_NONBLOCK)
        XCTAssertLessThanOrEqual(Darwin.read(fds[0], &buffer, buffer.count), 0, "no slot data without a break before it")
    }

    /// DMX is 250000 baud and nothing else: a device that can't be set to it is refused when it
    /// is opened (a pseudo-terminal has no baud rate generator), and so is a missing device.
    func testOpenRefusesDevicesThatCannotRunAt250000Baud() throws {
        let pty = try pseudoTerminal()
        defer { Darwin.close(pty.master); Darwin.close(pty.slave) }
        let port = POSIXOpenDMXPort()
        XCTAssertThrowsError(try port.open(path: pty.path))
        XCTAssertFalse(port.isOpen)
        XCTAssertThrowsError(try port.open(path: "/dev/cu.usbserial-does-not-exist")) { error in
            XCTAssertEqual((error as? SocketError)?.code, ENOENT)
        }
        XCTAssertFalse(port.isOpen)
        XCTAssertThrowsError(try port.send(frame: OpenDMX.frame([1]))) { error in
            XCTAssertEqual((error as? SocketError)?.code, EBADF)
        }
    }
}
