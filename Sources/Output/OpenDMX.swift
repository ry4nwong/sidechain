import Darwin
import Foundation

/// "Open DMX" USB cables (DSD TECH SH-RS09B and other FTDI FT232R cables wired straight to an
/// RS-485 driver; the name comes from the first of the kind, the ENTTEC Open DMX USB). They have
/// no processor: the computer makes the DMX512 signal itself, as plain serial at 250000 baud, 8 data bits, no parity, 2 stop bits. Every
/// frame is a break (line held low), a mark-after-break (line high), the start code 0x00 and up
/// to 512 slots. Fixtures expect the frame again and again: the engine sends one 30 times a
/// second while output is on, and from then on the driver repeats the last one for as long as
/// the port is open. Nothing leaves the cable before the engine's first frame.
///
/// Written from the DMX512 standard (ANSI E1.11).
public enum OpenDMX {
    public static let startCode: UInt8 = 0x00
    public static let slotCount = 512
    public static let baudRate = 250_000

    // MARK: Timing (all in microseconds unless named otherwise)

    /// One slot on the wire: 1 start bit, 8 data bits and 2 stop bits of 4 µs each.
    public static let slotMicroseconds = 44
    /// How long the line is held low before a frame. The standard asks transmitters for at least
    /// 92 µs and receivers to accept 88 µs; twice that leaves room for sloppy receivers. The real
    /// break is longer, because setting and clearing it are two USB requests to the cable (about
    /// a millisecond each). Long breaks are fine: the standard allows up to a second.
    public static let breakMicroseconds = 176
    /// How long the line is high between the break and the start code. The standard's minimum is
    /// 12 µs for transmitters (receivers accept 8 µs). In practice USB adds to this as well.
    public static let markAfterBreakMicroseconds = 12
    /// Extra idle time after the last slot of a frame should have left the cable, before the next
    /// break. It covers what the computer can't see: the USB transfer to the cable and the bytes
    /// still in the FTDI chip's buffer. Too short and the next break cuts off the end of a frame.
    public static let lineGuardMicroseconds = 3_000
    /// How often the output queue is checked while waiting for it to empty.
    static let queuePollMicroseconds = 250
    /// Longest time one frame may take, waits included. A healthy frame needs about 26 ms (see
    /// `wireMicroseconds`), so a cable that needs more than this is stalled or unplugged: the
    /// frame fails, the port closes and the engine reopens it later. This also bounds how long
    /// blackout or shutdown can wait for the cable.
    public static let frameTimeout: TimeInterval = 0.1
    /// When no frame was sent for this long, the last one is sent again: about 26 frames a second
    /// while the engine is not sending (output turned off). It is longer than an engine frame
    /// (33 ms), so nothing is repeated while the engine sends, and longer than a frame needs on
    /// the wire. A cable has no memory: without this the DMX line goes silent the moment output
    /// is turned off, and a fixture without DMX may start its own programme. For a laser that is
    /// the wrong thing to happen when the lights are switched off.
    public static let repeatInterval: TimeInterval = 0.038

    /// Serial devices that may be an Open DMX cable (FTDI cables appear as /dev/cu.usbserial-*).
    public static func candidateDevices(in directory: String = "/dev") -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return names.filter { $0.hasPrefix("cu.usbserial-") }.sorted().map { "\(directory)/\($0)" }
    }

    /// Time `bytes` bytes take on the wire. A full frame (start code + 512 slots) is 22.6 ms, so
    /// a cable carries about 38 frames a second at most.
    public static func wireMicroseconds(bytes: Int) -> Int { max(0, bytes) * slotMicroseconds }

    /// The bytes after the break: start code 0 and exactly 512 slots. Shorter input is padded
    /// with zeros, longer input is truncated.
    public static func frame(_ slots: [UInt8]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 1 + slotCount)
        bytes[0] = startCode
        let n = min(slots.count, slotCount)
        if n > 0 { bytes.replaceSubrange(1...n, with: slots[0..<n]) }
        return bytes
    }

    /// `ioctl` request numbers. C defines them with function-like macros (`_IO`, `_IOR`, `_IOW`
    /// in <sys/ioccom.h>), which Swift does not import, so they are computed here the same way.
    /// `OpenDMXTests` pins each value against the one the system headers give.
    enum Ioctl {
        private static let void: UInt = 0x2000_0000  // IOC_VOID: no parameter
        private static let out: UInt = 0x4000_0000  // IOC_OUT: the kernel writes the parameter
        private static let `in`: UInt = 0x8000_0000  // IOC_IN: the kernel reads the parameter
        private static let lengthMask: UInt = 0x1FFF  // IOCPARM_MASK

        /// `_IOC(direction, group, number, length)`.
        static func request(_ direction: UInt, _ group: Unicode.Scalar, _ number: UInt, length: Int) -> UInt {
            let size = (UInt(length) & lengthMask) << 16
            let family = UInt(group.value) << 8
            return direction | size | family | number
        }

        /// `IOSSIOSPEED` from <IOKit/serial/ioss.h>, `_IOW('T', 2, speed_t)`: any baud rate, not
        /// only the ones termios knows. 250000 is not one of those.
        static let setSpeed = request(`in`, "T", 2, length: MemoryLayout<speed_t>.size)
        /// `TIOCSBRK`, `_IO('t', 123)`: hold the line low.
        static let setBreak = request(void, "t", 123, length: 0)
        /// `TIOCCBRK`, `_IO('t', 122)`: release the line.
        static let clearBreak = request(void, "t", 122, length: 0)
        /// `TIOCOUTQ`, `_IOR('t', 115, int)`: bytes written but not yet handed to the device.
        static let outputQueue = request(out, "t", 115, length: MemoryLayout<Int32>.size)
        /// `TIOCMBIC`, `_IOW('t', 107, int)`: clear modem control lines.
        static let clearModemBits = request(`in`, "t", 107, length: MemoryLayout<Int32>.size)
    }
}

/// A failed call on the cable's serial port with its errno, described for the user.
public struct SerialPortError: Error, LocalizedError, Equatable {
    public var operation: String
    public var code: Int32

    public var errorDescription: String? {
        let reason = String(cString: strerror(code))
        return String(
            localized: "DMX cable error (\(String(describing: operation))): \(String(describing: reason)) (\(String(describing: code)))")
    }
}

/// One Open DMX cable, abstracted so the driver can be tested without hardware.
public protocol OpenDMXPort: AnyObject {
    var isOpen: Bool { get }
    /// Opens and configures the device. Must not put anything on the DMX line.
    func open(path: String) throws
    /// Sends one frame as made by `OpenDMX.frame`: break, mark-after-break, then these bytes.
    /// May wait for the previous frame to leave the cable, but never longer than its budget.
    func send(frame: [UInt8]) throws
    func close()
}

/// POSIX termios port for an Open DMX cable through macOS's built-in FTDI serial driver
/// (`/dev/cu.usbserial-*`): raw 8N2, no flow control, 250000 baud through `IOSSIOSPEED`.
///
/// Per frame: wait until the previous frame has left the cable, `TIOCSBRK`, sleep, `TIOCCBRK`,
/// sleep, then write the bytes. The sleeps guarantee the minimum break and mark-after-break; how
/// much longer they really are depends on the FTDI driver and USB, which this code can't measure.
///
/// Nothing here waits without a limit. The descriptor stays non-blocking, the write is bounded
/// with poll(2), and the wait for the previous frame checks the output queue (`TIOCOUTQ`) and
/// the clock instead of calling `tcdrain`, which can block for as long as the device stalls. A
/// frame that can't be sent within `frameTimeout` fails with `ETIMEDOUT`. `send` sleeps, so it
/// belongs on a writer queue, never on the engine's: `OpenDMXDriver` takes care of that.
///
/// `@unchecked Sendable`: not thread-safe by itself. Its owner serialises every call; in Sidechain that
/// is `OpenDMXFrameWriter`, which only touches the port on its writer queue.
public final class POSIXOpenDMXPort: OpenDMXPort, @unchecked Sendable {
    private var fd: Int32 = -1
    /// Uptime in nanoseconds until which the last frame is still leaving the cable.
    private var lineBusyUntil: UInt64 = 0
    /// A `send` failed: the line is stalled or gone, so `close` does not wait for it again.
    private var failed = false
    /// Longest time one frame may take, see `OpenDMX.frameTimeout`.
    public let frameTimeout: TimeInterval

    public init(frameTimeout: TimeInterval = OpenDMX.frameTimeout) { self.frameTimeout = frameTimeout }

    /// Adopts an already open descriptor without configuring it (tests use a pseudo-terminal or
    /// a pipe). It is switched to non-blocking.
    init(adopting descriptor: Int32, frameTimeout: TimeInterval = OpenDMX.frameTimeout) {
        self.frameTimeout = frameTimeout
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        fd = descriptor
    }

    deinit { close() }

    public var isOpen: Bool { fd >= 0 }

    public func open(path: String) throws {
        close()
        let f = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard f >= 0 else { throw SerialPortError(operation: "open \(path)", code: errno) }
        do {
            try Self.applyLineSettings(f)
            try Self.setBaudRate(f)
        } catch {
            Darwin.close(f)
            throw error
        }
        // On ENTTEC's Open DMX USB the RS-485 driver transmits while RTS is cleared, and opening
        // a serial port raises RTS. Every Open DMX program clears it; cables that switch
        // direction by themselves ignore it, so a failure here is not an error.
        var rts = Int32(TIOCM_RTS)
        _ = ioctl(f, OpenDMX.Ioctl.clearModemBits, &rts)
        _ = tcflush(f, TCIOFLUSH)  // drop anything left over; sends nothing
        fd = f  // stays O_NONBLOCK: every wait in `send` is bounded
        lineBusyUntil = 0
        failed = false
    }

    /// Raw mode, 8 data bits, no parity, two stop bits, no flow control, modem lines ignored.
    static func applyLineSettings(_ descriptor: Int32) throws {
        var t = termios()
        guard tcgetattr(descriptor, &t) == 0 else { throw SerialPortError(operation: "tcgetattr", code: errno) }
        cfmakeraw(&t)
        t.c_cflag &= ~tcflag_t(CSIZE | PARENB | CRTSCTS)
        t.c_cflag |= tcflag_t(CS8 | CSTOPB | CLOCAL | CREAD)
        t.c_iflag &= ~tcflag_t(IXON | IXOFF | IXANY)
        // A standard rate for termios; `setBaudRate` replaces it with the real one afterwards
        // (tcsetattr would reset a rate set before it).
        cfsetspeed(&t, speed_t(B230400))
        guard tcsetattr(descriptor, TCSANOW, &t) == 0 else { throw SerialPortError(operation: "tcsetattr", code: errno) }
    }

    /// 250000 baud. A device that refuses is useless for DMX, so this is an error.
    static func setBaudRate(_ descriptor: Int32) throws {
        var speed = speed_t(OpenDMX.baudRate)
        guard ioctl(descriptor, OpenDMX.Ioctl.setSpeed, &speed) == 0 else {
            throw SerialPortError(operation: "set \(OpenDMX.baudRate) baud", code: errno)
        }
    }

    public func send(frame: [UInt8]) throws {
        guard fd >= 0 else { throw SerialPortError(operation: "write", code: EBADF) }
        let deadline = Self.uptime() + Self.nanoseconds(frameTimeout)
        do {
            try waitForIdleLine(until: deadline)
            guard ioctl(fd, OpenDMX.Ioctl.setBreak) == 0 else { throw SerialPortError(operation: "break", code: errno) }
            Self.sleep(microseconds: OpenDMX.breakMicroseconds)
            guard ioctl(fd, OpenDMX.Ioctl.clearBreak) == 0 else { throw SerialPortError(operation: "break", code: errno) }
            Self.sleep(microseconds: OpenDMX.markAfterBreakMicroseconds)
            try write(frame, until: deadline)
        } catch {
            failed = true
            throw error
        }
        lineBusyUntil = Self.uptime() + Self.busyNanoseconds(bytes: frame.count)
    }

    /// Closes the device. A non-blocking descriptor drops unsent bytes when it closes, so the
    /// last frame (the blackout frame) first gets the time it needs to leave, within one
    /// `frameTimeout`. After a failed `send` there is nothing to wait for.
    public func close() {
        guard fd >= 0 else { return }
        if !failed { try? waitForIdleLine(until: Self.uptime() + Self.nanoseconds(frameTimeout)) }
        Darwin.close(fd)
        fd = -1
    }

    /// Returns once the previous frame has left the cable, or throws `ETIMEDOUT` at `deadline`.
    ///
    /// Two things are waited for: the bytes the serial layer has not handed to the device yet
    /// (`TIOCOUTQ`; drivers that can't answer are skipped), then the time those bytes need on the
    /// wire plus `lineGuardMicroseconds`. A break set earlier would cut the frame short.
    private func waitForIdleLine(until deadline: UInt64) throws {
        var mostQueued: Int32 = 0
        while true {
            var queued: Int32 = 0
            guard ioctl(fd, OpenDMX.Ioctl.outputQueue, &queued) == 0, queued > 0 else { break }
            mostQueued = max(mostQueued, queued)
            guard Self.uptime() < deadline else { throw SerialPortError(operation: "write", code: ETIMEDOUT) }
            Self.sleep(microseconds: OpenDMX.queuePollMicroseconds)
        }
        if mostQueued > 0 {
            // Those bytes only started to leave now, later than `send` assumed.
            let emptied = Self.uptime() + Self.busyNanoseconds(bytes: Int(mostQueued))
            lineBusyUntil = max(lineBusyUntil, emptied)
        }
        guard lineBusyUntil > Self.uptime() else { return }
        guard lineBusyUntil <= deadline else { throw SerialPortError(operation: "write", code: ETIMEDOUT) }
        Self.sleep(until: lineBusyUntil)
    }

    private func write(_ bytes: [UInt8], until deadline: UInt64) throws {
        var offset = 0
        while offset < bytes.count {
            let n = bytes[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n >= 0 {
                offset += n
                continue
            }
            let e = errno
            if e == EINTR { continue }
            guard e == EAGAIN || e == EWOULDBLOCK else { throw SerialPortError(operation: "write", code: e) }
            let now = Self.uptime()
            guard now < deadline else { throw SerialPortError(operation: "write", code: ETIMEDOUT) }
            let milliseconds = Int32(min(1_000, (deadline - now + 999_999) / 1_000_000))
            var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let ready = Darwin.poll(&p, 1, max(1, milliseconds))
            if ready < 0, errno != EINTR { throw SerialPortError(operation: "write", code: errno) }
            if ready == 0 { throw SerialPortError(operation: "write", code: ETIMEDOUT) }
        }
    }

    // MARK: Clock

    private static func uptime() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

    private static func nanoseconds(_ seconds: TimeInterval) -> UInt64 { UInt64(max(0, seconds) * 1e9) }

    /// Time `bytes` bytes keep the line busy: their time on the wire plus the guard.
    private static func busyNanoseconds(bytes: Int) -> UInt64 {
        let microseconds = OpenDMX.wireMicroseconds(bytes: bytes) + OpenDMX.lineGuardMicroseconds
        return UInt64(microseconds) * 1_000
    }

    private static func sleep(microseconds: Int) {
        sleep(until: uptime() + UInt64(max(0, microseconds)) * 1_000)
    }

    /// Sleeps at least until `time`: `usleep` may return early on a signal, and a break that is
    /// too short is the one timing error DMX does not forgive.
    private static func sleep(until time: UInt64) {
        while true {
            let now = uptime()
            guard now < time else { return }
            let microseconds = (time - now + 999) / 1_000
            usleep(useconds_t(min(microseconds, 500_000)))
        }
    }
}

/// Sends Open DMX frames through a port on its own serial queue, newest frame only, and keeps
/// the line alive by repeating the last one.
///
/// `submit` stores the slots in a `LatestMailbox` and returns at once: a frame not yet sent is
/// replaced by the next one. A full frame takes about 23 ms on the wire and the engine makes one
/// every 33 ms, so the cable keeps up when all is well; when it doesn't, frames are skipped
/// instead of piling up, and the engine never waits.
///
/// Keep-alive: every frame sent re-arms one one-shot timer for `repeatInterval` after the moment
/// that send began. If nothing else was sent by then, the timer sends the newest frame again
/// (and so re-arms itself). There is only ever that one timer and one mailbox drain waiting on
/// the queue, however slow the cable is. Nothing is repeated before the first `submit`, after
/// `close`, or after a send error; `open` starts silent.
///
/// The port is only touched on `queue`. A send error closes the port and is kept, under `lock`,
/// until the driver collects it with `takeFailure()`.
///
/// `@unchecked Sendable`: `port` and `lastFrame` are only used on `queue` (every method reaches
/// them through `queue.sync`, a drain scheduled on `queue`, or the timer, whose handler runs on
/// `queue`), `failure` and `stopping` only under `lock`, and `mailbox` is itself thread-safe.
/// The other stored properties are immutable; `timer` is only rescheduled on `queue`.
final class OpenDMXFrameWriter: @unchecked Sendable {
    private let port: OpenDMXPort
    private let queue = DispatchQueue(label: "sidechain.opendmx.writer", qos: .userInteractive)
    private let mailbox = LatestMailbox<[UInt8]>()
    private let lock = NSLock()
    private var failure: String?
    /// True from the moment `close` is called until the next `open`: a repeat that is already
    /// due then does nothing, so `close` never waits for an extra frame.
    private var stopping = false
    /// nil = never repeat.
    private let repeatInterval: TimeInterval?
    private let timer: DispatchSourceTimer
    /// The frame to repeat: the last one sent. nil before the first frame, after `close` and
    /// after an error.
    private var lastFrame: [UInt8]?

    init(port: OpenDMXPort, repeatInterval: TimeInterval? = OpenDMX.repeatInterval) {
        self.port = port
        self.repeatInterval = repeatInterval.flatMap { $0 > 0 ? $0 : nil }
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .distantFuture)
        timer.setEventHandler { [weak self] in self?.repeatLastFrame() }
        timer.resume()
    }

    deinit { timer.cancel() }

    func open(path: String) throws {
        try queue.sync {
            _ = mailbox.take()
            stopRepeating()
            lock.lock()
            failure = nil
            stopping = false
            lock.unlock()
            try port.open(path: path)
        }
    }

    /// Queues the slots of one universe; never waits for the cable.
    func submit(_ slots: [UInt8]) {
        mailbox.post(slots, on: queue) { [self] in send(OpenDMX.frame($0)) }
    }

    /// The first send error since the last call, if any.
    func takeFailure() -> String? {
        lock.lock(); defer { lock.unlock() }
        let f = failure
        failure = nil
        return f
    }

    /// Sends the frame still queued (the blackout frame when output was just disarmed), stops
    /// the repeat, then closes the port. Waits at most for the frame being sent, that last one,
    /// and the port's own close, each bounded by the port's frame budget.
    func close() {
        lock.lock(); stopping = true; lock.unlock()
        queue.sync {
            if let last = mailbox.take() { send(OpenDMX.frame(last)) }
            stopRepeating()
            port.close()
        }
    }

    /// Returns once every frame submitted so far has been sent or dropped.
    func waitUntilIdle() { queue.sync {} }

    /// Whether a frame is being kept alive (tests). Waits for the writer queue.
    var isRepeating: Bool { queue.sync { lastFrame != nil && repeatInterval != nil } }

    /// Whether `close` has been called since the last `open`. Never waits.
    var isStopping: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopping
    }

    /// Queues the repeat as if its timer had fired just now (tests): it runs behind whatever
    /// the writer is doing, which is how a repeat comes due during a slow send.
    func fireRepeatTimerForTesting() { queue.async { [self] in repeatLastFrame() } }

    /// On `queue` only.
    private func send(_ frame: [UInt8]) {
        guard port.isOpen else { return }
        let began = DispatchTime.now()
        do {
            try port.send(frame: frame)
            lastFrame = frame
            if let repeatInterval { timer.schedule(deadline: began + repeatInterval, leeway: .milliseconds(1)) }
        } catch {
            lock.lock()
            if failure == nil { failure = error.localizedDescription }
            lock.unlock()
            stopRepeating()
            port.close()  // unplugged or stalled: later frames are dropped until the driver reopens
        }
    }

    /// Timer handler, on `queue` only. A frame the engine has just submitted goes out instead of
    /// the old one, so a repeat never delays new data.
    private func repeatLastFrame() {
        guard !isStopping, port.isOpen else { return }
        if let newer = mailbox.take() {
            send(OpenDMX.frame(newer))
        } else if let lastFrame {
            send(lastFrame)
        }
    }

    /// On `queue` only.
    private func stopRepeating() {
        lastFrame = nil
        timer.schedule(deadline: .distantFuture)
    }
}

/// Output through an Open DMX cable on one serial device: one DMX universe, the configured
/// patch universe (default: the lowest one in the patch).
///
/// Use from the engine's serial queue. Frames are sent by an `OpenDMXFrameWriter` on its own
/// queue, so `sendDMX` returns immediately; a send error shows up as `sendError` on the next
/// `sendDMX`, which then closes the driver so the engine reopens it later. `close()` sends the
/// last queued frame first, so the black frames sent on disarm reach the cable.
///
/// Opening sends nothing. From the first `sendDMX` on, the writer repeats the last frame (see
/// `OpenDMX.repeatInterval`) until the driver is closed, so the black frame sent on disarm keeps
/// reaching the fixtures while output is off. The line is silent before the first frame, after
/// `close` (quit, sleep, another device chosen) and after a reopen, until the engine
/// sends again; each fixture then does what it is set to do without DMX.
public final class OpenDMXDriver: OutputDriver {
    /// Device and universe for the Open DMX driver.
    public struct Configuration: Codable, Equatable, Sendable {
        /// nil = first /dev/cu.usbserial-* device found.
        public var devicePath: String?
        /// Patch universe sent to the cable; nil = lowest in the patch.
        public var universe: Int?
        public init() {}

        enum CodingKeys: String, CodingKey { case devicePath, universe }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            devicePath = (try? c.decodeIfPresent(String.self, forKey: .devicePath)) ?? nil
            universe = (try? c.decodeIfPresent(Int.self, forKey: .universe)) ?? nil
        }
    }

    public static let driverID = "opendmx"
    public var driverID: String { Self.driverID }

    public var configuration: Configuration
    private let writer: OpenDMXFrameWriter
    private let devices: () -> [String]
    public private(set) var openPath: String?
    public private(set) var openError: String?
    public private(set) var sendError: String?
    public private(set) var availableDevices: [String] = []
    private var lastScan: TimeInterval = -.infinity

    /// `repeatInterval`: how long after the last frame it is sent again; nil never repeats.
    public init(
        port: OpenDMXPort = POSIXOpenDMXPort(), devices: @escaping () -> [String] = { OpenDMX.candidateDevices() },
        configuration: Configuration = Configuration(), repeatInterval: TimeInterval? = OpenDMX.repeatInterval
    ) {
        self.writer = OpenDMXFrameWriter(port: port, repeatInterval: repeatInterval)
        self.devices = devices
        self.configuration = configuration
    }

    public var isOpen: Bool { openPath != nil }

    public func open() {
        availableDevices = devices()
        guard let path = configuration.devicePath ?? availableDevices.first else {
            openError = String(localized: "No USB DMX cable found (/dev/cu.usbserial-*). Connect it and try again.")
            return
        }
        do {
            try writer.open(path: path)
            openPath = path
            openError = nil
        } catch {
            openPath = nil
            openError = error.localizedDescription
        }
    }

    public func close() {
        writer.close()
        if let failure = writer.takeFailure() { sendError = failure }
        openPath = nil
    }

    /// Called by the engine every frame, output on or off. While output is off nobody calls
    /// `sendDMX`, so this is where a repeat that failed (cable unplugged) is noticed: the driver
    /// closes and the engine reopens it on its retry interval.
    public func pollIfDue(now: TimeInterval) {
        if isOpen, let failure = writer.takeFailure() {
            sendError = failure
            close()
        }
        guard now - lastScan >= 2 else { return }
        lastScan = now
        availableDevices = devices()
    }

    public func forcePoll(now: TimeInterval) {
        lastScan = -.infinity
        pollIfDue(now: now)
    }

    public func target(patchUniverses: [PortAddress]) -> OutputTarget? {
        guard let path = openPath else { return nil }
        let chosen = configuration.universe.flatMap(PortAddress.init) ?? patchUniverses.min()
        guard let chosen else { return nil }
        return OutputTarget(name: "Open DMX", endpoint: path, universes: [chosen])
    }

    /// Queues the frame for the writer and returns at once. Returns false (and closes) when the
    /// writer reported an error since the last call: the cable was unplugged or stalled.
    @discardableResult
    public func sendDMX(_ frames: [PortAddress: [UInt8]], to target: OutputTarget) -> Bool {
        if let failure = writer.takeFailure() {
            sendError = failure
            close()  // the engine reopens it on its retry interval
            return false
        }
        guard isOpen else { return false }
        guard let universe = target.universes.first, let data = frames[universe] else { return true }
        writer.submit(data)
        sendError = nil
        return true
    }

    /// Returns once every frame sent so far has reached the port (tests).
    func waitForPendingWrites() { writer.waitUntilIdle() }
    /// Whether the writer is keeping a frame alive (tests).
    var isRepeatingLastFrame: Bool { writer.isRepeating }
    /// Whether `close` has reached the writer (tests; safe from any thread).
    var isWriterStopping: Bool { writer.isStopping }
    /// Makes the repeat come due now, behind the frame being sent (tests).
    func fireRepeatTimerForTesting() { writer.fireRepeatTimerForTesting() }

    public func diagnosis() -> [String] {
        var out: [String] = []
        if let openError { out.append(openError) }
        if let sendError {
            out.append(String(localized: "The cable didn't take the last frame: \(String(describing: sendError))"))
        }
        if availableDevices.isEmpty {
            out.append(
                String(
                    localized:
                        "No /dev/cu.usbserial-* device found. FTDI cables (such as the DSD TECH SH-RS09B) use the macOS serial driver."
                )
            )
        }
        out.append(
            String(
                localized:
                    "Open DMX cable: one universe only. The cable doesn't acknowledge what it receives, so Sidechain can't verify it."
            ))
        return out
    }
}
