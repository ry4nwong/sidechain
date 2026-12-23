import SwiftUI
import SidechainCore
import SidechainEngine

private let small = Font.system(size: 12)
private let note = Font.system(size: 11.5)

/// Auto in Setup › Controller, shown while the beat source is Listen. Reads the app's state for
/// `AutoScenesPanel`.
/// Observes the listener (about thirty reports a second) and the model (changes only), never the 30 Hz
/// lighting frames.
struct AutoScenesSetup: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var tap: AudioTapListener

    var body: some View {
        // Listen hears music: the only time Auto judges it (`AppModel.autoScenesHearing`). This view
        // observes the listener, so it is read again with each of its reports.
        let hearing = model.autoScenesHearing
        let bank = model.sceneBankInfo
        // What the line next to the meter says, and the part of the track the meter highlights.
        let status = SoundLevelStatus(hearing: hearing, still: model.stillInSilenceAllowed, meter: tap.sound.level, level: model.autoLevel)
        return AutoScenesPanel(
            auto: model.prefs.autoScenes,
            pads: bank.pads,
            // The pads the selected bank shows, numbered like their keys.
            padName: { slot in "\(bank.key(for: slot)) · \(model.sceneTitle(slot))" },
            // A saved pad the bank does not show reads as the pad that stands in for it, which is the
            // one Auto starts.
            pad: { level in bank.pad(for: model.prefs.autoScenePads[level]) },
            // The listener keeps its last loudness through a silence; the meter shows what plays now.
            meter: hearing ? tap.sound.level : 0,
            thresholds: model.prefs.autoThresholds,
            reading: status.level,
            status: status.label,
            hearing: hearing,
            bass: hearing && tap.bassPresent,
            setAuto: { model.setAutoScenes($0) },
            setPad: { level, slot in
                var pads = model.prefs.autoScenePads
                pads[level] = slot
                model.setAutoScenePads(pads)
            },
            setThresholds: { model.setAutoThresholds($0) })
    }
}

/// Auto, drawn from plain values: the switch, the pad of each part of a track, and the loudness
/// meter whose two markers are dragged to set the thresholds.
struct AutoScenesPanel: View {
    let auto: Bool
    let pads: [SceneID]
    let padName: (SceneID) -> String
    let pad: (AutoLevel) -> SceneID
    /// The music's loudness on the meter, 0…1.
    let meter: Double
    let thresholds: AutoThresholds
    /// The part of the track Auto reads; nil while there is no music to judge.
    let reading: AutoLevel?
    let status: String
    let hearing: Bool
    let bass: Bool
    let setAuto: (Bool) -> Void
    let setPad: (AutoLevel, SceneID) -> Void
    let setThresholds: (AutoThresholds) -> Void

    var body: some View {
        SetupSection {
            SectionLabel("Auto scenes")
            Spacer()
            // The title names it: the switch stands alone, and is read out with its full name.
            Toggle(isOn: Binding(get: { auto }, set: setAuto)) { EmptyView() }
                .accessibilityLabel(String(localized: "Auto: the music picks the scene"))
        } content: {
            AutoPadChoices(pads: pads, padName: padName, pad: pad, setPad: setPad)
            HStack(spacing: 10) {
                AutoScenesMeter(level: meter, thresholds: thresholds, reading: reading, move: setThresholds)
                    .frame(width: 470, height: 34)
                BassLight(on: bass)
                Text(status).font(small).monospacedDigit().foregroundStyle(hearing ? Theme.secondary : Theme.tertiary).lineLimit(1)
            }
            HStack(spacing: 18) {
                marker(String(localized: "Build starts at"), .medium)
                marker(String(localized: "Drop starts at"), .drop)
                Button(String(localized: "Reset thresholds")) { setThresholds(AutoThresholds()) }
                    .disabled(thresholds == AutoThresholds())
                    .help("Puts both markers back where Sidechain starts with them.")
            }
            MoreInfo { AutoScenesNotes() }
        }
    }

    /// Where a marker stands, under the meter. The marker itself is dragged on the meter; here it is
    /// read out, and moved a step at a time by assistive technologies.
    private func marker(_ title: String, _ which: AutoThresholds.Marker) -> some View {
        let text = SoundLevelWording.threshold(thresholds.value(of: which))
        return HStack(spacing: 6) {
            Text(title).font(small).foregroundStyle(Theme.secondary)
            Text(text).font(small).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(text)
        .accessibilityAdjustableAction { direction in
            var next = thresholds
            next.set(which, to: thresholds.value(of: which) + (direction == .increment ? 0.01 : -0.01))
            setThresholds(next)
        }
    }
}

/// The pad each part of a track plays: three lists side by side. One view for every source that
/// tells Auto the part (Listen from the loudness, rekordbox from the bars).
struct AutoPadChoices: View {
    let pads: [SceneID]
    let padName: (SceneID) -> String
    let pad: (AutoLevel) -> SceneID
    let setPad: (AutoLevel, SceneID) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 14) {
            choice("Breakdown plays", .quiet)
            choice("Build plays", .medium)
            choice("Drop plays", .loud)
        }
    }

    private func choice(_ title: String.LocalizationValue, _ level: AutoLevel) -> some View {
        let name = String(localized: title)
        return VStack(alignment: .leading, spacing: Theme.Space.tight) {
            Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary).lineLimit(1).fixedSize()
            Dropdown(options: pads, selection: Binding(get: { pad(level) }, set: { setPad(level, $0) }), label: padName, title: name)
                .frame(width: 180)
        }
    }
}

/// Auto while rekordbox is the beat source. Reads the app's state for `RekordboxAutoPanel`.
struct RekordboxAutoSetup: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let bank = model.sceneBankInfo
        RekordboxAutoPanel(
            auto: model.prefs.autoScenes,
            pads: bank.pads,
            padName: { slot in "\(bank.key(for: slot)) · \(model.sceneTitle(slot))" },
            pad: { level in bank.pad(for: model.prefs.autoScenePads[level]) },
            energyAmount: model.prefs.audioEnergyAmount,
            setAuto: { model.setAutoScenes($0) },
            setPad: { level, slot in
                var pads = model.prefs.autoScenePads
                pads[level] = slot
                model.setAutoScenePads(pads)
            },
            setEnergy: { model.setAudioEnergyAmount($0) }
        ) {
            RekordboxStripSetup(listener: model.rekordbox)
        }
    }
}

/// Auto with rekordbox, drawn from plain values: the switch, the pad of each part of a track, the
/// loaded track bar by bar (`strip`: where the lines for a Drop are dragged) and how far a drop
/// pushes Energy. rekordbox's bars say which part plays.
struct RekordboxAutoPanel<Strip: View>: View {
    let auto: Bool
    let pads: [SceneID]
    let padName: (SceneID) -> String
    let pad: (AutoLevel) -> SceneID
    /// "Energy boost": 0 (off) … 1.
    let energyAmount: Double
    let setAuto: (Bool) -> Void
    let setPad: (AutoLevel, SceneID) -> Void
    let setEnergy: (Double) -> Void
    @ViewBuilder let strip: () -> Strip

    var body: some View {
        SetupSection {
            SectionLabel("Auto scenes")
            Spacer()
            Toggle(isOn: Binding(get: { auto }, set: setAuto)) { EmptyView() }
                .accessibilityLabel(String(localized: "Auto: the music picks the scene"))
        } content: {
            AutoPadChoices(pads: pads, padName: padName, pad: pad, setPad: setPad)
            strip()
            SettingSlider(
                title: String(localized: "Energy boost"), value: energyAmount, range: 0...1, step: 0.05, text: energyText, set: setEnergy)
            MoreInfo {
                Text(
                    "rekordbox says which part of the track plays, bar by bar: a drop is where bass and mids are both strong, the eight bars before it are the build."
                )
                Text("Energy boost: nothing in a breakdown, half of this amount in a build, all of it in a drop.")
            }
        }
    }

    private var energyText: String {
        let percent = Int((energyAmount * 100).rounded())
        // The percent sign stays out of the localized text: there it would be a format character.
        return percent == 0 ? String(localized: "Off") : String(localized: "Up to +\("\(percent) %")")
    }
}

/// The long explanations of Auto, under its "More info".
struct AutoScenesNotes: View {
    var body: some View {
        Text(
            "With Auto on, breakdowns, builds and drops each start the pad you choose here, from the bank selected in the main window. Press a scene pad, Stop or Build → Drop to take over; the Auto button in the top bar hands the choice back to the music."
        )
        Text(
            "The meter shows how loud the music really is: 100 % is the loudest a track can be (0 dB), 0 % is 30 dB below that. Move the two markers so breakdowns sit left of the first one and drops sit right of the second. A drop also needs bass: loud music without it counts as a build. If your music never reaches a marker, move the marker left. It works with Auto off too, so you can watch a track first."
        )
    }
}

/// Lit while the bass carries the music: a kick or a bass line, which a drop needs.
private struct BassLight: View {
    let on: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(on ? Theme.good : Theme.idle).frame(width: 8, height: 8)
                .shadow(color: on ? Theme.good.opacity(0.7) : .clear, radius: 4)
            Text("Bass").font(small).foregroundStyle(on ? Theme.secondary : Theme.tertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bass")
        .accessibilityValue(on ? String(localized: "on") : String(localized: "off"))
        .help("Lit while the music has bass: a kick or a bass line. A drop needs it. Loud music without bass counts as a build.")
    }
}

/// The music's true loudness (0…1 on the meter of `SoundReading.level`, left to right) over the
/// three zones of Auto, with the zone Auto reads now highlighted. The two thresholds are markers
/// with a handle: with `move`, the meter is their slider, and a press takes the nearer one.
struct AutoScenesMeter: View {
    let level: Double
    let thresholds: AutoThresholds
    /// The part of the track Auto reads; nil while there is no music to judge.
    let reading: AutoLevel?
    /// Called while a marker is dragged; nil draws a meter that cannot be moved.
    var move: ((AutoThresholds) -> Void)?

    /// The marker under the pointer, from the press to the release.
    @State private var held: AutoThresholds.Marker?

    private static func tint(_ level: AutoLevel) -> Color {
        switch level {
        case .quiet: return Theme.blue
        case .medium: return Theme.amber
        case .loud: return Theme.bad
        }
    }

    /// Height of the level bar along the bottom; the zone names sit above it.
    private static let barHeight: CGFloat = 7

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let medium = width * CGFloat(thresholds.medium)
            let drop = width * CGFloat(thresholds.drop)
            let bar = width * CGFloat(SoundLevelWording.percent(level)) / 100
            ZStack(alignment: .topLeading) {
                zone(.quiet, from: 0, to: medium, height: height)
                zone(.medium, from: medium, to: drop, height: height)
                zone(.loud, from: drop, to: width, height: height)
                Rectangle().fill(Color.black.opacity(0.4)).frame(width: width, height: Self.barHeight)
                    .offset(y: height - Self.barHeight)
                Rectangle().fill(Theme.text.opacity(0.92)).frame(width: bar, height: Self.barHeight)
                    .offset(y: height - Self.barHeight)
                    .animation(.linear(duration: 0.1), value: level)
                marker(.medium, at: medium, height: height)
                marker(.drop, at: drop, height: height)
            }
            // Every part is placed by its offset from the top-left corner of the whole meter.
            .frame(width: width, height: height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).strokeBorder(Theme.stroke))
            .contentShape(Rectangle())
            .gesture(drag(width: width), including: move == nil ? .none : .all)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loudness for Auto")
        .accessibilityValue(accessibilityText)
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard width > 0 else { return }
                let position = Double(value.location.x / width)
                let marker = held ?? thresholds.marker(nearest: Double(value.startLocation.x / width))
                held = marker
                var next = thresholds
                next.set(marker, to: position)
                if next != thresholds { move?(next) }
            }
            .onEnded { _ in held = nil }
    }

    /// One tinted zone with its name above the level bar; the zone Auto reads is stronger.
    private func zone(_ level: AutoLevel, from start: CGFloat, to end: CGFloat, height: CGFloat) -> some View {
        let active = reading == level
        let width = max(0, end - start)
        return ZStack {
            Rectangle().fill(Self.tint(level).opacity(active ? 0.6 : 0.14))
            if width >= 44 {
                Text(level.label)
                    .font(.system(size: 10.5, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? Theme.text : Theme.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 8)
                    .padding(.bottom, Self.barHeight)
            }
        }
        .frame(width: width, height: height)
        .offset(x: start)
    }

    /// A threshold: a line down the meter and, where it can be moved, a handle to take hold of.
    private func marker(_ which: AutoThresholds.Marker, at x: CGFloat, height: CGFloat) -> some View {
        let handle = CGSize(width: 9, height: height - Self.barHeight - 8)
        return ZStack(alignment: .top) {
            Rectangle().fill(Theme.text.opacity(0.85)).frame(width: 1.5, height: height)
            if move != nil {
                Capsule().fill(held == which ? Color.white : Theme.text)
                    .frame(width: handle.width, height: handle.height)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .padding(.top, 4)
            }
        }
        .frame(width: handle.width, height: height)
        .offset(x: x - handle.width / 2)
    }

    private var accessibilityText: String {
        let percent = String(SoundLevelWording.percent(level))
        guard let reading else { return String(localized: "\(percent) percent") }
        return String(localized: "\(percent) percent, \(reading.label)")
    }
}
