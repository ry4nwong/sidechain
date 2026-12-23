import Foundation
@testable import SidechainCore
@testable import SidechainEngine
@testable import SidechainOutput
@testable import SidechainTempo

/// A DMX output for tests, in place of the cable: it opens as soon as the engine starts, carries
/// every universe of the patch and keeps each universe it is sent.
final class FakeOutput: OutputDriver {
    /// One universe of one `sendDMX`.
    struct Frame: Equatable { var universe: PortAddress; var bytes: [UInt8] }

    let driverID: String

    init(id: String = "fake") { driverID = id }

    /// While set, `open` fails with this message (the cable is not plugged in).
    var refusal: String?
    /// false: the output is open but has nowhere to send.
    var connected = true
    /// Universes the output carries; nil = every universe of the patch.
    var universes: [PortAddress]?
    /// While set, `sendDMX` fails with this message.
    var sendRefusal: String?
    var reopenInterval: TimeInterval = 2

    private(set) var isOpen = false
    private(set) var openError: String?
    private(set) var sendError: String?
    private(set) var frames: [Frame] = []
    private(set) var opens = 0
    private(set) var closes = 0
    /// How often the engine asked for the diagnosis (it is rebuilt at a low rate).
    private(set) var diagnoses = 0

    func open() {
        opens += 1
        openError = refusal
        isOpen = refusal == nil
    }

    func close() {
        closes += 1
        isOpen = false
    }

    /// The cable is pulled out: the driver closes and cannot open again until `plugIn()`.
    func unplug() {
        refusal = "No cable"
        isOpen = false
    }

    /// The cable is back: the engine's next attempt to open succeeds.
    func plugIn() { refusal = nil }

    func target(patchUniverses: [PortAddress]) -> OutputTarget? {
        guard isOpen, connected else { return nil }
        return OutputTarget(name: "Fake cable", endpoint: "/dev/\(driverID)", universes: universes ?? patchUniverses)
    }

    @discardableResult
    func sendDMX(_ frames: [PortAddress: [UInt8]], to target: OutputTarget) -> Bool {
        if let sendRefusal {
            sendError = sendRefusal
            return false
        }
        for (universe, bytes) in frames.sorted(by: { $0.key < $1.key }) where target.universes.contains(universe) {
            self.frames.append(Frame(universe: universe, bytes: bytes))
        }
        sendError = nil
        return true
    }

    func diagnosis() -> [String] {
        diagnoses += 1
        return [openError, sendError].compactMap { $0 }
    }

    /// A registry whose only driver is this output.
    var registry: OutputDriverRegistry {
        var registry = OutputDriverRegistry()
        registry.register(.init(id: driverID, name: "Fake cable") { self })
        return registry
    }
}

extension LightEngine {
    /// An engine that sends to `output`.
    convenience init(
        tempo: TempoSource, output: FakeOutput, library: ProfileLibrary = ProfileLibrary(),
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, runsTimer: Bool = true
    ) {
        self.init(
            tempo: tempo, library: library, clock: clock, runsTimer: runsTimer,
            outputDrivers: output.registry, outputDriverID: output.driverID)
    }
}

final class ManualClock {
    var now: TimeInterval = 1000
}
