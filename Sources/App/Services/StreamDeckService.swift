import AppKit
import Combine
import Foundation
import IOKit
import IOKit.hid
import SidechainCore
import SidechainControl
import SidechainEngine

/// What the Stream Deck needs from the app: the state its keys show and the actions its keys
/// start. `AppModel` is the host (see `AppModel+StreamDeck.swift`).
@MainActor
protocol StreamDeckHost: AnyObject {
    /// What the keys show now. Read only when something the keys show has changed.
    var streamDeckState: StreamDeckShowState { get }
    /// The scene editor is open: keys that would replace the scene being edited do nothing.
    var isEditingScene: Bool { get }

    var autoScenesOn: Bool { get }
    func setAutoScenes(_ on: Bool)

    func selectScene(_ s: SceneID)
    func selectNextSceneBank()
    func setFlashHeld(_ held: Bool)
    func setBuildDropHeld(_ held: Bool)
    func setFirstBeat()
    func play()
    /// Fades to dark and leaves Auto as it is (the Play / Pause key).
    func pauseShow()
    /// Fades to dark and turns Auto off (the Stop key).
    func stopShow()
    func toggleOutput()
    func toggleBlackout()
}

/// The cheap part of the show state that the keys depend on. The app compares it on every
/// engine frame and Listen report; the keys are looked at again only when it differs.
struct StreamDeckChangeKey: Equatable {
    var bank: SceneBank
    var scene: SceneID
    var playingBank: SceneBank?
    var pendingScene: SceneID?
    var pendingBank: SceneBank?
    var stopped: Bool
    var blackout: Bool
    var lightsOn: Bool
    var flashing: Bool
    var auto: AutoScenesStatus
    var tempoTenths: Int?
    var listen: StreamDeckShowState.Listen?
}

/// Elgato Stream Deck MK.2 as a native controller: no Elgato software, plug and unplug at any
/// time. Keys start show actions through the host; the key images follow the show state and
/// only keys whose face changed are sent again.
///
/// This class lives on the main actor and never waits for the device: USB work happens in
/// `StreamDeckLink` (its own thread for input, a serial queue for output).
@MainActor
final class StreamDeckService: ObservableObject {
    enum Status: Equatable {
        /// Switched off in Setup.
        case off
        case notFound
        case connected(serial: String?, firmware: String?)
        /// The deck is plugged in but could not be opened (IOKit result). Tried again every 3 s.
        case unavailable(code: Int32)
    }

    @Published private(set) var status: Status = .off
    /// Elgato's own app is running. Both apps would draw on the keys and act on every press.
    @Published private(set) var elgatoAppRunning = false

    weak var host: StreamDeckHost?

    nonisolated static let elgatoBundleID = "com.elgato.StreamDeck"
    /// The other app holds the device exclusively.
    static let exclusiveAccess = Int32(bitPattern: 0xE000_02C5)
    /// macOS privacy (Input Monitoring) refused the open.
    static let notPermitted = Int32(bitPattern: 0xE000_02E2)
    /// Half a period of the pulsing border: on for a quarter second, off for a quarter second.
    static let pulseInterval: TimeInterval = 0.25

    private var started = false
    private var enabled = true
    private var brightness = 70
    private var link: StreamDeckLink?
    /// Events of a link that was stopped meanwhile are ignored.
    private var generation = 0
    /// The faces last sent, by key. Nil = the deck shows something else (just connected, woke up).
    private var shownFaces: [StreamDeckKeyFace]?
    private var held = [Bool](repeating: false, count: StreamDeckMK2.keyCount)
    /// What each key does, as arranged in Setup.
    private var keys = StreamDeckKeys.standard
    /// Build was started from this deck and its key is still down.
    private var building = false
    private var lastKey: StreamDeckChangeKey?
    private var refreshScheduled = false
    private var pulseOn = true
    private var pulseTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var subscriptions: Set<AnyCancellable> = []

    var isConnected: Bool {
        if case .connected = status { return true }
        return false
    }

    // MARK: Lifecycle

    /// Starts looking for a deck (if enabled). Call once the app runs.
    func start() {
        guard !started else { return }
        started = true
        let center = NSWorkspace.shared.notificationCenter
        observers.append(
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.repaint() }
            })
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    guard app?.bundleIdentifier == Self.elgatoBundleID else { return }
                    let quit = note.name == NSWorkspace.didTerminateApplicationNotification
                    MainActor.assumeIsolated { self?.elgatoAppChanged(quit: quit) }
                })
        }
        refreshElgatoAppRunning()
        if enabled { startLink() }
    }

    /// Blanks the keys, releases the deck and stops. Waits for the blank keys, but never long.
    func stop() {
        guard started else { return }
        started = false
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        stopLink()
    }

    /// The settings from Setup. Cheap when nothing changed.
    func configure(enabled: Bool, brightness: Int, keys: StreamDeckKeys) {
        if keys != self.keys { rearrange(to: keys) }
        if brightness != self.brightness {
            self.brightness = brightness
            link?.setBrightness(brightness)
        }
        guard enabled != self.enabled else { return }
        self.enabled = enabled
        guard started else { return }
        if enabled { startLink() } else { stopLink() }
    }

    /// Looks at the keys again whenever `publisher` fires (pad names and colours, bank names).
    func refresh<P: Publisher>(when publisher: P) where P.Failure == Never {
        publisher.sink { [weak self] _ in self?.setNeedsRefresh() }.store(in: &subscriptions)
    }

    private func startLink() {
        guard link == nil else { return }
        generation += 1
        let generation = generation
        let link = StreamDeckLink { [weak self] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handle(event, generation: generation) }
            }
        }
        self.link = link
        status = .notFound
        link.start()
    }

    private func stopLink() {
        releaseHeldKeys()
        generation += 1
        pulseTimer?.invalidate()
        pulseTimer = nil
        shownFaces = nil
        lastKey = nil
        link?.stop(clearKeys: true)
        link = nil
        status = .off
    }

    // MARK: Events from the deck

    private func handle(_ event: StreamDeckLink.Event, generation: Int) {
        guard generation == self.generation, let link else { return }
        switch event {
        case let .connected(serial, firmware):
            status = .connected(serial: serial, firmware: firmware)
            refreshElgatoAppRunning()
            shownFaces = nil
            lastKey = nil
            link.setBrightness(brightness)
            refresh()
        case let .openFailed(code):
            status = .unavailable(code: code)
            refreshElgatoAppRunning()
        case .disconnected:
            releaseHeldKeys()
            pulseTimer?.invalidate()
            pulseTimer = nil
            shownFaces = nil
            lastKey = nil
            status = .notFound
        case let .keys(edges):
            for edge in edges { keyChanged(edge) }
        }
    }

    private func keyChanged(_ edge: StreamDeckKeyEdge) {
        if held.indices.contains(edge.key) { held[edge.key] = edge.pressed }
        guard let action = keys.action(for: edge, held: held) else { return }
        perform(action)
    }

    /// The user moved a function in Setup. A Flash or Build held on a key that lost it ends first
    /// (`StreamDeckKeys.actionsWhenChanged`); then the keys are drawn again.
    private func rearrange(to next: StreamDeckKeys) {
        let actions = keys.actionsWhenChanged(to: next, held: held)
        keys = next
        if actions.contains(.stop) { building = false }
        end(actions)
        setNeedsRefresh()
    }

    /// Ends what a key was holding: Flash goes off, a held Build is stopped.
    private func end(_ actions: [StreamDeckAction]) {
        guard let host else { return }
        for action in actions {
            switch action {
            case let .flash(on): host.setFlashHeld(on)
            case .stop: host.stopShow()
            default: break
            }
        }
    }

    private func perform(_ action: StreamDeckAction) {
        guard let host else { return }
        if action.blockedWhileEditing, host.isEditingScene { return }
        switch action {
        case let .pad(index):
            let slots = SceneID.allCases
            if slots.indices.contains(index) { host.selectScene(slots[index]) }
        case .nextBank: host.selectNextSceneBank()
        case .toggleAuto: host.setAutoScenes(!host.autoScenesOn)
        case let .flash(on): host.setFlashHeld(on)
        case let .buildDrop(on):
            building = on
            host.setBuildDropHeld(on)
        case .firstBeat: host.setFirstBeat()
        case .playPause:
            if host.streamDeckState.stopped { host.play() } else { host.pauseShow() }
        case .toggleLights: host.toggleOutput()
        case .stop:
            building = false
            host.stopShow()
        case .toggleBlackout: host.toggleBlackout()
        }
        setNeedsRefresh()
    }

    /// The deck is gone or switched off: nothing stays held (see `StreamDeckKeys.actionsWhenLost`).
    private func releaseHeldKeys() {
        let actions = keys.actionsWhenLost(held: held)
        held = [Bool](repeating: false, count: StreamDeckMK2.keyCount)
        building = false
        end(actions)
    }

    // MARK: Key images

    /// The app's cheap change key. The keys are looked at again only when it differs from the last one.
    func stateMayHaveChanged(_ key: StreamDeckChangeKey) {
        guard key != lastKey else { return }
        lastKey = key
        setNeedsRefresh()
    }

    /// Looks at the keys again, once, after the current main-thread work.
    func setNeedsRefresh() {
        guard isConnected, !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.refreshScheduled = false
                self?.refresh()
            }
        }
    }

    /// Computes every key's face and sends the keys whose face changed.
    private func refresh() {
        guard isConnected, let link, let host else { return }
        var state = host.streamDeckState
        state.building = building
        let faces = StreamDeckFaces.faces(for: state, keys: keys)
        let changed = StreamDeckFaces.changedKeys(from: shownFaces, to: faces)
        shownFaces = faces
        updatePulse(faces)
        guard !changed.isEmpty else { return }
        link.show(changed.map { StreamDeckLink.Job(key: $0, face: faces[$0], pulseOn: pulseOn) })
    }

    /// Everything again: after wake, or after another app drew on the keys.
    private func repaint() {
        guard isConnected, let link else { return }
        shownFaces = nil
        link.setBrightness(brightness)
        refresh()
    }

    /// The blink timer runs only while some key has a pulsing border.
    private func updatePulse(_ faces: [StreamDeckKeyFace]) {
        let needed = StreamDeckFaces.needsPulse(faces)
        if needed, pulseTimer == nil {
            pulseOn = true
            let timer = Timer(timeInterval: Self.pulseInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.pulse() }
            }
            timer.tolerance = 0.03
            RunLoop.main.add(timer, forMode: .common)
            pulseTimer = timer
        } else if !needed, pulseTimer != nil {
            pulseTimer?.invalidate()
            pulseTimer = nil
            pulseOn = true
        }
    }

    private func pulse() {
        guard isConnected, let link, let faces = shownFaces else { return }
        pulseOn.toggle()
        let jobs = faces.indices.filter { faces[$0].border == .pulsing }
            .map { StreamDeckLink.Job(key: $0, face: faces[$0], pulseOn: pulseOn) }
        if !jobs.isEmpty { link.show(jobs) }
    }

    // MARK: Elgato's app

    private func refreshElgatoAppRunning() {
        let running = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == Self.elgatoBundleID }
        if running != elgatoAppRunning { elgatoAppRunning = running }
    }

    private func elgatoAppChanged(quit: Bool) {
        refreshElgatoAppRunning()
        guard quit else { return }
        // It may have drawn on the keys, or cleared them on its way out: draw ours again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { self?.repaint() }
        }
    }
}

// MARK: - USB

/// The USB side of one Stream Deck MK.2: finds it, opens it, reads its keys and writes its images.
///
/// Threads, and who owns what:
/// - The HID thread ("Sidechain Stream Deck", a run loop) owns the `IOHIDManager`, the device being
///   opened, the key tracker, the input buffer and the retry timer. Plug, unplug and key
///   reports arrive there.
/// - The `uploads` serial queue draws the key images and writes every report to the device, so
///   a slow USB write delays neither a key press nor the main thread.
/// - Everything both sides touch (`device`, `pending`, `pendingBrightness`, `draining`,
///   `runLoop`, `stopRequested`) is read and written only under `lock`.
/// That is what `@unchecked Sendable` stands for here.
private final class StreamDeckLink: @unchecked Sendable {
    enum Event: Sendable {
        case connected(serial: String?, firmware: String?)
        case openFailed(code: Int32)
        case disconnected
        case keys([StreamDeckKeyEdge])
    }

    /// One key image to draw and send.
    struct Job: Sendable {
        var key: Int
        var face: StreamDeckKeyFace
        var pulseOn: Bool
    }

    private let onEvent: @Sendable (Event) -> Void
    private let lock = NSLock()
    private let uploads = DispatchQueue(label: "sidechain.streamdeck.uploads", qos: .userInitiated)
    private let finished = DispatchSemaphore(value: 0)

    // Under `lock`.
    private var runLoop: CFRunLoop?
    private var stopRequested = false
    /// The open device. Set and cleared by the HID thread, used by the upload queue.
    private var device: IOHIDDevice?
    /// The newest face per key that has not been sent yet: an older one is simply replaced.
    private var pending: [Int: Job] = [:]
    private var pendingBrightness: Int?
    private var draining = false

    // HID thread only.
    private var manager: IOHIDManager?
    /// The deck that is plugged in, open or not yet.
    private var candidate: IOHIDDevice?
    private var isOpen = false
    private var lastOpenError: IOReturn?
    private var tracker = StreamDeckKeyTracker()
    private var retryTimer: CFRunLoopTimer?
    private let inputBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: StreamDeckMK2.inputReportLength)

    static let retryInterval: CFTimeInterval = 3
    private static let none = IOOptionBits(kIOHIDOptionsTypeNone)
    private static let mode = CFRunLoopMode.defaultMode.rawValue

    init(onEvent: @escaping @Sendable (Event) -> Void) {
        self.onEvent = onEvent
    }

    deinit { inputBuffer.deallocate() }

    // MARK: Start and stop (any thread)

    func start() {
        let thread = Thread { [self] in run() }
        thread.name = "Sidechain Stream Deck"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Blanks the keys if asked, closes the deck and ends the HID thread. Waits for each of the
    /// two steps, but never longer than `timeout`: quitting must not hang on a stuck USB device.
    func stop(clearKeys: Bool, timeout: TimeInterval = 1) {
        lock.lock()
        stopRequested = true
        pending.removeAll()
        pendingBrightness = nil
        let runLoop = runLoop
        lock.unlock()
        if clearKeys {
            let cleared = DispatchSemaphore(value: 0)
            uploads.async { [self] in
                blankAllKeys()
                cleared.signal()
            }
            _ = cleared.wait(timeout: .now() + timeout)
        }
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, Self.mode) { CFRunLoopStop(runLoop) }
        CFRunLoopWakeUp(runLoop)
        _ = finished.wait(timeout: .now() + timeout)
    }

    // MARK: Output (any thread)

    /// Queues key images. A key that still waits is replaced, so only its newest face is sent.
    func show(_ jobs: [Job]) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopRequested, device != nil else { return }
        for job in jobs { pending[job.key] = job }
        scheduleDrainLocked()
    }

    func setBrightness(_ percent: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopRequested, device != nil else { return }
        pendingBrightness = percent
        scheduleDrainLocked()
    }

    private func scheduleDrainLocked() {
        guard !draining else { return }
        draining = true
        uploads.async { [self] in drain() }
    }

    /// Upload queue: sends what is pending, one key at a time, until nothing is left.
    private func drain() {
        while true {
            lock.lock()
            guard let device, !stopRequested else {
                pending.removeAll()
                pendingBrightness = nil
                draining = false
                lock.unlock()
                return
            }
            let brightness = pendingBrightness
            pendingBrightness = nil
            let job = pending.keys.min().flatMap { pending.removeValue(forKey: $0) }
            if brightness == nil, job == nil { draining = false }
            lock.unlock()

            if let brightness { Self.write(StreamDeckMK2.brightnessReport(percent: brightness), type: kIOHIDReportTypeFeature, to: device) }
            guard let job else {
                if brightness == nil { return }
                continue
            }
            guard let jpeg = StreamDeckKeyRenderer.jpeg(for: job.face, pulseOn: job.pulseOn) else { continue }
            Self.send(jpeg, key: job.key, to: device)
        }
    }

    /// Upload queue: every key black. The brightness stays as it is.
    private func blankAllKeys() {
        lock.lock()
        let device = device
        lock.unlock()
        guard let device else { return }
        let blank = StreamDeckKeyRenderer.blankJPEG
        for key in 0..<StreamDeckMK2.keyCount where !Self.send(blank, key: key, to: device) { return }
    }

    @discardableResult
    private static func send(_ jpeg: [UInt8], key: Int, to device: IOHIDDevice) -> Bool {
        for report in StreamDeckMK2.imageReports(key: key, jpeg: jpeg)
        where !write(report, type: kIOHIDReportTypeOutput, to: device) { return false }
        return true
    }

    /// One report, its ID in the first byte. Returns false when the device refused it or is gone.
    @discardableResult
    private static func write(_ report: [UInt8], type: IOHIDReportType, to device: IOHIDDevice) -> Bool {
        guard let id = report.first else { return false }
        return IOHIDDeviceSetReport(device, type, CFIndex(id), report, report.count) == kIOReturnSuccess
    }

    // MARK: HID thread

    private func run() {
        lock.lock()
        let cancelled = stopRequested
        if !cancelled { runLoop = CFRunLoopGetCurrent() }
        lock.unlock()
        if !cancelled {
            openManager()
            CFRunLoopRun()
            closeManager()
        }
        finished.signal()
    }

    private var context: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    private static func link(_ context: UnsafeMutableRawPointer?) -> StreamDeckLink? {
        context.map { Unmanaged<StreamDeckLink>.fromOpaque($0).takeUnretainedValue() }
    }

    private func openManager() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, Self.none)
        self.manager = manager
        let matching: [String: Any] = [
            kIOHIDVendorIDKey as String: StreamDeckMK2.vendorID, kIOHIDProductIDKey as String: StreamDeckMK2.productID,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        IOHIDManagerRegisterDeviceMatchingCallback(
            manager, { context, _, _, device in StreamDeckLink.link(context)?.appeared(device) }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(
            manager, { context, _, _, device in StreamDeckLink.link(context)?.removed(device) }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), Self.mode)
        // The manager is not opened: the deck is opened by itself in `tryOpen`, to see its result.
        // A deck that could not be opened (another app holds it) is tried again on this timer.
        let first = CFAbsoluteTimeGetCurrent() + Self.retryInterval
        let timer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, first, Self.retryInterval, 0, 0) { [weak self] _ in
            self?.tryOpen()
        }
        retryTimer = timer
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, CFRunLoopMode.defaultMode)
    }

    private func closeManager() {
        if let retryTimer { CFRunLoopTimerInvalidate(retryTimer) }
        retryTimer = nil
        closeDevice()
        candidate = nil
        if let manager {
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetCurrent(), Self.mode)
        }
        manager = nil
    }

    private func closeDevice() {
        lock.lock()
        device = nil
        pending.removeAll()
        pendingBrightness = nil
        lock.unlock()
        guard isOpen, let candidate else { return }
        isOpen = false
        IOHIDDeviceRegisterInputReportCallback(candidate, inputBuffer, StreamDeckMK2.inputReportLength, nil, nil)
        IOHIDDeviceUnscheduleFromRunLoop(candidate, CFRunLoopGetCurrent(), Self.mode)
        IOHIDDeviceClose(candidate, Self.none)
    }

    private func emit(_ event: Event) {
        lock.lock()
        let stopped = stopRequested
        lock.unlock()
        if !stopped { onEvent(event) }
    }

    /// One deck at a time: a second one is ignored until the first is unplugged.
    private func appeared(_ device: IOHIDDevice) {
        guard candidate == nil else { return }
        candidate = device
        lastOpenError = nil
        tryOpen()
    }

    private func removed(_ device: IOHIDDevice) {
        guard let candidate, CFEqual(candidate, device) else { return }
        closeDevice()
        self.candidate = nil
        lastOpenError = nil
        emit(.disconnected)
        let others = manager.flatMap { IOHIDManagerCopyDevices($0) as? Set<IOHIDDevice> } ?? []
        if let other = others.first(where: { !CFEqual($0, device) }) { appeared(other) }
    }

    /// A normal, shared open is enough for this device (checked on a real MK.2): no seize, and
    /// macOS asks for no permission. If another app holds the deck exclusively the open fails
    /// with `kIOReturnExclusiveAccess`; that is reported once and tried again by the timer.
    private func tryOpen() {
        guard let candidate, !isOpen else { return }
        let result = IOHIDDeviceOpen(candidate, Self.none)
        guard result == kIOReturnSuccess else {
            if result != lastOpenError {
                lastOpenError = result
                emit(.openFailed(code: result))
            }
            return
        }
        isOpen = true
        lastOpenError = nil
        tracker = StreamDeckKeyTracker()
        IOHIDDeviceRegisterInputReportCallback(
            candidate, inputBuffer, StreamDeckMK2.inputReportLength,
            { context, result, _, _, reportID, report, length in
                guard result == kIOReturnSuccess, length > 0 else { return }
                // Only the header and the 15 key bytes are needed, not the 512-byte report.
                let count = min(length, StreamDeckMK2.keyStateOffset + StreamDeckMK2.keyCount)
                let bytes = Array(UnsafeBufferPointer(start: report, count: count))
                StreamDeckLink.link(context)?.received(bytes, reportID: UInt8(truncatingIfNeeded: reportID))
            }, context)
        // The manager schedules its devices on this run loop already; said again here so key
        // reports arrive on this thread whatever the manager did.
        IOHIDDeviceScheduleWithRunLoop(candidate, CFRunLoopGetCurrent(), Self.mode)
        let serial =
            feature(StreamDeckMK2.serialReportID, of: candidate).flatMap(StreamDeckMK2.serialNumber(featureReport:))
            ?? (IOHIDDeviceGetProperty(candidate, kIOHIDSerialNumberKey as CFString) as? String)
        let firmware = feature(StreamDeckMK2.firmwareReportID, of: candidate).flatMap(StreamDeckMK2.firmwareVersion(featureReport:))
        lock.lock()
        device = candidate
        lock.unlock()
        emit(.connected(serial: serial, firmware: firmware))
    }

    private func feature(_ id: UInt8, of device: IOHIDDevice) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: StreamDeckMK2.featureReportLength)
        var length = buffer.count
        guard IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, CFIndex(id), &buffer, &length) == kIOReturnSuccess else { return nil }
        return Array(buffer.prefix(length))
    }

    private func received(_ bytes: [UInt8], reportID: UInt8) {
        // macOS hands over the report with its ID in the first byte. Should it ever arrive
        // without, the ID is put back so the parser sees the same layout.
        var report = bytes
        if report.first != StreamDeckMK2.keyReportID, reportID == StreamDeckMK2.keyReportID { report.insert(reportID, at: 0) }
        let edges = tracker.update(inputReport: report)
        if !edges.isEmpty { emit(.keys(edges)) }
    }
}
