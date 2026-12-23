import Foundation
import RaysOutput

/// Setup tabs, in the order a new rig is set up.
public enum SetupStep: Int, CaseIterable, Identifiable, Sendable {
    case output, lights, controller, advanced
    public var id: Int { rawValue }
}

/// Which Setup steps are done, for the tab dots and the tab Setup opens on.
public struct SetupProgress: Equatable, Sendable {
    /// A DMX interface is selected and answering (or, without discovery, configured).
    public var outputReady: Bool
    /// The saved patch has lights and is confirmed.
    public var lightsReady: Bool

    public init(outputReady: Bool, lightsReady: Bool) {
        self.outputReady = outputReady
        self.lightsReady = lightsReady
    }

    public init(network: NetworkStatus, lightsReady: Bool) {
        let target = network.target.map { !$0.verified || $0.fresh } ?? false
        self.init(outputReady: target && network.socketError == nil, lightsReady: lightsReady)
    }

    /// nil for steps that have nothing to complete: the controller (the Stream Deck and the beat
    /// source are optional) and the advanced settings.
    public func isDone(_ step: SetupStep) -> Bool? {
        switch step {
        case .output: return outputReady
        case .lights: return lightsReady
        case .controller, .advanced: return nil
        }
    }

    /// The first required step still open; the output tab once everything is set.
    public var firstOpenStep: SetupStep {
        if !outputReady { return .output }
        if !lightsReady { return .lights }
        return .output
    }
}
