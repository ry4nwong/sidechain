import CoreBluetooth
import Foundation
import SidechainOutput

/// The light mirrored over Bluetooth: an "ELK-BLEDOM" LED controller that shows the colour the
/// engine composed for one patched fixture (see `LightEngine.setMirror`).
///
/// This class lives on the main actor and never waits for Bluetooth: the radio work happens in
/// `BluetoothLightLink`, on that link's own serial queue. Nothing here touches Bluetooth until
/// `configure` is called with `enabled: true`.
@MainActor
final class BluetoothLightService: ObservableObject {
    enum Status: Equatable, Sendable {
        /// Not enabled.
        case off
        /// The Mac's Bluetooth is switched off.
        case bluetoothOff
        /// Permission denied in System Settings.
        case notAllowed
        case unsupported
        /// Enabled, no controller chosen yet.
        case noDevice
        /// Waiting for the chosen controller to appear.
        case searching(name: String?)
        case connected(name: String)
    }

    struct Device: Identifiable, Equatable, Sendable {
        let id: UUID
        var name: String
        /// Strongest signal heard, in dBm.
        var signal: Int
    }

    /// How long a test colour from Setup stays on the light.
    static let testDuration: TimeInterval = 2

    @Published private(set) var status: Status = .off
    /// Controllers heard by the last `find()`, strongest first.
    @Published private(set) var devices: [Device] = []
    @Published private(set) var isFinding = false
    /// The test colour that replaces the engine's colour now; nil when none does.
    @Published private(set) var testColor: RGB8?

    /// Immutable and thread-safe by itself, so `offer` can reach it from the engine queue.
    private nonisolated let link = BluetoothLightLink()
    /// Counts test colours, so the timer of an earlier one does not end a later one.
    private var testRun = 0

    init() {
        link.setEventHandler { [weak self] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handle(event) }
            }
        }
    }

    var isConnected: Bool {
        if case .connected = status { return true }
        return false
    }

    /// Bluetooth is on and allowed: `find()` can listen.
    var canFind: Bool {
        switch status {
        case .noDevice, .searching, .connected: return true
        case .off, .bluetoothOff, .notAllowed, .unsupported: return false
        }
    }

    /// Applies the saved settings. The Bluetooth stack (and with it the macOS permission prompt)
    /// is only started when `enabled` first becomes true.
    func configure(enabled: Bool, deviceID: UUID?, deviceName: String?) {
        if !enabled { setTestColor(nil) }
        link.configure(enabled: enabled, deviceID: deviceID, deviceName: deviceName)
    }

    /// Listens for controllers for a few seconds and fills `devices`.
    func find() { link.find() }

    /// The newest colour from the engine. Any thread, never blocks.
    nonisolated func offer(_ color: RGB8) { link.offer(color) }

    /// A test colour from Setup that replaces the engine's colour until nil is passed.
    func setTestColor(_ color: RGB8?) {
        guard color != testColor else { return }
        testRun += 1
        testColor = color
        link.setTestColor(color)
    }

    /// Shows `color` for `testDuration`, then returns to the engine's colour.
    func flashTestColor(_ color: RGB8) {
        setTestColor(color)
        testRun += 1
        let run = testRun
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.testDuration) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.testRun == run else { return }
                self.setTestColor(nil)
            }
        }
    }

    /// Quit: black, a short wait so it leaves the radio, then disconnect. Waits only when a
    /// controller is connected, and never longer than that short wait.
    func shutdown() {
        testRun += 1
        link.shutdown()
    }

    private func handle(_ event: BluetoothLightLink.Event) {
        switch event {
        case let .status(new): if new != status { status = new }
        case let .devices(list): if list != devices { devices = list }
        case let .finding(on): if on != isFinding { isFinding = on }
        }
    }
}

/// The CoreBluetooth side of `BluetoothLightService`: one central manager, at most one controller.
///
/// The controller is known by its CoreBluetooth identifier only, never by its name: names in this
/// family are not unique. It advertises no service, so every scan is unfiltered. Its write
/// characteristic takes writes without response only, so nothing is ever acknowledged: what is
/// written and when is decided by `BluetoothLightPolicy`.
///
/// `@unchecked Sendable`: `queue` owns every stored property declared after it. That is the queue the
/// central manager and the peripheral call their delegate on, and every other entry point hops onto
/// it first. The exceptions are safe from any thread: `mailbox` has its own lock, and `deliver` is
/// written once in `init`, before the object is shared, and only read afterwards.
private final class BluetoothLightLink: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    typealias Status = BluetoothLightService.Status
    typealias Device = BluetoothLightService.Device

    enum Event: Sendable {
        case status(Status)
        case devices([Device])
        case finding(Bool)
    }

    private enum Timing {
        /// The stack may say "not ready" for this long before a frame is written anyway.
        static let notReadyLimit: TimeInterval = 0.5
        /// How often the policy is asked again while connected (greeting, repeats of a steady colour).
        static let pump: TimeInterval = 0.1
        static let find: TimeInterval = 6
        /// While the controller is wanted and not connected, the link is looked at again this often.
        /// Also the pause before another try after a link that failed at once.
        static let keeper: TimeInterval = 5
        /// A connected controller that has not shown its write characteristic after this is dropped.
        static let discoveryLimit: TimeInterval = 10
        /// A link that lasted less than this is not reconnected at once, so a controller that
        /// refuses the link is not asked in a tight loop.
        static let shortLink: TimeInterval = 2
        /// Black needs this long to leave the radio before the link is dropped.
        static let blackSettle: TimeInterval = 0.15
    }

    private static let serviceUUID = CBUUID(string: ELKBLEDOM.serviceUUID)
    private static let writeUUID = CBUUID(string: ELKBLEDOM.writeUUID)
    /// Without this text in Info.plist macOS ends the process the moment a central manager is made
    /// (a bare `swift run` build has no Info.plist), so no central is made without it.
    private static let usageTextKey = "NSBluetoothAlwaysUsageDescription"

    /// Seconds on a clock that only moves forward (not the wall clock).
    private static func now() -> TimeInterval { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }

    private let mailbox = LatestMailbox<RGB8>()
    /// Takes the newest engine colour out of `mailbox` on `queue`. Made once, so `offer` allocates
    /// nothing per engine frame beyond the mailbox's own wake-up.
    private var deliver: @Sendable (RGB8) -> Void = { _ in }

    private let queue = DispatchQueue(label: "sidechain.bluetooth-light", qos: .userInitiated)

    // Everything below is owned by `queue`.

    private var emit: @Sendable (Event) -> Void = { _ in }
    /// Made the first time the light is enabled: making it is what asks for the permission.
    private var central: CBCentralManager?
    private var enabled = false
    private var isShutDown = false
    private var targetID: UUID?
    private var targetName: String?
    /// The chosen controller: connected, or with a standing connection request.
    private var peripheral: CBPeripheral?
    /// `FFF3` of the connected controller; nil until it is discovered on the current link.
    private var writer: CBCharacteristic?
    /// When the current link came up; nil while there is none.
    private var connectedAt: TimeInterval?
    private var policy = BluetoothLightPolicy()
    private var engineColor = RGB8.black
    private var testColor: RGB8?
    /// Since when the stack has refused writes without response; nil while it takes them.
    private var notReadySince: TimeInterval?
    private var lastWrite: TimeInterval?
    private var followUpPending = false
    private var pumpTimer: DispatchSourceTimer?
    private var keeperTimer: DispatchSourceTimer?
    /// The chosen controller is not known to the system yet: a scan is waiting for it.
    private var scanningForTarget = false
    private var finding = false
    private var findRun = 0
    private var found: [UUID: Device] = [:]
    /// Controllers heard by `find()`, kept so the chosen one is connected through the object that
    /// was discovered. Forgotten when Bluetooth goes down (the objects are void then).
    private var heard: [UUID: CBPeripheral] = [:]
    private var reported = Status.off

    override init() {
        super.init()
        deliver = { [weak self] color in self?.engineOffered(color) }
    }

    // MARK: Entry points (any thread)

    func setEventHandler(_ handler: @escaping @Sendable (Event) -> Void) {
        queue.async { self.emit = handler }
    }

    func configure(enabled: Bool, deviceID: UUID?, deviceName: String?) {
        queue.async { self.apply(enabled: enabled, id: deviceID, name: deviceName) }
    }

    func find() {
        queue.async { self.startFind() }
    }

    /// Called on the engine queue for every frame: keeps the newest colour and returns at once.
    func offer(_ color: RGB8) {
        mailbox.post(color, on: queue, deliver: deliver)
    }

    func setTestColor(_ color: RGB8?) {
        queue.async {
            guard color != self.testColor else { return }
            self.testColor = color
            self.policy.offer(color ?? self.engineColor)
            self.pump()
        }
    }

    /// Quit. Black is written past the policy, the caller's thread waits for it to leave the radio,
    /// then the link is dropped. Nothing reconnects afterwards.
    func shutdown() {
        let wroteBlack: Bool = queue.sync {
            isShutDown = true
            enabled = false
            finding = false
            scanningForTarget = false
            stopPumpTimer()
            stopKeeperTimer()
            let lit = writeBlack()
            if policy.isConnected { policy.disconnected() }
            return lit
        }
        if wroteBlack { Thread.sleep(forTimeInterval: Timing.blackSettle) }
        queue.sync {
            guard let central, central.state == .poweredOn else { return }
            if central.isScanning { central.stopScan() }
            if let peripheral { central.cancelPeripheralConnection(peripheral) }
            peripheral = nil
            writer = nil
        }
    }

    // MARK: Settings

    private func apply(enabled on: Bool, id: UUID?, name: String?) {
        guard !isShutDown else { return }
        targetName = name
        guard on != enabled || id != targetID else {
            publishStatus()
            return
        }
        // Another controller, or none: the one that was driven goes dark and is let go.
        releaseLink()
        enabled = on
        targetID = id
        if on {
            startCentral()
            connectIfNeeded()
        } else {
            engineColor = .black
            testColor = nil
            policy.offer(.black)
            endFind()
        }
        updateKeeper()
        publishStatus()
    }

    private func startCentral() {
        guard central == nil, Bundle.main.object(forInfoDictionaryKey: Self.usageTextKey) != nil else { return }
        central = CBCentralManager(delegate: self, queue: queue)
    }

    // MARK: Link

    /// Makes sure the chosen controller is connected or has a standing connection request. Safe to
    /// call at any time: it does nothing when there is nothing to do.
    private func connectIfNeeded() {
        guard enabled, !isShutDown, let central, central.state == .poweredOn, let id = targetID else { return }
        if peripheral == nil, let known = heard[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first {
            peripheral = known
            known.delegate = self
            scanningForTarget = false
            updateScan()
        }
        guard let peripheral else {
            // Not known to the system (never seen on this Mac, or forgotten): wait for it to advertise.
            if !scanningForTarget {
                scanningForTarget = true
                updateScan()
            }
            return
        }
        switch peripheral.state {
        case .connected:
            // Already ours (the link outlived a quick off and on): go on to its characteristic.
            if writer == nil, connectedAt == nil { linkUp(peripheral) }
        case .connecting:
            break
        default:
            // A standing request: it has no timeout and completes when the controller is in reach.
            central.connect(peripheral)
        }
    }

    private func isChosen(_ p: CBPeripheral) -> Bool { p.identifier == peripheral?.identifier }

    private func linkUp(_ p: CBPeripheral) {
        connectedAt = Self.now()
        // Everything is discovered and `FFF0` / `FFF3` picked out, as the probe that was tried on
        // the real controller does: a filtered discovery is one more thing a cheap controller may
        // not answer.
        p.discoverServices(nil)
    }

    /// The controller is ready: the policy greets it and sends the wanted colour.
    private func linkReady(_ characteristic: CBCharacteristic) {
        guard writer == nil else { return }
        writer = characteristic
        notReadySince = nil
        lastWrite = nil
        policy.connected()
        policy.offer(testColor ?? engineColor)
        startPumpTimer()
        updateKeeper()
        publishStatus()
        pump()
        // Power on, brightness and the colour are three frames: the second and third follow as soon
        // as the policy lets them, without waiting for the timer.
        for step in 1...2 {
            queue.asyncAfter(deadline: .now() + policy.minInterval * Double(step) + 0.002) { [weak self] in self?.pump() }
        }
    }

    /// Forgets the current link (not the chosen controller). Nothing is written until `linkReady`.
    private func linkDown() {
        writer = nil
        connectedAt = nil
        notReadySince = nil
        lastWrite = nil
        if policy.isConnected { policy.disconnected() }
        stopPumpTimer()
    }

    /// The link is of no use (no `FFF3`, or it never showed up): drop it and try again later.
    private func giveUpOnLink(_ p: CBPeripheral) {
        linkDown()
        if let central, central.state == .poweredOn { central.cancelPeripheralConnection(p) }
        restartKeeper()
        publishStatus()
    }

    /// Lets the chosen controller go, dark if it was lit. The radio gets a moment to send the black
    /// before the link is dropped.
    private func releaseLink() {
        scanningForTarget = false
        let wroteBlack = writeBlack()
        linkDown()
        let old = peripheral
        peripheral = nil
        updateScan()
        guard let old else { return }
        if wroteBlack {
            queue.asyncAfter(deadline: .now() + Timing.blackSettle) { [weak self] in self?.cancel(old) }
        } else {
            cancel(old)
        }
    }

    private func cancel(_ old: CBPeripheral) {
        // Chosen again in the meantime: the link is in use.
        guard let central, central.state == .poweredOn, !isChosen(old) else { return }
        central.cancelPeripheralConnection(old)
    }

    /// Black, written at once and past the policy. Returns whether a controller was there to take it.
    private func writeBlack() -> Bool {
        guard policy.isConnected, let peripheral, let writer, peripheral.state == .connected else { return false }
        peripheral.writeValue(Data(ELKBLEDOM.color(.black)), for: writer, type: .withoutResponse)
        return true
    }

    // MARK: Writing

    private func engineOffered(_ color: RGB8) {
        engineColor = color
        guard testColor == nil else { return }
        policy.offer(color)
        pump()
    }

    /// Asks the policy for the frame that is due and writes it.
    private func pump() {
        guard policy.isConnected, let peripheral, let writer, peripheral.state == .connected else { return }
        let now = Self.now()
        var ready = peripheral.canSendWriteWithoutResponse
        if ready {
            notReadySince = nil
        } else if let since = notReadySince {
            // The stack has said "not ready" for too long: it is written anyway (the flag is known
            // to stick). The newest colour is all that is ever sent, so nothing piles up.
            ready = now - since > Timing.notReadyLimit
        } else {
            notReadySince = now
        }
        if let frame = policy.next(now: now, ready: ready) {
            peripheral.writeValue(Data(frame), for: writer, type: .withoutResponse)
            lastWrite = now
        } else if ready, !followUpPending, let lastWrite, now - lastWrite < policy.minInterval {
            // Too soon after the last write. Look again when the spacing has passed, so a colour that
            // is the last for a while (black above all) does not wait for the timer.
            followUpPending = true
            queue.asyncAfter(deadline: .now() + (policy.minInterval - (now - lastWrite)) + 0.001) { [weak self] in
                self?.followUpPending = false
                self?.pump()
            }
        }
    }

    private func startPumpTimer() {
        guard pumpTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Timing.pump, repeating: Timing.pump, leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.pump() }
        timer.resume()
        pumpTimer = timer
    }

    private func stopPumpTimer() {
        pumpTimer?.cancel()
        pumpTimer = nil
    }

    // MARK: Keeper

    /// While the controller is wanted and not connected, the link is looked at again every few
    /// seconds: whatever went wrong, the next look puts the connection request back.
    private func updateKeeper() {
        let wanted = enabled && !isShutDown && targetID != nil && !policy.isConnected
        if wanted, keeperTimer == nil {
            restartKeeper()
        } else if !wanted {
            stopKeeperTimer()
        }
    }

    /// Starts the keeper's interval again from now.
    private func restartKeeper() {
        stopKeeperTimer()
        guard enabled, !isShutDown, targetID != nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Timing.keeper, repeating: Timing.keeper, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in self?.keep() }
        timer.resume()
        keeperTimer = timer
    }

    private func stopKeeperTimer() {
        keeperTimer?.cancel()
        keeperTimer = nil
    }

    private func keep() {
        guard !policy.isConnected else { return updateKeeper() }
        if let peripheral, peripheral.state == .connected, writer == nil, let connectedAt,
            Self.now() - connectedAt > Timing.discoveryLimit
        {
            return giveUpOnLink(peripheral)
        }
        connectIfNeeded()
        publishStatus()
    }

    // MARK: Scanning

    /// One scan serves both `find()` and the wait for a chosen controller the system does not know.
    private func updateScan() {
        guard let central, central.state == .poweredOn else { return }
        if finding || scanningForTarget {
            // No service filter: the controller advertises none. Repeats only while Setup lists signals.
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: finding])
        } else if central.isScanning {
            central.stopScan()
        }
    }

    private func startFind() {
        guard enabled, !isShutDown, !finding, let central, central.state == .poweredOn else { return }
        finding = true
        findRun += 1
        found.removeAll()
        emit(.devices([]))
        emit(.finding(true))
        // A connected controller does not advertise: it is asked for its signal, so it is listed too.
        if policy.isConnected, let peripheral { peripheral.readRSSI() }
        updateScan()
        let run = findRun
        queue.asyncAfter(deadline: .now() + Timing.find) { [weak self] in
            guard let self, self.findRun == run else { return }
            self.endFind()
        }
    }

    private func endFind() {
        guard finding else { return }
        finding = false
        updateScan()
        emitDevices()
        emit(.finding(false))
    }

    /// One reading of a controller's signal. 127 means "no reading" and is not a level.
    private func note(_ id: UUID, name: String, level: Int) {
        guard finding, level < 0 else { return }
        if var device = found[id] {
            guard level > device.signal else { return }
            device.signal = level
            found[id] = device
        } else {
            found[id] = Device(id: id, name: name, signal: level)
            emitDevices()
        }
    }

    private func emitDevices() {
        let list = found.values.sorted { a, b in
            a.signal != b.signal ? a.signal > b.signal : a.id.uuidString < b.id.uuidString
        }
        emit(.devices(list))
    }

    private static func trimmed(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    // MARK: Status

    private func publishStatus() {
        let status = currentStatus()
        guard status != reported else { return }
        reported = status
        emit(.status(status))
    }

    private func currentStatus() -> Status {
        guard enabled else { return .off }
        guard let central else { return .unsupported }
        switch central.state {
        case .poweredOff: return .bluetoothOff
        case .unauthorized: return .notAllowed
        case .unsupported: return .unsupported
        default: break
        }
        // Known without waiting for the central to say so.
        let authorization = CBCentralManager.authorization
        if authorization == .denied || authorization == .restricted { return .notAllowed }
        guard targetID != nil else { return .noDevice }
        let saved = Self.trimmed(targetName)
        guard policy.isConnected else { return .searching(name: saved) }
        return .connected(name: saved ?? Self.trimmed(peripheral?.name) ?? "")
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            connectIfNeeded()
            updateScan()
        } else {
            // Bluetooth is off, resetting or not allowed: every peripheral object is void. The
            // controller is looked up again when Bluetooth is back.
            linkDown()
            peripheral = nil
            heard.removeAll()
            scanningForTarget = false
            endFind()
        }
        updateKeeper()
        publishStatus()
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover discovered: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        if scanningForTarget, peripheral == nil, discovered.identifier == targetID {
            heard[discovered.identifier] = discovered
            connectIfNeeded()
            publishStatus()
        }
        guard finding else { return }
        let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name: String
        if ELKBLEDOM.isController(name: advertised), let advertised {
            name = advertised
        } else if ELKBLEDOM.isController(name: discovered.name), let known = discovered.name {
            name = known
        } else {
            return
        }
        heard[discovered.identifier] = discovered
        note(discovered.identifier, name: Self.trimmed(name) ?? name, level: RSSI.intValue)
    }

    func centralManager(_ central: CBCentralManager, didConnect connected: CBPeripheral) {
        guard enabled, isChosen(connected) else {
            central.cancelPeripheralConnection(connected)
            return
        }
        linkUp(connected)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect failed: CBPeripheral, error: Error?) {
        guard isChosen(failed) else { return }
        linkDown()
        // Not at once: a controller that refuses is asked again by the keeper.
        restartKeeper()
        publishStatus()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral gone: CBPeripheral, error: Error?) {
        guard isChosen(gone) else { return }
        let lasted = connectedAt.map { Self.now() - $0 }
        linkDown()
        if let lasted, lasted >= Timing.shortLink {
            // The usual case (out of reach, unplugged, the Mac slept): ask again at once. The
            // request stands until the controller is back.
            connectIfNeeded()
            updateKeeper()
        } else {
            restartKeeper()
        }
        publishStatus()
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard isChosen(p), writer == nil else { return }
        guard let service = p.services?.first(where: { $0.uuid == Self.serviceUUID }) else { return giveUpOnLink(p) }
        p.discoverCharacteristics(nil, for: service)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard isChosen(p), writer == nil, service.uuid == Self.serviceUUID else { return }
        let characteristic = service.characteristics?.first {
            $0.uuid == Self.writeUUID && $0.properties.contains(.writeWithoutResponse)
        }
        guard let characteristic else { return giveUpOnLink(p) }
        linkReady(characteristic)
    }

    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        guard isChosen(p) else { return }
        pump()
    }

    func peripheral(_ p: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard error == nil, isChosen(p), policy.isConnected else { return }
        guard let name = Self.trimmed(targetName) ?? Self.trimmed(p.name) else { return }
        note(p.identifier, name: name, level: RSSI.intValue)
    }
}
