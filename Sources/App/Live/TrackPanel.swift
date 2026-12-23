import SwiftUI
import SidechainEngine
import SidechainTempo

/// The track the lights follow: what rekordbox's master deck plays.
///
/// Observes the listener itself: its status changes a few times a second (the bar, the beat), its
/// bars and its waveform once per track, and only this card is drawn again. The playhead's position
/// is not observed at all: `TrackPlayhead` asks for it on its own clock.
struct TrackPanel: View {
    @ObservedObject var listener: RekordboxListener

    var body: some View {
        TrackCard(status: listener.status, bars: listener.bars, waveform: listener.waveform, position: { listener.positionMs })
    }
}

/// The Track card, drawn from plain values: the title and the artist, the part that plays, what
/// comes next and the tempo, over the track's waveform with every column in the colour of its part.
/// Without a track to draw, one line says why, at the same height.
struct TrackCard: View {
    let status: RekordboxStatus
    /// The track's bars with their parts; empty without a track map.
    let bars: [RekordboxBar]
    let waveform: RekordboxWaveform?
    /// Where the playhead is, in milliseconds of the track; asked whenever the playhead is drawn.
    let position: @MainActor () -> Double?

    /// The top line is this high with and without the part's chip, so the card never changes height.
    static let headerHeight: CGFloat = 20
    /// The room the title and the artist ask for before anything on the right is left out.
    static let titleWidth: CGFloat = 120
    /// The waveform's height while the card is alone in its row; beside a taller panel it grows.
    static let laneHeight: CGFloat = 68

    var body: some View {
        Panel(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                header.frame(height: Self.headerHeight)
                lane.frame(minHeight: Self.laneHeight, idealHeight: Self.laneHeight, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Track")
        .accessibilityValue(RekordboxWording.detail(status))
    }

    private var info: RekordboxStatus.Info? {
        if case .following(let info) = status { return info }
        return nil
    }

    /// The top line. On a narrow card (the Track panel beside others) what comes next gives way
    /// first, then the tempo; the title and the artist are cut short before the part's chip goes.
    @ViewBuilder private var header: some View {
        if let info {
            ViewThatFits(in: .horizontal) {
                header(info, next: true, tempo: true)
                header(info, next: false, tempo: true)
                header(info, next: false, tempo: false)
            }
        } else {
            SectionLabel("Track").frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func header(_ info: RekordboxStatus.Info, next showsNext: Bool, tempo showsTempo: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            SectionLabel("Track").fixedSize()
            // The artist gives way before the title does.
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(verbatim: info.title.isEmpty ? String(localized: "No title") : info.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(info.title.isEmpty ? Theme.secondary : Theme.text)
                    .lineLimit(1)
                    .layoutPriority(1)
                if !info.artist.isEmpty {
                    Text(verbatim: " · " + info.artist).font(.system(size: 13)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            // Wants this much, however long the title is: `ViewThatFits` asks what a line wants,
            // and a long title would else push the tempo out of a card that has room for both.
            .frame(minWidth: 40, idealWidth: Self.titleWidth, maxWidth: .infinity, alignment: .leading)
            if let part = info.part { TrackPartChip(part: part) }
            if showsNext, let next = TrackPicture.next(info) {
                Text(verbatim: next).font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize()
            }
            if showsTempo, info.bpm > 0 {
                Text(verbatim: String(format: String(localized: "%.1f BPM"), info.bpm))
                    .font(.system(size: 12, weight: .medium)).monospacedDigit().fixedSize()
            }
        }
    }

    private var lane: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        return ZStack {
            shape.fill(Color.white.opacity(0.03))
            if let message = TrackPicture.message(status) {
                Text(verbatim: message)
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center).lineLimit(2).padding(.horizontal, 12)
            } else if let info {
                GeometryReader { geometry in
                    // The picture is drawn again only when the track, its bars or the size change;
                    // the playhead over it on its own clock.
                    TrackWaveform(waveform: waveform, bars: bars, size: geometry.size).equatable()
                    TrackPlayhead(
                        durationMs: TrackPicture.durationMs(waveform: waveform, bars: bars), playing: info.playing,
                        width: geometry.size.width, position: position)
                }
            }
        }
        .clipShape(shape)
    }
}

/// The part that plays, in the colour the waveform and the strip in Setup draw it with.
private struct TrackPartChip: View {
    let part: TrackPart

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(RekordboxStripBand.color(part)).frame(width: 8, height: 8)
            Text(verbatim: RekordboxWording.label(part)).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).strokeBorder(Theme.stroke))
        .fixedSize()
    }
}

/// The whole track as mirrored columns, one every three points, each in the colour of its part.
/// A track without a waveform is a strip of its bars at half height.
///
/// `Equatable`, and used with `.equatable()`: SwiftUI skips it while the waveform, the bars and the
/// size are the same, so the columns are worked out and drawn once per track, again when the lines
/// in Setup move (the bars get other parts) and while the card is resized. Nothing here follows
/// the playhead.
private struct TrackWaveform: View, Equatable {
    let waveform: RekordboxWaveform?
    let bars: [RekordboxBar]
    let size: CGSize

    /// One column every this many points, each `columnWidth` wide.
    static let pitch: CGFloat = 3
    static let columnWidth: CGFloat = 2
    /// Kept free above and below the loudest column.
    static let inset: CGFloat = 5

    var body: some View {
        let count = Int(max(0, size.width) / Self.pitch)
        let columns =
            waveform == nil
            ? TrackPicture.strip(bars: bars, count: count) : TrackPicture.columns(waveform: waveform, bars: bars, count: count)
        Canvas { context, size in
            guard !columns.isEmpty else { return }
            let middle = size.height / 2
            let reach = max(1, middle - Self.inset)
            let step = size.width / CGFloat(columns.count)
            // One path per part: three fills, however many columns.
            var paths = [Path](repeating: Path(), count: TrackPart.allCases.count)
            for (index, column) in columns.enumerated() {
                let half = max(1, CGFloat(column.level) * reach)
                let x = (CGFloat(index) * step + (step - Self.columnWidth) / 2).rounded()
                paths[column.part.rawValue].addRect(CGRect(x: x, y: middle - half, width: Self.columnWidth, height: half * 2))
            }
            for part in TrackPart.allCases {
                context.fill(paths[part.rawValue], with: .color(RekordboxStripBand.color(part)))
            }
        }
    }
}

/// The played part of the track, dimmed, and a line where the deck is.
///
/// The only part of the card that follows the playhead. It is drawn again each time the playhead
/// has moved half a point (`TrackPicture.playheadInterval`: a few times a second for a track of
/// some minutes, thirty at most) and not at all while the deck stands still; a jump on a paused
/// deck still shows, because the status changes with the bar and the card draws this view again.
private struct TrackPlayhead: View {
    let durationMs: Double
    let playing: Bool
    let width: CGFloat
    let position: @MainActor () -> Double?

    var body: some View {
        let interval = TrackPicture.playheadInterval(durationMs: durationMs, width: Double(width))
        TimelineView(.animation(minimumInterval: interval, paused: !playing)) { _ in
            if let progress = TrackPicture.progress(positionMs: position(), durationMs: durationMs) {
                let x = width * CGFloat(progress)
                ZStack(alignment: .leading) {
                    Color.black.opacity(0.35).frame(width: x)
                    Theme.text.frame(width: 2).offset(x: min(max(x - 1, 0), max(width - 2, 0)))
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .allowsHitTesting(false)
    }
}
