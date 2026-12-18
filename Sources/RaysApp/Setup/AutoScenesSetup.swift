import SwiftUI
import RaysCore
import RaysEngine

private let small = Font.system(size: 12)
private let note = Font.system(size: 11.5)

/// Auto in Setup › Controller, inside the Listen block: the switch, the pad of each part of a track,
/// and the loudness meter with the two thresholds. Observes the listener (about ten reports a
/// second) and the model (changes only), never the 30 Hz lighting frames.
struct AutoScenesSetup: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var tap: AudioTapListener

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(
                String(localized: "Auto: the music picks the scene"),
                isOn: Binding(get: { model.prefs.autoScenes }, set: { model.setAutoScenes($0) })
            )
            .font(small)
            padPicker(String(localized: "Breakdown plays"), .quiet)
            padPicker(String(localized: "Build plays"), .medium)
            padPicker(String(localized: "Drop plays"), .loud)
            Text(
                "With Auto on, breakdowns, builds and drops each start the pad you choose here, from the bank selected in the main window. Press a scene pad, Stop or Build → Drop to take over; the Auto button in the top bar hands the choice back to the music."
            )
            .font(note).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
            meterRow
            thresholdSlider(String(localized: "Build starts at"), value: thresholds.medium) { $0.setMedium($1) }
            thresholdSlider(String(localized: "Drop starts at"), value: thresholds.drop) { $0.setDrop($1) }
            resetRow
            Text(
                "The meter shows how loud the music really is: 100 % is the loudest a track can be (0 dB), 0 % is 30 dB below that. Move the two markers so breakdowns sit left of the first one and drops sit right of the second. A drop also needs bass: loud music without it counts as a build. If your music never reaches a marker, move the marker left. It works with Auto off too, so you can watch a track first."
            )
            .font(note).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var thresholds: AutoThresholds { model.prefs.autoThresholds }

    /// Listen hears music: the only time Auto judges it (`AppModel.autoScenesHearing`). This view
    /// observes the listener, so it is read again with each of its reports.
    private var hearing: Bool { model.autoScenesHearing }

    /// What the line next to the meter says, and the part of the track the meter highlights.
    private var status: SoundLevelStatus {
        SoundLevelStatus(hearing: hearing, still: model.stillInSilenceAllowed, meter: tap.sound.level, level: model.autoLevel)
    }

    // MARK: Pads

    /// The pads the selected bank shows, numbered like their keys. A saved pad the bank does not show
    /// reads as the pad that stands in for it, which is the one Auto starts.
    private func padPicker(_ title: String, _ level: AutoLevel) -> some View {
        let bank = model.sceneBankInfo
        return HStack(spacing: 10) {
            Text(title).font(small).frame(width: 150, alignment: .leading)
            Picker(title, selection: padBinding(level, in: bank)) {
                ForEach(bank.pads) { slot in
                    Text(verbatim: "\(bank.key(for: slot)) · \(model.sceneTitle(slot))").tag(slot)
                }
            }
            .labelsHidden().frame(width: 220)
        }
    }

    private func padBinding(_ level: AutoLevel, in bank: SceneBankInfo) -> Binding<SceneID> {
        Binding(
            get: { bank.pad(for: model.prefs.autoScenePads[level]) },
            set: { slot in
                var pads = model.prefs.autoScenePads
                pads[level] = slot
                model.setAutoScenePads(pads)
            })
    }

    // MARK: Meter and thresholds

    private var meterRow: some View {
        let status = status
        return HStack(spacing: 10) {
            // The listener keeps its last loudness through a silence; the meter shows what plays now.
            AutoScenesMeter(level: hearing ? tap.sound.level : 0, thresholds: thresholds, reading: status.level)
                .frame(width: 380, height: 26)
            BassLight(on: hearing && tap.bassPresent)
            Text(status.label).font(small).monospacedDigit().foregroundStyle(hearing ? Theme.secondary : Theme.tertiary).lineLimit(1)
        }
    }

    private func thresholdSlider(
        _ title: String, value: Double, move: @escaping (inout AutoThresholds, Double) -> Void
    ) -> some View {
        let text = SoundLevelWording.threshold(value)
        return HStack(spacing: 10) {
            Text(title).font(small).frame(width: 150, alignment: .leading)
            Slider(
                value: Binding(
                    get: { value },
                    set: { moved in
                        var next = model.prefs.autoThresholds
                        move(&next, (moved / 0.01).rounded() * 0.01)
                        model.setAutoThresholds(next)
                    }),
                in: AutoThresholds.range
            )
            .frame(width: 220)
            .accessibilityLabel(title)
            .accessibilityValue(text)
            Text(text).font(small).monospacedDigit().foregroundStyle(Theme.secondary)
        }
    }

    private var resetRow: some View {
        Button(String(localized: "Reset thresholds")) { model.setAutoThresholds(AutoThresholds()) }
            .controlSize(.small)
            .disabled(thresholds == AutoThresholds())
            .help("Puts both markers back where RAYS starts with them.")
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
/// three zones of Auto, with the two thresholds drawn as markers and the zone Auto reads now
/// highlighted.
struct AutoScenesMeter: View {
    let level: Double
    let thresholds: AutoThresholds
    /// The part of the track Auto reads; nil while there is no music to judge.
    let reading: AutoLevel?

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
                marker(at: medium, height: height)
                marker(at: drop, height: height)
            }
            // Every part is placed by its offset from the top-left corner of the whole meter.
            .frame(width: width, height: height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).strokeBorder(Theme.stroke))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loudness for Auto")
        .accessibilityValue(accessibilityText)
    }

    /// One tinted zone with its name above the level bar; the zone Auto reads is stronger.
    private func zone(_ level: AutoLevel, from start: CGFloat, to end: CGFloat, height: CGFloat) -> some View {
        let active = reading == level
        let width = max(0, end - start)
        return ZStack {
            Rectangle().fill(Self.tint(level).opacity(active ? 0.6 : 0.14))
            if width >= 34 {
                Text(level.label)
                    .font(.system(size: 10, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? Theme.text : Theme.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 2)
                    .padding(.bottom, Self.barHeight)
            }
        }
        .frame(width: width, height: height)
        .offset(x: start)
    }

    private func marker(at x: CGFloat, height: CGFloat) -> some View {
        Rectangle().fill(Theme.text.opacity(0.85)).frame(width: 1.5, height: height).offset(x: x - 0.75)
    }

    private var accessibilityText: String {
        let percent = String(SoundLevelWording.percent(level))
        guard let reading else { return String(localized: "\(percent) percent") }
        return String(localized: "\(percent) percent, \(reading.label)")
    }
}
