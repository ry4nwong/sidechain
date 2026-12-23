import Combine
import SwiftUI
import SidechainCore
import SidechainEngine

/// Plain-word names of the three ways a look lets the laser light up.
extension LaserGate {
    static let menuOrder: [LaserGate] = [.followScene, .always, .off]

    var title: String {
        switch self {
        case .followScene: return String(localized: "On while the scene is lit")
        case .always: return String(localized: "Always on while playing")
        case .off: return String(localized: "Off")
        }
    }
}

/// A small pull-down that shows the chosen option and ticks it in the list. Built on `Menu`, like the
/// other pull-downs of the Live window.
struct MenuChoice<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    let label: (Value) -> String
    let onSelect: (Value) -> Void

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    onSelect(option)
                } label: {
                    if option == selection { Label(label(option), systemImage: "checkmark") } else { Text(label(option)) }
                }
            }
        } label: {
            Text(label(selection)).lineLimit(1)
        }
        .fixedSize()
        .pointer()
    }
}

/// A caption over one control.
struct LaserField<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary).lineLimit(1)
            content
        }
    }
}

// MARK: - Panel

/// Live panel "Laser": the look that plays, the look of the running pad, when the laser lights up,
/// what it is doing in words, and the door to the bench.
struct LaserPanel: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Panel(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    SectionLabel("Laser")
                    LaserBenchBadge(bench: model.laserBench)
                    Spacer(minLength: 8)
                    Button {
                        model.prepareLaserBench()
                        openWindow(id: LaserBenchWindow.sceneID)
                    } label: {
                        Label("Open bench", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.bordered).pointer().controlSize(.small)
                    .help("Opens the laser bench in its own window: try every channel, build looks and save them.")
                }
                if let laser = model.patchedLaser {
                    LaserLookControls()
                    LaserReadoutView(state: model.live, profile: laser.profile)
                } else {
                    NoLaserNote()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct NoLaserNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("No laser in the patch").font(.system(size: 13, weight: .semibold))
            Text("To see one on the stage: Setup → Lights → Ready-made rigs → Laser only, then Save.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Shown while the bench is live: the laser plays the bench, not the pad's look.
private struct LaserBenchBadge: View {
    @ObservedObject var bench: LaserBenchModel

    var body: some View {
        if bench.live {
            Text("BENCH LIVE")
                .font(.system(size: 9.5, weight: .bold)).tracking(1)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(Theme.amber.opacity(0.2)))
                .foregroundStyle(Theme.amber)
                .help("The laser shows the look on the bench. Switch Live off in the bench, or close it, to return to the pad's look.")
        }
    }
}

/// The look that plays, the picker for the running pad (or the default look) and when it lights.
private struct LaserLookControls: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let settings = model.laserSettings
        let look = model.laserLook
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(look?.name ?? String(localized: "No look"))
                    .font(.system(size: 17, weight: .semibold, design: .rounded)).lineLimit(1)
                Text(origin(settings)).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            // Side by side, or one under the other in a narrow panel.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 14) { pickers(look, settings) }
                VStack(alignment: .leading, spacing: 8) { pickers(look, settings) }
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private func pickers(_ look: LaserLook?, _ settings: LaserSettings) -> some View {
        if let pad = model.laserPad {
            PadLookPicker(pad: pad, settings: settings)
        } else {
            DefaultLookPicker(settings: settings)
        }
        if let look { GatePicker(look: look) }
    }

    /// "pad Drop · EDM" or "default look · pad Drop · EDM".
    private func origin(_ settings: LaserSettings) -> String {
        guard let pad = model.laserPad else { return String(localized: "default look · personal scene") }
        let title = model.laserPadTitle(pad)
        if settings.assignedLookID(bank: pad.bank, slot: pad.slot) == nil {
            return String(localized: "default look · pad \(title)")
        }
        return String(localized: "pad \(title)")
    }
}

/// When the look that plays lets the laser light up. Writes the saved look.
private struct GatePicker: View {
    @EnvironmentObject private var model: AppModel
    let look: LaserLook

    var body: some View {
        LaserField(title: String(localized: "When it lights")) {
            MenuChoice(options: LaserGate.menuOrder, selection: look.gate, label: \.title) { model.setLaserGate($0, look: look.id) }
                .help(
                    "On while the scene is lit: the laser follows the scene and goes dark when the scene does. Always on while playing: lit until you pause. Off: this look keeps the laser dark."
                )
        }
    }
}

/// "Look for this pad": every look, plus "Default look" for a pad without one of its own.
private struct PadLookPicker: View {
    @EnvironmentObject private var model: AppModel
    let pad: LaserPad
    let settings: LaserSettings

    var body: some View {
        let assigned = settings.assignedLookID(bank: pad.bank, slot: pad.slot)
        let options: [UUID?] = [nil] + settings.looks.map { Optional($0.id) }
        LaserField(title: String(localized: "Look for this pad")) {
            MenuChoice(options: options, selection: assigned, label: name) { model.assignLaserLook($0, to: pad) }
                .help("The look the laser plays whenever this pad starts. “Default look” follows the default.")
        }
    }

    private func name(_ id: UUID?) -> String {
        if let id { return settings.look(id: id)?.name ?? String(localized: "Look") }
        let fallback = settings.defaultLook.flatMap { settings.look(id: $0) }?.name ?? ""
        return String(localized: "Default look (\(fallback))")
    }
}

/// For a personal scene, which has no pad: the default look itself.
private struct DefaultLookPicker: View {
    @EnvironmentObject private var model: AppModel
    let settings: LaserSettings

    var body: some View {
        let current = settings.defaultLook ?? settings.looks.first?.id ?? UUID()
        LaserField(title: String(localized: "Default look")) {
            MenuChoice(options: settings.looks.map(\.id), selection: current, label: name) { model.setDefaultLaserLook($0) }
                .help("Personal scenes, and pads without a look of their own, play the default look.")
        }
    }

    private func name(_ id: UUID) -> String { settings.look(id: id)?.name ?? String(localized: "Look") }
}

// MARK: - Readout

/// Why the laser is dark, for the readout.
enum LaserDarkReason: Equatable {
    case blackout, paused, masterZero, scene

    var text: String {
        switch self {
        case .blackout: return String(localized: "Dark: blackout is on.")
        case .paused: return String(localized: "Dark: the show is paused. Press Play.")
        case .masterZero: return String(localized: "Dark: master brightness is at 0.")
        case .scene: return String(localized: "Dark: the scene is dark here, or the look is set to Off.")
        }
    }
}

/// Follows the 30 Hz stage frames and publishes the readout only when its words change, so the panel
/// is not laid out for every lighting frame.
@MainActor
final class LaserReadoutFeed: ObservableObject {
    struct Content: Equatable {
        var readout = LaserReadout.empty
        var dark: LaserDarkReason?
    }

    @Published private(set) var content = Content()
    private var frames: AnyCancellable?
    private var lastBytes: [UInt8]?
    private var profile: FixtureProfile?

    func follow(_ state: LiveState, profile: FixtureProfile) {
        self.profile = profile
        lastBytes = nil
        frames = state.$snapshot.sink { [weak self] snapshot in
            MainActor.assumeIsolated { self?.receive(snapshot) }
        }
    }

    private func receive(_ snapshot: EngineSnapshot) {
        guard let profile else { return }
        // Only a patched laser carries its composed bytes.
        let bytes = snapshot.fixtures.first { !$0.channels.isEmpty && $0.status != .previewOnly }?.channels ?? []
        var next = content
        if bytes != lastBytes {
            lastBytes = bytes
            next.readout = LaserReadout(profile: profile, bytes: bytes)
        }
        if !next.readout.layers.isEmpty {
            next.dark = nil
        } else if snapshot.blackout {
            next.dark = .blackout
        } else if snapshot.stopped {
            next.dark = .paused
        } else if snapshot.master <= 0 {
            next.dark = .masterZero
        } else {
            next.dark = .scene
        }
        if next != content { content = next }
    }
}

/// What the laser is doing now, in words: a few lines of fixed height.
struct LaserReadoutView: View {
    let state: LiveState
    let profile: FixtureProfile
    @StateObject private var feed = LaserReadoutFeed()

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if let dark = feed.content.dark {
                Text(dark.text).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(feed.content.readout.layers, id: \.title) { layer in
                    LaserLayerLines(layer: layer)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 66, alignment: .top)
        .clipped()
        .onAppear { feed.follow(state, profile: profile) }
        .onChange(of: profile.id) { _, _ in feed.follow(state, profile: profile) }
        .accessibilityElement(children: .combine)
    }
}

private struct LaserLayerLines: View {
    let layer: LaserReadout.Layer

    var body: some View {
        let subject = layer.color.isEmpty ? layer.pattern : "\(layer.pattern) · \(layer.color)"
        let half = (layer.motion.count + 1) / 2
        let first = Self.joined(layer.motion.prefix(half))
        let second = Self.joined(layer.motion.dropFirst(half))
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(layer.title.uppercased()).font(.system(size: 9.5, weight: .semibold)).tracking(1)
                    .foregroundStyle(Theme.tertiary)
                Text(layer.mode).font(.system(size: 10)).foregroundStyle(Theme.tertiary).lineLimit(1)
            }
            Text(subject).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            Text(first).font(.system(size: 11.5)).foregroundStyle(Theme.secondary).lineLimit(1)
            Text(second).font(.system(size: 11.5)).foregroundStyle(Theme.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func joined(_ items: some Sequence<LaserReadout.Item>) -> String {
        items.map { "\($0.name): \($0.text)" }.joined(separator: " · ")
    }
}
