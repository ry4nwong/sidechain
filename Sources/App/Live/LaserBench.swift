import AppKit
import SwiftUI
import SidechainCore
import SidechainEngine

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
            BenchLookBar(bench: bench, settings: model.laserSettings)
            BenchActions(bench: bench, settings: model.laserSettings)
            BenchStatusNote(hasLaser: model.patchedLaser != nil, live: bench.live)
            if let profile = model.laserBenchProfile {
                let names = model.laserNames
                BenchExploreLink(bench: bench, now: bench.now, profile: profile, names: names)
                ScrollView(.vertical) {
                    BenchChannels(bench: bench, profile: profile, names: names).padding(.trailing, 12)
                }
            } else {
                Text("No laser profile is installed, so there are no channels to show.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The app's own buttons and switches, as in Setup.
        .buttonStyle(ControlButtonStyle())
        .toggleStyle(SwitchStyle())
        .tint(Theme.amber)
    }
}

// MARK: - Top of the window

/// What the ways to set a control mean, one short sentence each.
private struct BenchModeHelp: View {
    var body: some View {
        line(String(localized: "Fixed"), String(localized: "the channel always sends the value you set."))
        line(String(localized: "Steps on the beat"), String(localized: "it jumps through your list of values in time with the music."))
        line(
            String(localized: "Slides on the beat"),
            String(localized: "it moves smoothly from each stop to the next, and back to the first."))
        line(
            String(localized: "Loops on the beat"),
            String(localized: "it moves smoothly to the last stop, then starts again at the first: a spin that keeps going one way."))
        line(
            String(localized: "Follows Energy"),
            String(localized: "it moves between two values as the Energy fader goes up, for example faster on the drop."))
    }

    private func line(_ term: String, _ meaning: String) -> some View {
        Text(term + ": ").fontWeight(.semibold).foregroundColor(Theme.secondary) + Text(meaning)
    }
}

/// Look picker, name, when it lights, and the Live switch.
private struct BenchLookBar: View {
    @ObservedObject var bench: LaserBenchModel
    let settings: LaserSettings

    var body: some View {
        HStack(alignment: .bottom, spacing: 14) {
            LaserField(title: String(localized: "Start from look")) {
                Dropdown(
                    options: settings.looks.map(\.id),
                    selection: Binding(get: { bench.sourceID ?? UUID() }, set: { bench.pick($0) }), label: lookName,
                    title: String(localized: "Start from look")
                )
                .frame(width: 170)
                .help("Loads a copy of a saved look onto the bench. The saved look changes only when you press Update look.")
            }
            LaserField(title: String(localized: "Name")) {
                TextField(String(localized: "Name of the look"), text: $bench.draft.name)
                    .fieldStyle().frame(width: 190)
            }
            LaserField(title: String(localized: "When it lights")) {
                Dropdown(
                    options: LaserGate.menuOrder, selection: Binding(get: { bench.draft.gate }, set: { bench.draft.gate = $0 }),
                    label: \.title, title: String(localized: "When it lights")
                )
                .frame(width: 210)
                .help("Used when a pad plays the look. On the bench the laser is always lit, so you can see what you edit.")
            }
            Spacer(minLength: 8)
            Toggle(isOn: $bench.live) {
                Text("Live").font(.system(size: 13, weight: .semibold))
            }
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
        .pointer()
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

// MARK: - Explore

/// Reads the bench for `BenchExplore`: which channel is explored, what it sends now and its names.
private struct BenchExploreLink: View {
    @ObservedObject var bench: LaserBenchModel
    /// Observed for a channel that moves by itself: its value changes without the draft changing.
    @ObservedObject var now: LaserBenchNow
    let profile: FixtureProfile
    let names: LaserNames

    var body: some View {
        if let number = bench.exploredChannel(profile: profile), let channel = profile.channel(number) {
            let value = bench.value(channel: number, profile: profile)
            let context = bench.context(channel: number, profile: profile)
            let entries = names.entries(channel: number, scope: context.scope)
            BenchExplore(
                choices: choices, channel: number, value: value,
                words: LaserWording.value(value, channel: number, definition: channel, names: names, context: context),
                entries: entries, band: names.band(channel: number, value: value, scope: context.scope),
                bandName: names.name(channel: number, value: value, scope: context.scope),
                last: context.lastValue, byName: !entries.isEmpty,
                walking: bench.walking, walkStep: bench.walkStep, walkSeconds: bench.walkSeconds,
                pick: {
                    bench.stopWalk(); bench.exploring = $0
                },
                hold: { bench.hold($0, profile: profile) },
                step: {
                    bench.stopWalk(); bench.nudge($0, fine: false, profile: profile)
                },
                toggleWalk: { bench.toggleWalk() },
                setWalkStep: { bench.walkStep = $0 },
                setWalkSeconds: { bench.walkSeconds = $0 },
                name: { bench.name($0, profile: profile) })
        }
    }

    /// Every control channel: the plain controls of the layers first, by their plain names, then the rest.
    private var choices: [BenchExplore.Choice] {
        var out: [BenchExplore.Choice] = []
        var listed = Set<Int>()
        let layers = profile.laser?.layers ?? []
        for layer in layers.indices {
            for control in profile.laserSimpleControls(layer: layer) where listed.insert(control.channel).inserted {
                let title = layers.count > 1 ? "\(control.role.title) · \(LaserReadout.layerTitle(layer))" : control.role.title
                out.append(.init(channel: control.channel, title: title))
            }
        }
        for number in profile.channels.indices.map({ $0 + 1 }) where profile.channel(number)?.kind == .control {
            guard listed.insert(number).inserted else { continue }
            let name = profile.channel(number)?.name ?? String(localized: "Channel \(String(describing: number))")
            out.append(.init(channel: number, title: "\(number) · \(name)"))
        }
        return out
    }
}

/// The Explore strip, drawn from plain values: one control held still on one value, stepped by hand
/// or walked by the bench, and the name of what that value shows.
struct BenchExplore: View {
    struct Choice: Hashable {
        let channel: Int
        let title: String
    }

    let choices: [Choice]
    let channel: Int
    let value: UInt8
    /// What the value shows: the user's name for it, else the profile's words.
    let words: String
    /// The names of this channel, ascending.
    let entries: [LaserNames.Entry]
    /// The values the name over the current value covers; nil where no name reaches.
    let band: ClosedRange<UInt8>?
    let bandName: String?
    /// The highest value worth stepping to (the last pattern of a library, else 255).
    var last: UInt8 = 255
    /// ◀ and ▶ go from name to name: the control has names.
    var byName = false
    let walking: Bool
    let walkStep: Int
    let walkSeconds: Double
    let pick: (Int) -> Void
    let hold: (UInt8) -> Void
    let step: (Int) -> Void
    let toggleWalk: () -> Void
    let setWalkStep: (Int) -> Void
    let setWalkSeconds: (Double) -> Void
    /// Names the band that starts at the current value; "" removes the name over it.
    let name: (String) -> Void

    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        Panel(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    SectionLabel("Explore")
                    Text(
                        "Step through one control and name what you see. A name runs on until the next one: name only where the picture changes."
                    )
                    .font(.system(size: 11.5)).foregroundStyle(Theme.tertiary).lineLimit(1)
                }
                stepper
                naming
                if !entries.isEmpty { chips }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { text = bandName ?? "" }
        // A new value or channel: the box shows the name over it, unless the user is typing one.
        .onChange(of: value) { _, _ in if !typing { text = bandName ?? "" } }
        .onChange(of: channel) { _, _ in text = bandName ?? "" }
        .onChange(of: bandName) { _, new in if !typing { text = new ?? "" } }
    }

    /// The control, its value with a step back and forward, and the walk.
    private var stepper: some View {
        HStack(spacing: 8) {
            Dropdown(
                options: choices.map(\.channel), selection: Binding(get: { channel }, set: pick),
                label: { number in choices.first { $0.channel == number }?.title ?? "" }, title: String(localized: "Control")
            )
            .frame(width: 200)
            Button {
                step(-1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .help(
                byName
                    ? String(localized: "To the name before (←). Shift for a single value.")
                    : String(localized: "One value back (←). Shift for ten.")
            )
            .accessibilityLabel(byName ? String(localized: "The name before") : String(localized: "One value back"))
            .disabled(value == 0)
            // `hold` keeps a typed number inside the values the control has (0…`last`).
            TextField(
                "0–\(String(describing: last))", value: Binding(get: { Int(value) }, set: { hold(UInt8(clamping: $0)) }),
                format: .number
            )
            .fieldStyle().frame(width: 54).monospacedDigit().multilineTextAlignment(.center)
            .accessibilityLabel("Value")
            Button {
                step(1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .help(
                byName
                    ? String(localized: "To the next name (→). Shift for a single value.")
                    : String(localized: "One value on (→). Shift for ten.")
            )
            .accessibilityLabel(byName ? String(localized: "The next name") : String(localized: "One value on"))
            .disabled(value >= last)
            Text(words).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 8)
            Button(action: toggleWalk) {
                Label(walking ? String(localized: "Pause") : String(localized: "Walk"), systemImage: walking ? "pause.fill" : "play.fill")
            }
            .buttonStyle(ControlButtonStyle(kind: walking ? .accent(Theme.amber) : .normal))
            .help("Steps through the values by itself, so you can watch. It stops at 255.")
            Dropdown(
                options: LaserWalk.stepOptions, selection: Binding(get: { walkStep }, set: setWalkStep),
                label: { String(localized: "\(String(describing: $0)) at a time") }, title: String(localized: "Values per step")
            )
            .frame(width: 112)
            Dropdown(
                options: LaserWalk.secondOptions, selection: Binding(get: { walkSeconds }, set: setWalkSeconds),
                label: { String(localized: "every \(String(describing: Int($0))) s") }, title: String(localized: "Seconds per step")
            )
            .frame(width: 100)
        }
    }

    /// The name of what the value shows.
    private var naming: some View {
        HStack(spacing: 8) {
            TextField(String(localized: "Name what you see, e.g. dolphin"), text: $text)
                .fieldStyle().frame(width: 230)
                .focused($typing)
                .onSubmit(save)
            Button(band?.lowerBound == value ? String(localized: "Rename") : String(localized: "Name from here"), action: save)
                // Already called that, here or from an earlier value on: there is nothing to add.
                .disabled(LaserNames.cleanName(text).isEmpty || LaserNames.cleanName(text) == bandName)
                .help("Gives this value, and the ones after it up to the next name, the name in the box.")
            if bandName != nil {
                Button("Remove name") {
                    text = ""
                    name("")
                }
                .help("Removes the name over this value.")
            }
            Text(hint).font(.system(size: 11.5)).foregroundStyle(Theme.tertiary).lineLimit(1)
        }
    }

    private func save() {
        guard !LaserNames.cleanName(text).isEmpty else { return }
        name(text)
        typing = false
    }

    private var hint: String {
        guard let band, let bandName else { return String(localized: "No name for this value yet.") }
        return String(
            localized: "“\(bandName)” runs from \(String(describing: band.lowerBound)) to \(String(describing: band.upperBound)).")
    }

    /// The names given so far: a press jumps to where that one starts.
    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(entries, id: \.value) { entry in
                    let current = band?.lowerBound == entry.value
                    Button {
                        hold(entry.value)
                    } label: {
                        HStack(spacing: 5) {
                            Text(verbatim: entry.name)
                            Text(verbatim: "\(entry.value)").monospacedDigit().foregroundStyle(
                                current ? Color.black.opacity(0.6) : Theme.tertiary)
                        }
                    }
                    .buttonStyle(ControlButtonStyle(kind: current ? .accent(Theme.amber) : .normal))
                    .help("Jump to where “\(entry.name)” starts.")
                }
            }
        }
    }
}

// MARK: - Channels

/// The first layer's plain controls; everything else of the laser under "Show all channels".
private struct BenchChannels: View {
    @ObservedObject var bench: LaserBenchModel
    let profile: FixtureProfile
    let names: LaserNames
    @State private var showAll = false

    var body: some View {
        let layers = profile.laser?.layers.indices.map { $0 } ?? []
        let rest = profile.laserOtherChannels
        VStack(alignment: .leading, spacing: 14) {
            if let first = layers.first { BenchLayer(layer: first, bench: bench, profile: profile, names: names) }
            if layers.count > 1 || !rest.isEmpty {
                DisclosureGroup(isExpanded: $showAll) {
                    // Built only while open: the plain controls stay cheap.
                    if showAll {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(layers.dropFirst(), id: \.self) { layer in
                                BenchLayer(layer: layer, bench: bench, profile: profile, names: names)
                            }
                            if !rest.isEmpty {
                                BenchSection(
                                    title: layers.isEmpty ? String(localized: "All channels") : String(localized: "All other channels"),
                                    channels: rest, bench: bench, profile: profile, names: names)
                            }
                        }
                        .padding(.top, 8)
                    }
                } label: {
                    Text(layers.isEmpty ? String(localized: "All channels") : String(localized: "Show all channels"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
            }
            MoreInfo { BenchModeHelp() }
        }
    }
}

/// One layer: its switch beside the title, then its plain controls (`FixtureProfile.laserSimpleControls`).
struct BenchLayer: View {
    let layer: Int
    @ObservedObject var bench: LaserBenchModel
    let profile: FixtureProfile
    let names: LaserNames

    var body: some View {
        let colors = profile.laserColorChannels
        let explored = bench.exploredChannel(profile: profile)
        Panel(padding: 14) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 12) {
                    SectionLabel(verbatim: LaserReadout.layerTitle(layer))
                    Spacer()
                    power
                }
                .frame(minHeight: Theme.Height.control)
                let controls = profile.laserSimpleControls(layer: layer)
                ForEach(controls, id: \.channel) { control in
                    if let channel = profile.channel(control.channel) {
                        BenchSimpleRow(
                            title: title(control.role), role: control.role, number: control.channel, channel: channel,
                            setting: bench.draft.setting(channel: control.channel, profile: profile), names: names,
                            context: bench.context(channel: control.channel, profile: profile),
                            sets: control.role == .group ? (profile.laser?.layers[layer].patternSets ?? []) : [],
                            exploring: explored == control.channel, allowsSceneColor: colors.contains(control.channel),
                            gateOn: profile.gateOnValue(channel: control.channel), now: bench.now,
                            onChange: { change($0, control) },
                            explore: {
                                bench.stopWalk()
                                bench.exploring = control.channel
                            })
                        if control.channel != controls.last?.channel { Divider().overlay(Theme.stroke) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The group channel of a layer whose libraries are known is the choice between them: "Pattern type".
    private func title(_ role: LaserLayerMap.Role) -> String {
        role == .group && !(profile.laser?.layers[layer].patternSets ?? []).isEmpty ? String(localized: "Pattern type") : role.title
    }

    /// Stores a control's setting. Choosing another library moves every pattern the new library does
    /// not have back to its first one, also the patterns of a list of steps, a slide or an Energy range.
    private func change(_ setting: ControlSetting, _ control: (role: LaserLayerMap.Role, channel: Int)) {
        bench.set(setting, channel: control.channel, profile: profile)
        guard control.role == .group, let map = profile.laser?.layers[layer] else { return }
        let last = bench.context(channel: map.pattern, profile: profile).lastValue
        let pattern = bench.draft.setting(channel: map.pattern, profile: profile)
        let fitted = pattern.limited(to: last)
        if fitted != pattern { bench.set(fitted, channel: map.pattern, profile: profile) }
    }

    /// The layer's on/off channel as a switch: it writes 0 or the channel's "on" value.
    @ViewBuilder private var power: some View {
        if let number = profile.laser?.layers[layer].power, profile.channel(number)?.kind == .control {
            let on = profile.gateOnValue(channel: number)
            let lit: Bool = {
                if case .fixed(let value) = bench.draft.setting(channel: number, profile: profile) { return value != 0 }
                return true
            }()
            Toggle(isOn: Binding(get: { lit }, set: { bench.set(.fixed($0 ? on : 0), channel: number, profile: profile) })) { EmptyView() }
                .help("Switches this layer on or off.")
                .accessibilityLabel(String(localized: "\(LaserReadout.layerTitle(layer)) on or off"))
        }
    }
}

/// One plain control: its name, its value as a slider (and as a list of the user's names once there
/// are some), and two buttons: Explore, to step through it on the strip above, and Animate, to make
/// it move by itself.
private struct BenchSimpleRow: View {
    let title: String
    let role: LaserLayerMap.Role
    let number: Int
    let channel: ChannelDefinition
    let setting: ControlSetting
    let names: LaserNames
    /// The pattern library the control is in, for the pattern control of a layer that has libraries.
    let context: LaserContext
    /// The libraries to choose between, for the group control of such a layer; empty otherwise.
    let sets: [LaserPatternSet]
    let exploring: Bool
    let allowsSceneColor: Bool
    let gateOn: UInt8
    let now: LaserBenchNow
    let onChange: (ControlSetting) -> Void
    let explore: () -> Void

    /// The ways to animate the control are open under the row.
    @State private var animating = false

    /// The row is the pair of buttons that chooses a pattern library. Not when a saved look animates
    /// that channel: the row then needs Animate to turn it back into a plain choice.
    private var isLibraryChoice: Bool { role == .group && !sets.isEmpty && setting.mode == .fixed }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).frame(width: 132, alignment: .leading)
                if case .fixed(let value) = setting, !animating {
                    still(value)
                } else {
                    // A control that moves by itself reads as a sentence: there is no one value to set.
                    Text(LaserWording.sentence(setting, channel: number, definition: channel, names: names, context: context))
                        .font(.system(size: 12.5)).foregroundStyle(setting.mode == .fixed ? Theme.secondary : Theme.amber)
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                }
                // A choice between two libraries has no values to step through and nothing to animate.
                if !isLibraryChoice {
                    Button(action: explore) {
                        Label("Explore", systemImage: "scope")
                    }
                    .buttonStyle(ControlButtonStyle(kind: exploring ? .accent(Theme.amber) : .normal))
                    .help("Step through this control on the Explore strip above.")
                    Button {
                        animating.toggle()
                    } label: {
                        Label("Animate", systemImage: "waveform.path")
                    }
                    .buttonStyle(ControlButtonStyle(kind: setting.mode != .fixed ? .accent(Theme.lavender) : .normal))
                    .help("Make this control move by itself: step through values on the beat, or follow Energy.")
                }
            }
            if animating {
                BenchChannelRow(
                    number: number, channel: channel, setting: setting, names: names, context: context,
                    allowsSceneColor: allowsSceneColor, gateOn: gateOn, now: now, onChange: onChange
                )
                .equatable()
                .padding(.horizontal, 10)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Color.black.opacity(0.22)))
            }
        }
        .padding(.vertical, 7)
    }

    /// A fixed value. The choice of library is a pair of buttons; a pattern is a list of the user's
    /// names, or a number to step through where a library has none; every other control is a slider
    /// (with the list of names once it has some), the number and what it shows.
    @ViewBuilder private func still(_ value: UInt8) -> some View {
        let entries = names.entries(channel: number, scope: context.scope)
        if role == .group, !sets.isEmpty {
            // What the channel sends chooses a library: the one whose value is the highest at or under it.
            let current = (sets.last { $0.value <= value } ?? sets[0]).value
            SegmentedChoice(
                options: sets.map(\.value), selection: Binding(get: { current }, set: { onChange(.fixed($0)) })
            ) { chosen in
                sets.first { $0.value == chosen }?.name ?? ""
            }
            .frame(width: CGFloat(sets.count) * 130)
            Spacer(minLength: 8)
        } else if role == .pattern, context.library != nil {
            if entries.isEmpty {
                stepper(value)
            } else {
                nameList(value, entries).frame(width: 240)
            }
            Spacer(minLength: 8)
        } else {
            if !entries.isEmpty { nameList(value, entries).frame(width: 150) }
            Slider(
                value: Binding(get: { Double(value) }, set: { onChange(.fixed(UInt8(min(255, max(0, $0.rounded()))))) }), in: 0...255
            )
            .frame(minWidth: 120)
            .accessibilityLabel(title)
            .accessibilityValue("\(String(describing: value))")
            TextField("0–255", value: Binding(get: { Int(value) }, set: { onChange(.fixed(UInt8(clamping: $0))) }), format: .number)
                .fieldStyle().frame(width: 52).monospacedDigit().multilineTextAlignment(.trailing)
            Text(LaserWording.value(value, channel: number, definition: channel, names: names, context: context))
                .font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                .lineLimit(1).frame(width: 170, alignment: .leading)
                .help(channel.label(for: value))
        }
    }

    /// The user's names for the control as a list: choosing one sends the value its band starts at.
    private func nameList(_ value: UInt8, _ entries: [LaserNames.Entry]) -> some View {
        // A value under the first name has none: the list then shows that, and choosing it does nothing.
        let named = names.entry(channel: number, value: value, scope: context.scope)?.value
        let options: [UInt8?] = (named == nil ? [UInt8?.none] : []) + entries.map { UInt8?.some($0.value) }
        return Dropdown(
            options: options,
            selection: Binding(get: { named }, set: { start in if let start { onChange(.fixed(start)) } }),
            label: { start in
                guard let start else { return String(localized: "Not named") }
                return entries.first { $0.value == start }?.name ?? ""
            },
            title: title)
    }

    /// A pattern of a library without names: its number, with a step back and forward.
    private func stepper(_ value: UInt8) -> some View {
        let last = context.lastValue
        return HStack(spacing: 8) {
            Button {
                onChange(.fixed(LaserWalk.value(value, movedBy: -1)))
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(value == 0)
            .accessibilityLabel("The pattern before")
            TextField(
                "0–\(String(describing: last))",
                value: Binding(get: { Int(value) }, set: { onChange(.fixed(UInt8(min(Int(last), max(0, $0))))) }), format: .number
            )
            .fieldStyle().frame(width: 54).monospacedDigit().multilineTextAlignment(.center)
            .accessibilityLabel(title)
            Button {
                onChange(.fixed(min(last, LaserWalk.value(value, movedBy: 1))))
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(value >= last)
            .accessibilityLabel("The next pattern")
            Text("of \(String(describing: Int(last) + 1))").font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
        }
    }
}

/// Every channel of a list as a full row, under a title: for the channels that are no plain control.
private struct BenchSection: View {
    let title: String
    let channels: [Int]
    @ObservedObject var bench: LaserBenchModel
    let profile: FixtureProfile
    let names: LaserNames

    var body: some View {
        Panel(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(verbatim: title)
                BenchRows(channels: channels, bench: bench, profile: profile, names: names)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct BenchRows: View {
    let channels: [Int]
    @ObservedObject var bench: LaserBenchModel
    let profile: FixtureProfile
    let names: LaserNames

    var body: some View {
        let colors = profile.laserColorChannels
        VStack(alignment: .leading, spacing: 0) {
            ForEach(channels, id: \.self) { number in
                if let channel = profile.channel(number) {
                    BenchChannelRow(
                        number: number, channel: channel, setting: bench.draft.setting(channel: number, profile: profile),
                        names: names, allowsSceneColor: colors.contains(number), gateOn: profile.gateOnValue(channel: number),
                        now: bench.now, onChange: { bench.set($0, channel: number, profile: profile) }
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
        case .glide: return String(localized: "Slides on the beat")
        case .loop: return String(localized: "Loops on the beat")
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
    /// The user's names for what the values show.
    let names: LaserNames
    /// The pattern library the channel is in, for a pattern channel (`LaserContext`).
    var context = LaserContext.none
    let allowsSceneColor: Bool
    /// What the on/off switch of a gate channel writes for "on".
    let gateOn: UInt8
    let now: LaserBenchNow
    let onChange: (ControlSetting) -> Void

    nonisolated static func == (a: BenchChannelRow, b: BenchChannelRow) -> Bool {
        a.number == b.number && a.setting == b.setting && a.channel == b.channel && a.allowsSceneColor == b.allowsSceneColor
            && a.gateOn == b.gateOn && a.names == b.names && a.context == b.context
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
                if setting.mode != .fixed { BenchNowLabel(now: now, number: number, channel: channel, names: names, context: context) }
                Dropdown(
                    options: modes,
                    selection: Binding(
                        get: { setting.mode },
                        set: { mode in onChange(setting.converted(to: mode, current: currentValue, channel: channel)) }),
                    label: \.title, title: String(localized: "How channel \(String(describing: number)) is set")
                )
                .frame(width: 170)
            }
            editor
        }
        .padding(.vertical, 8)
    }

    private var modes: [ControlSetting.Mode] {
        ControlSetting.Mode.allCases.filter { $0 != .sceneColor || allowsSceneColor }
    }

    /// What a value shows: the user's name for it, else the profile's words.
    private func words(_ value: UInt8) -> String {
        LaserWording.value(value, channel: number, definition: channel, names: names, context: context)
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
                caption: nil, value: value, words: words(value), channel: channel, gateOn: channel.gate == true ? gateOn : nil,
                onChange: { onChange(.fixed($0)) })
        case .steps(let values, let everyBeats):
            BenchStepsEditor(
                values: values, everyBeats: everyBeats, slides: false, channel: channel, setting: setting, words: words,
                onChange: onChange)
        case .glide(let values, let everyBeats), .loop(let values, let everyBeats):
            BenchStepsEditor(
                values: values, everyBeats: everyBeats, slides: true, channel: channel, setting: setting, words: words,
                onChange: onChange)
        case .energy(let low, let high):
            BenchValueLine(
                caption: String(localized: "Energy at 0"), value: low, words: words(low), channel: channel, gateOn: nil,
                onChange: { onChange(.energy(low: $0, high: high)) })
            BenchValueLine(
                caption: String(localized: "Energy at 100"), value: high, words: words(high), channel: channel, gateOn: nil,
                onChange: { onChange(.energy(low: low, high: $0)) })
        case .sceneColor:
            Text("Picks the laser colour nearest to the scene's colour. The bench has no scene, so here it shows white.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "now 13 · Dolphin" for a channel that moves by itself.
private struct BenchNowLabel: View {
    @ObservedObject var now: LaserBenchNow
    let number: Int
    let channel: ChannelDefinition
    let names: LaserNames
    let context: LaserContext

    var body: some View {
        let index = number - 1
        if index >= 0, index < now.bytes.count {
            let value = now.bytes[index]
            Text(
                "now \(String(describing: value)) · \(LaserWording.value(value, channel: number, definition: channel, names: names, context: context))"
            )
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
    /// What the value shows: the user's name for it, else the profile's words.
    let words: String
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
                Toggle(isOn: Binding(get: { value != 0 }, set: { onChange($0 ? gateOn : 0) })) { EmptyView() }
                    .help("Switches this layer on or off.")
                    .accessibilityLabel(channel.name ?? String(localized: "On/off"))
            }
            Slider(value: slider, in: 0...255).tint(Theme.amber)
                .frame(minWidth: 150)
                .accessibilityLabel(caption ?? channel.name ?? String(localized: "Value"))
                .accessibilityValue("\(String(describing: value))")
            TextField("0–255", value: field, format: .number)
                .fieldStyle().frame(width: 52).monospacedDigit().multilineTextAlignment(.trailing)
            Text(words)
                .font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                .lineLimit(2).frame(width: 230, alignment: .leading)
                .help(channel.label(for: value))
            if let onRemove {
                Button(action: onRemove) { Image(systemName: "minus.circle").foregroundStyle(Theme.secondary) }
                    .buttonStyle(.plain).pointer()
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
    /// A slide or a loop: the control moves from each stop to the next instead of jumping.
    let slides: Bool
    let channel: ChannelDefinition
    let setting: ControlSetting
    /// What a value shows, in the user's names where there are some.
    let words: (UInt8) -> String
    let onChange: (ControlSetting) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(slides ? String(localized: "On to the next stop in") : String(localized: "A new step every"))
                    .font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                SegmentedChoice(
                    options: ControlSetting.beatOptions,
                    selection: Binding(
                        get: { ControlSetting.nearestBeatOption(everyBeats) }, set: { onChange(setting.withEveryBeats($0)) }),
                    label: ControlSetting.beatLabel
                )
                .frame(width: 250)
                .accessibilityLabel("Beats per step")
                Text("beats").font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                // In words: "every bar" says more than "4 beats".
                Text(verbatim: "· " + LaserWording.pace(everyBeats: everyBeats)).font(.system(size: 11.5)).foregroundStyle(Theme.amber)
            }
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                BenchValueLine(
                    caption: slides
                        ? String(localized: "Stop \(String(describing: index + 1))")
                        : String(localized: "Step \(String(describing: index + 1))"),
                    value: value, words: words(value),
                    channel: channel,
                    gateOn: nil,
                    onRemove: values.count > 1 ? { onChange(setting.removingStep(at: index)) } : nil,
                    onChange: { onChange(setting.settingStep(at: index, to: Int($0))) })
            }
            Button {
                onChange(setting.addingStep(channel: channel))
            } label: {
                Label(slides ? String(localized: "Add stop") : String(localized: "Add step"), systemImage: "plus")
            }
            .disabled(values.count >= ControlSetting.maxSteps)
        }
    }
}
