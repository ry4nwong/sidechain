import Foundation

/// Decides the next frame to write to the controller. Pure: the caller owns the clock and the link.
///
/// A new link is greeted with power on and full brightness, then the wanted colour follows. Only
/// the newest colour is kept, so a slow link catches up instead of replaying stale ones.
public struct BluetoothLightPolicy: Equatable, Sendable {
    /// Shortest time between two writes. 20 ms: above the engine's 30 frames a second with room for
    /// timer jitter, below the 60 a second the controller was seen to accept.
    public static let defaultMinInterval: TimeInterval = 0.02
    /// An unchanged colour is written again this often: the controller never acknowledges a write,
    /// so a lost one (black above all) must not last.
    public static let defaultRepeatInterval: TimeInterval = 0.5

    public let minInterval: TimeInterval
    public let repeatInterval: TimeInterval
    public private(set) var isConnected = false

    private enum Greeting: Equatable, Sendable {
        case power, brightness, done
    }

    private var wanted = RGB8.black
    private var greeting = Greeting.done
    /// Nil until a colour is written on the current link.
    private var lastColor: RGB8?
    /// When the last frame was returned; nil until one is on the current link.
    private var lastWrite: TimeInterval?

    public init(minInterval: TimeInterval = defaultMinInterval, repeatInterval: TimeInterval = defaultRepeatInterval) {
        self.minInterval = minInterval
        self.repeatInterval = repeatInterval
    }

    /// The newest colour the light should show. Only the newest is kept.
    public mutating func offer(_ color: RGB8) {
        wanted = color
    }

    /// The link is up: power on, brightness 100 and the wanted colour are due, in that order.
    public mutating func connected() {
        isConnected = true
        greeting = .power
        lastColor = nil
        lastWrite = nil
    }

    /// The link is down: nothing is written until `connected()`.
    public mutating func disconnected() {
        isConnected = false
        greeting = .done
        lastColor = nil
        lastWrite = nil
    }

    /// The frame to write now, or nil. `ready` is whether the link can take a write; when false
    /// nothing is returned and nothing changes. Calling it means the returned frame is written.
    ///
    /// `now` is any clock in seconds that the caller keeps moving forward. A `now` earlier than the
    /// last write counts as a clock that was set back: nothing is held back, so black still lands.
    public mutating func next(now: TimeInterval, ready: Bool) -> [UInt8]? {
        guard isConnected, ready else { return nil }
        let elapsed: TimeInterval
        if let lastWrite, now >= lastWrite {
            elapsed = now - lastWrite
        } else {
            elapsed = .infinity
        }
        guard elapsed >= minInterval else { return nil }

        let frame: [UInt8]
        switch greeting {
        case .power:
            frame = ELKBLEDOM.power(on: true)
            greeting = .brightness
        case .brightness:
            frame = ELKBLEDOM.brightness(percent: 100)
            greeting = .done
        case .done:
            guard lastColor != wanted || elapsed >= repeatInterval else { return nil }
            frame = ELKBLEDOM.color(wanted)
            lastColor = wanted
        }
        lastWrite = now
        return frame
    }
}
