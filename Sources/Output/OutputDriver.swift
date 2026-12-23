import Foundation

/// Where DMX goes: a device and the patch universes it carries.
public struct OutputTarget: Equatable, Sendable {
    public var name: String
    /// The device, as the user knows it (a serial device path).
    public var endpoint: String
    public var universes: [PortAddress]

    public init(name: String, endpoint: String, universes: [PortAddress]) {
        self.name = name; self.endpoint = endpoint; self.universes = universes
    }
}

/// A DMX output. The app has one, the Open DMX cable (`OpenDMXDriver`); tests put a recording one
/// in its place.
///
/// The engine calls every member from its single serial queue, so drivers do not need to be
/// thread-safe towards the engine; work a driver moves off that queue (a serial writer) is the
/// driver's own business and must not block the caller.
public protocol OutputDriver: AnyObject {
    /// Stable identifier, used to pick the driver from an `OutputDriverRegistry`.
    var driverID: String { get }
    var isOpen: Bool { get }
    func open()
    func close()
    /// Where frames go now, or nil when there is nowhere to send (output stays off).
    func target(patchUniverses: [PortAddress]) -> OutputTarget?
    /// Sends one frame per universe; returns true when every frame was accepted. Must not block.
    @discardableResult
    func sendDMX(_ frames: [PortAddress: [UInt8]], to target: OutputTarget) -> Bool
    /// Why the driver could not open, shown in Setup.
    var openError: String? { get }
    /// Why the last frame could not be sent, shown in Setup.
    var sendError: String? { get }
    /// Hints for Setup, most important first.
    func diagnosis() -> [String]

    /// How long the engine waits before trying to reopen a closed driver. Default: 2 s.
    var reopenInterval: TimeInterval { get }
    /// Called every frame, output on or off: the driver looks after its device (unplugged, found
    /// again) as often as it sees fit. Default: nothing.
    func pollIfDue(now: TimeInterval)
    /// The same check right now (after opening). Default: nothing.
    func forcePoll(now: TimeInterval)
}

extension OutputDriver {
    public var reopenInterval: TimeInterval { 2 }
    public func pollIfDue(now: TimeInterval) {}
    public func forcePoll(now: TimeInterval) {}
}

/// Builds output drivers by identifier.
///
/// Sendable: the app builds a registry on the main thread and the engine calls `make` on its own
/// queue, so factories must be `@Sendable` (capture settings by value, not mutable state).
public struct OutputDriverRegistry: Sendable {
    public typealias Factory = @Sendable () -> OutputDriver

    /// A driver the registry can build.
    public struct Descriptor: Sendable {
        public var id: String
        public var name: String
        public var make: Factory
        public init(id: String, name: String, make: @escaping Factory) {
            self.id = id; self.name = name; self.make = make
        }
    }

    public private(set) var descriptors: [Descriptor] = []
    public static let defaultDriverID = OpenDMXDriver.driverID

    public init() {}

    /// The Open DMX cable with its default settings (first cable found).
    public static var builtIn: OutputDriverRegistry {
        var registry = OutputDriverRegistry()
        registry.register(Descriptor(id: OpenDMXDriver.driverID, name: "Open DMX cable") { OpenDMXDriver() })
        return registry
    }

    /// Adds a driver, replacing any existing one with the same id.
    public mutating func register(_ descriptor: Descriptor) {
        descriptors.removeAll { $0.id == descriptor.id }
        descriptors.append(descriptor)
    }

    public func descriptor(id: String) -> Descriptor? { descriptors.first { $0.id == id } }

    /// The requested driver, or the Open DMX cable when that id is unknown.
    public func make(id: String = defaultDriverID) -> OutputDriver {
        let d = descriptor(id: id) ?? descriptor(id: Self.defaultDriverID)
        return d?.make() ?? OpenDMXDriver()
    }
}
