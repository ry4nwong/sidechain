import SwiftUI
import SidechainEngine
import SidechainTempo

private let small = Font.system(size: 12)

// MARK: - The loaded track, bar by bar

/// The strip under Auto while rekordbox is the beat source. Observes the listener itself: the bars
/// change with the track and the playing bar every couple of seconds, and only this block redraws.
struct RekordboxStripSetup: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var listener: RekordboxListener

    var body: some View {
        RekordboxStripView(
            bars: listener.bars, playingBar: playingBar, settings: model.prefs.rekordboxDrop, set: { model.setRekordboxDrop($0) })
    }

    private var playingBar: Int? {
        if case .following(let info) = listener.status { return info.bar }
        return nil
    }
}

/// The track on the master deck as rekordbox analysed it, drawn from plain values: one column per
/// bar for the bass and one for the mids, coloured by the part Sidechain plays for the bar, and a line
/// across each that is dragged to say how much of it a bar needs to count towards a Drop.
struct RekordboxStripView: View {
    let bars: [RekordboxBar]
    /// The bar that plays, 1-based; nil when nothing does.
    let playingBar: Int?
    let settings: RekordboxSections.Settings
    let set: (RekordboxSections.Settings) -> Void

    var body: some View {
        let tops = RekordboxSections.tops(low: bars.map(\.bass), mid: bars.map(\.mid))
        VStack(alignment: .leading, spacing: Theme.Space.tight) {
            band(String(localized: "Bass"), values: bars.map(\.bass), top: tops.low, share: settings.lowShare) {
                set(RekordboxSections.Settings(lowShare: $0, midShare: settings.midShare))
            }
            band(String(localized: "Mids"), values: bars.map(\.mid), top: tops.mid, share: settings.midShare) {
                set(RekordboxSections.Settings(lowShare: settings.lowShare, midShare: $0))
            }
            HStack(spacing: 14) {
                if bars.isEmpty {
                    Text("Load a track in rekordbox to see its bars.").font(small).foregroundStyle(Theme.tertiary)
                } else {
                    legend(String(localized: "Breakdown"), RekordboxStripBand.color(.breakdown))
                    legend(String(localized: "Build"), RekordboxStripBand.color(.build))
                    legend(String(localized: "Drop"), RekordboxStripBand.color(.drop))
                }
                Spacer(minLength: 8)
                Button(String(localized: "Reset lines")) { set(.standard) }
                    .disabled(settings == .standard)
                    .help("Puts both lines back where Sidechain starts with them.")
            }
            .padding(.leading, Self.titleWidth + 10)
            .frame(width: Self.titleWidth + 10 + Self.bandWidth + 10 + Self.valueWidth, alignment: .leading)
            Text("A bar counts towards a drop when it reaches both lines. Drag a line up if the laser comes on too early.")
                .font(small).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    static let titleWidth: CGFloat = 40
    static let bandWidth: CGFloat = 520
    static let valueWidth: CGFloat = 44

    private func band(_ title: String, values: [Double], top: Double, share: Double, move: @escaping (Double) -> Void) -> some View {
        let text = "\(Int((share * 100).rounded())) %"
        return HStack(spacing: 10) {
            Text(title).font(small).foregroundStyle(Theme.secondary).frame(width: Self.titleWidth, alignment: .leading)
            RekordboxStripBand(values: values, parts: bars.map(\.part), top: top, share: share, playingBar: playingBar, move: move)
                .frame(width: Self.bandWidth, height: 46)
                .accessibilityElement()
                .accessibilityLabel(String(localized: "\(title) needed for a drop"))
                .accessibilityValue(text)
                .accessibilityAdjustableAction { direction in
                    move(share + (direction == .increment ? RekordboxSections.Settings.step : -RekordboxSections.Settings.step))
                }
            Text(text).font(small).monospacedDigit().frame(width: Self.valueWidth, alignment: .leading)
        }
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 10, height: 10)
            Text(name).font(.system(size: 11)).foregroundStyle(Theme.secondary)
        }
    }
}

/// One band of the strip: a column per bar, as high as the bar's share of the track's top (up to
/// `ceiling` times it), the line at `share`, and the bar that plays picked out. Dragging anywhere
/// on it moves the line to that height.
struct RekordboxStripBand: View {
    let values: [Double]
    let parts: [TrackPart]
    /// What 100 % is in this track; 0 without one.
    let top: Double
    let share: Double
    let playingBar: Int?
    let move: (Double) -> Void

    /// The top of the drawing, as a share of the track's top: the lines can go this far.
    static let ceiling = RekordboxSections.Settings.range.upperBound + 0.1

    static func color(_ part: TrackPart) -> Color {
        switch part {
        case .breakdown: return Color.white.opacity(0.22)
        case .build: return Theme.lavender.opacity(0.85)
        case .drop: return Theme.amber
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            Canvas { context, _ in
                let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                context.fill(shape.path(in: CGRect(origin: .zero, size: size)), with: .color(Color.white.opacity(0.05)))
                if !values.isEmpty, top > 0 {
                    let width = size.width / CGFloat(values.count)
                    for (index, value) in values.enumerated() {
                        let height = size.height * CGFloat(min(max(value / top, 0), Self.ceiling) / Self.ceiling)
                        let rect = CGRect(
                            x: CGFloat(index) * width, y: size.height - height, width: max(1, width - (width > 3 ? 1 : 0)), height: height)
                        let part = index < parts.count ? parts[index] : .breakdown
                        context.fill(Path(rect), with: .color(Self.color(part)))
                    }
                    if let playingBar, values.indices.contains(playingBar - 1) {
                        let x = (CGFloat(playingBar - 1) + 0.5) * width
                        context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(Theme.text.opacity(0.9)))
                    }
                }
                let y = size.height * CGFloat(1 - share / Self.ceiling)
                context.fill(Path(CGRect(x: 0, y: y - 0.75, width: size.width, height: 1.5)), with: .color(Theme.text))
                context.fill(Path(ellipseIn: CGRect(x: size.width - 9, y: y - 4, width: 8, height: 8)), with: .color(Theme.text))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    guard size.height > 0 else { return }
                    move(Double(1 - drag.location.y / size.height) * Self.ceiling)
                }
            )
        }
        .help("Drag the line up or down: how much a bar needs to count towards a drop.")
    }
}
