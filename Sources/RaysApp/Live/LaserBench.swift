import AppKit
import SwiftUI
import RaysCore
import RaysEngine

/// The laser bench: a window of its own, so the stage stays in view while a look is built channel by
/// channel. The draft, the Live switch and the timer live in `LaserBenchModel`.
struct LaserBenchWindow: View {
    static let sceneID = "laser-bench"

    @EnvironmentObject private var model: AppModel

    var body: some View {
        LaserBenchView(bench: model.laserBench)
            .background(Theme.background.ignoresSafeArea())
            .foregroundStyle(Theme.text)
            .background(BenchWindowReader(bench: model.laserBench))
            .onAppear { model.laserBench.windowAppeared(in: model) }
            .onDisappear { model.laserBench.windowClosed() }
            .onChange(of: model.laserSettings) { _, _ in model.laserBench.syncWithSaved() }
    }
}

/// Hands the bench its window: the bench stops sending when the window closes.
private struct BenchWindowReader: NSViewRepresentable {
    let bench: LaserBenchModel

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.bench = bench
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        weak var bench: LaserBenchModel?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { bench?.attach(window) }
        }
    }
}

private struct LaserBenchView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var bench: LaserBenchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            BenchHelp()
            BenchLookBar(bench: bench, settings: model.laserSettings)
            BenchActions(bench: bench, settings: model.laserSettings)
            BenchStatusNote(hasLaser: model.patchedLaser != nil, live: bench.live)
            if let profile = model.laserBenchProfile {
                ScrollView(.vertical) {
                    BenchChannels(bench: bench, profile: profile).padding(.trailing, 12)
                }
            } else {
                Text("No laser profile is installed, so there are no channels to show.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Top of the window

/// What the three ways to set a channel mean, one short sentence each.
private struct BenchHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            line(String(localized: "Fixed"), String(localized: "the channel always sends the value you set."))
            line(String(localized: "Steps on the beat"), String(localized: "it jumps through your list of values in time with the music."))
            line(
                String(localized: "Follows Energy"),
                String(localized: "it moves between two values as the Energy fader goes up, for example faster on the drop."))
        }
        .font(.system(size: 12))
    }

    private func line(_ term: String, _ meaning: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(term + ":").fontWeight(.semibold).fixedSize()
            Text(meaning).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Look picker, name, when it lights, and the Live switch.
private struct BenchLookBar: View {
    @ObservedObject var bench: LaserBenchModel
    let settings: LaserSettings

    var body: some View {
        HStack(alignment: .bottom, spacing: 14) {
            LaserField(title: String(localized: "Start from look")) {
                MenuChoice(options: settings.looks.map(\.id), selection: bench.sourceID ?? UUID(), label: lookName) { bench.pick($0) }
                    .help("Loads a copy of a saved look onto the bench. The saved look changes only when you press Update look.")
            }
            LaserField(title: String(localized: "Name")) {
                TextField(String(localized: "Name of the look"), text: $bench.draft.name)
                    .textFieldStyle(.roundedBorder).frame(width: 190)
            }
            LaserField(title: String(localized: "When it lights")) {
                MenuChoice(options: LaserGate.menuOrder, selection: bench.draft.gate, label: \.title) { bench.draft.gate = $0 }
                    .help("Used when a pad plays the look. On the bench the laser is always lit, so you can see what you edit.")
            }
            Spacer(minLength: 8)
            Toggle(isOn: $bench.live) {
                Text("Live").font(.system(size: 13, weight: .semibold))
            }
            .toggleStyle(.switch).tint(Theme.amber)
            .help("On: the laser shows the bench instead of the pad's look, on the stage and on the real unit if the lights are on.")
        }
    }

    private func lookName(_ id: UUID) -> String {
        settings.look(id: id)?.name ?? String(localized: "New look")
    }
}

/// Update, Save as new, default, pads and Delete.
private struct BenchActions: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var bench: LaserBenchModel
    let settings: LaserSettings
    @State private var confirmDelete = false

    var body: some View {
        let saved = bench.sourceID.flatMap { settings.look(id: $0) }
        let isDefault = saved != nil && settings.defaultLook == saved?.id
        HStack(spacing: 8) {
            Button("Update look") { bench.update() }
                .disabled(saved == nil || !bench.hasUnsavedChanges)
                .help("Saves the bench over the look it started from. Pads that play it change at once.")
            Button("Save as new look") { bench.saveAsNew() }
                .help("Keeps the look you started from and saves the bench as another look, under the name above.")
            Button(isDefault ? String(localized: "Default look ✓") : String(localized: "Set as default")) {
                if let saved { model.setDefaultLaserLook(saved.id) }
            }
            .disabled(saved == nil || isDefault)
            .help("The default look plays on every pad without a look of its own, and on personal scenes.")
            if let saved { BenchPadMenu(look: saved, settings: settings) }
            Button("Delete", role: .destructive) { confirmDelete = true }
                .disabled(saved == nil || settings.looks.count <= 1)
                .help("Deletes the saved look. Pads that played it go back to the default look. The last look cannot be deleted.")
            Spacer(minLength: 8)
            if bench.hasUnsavedChanges {
                Text("Not saved").font(.system(size: 12)).foregroundStyle(Theme.warn)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .confirmationDialog(
            "Delete the look “\(String(describing: saved?.name ?? ""))”?", isPresented: $confirmDelete
        ) {
            Button("Delete", role: .destructive) { bench.delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Pads that played it go back to the default look.")
        }
    }
}

/// Ticks the pads of the selected bank that play the saved look.
private struct BenchPadMenu: View {
    @EnvironmentObject private var model: AppModel
    let look: LaserLook
    let settings: LaserSettings

    var body: some View {
        let bank = model.sceneBank
        Menu {
            Section(String(localized: "Pads of \(model.sceneBankInfo.name)")) {
                ForEach(model.sceneBankInfo.pads) { slot in
                    let plays = settings.assignedLookID(bank: bank, slot: slot) == look.id
                    Button {
                        model.assignLaserLook(plays ? nil : look.id, to: LaserPad(bank: bank, slot: slot))
                    } label: {
                        if plays { Label(model.sceneTitle(slot), systemImage: "checkmark") } else { Text(model.sceneTitle(slot)) }
                    }
                }
            }
        } label: {
            Text("Use on pad")
        }
        .fixedSize()
        .help("Choose the pads that play this saved look. A ticked pad plays it; untick it to go back to the default look.")
    }
}

/// One line on what the laser can show right now.
private struct BenchStatusNote: View {
    @EnvironmentObject private var controls: LiveState
    let hasLaser: Bool
    let live: Bool

    var body: some View {
        let s = controls.snapshot
        if let note = text(s) {
            Label(note.text, systemImage: note.symbol)
                .font(.system(size: 12)).foregroundStyle(note.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func text(_ s: EngineSnapshot) -> (text: String, symbol: String, color: Color)? {
        if !hasLaser {
            let text = String(
                localized:
                    "No laser in the patch: you can build looks, but nothing shows until you load Setup → Lights → Ready-made rigs → Laser only."
            )
            return (text, "exclamationmark.circle", Theme.warn)
        }
        if !live {
            return (String(localized: "Live is off: the laser plays the pad's look, not the bench."), "pause.circle", Theme.secondary)
        }
        if s.blackout {
            return (String(localized: "Blackout is on: the laser stays dark until you resume (B)."), "moon.fill", Theme.bad)
        }
        if s.master <= 0 {
            return (String(localized: "Master brightness is at 0: the laser stays dark."), "exclamationmark.circle", Theme.warn)
        }
        if !(s.armed && s.sending) {
            return (String(localized: "The lights are off: the bench shows on the stage preview only."), "eye", Theme.secondary)
        }
        return (String(localized: "The lights are on: the real laser shows the bench."), "bolt.fill", Theme.good)
    }
}

// MARK: - Channels

private struct BenchChannels: View {
    @ObservedObject var bench: LaserBenchModel
    let profile: FixtureProfile
    @State private var showAll = false

    var body: some View {
        let layers = profile.laser?.layers.indices.map { $0 } ?? []
        let rest = profile.laserOtherChannels
        VStack(alignment: .leading, spacing: 14) {
            ForEach(layers, id: \.self) { layer in
                let title = String(localized: "Main controls · \(LaserReadout.layerTitle(layer))")
                BenchSection(title: title, channels: profile.laserMainChannels(layer: layer), bench: bench, profile: profile)
            }
            if !rest.isEmpty {
                DisclosureGroup(isExpanded: $showAll) {
                    // Built only while open: the rows of the main controls stay cheap.
                    if showAll { BenchRows(channels: rest, bench: bench, profile: profile).padding(.top, 6) }
                } label: {
                    Text(layers.isEmpty ? String(localized: "All channels") : String(localized: "All other channels"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
            }
        }
    }
}

private struct BenchSection: View {
    let title: String
    let channels: [Int]
    @ObservedObject var bench: LaserBenchModel
    let profile: FixtureProfile

    var body: some View {
        Panel(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(verbatim: title)
                BenchRows(channels: channels, bench: bench, profile: profile)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct BenchRows: View {
    let channels: [Int]
    @ObservedObject var bench: LaserBenchModel
    let profile: FixtureProfile

    var body: some View {
        let colors = profile.laserColorChannels
        VStack(alignment: .leading, spacing: 0) {
            ForEach(channels, id: \.self) { number in
                if let channel = profile.channel(number) {
                    BenchChannelRow(
                        number: number, channel: channel, setting: bench.draft.setting(channel: number, profile: profile),
                        allowsSceneColor: colors.contains(number), gateOn: profile.gateOnValue(channel: number), now: bench.now,
                        onChange: { bench.set($0, channel: number, profile: profile) }
                    )
                    .equatable()
                    if number != channels.last { Divider().overlay(Theme.stroke) }
                }
            }
        }
    }
}

extension ControlSetting.Mode {
    var title: String {
        switch self {
        case .fixed: return String(localized: "Fixed")
        case .steps: return String(localized: "Steps on the beat")
        case .energy: return String(localized: "Follows Energy")
        case .sceneColor: return String(localized: "Follows scene colour")
        }
    }
}

/// One channel: number, name, how it is set, and the editor of that mode. Redrawn only when its own
/// setting changes (`.equatable()`), not for every edit of another channel.
private struct BenchChannelRow: View, Equatable {
    let number: Int
    let channel: ChannelDefinition
    let setting: ControlSetting
    let allowsSceneColor: Bool
    /// What the on/off switch of a gate channel writes for "on".
    let gateOn: UInt8
    let now: LaserBenchNow
    let onChange: (ControlSetting) -> Void

    nonisolated static func == (a: BenchChannelRow, b: BenchChannelRow) -> Bool {
        a.number == b.number && a.setting == b.setting && a.channel == b.channel && a.allowsSceneColor == b.allowsSceneColor
            && a.gateOn == b.gateOn
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("\(number)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.secondary)
                    .frame(width: 26, height: 20)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(Color.white.opacity(0.06)))
                Text(channel.name ?? String(localized: "Channel \(String(describing: number))"))
                    .font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 8)
                if setting.mode != .fixed { BenchNowLabel(now: now, number: number, channel: channel) }
                MenuChoice(options: modes, selection: setting.mode, label: \.title) { mode in
                    onChange(setting.converted(to: mode, current: currentValue, channel: channel))
                }
                .controlSize(.small)
                .accessibilityLabel("How channel \(String(describing: number)) is set")
            }
            editor
        }
        .padding(.vertical, 8)
    }

    private var modes: [ControlSetting.Mode] {
        ControlSetting.Mode.allCases.filter { $0 != .sceneColor || allowsSceneColor }
    }

    /// What the channel sends now, to start another mode from.
    private var currentValue: UInt8 {
        if case .fixed(let value) = setting { return value }
        let index = number - 1
        return index >= 0 && index < now.bytes.count ? now.bytes[index] : channel.value
    }

    @ViewBuilder private var editor: some View {
        switch setting {
        case .fixed(let value):
            BenchValueLine(
                caption: nil, value: value, channel: channel, gateOn: channel.gate == true ? gateOn : nil,
                onChange: { onChange(.fixed($0)) })
        case .steps(let values, let everyBeats):
            BenchStepsEditor(values: values, everyBeats: everyBeats, channel: channel, setting: setting, onChange: onChange)
        case .energy(let low, let high):
            BenchValueLine(
                caption: String(localized: "Energy at 0"), value: low, channel: channel, gateOn: nil,
                onChange: { onChange(.energy(low: $0, high: high)) })
            BenchValueLine(
                caption: String(localized: "Energy at 100"), value: high, channel: channel, gateOn: nil,
                onChange: { onChange(.energy(low: low, high: $0)) })
        case .sceneColor:
            Text("Picks the laser colour nearest to the scene's colour. The bench has no scene, so here it shows white.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "now 13 · One pattern per value" for a channel that moves by itself.
private struct BenchNowLabel: View {
    @ObservedObject var now: LaserBenchNow
    let number: Int
    let channel: ChannelDefinition

    var body: some View {
        let index = number - 1
        if index >= 0, index < now.bytes.count {
            let value = now.bytes[index]
            Text("now \(String(describing: value)) · \(LaserReadout.describe(channel, value: value))")
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.amber.opacity(0.9))
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: 260, alignment: .trailing)
        }
    }
}

/// A 0–255 slider with a number field and the label of the range the value falls in. A gate channel
/// gets an on/off switch that writes 0 or the channel's on value.
private struct BenchValueLine: View {
    let caption: String?
    let value: UInt8
    let channel: ChannelDefinition
    let gateOn: UInt8?
    var onRemove: (() -> Void)?
    let onChange: (UInt8) -> Void

    var body: some View {
        let slider = Binding<Double>(get: { Double(value) }, set: { onChange(UInt8(min(255, max(0, $0.rounded())))) })
        let field = Binding<Int>(get: { Int(value) }, set: { onChange(UInt8(clamping: $0)) })
        HStack(spacing: 10) {
            if let caption {
                Text(caption).font(.system(size: 11.5)).foregroundStyle(Theme.secondary).frame(width: 92, alignment: .leading)
            }
            if let gateOn {
                Toggle(isOn: Binding(get: { value != 0 }, set: { onChange($0 ? gateOn : 0) })) { Text("On") }
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    .help("Switches this layer on or off.")
                    .accessibilityLabel(channel.name ?? String(localized: "On/off"))
            }
            Slider(value: slider, in: 0...255).tint(Theme.amber)
                .frame(minWidth: 150)
                .accessibilityLabel(caption ?? channel.name ?? String(localized: "Value"))
                .accessibilityValue("\(String(describing: value))")
            TextField("0–255", value: field, format: .number)
                .textFieldStyle(.roundedBorder).frame(width: 52).monospacedDigit().multilineTextAlignment(.trailing)
            Text(channel.label(for: value))
                .font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                .lineLimit(2).frame(width: 230, alignment: .leading)
                .help(channel.label(for: value))
            if let onRemove {
                Button(action: onRemove) { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .help("Remove this step")
                    .accessibilityLabel("Remove this step")
            }
        }
    }
}

/// The list of values a channel steps through, and how many beats each one lasts.
private struct BenchStepsEditor: View {
    let values: [UInt8]
    let everyBeats: Double
    let channel: ChannelDefinition
    let setting: ControlSetting
    let onChange: (ControlSetting) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("A new step every").font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                SegmentedChoice(
                    options: ControlSetting.beatOptions,
                    selection: Binding(
                        get: { ControlSetting.nearestBeatOption(everyBeats) }, set: { onChange(setting.withEveryBeats($0)) }),
                    label: ControlSetting.beatLabel
                )
                .frame(width: 250)
                .accessibilityLabel("Beats per step")
                Text("beats").font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
            }
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                BenchValueLine(
                    caption: String(localized: "Step \(String(describing: index + 1))"), value: value, channel: channel, gateOn: nil,
                    onRemove: values.count > 1 ? { onChange(setting.removingStep(at: index)) } : nil,
                    onChange: { onChange(setting.settingStep(at: index, to: Int($0))) })
            }
            Button {
                onChange(setting.addingStep(channel: channel))
            } label: {
                Label("Add step", systemImage: "plus")
            }
            .buttonStyle(.bordered).controlSize(.small)
            .disabled(values.count >= ControlSetting.maxSteps)
        }
    }
}
