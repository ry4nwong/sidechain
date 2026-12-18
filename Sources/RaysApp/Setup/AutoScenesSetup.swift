import SwiftUI
import RaysCore
import RaysEngine

private let small = Font.system(size: 12)
private let note = Font.system(size: 11.5)

/// Auto in Setup › Controller, inside the Listen block: the switch, the pad of each level, and the
/// meter with the two thresholds. Observes the listener (about ten reports a second) and the model
/// (changes only), never the 30 Hz lighting frames.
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
            padPicker(String(localized: "Quiet part plays"), .quiet)
            padPicker(String(localized: "Medium plays"), .medium)
            padPicker(String(localized: "Drop plays"), .loud)
            Text(
                "With Auto on, quiet parts, medium parts and drops each start the pad you choose here, from the bank selected in the main window. Press a scene pad, Stop or Build → Drop to take over; the Auto button in the top bar hands the choice back to the music."
            )
            .font(note).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
            meterRow
            thresholdSlider(String(localized: "Medium starts at"), value: thresholds.medium) { $0.setMedium($1) }
            thresholdSlider(String(localized: "Drop starts at"), value: thresholds.drop) { $0.setDrop($1) }
            resetRow
            Text(
                "The meter shows how hard the bass is hitting compared with the loudest part heard recently. Move the markers so quiet parts sit left of the first one and drops sit right of the second. It works with Auto off too, so you can watch a track first."
            )
            .font(note).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var thresholds: AutoThresholds { model.prefs.autoThresholds }

    /// Listen has a locked beat and sound: the only time Auto judges the music.
    private var hearing: Bool { tap.locked && tap.hearsSound }

    // MARK: Pads

    private func padPicker(_ title: String, _ level: AutoLevel) -> some View {
        HStack(spacing: 10) {
            Text(title).font(small).frame(width: 150, alignment: .leading)
            Picker(title, selection: padBinding(level)) {
                ForEach(Array(SceneID.allCases.enumerated()), id: \.element) { index, slot in
                    Text(verbatim: "\(index + 1) · \(model.sceneTitle(slot))").tag(slot)
                }
            }
            .labelsHidden().frame(width: 220)
        }
    }

    private func padBinding(_ level: AutoLevel) -> Binding<SceneID> {
        Binding(
            get: { model.prefs.autoScenePads[level] },
            set: { slot in
                var pads = model.prefs.autoScenePads
                pads[level] = slot
                model.setAutoScenePads(pads)
            })
    }

    // MARK: Meter and thresholds

    private var meterRow: some View {
        HStack(spacing: 10) {
            AutoScenesMeter(energy: tap.energy, thresholds: thresholds, reading: hearing ? model.autoLevel : nil)
                .frame(width: 380, height: 26)
            Text(meterText).font(small).monospacedDigit().foregroundStyle(hearing ? Theme.secondary : Theme.tertiary).lineLimit(1)
        }
    }

    /// "62 % · Medium" while music is judged.
    private var meterText: String {
        guard hearing else { return String(localized: "Waiting for music") }
        let percent = "\(Int((tap.energy * 100).rounded())) %"
        return "\(percent) · \(AutoScenesMeter.zoneLabel(model.autoLevel))"
    }

    private func thresholdSlider(
        _ title: String, value: Double, move: @escaping (inout AutoThresholds, Double) -> Void
    ) -> some View {
        let text = "\(Int((value * 100).rounded())) %"
        return HStack(spacing: 10) {
            Text(title).font(small).frame(width: 150, alignment: .leading)
            Slider(
                value: Binding(
                    get: { value },
                    set: { moved in
                        var next = model.prefs.autoThresholds
                        move(&next, (moved / 0.05).rounded() * 0.05)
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

/// The music's bass energy (0…1, left to right) over the three zones of Auto, with the two
/// thresholds drawn as markers and the zone Auto reads now highlighted.
struct AutoScenesMeter: View {
    let energy: Double
    let thresholds: AutoThresholds
    /// The level Auto reads; nil while there is no music to judge.
    let reading: AutoLevel?

    /// The meter's name of a level: the loud zone is where the drops are.
    static func zoneLabel(_ level: AutoLevel) -> String {
        switch level {
        case .quiet: return String(localized: "Quiet")
        case .medium: return String(localized: "Medium")
        case .loud: return String(localized: "Drop")
        }
    }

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
            let level = width * CGFloat(min(1, max(0, energy)))
            ZStack(alignment: .topLeading) {
                zone(.quiet, from: 0, to: medium, height: height)
                zone(.medium, from: medium, to: drop, height: height)
                zone(.loud, from: drop, to: width, height: height)
                Rectangle().fill(Color.black.opacity(0.4)).frame(width: width, height: Self.barHeight)
                    .offset(y: height - Self.barHeight)
                Rectangle().fill(Theme.text.opacity(0.92)).frame(width: level, height: Self.barHeight)
                    .offset(y: height - Self.barHeight)
                    .animation(.linear(duration: 0.1), value: energy)
                marker(at: medium, height: height)
                marker(at: drop, height: height)
            }
            // Every part is placed by its offset from the top-left corner of the whole meter.
            .frame(width: width, height: height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).strokeBorder(Theme.stroke))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bass level for Auto")
        .accessibilityValue(accessibilityText)
    }

    /// One tinted zone with its name above the level bar; the zone Auto reads is stronger.
    private func zone(_ level: AutoLevel, from start: CGFloat, to end: CGFloat, height: CGFloat) -> some View {
        let active = reading == level
        let width = max(0, end - start)
        return ZStack {
            Rectangle().fill(Self.tint(level).opacity(active ? 0.6 : 0.14))
            if width >= 34 {
                Text(Self.zoneLabel(level))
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
        let percent = String(Int((min(1, max(0, energy)) * 100).rounded()))
        guard let reading else { return String(localized: "\(percent) percent") }
        return String(localized: "\(percent) percent, \(Self.zoneLabel(reading))")
    }
}
