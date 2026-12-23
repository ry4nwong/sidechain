import SwiftUI
import RaysTempo
import RaysCore
import RaysEngine

struct TempoPanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    var compact = false

    var body: some View {
        let t = live.snapshot.tempo
        Panel(padding: compact ? 12 : 18) {
            VStack(alignment: .leading, spacing: compact ? 8 : 16) {
                SectionLabel("Tempo")
                TempoReadout(onSetFirstBeat: model.setFirstBeat, compact: compact).environmentObject(model.controls)

                SceneMiniatureView(
                    scene: live.snapshot.scene, look: live.snapshot.sceneLook,
                    stopped: live.snapshot.stopped, blackout: live.snapshot.blackout,
                    pending: live.snapshot.pendingScene != nil,
                    phraseAnchor: live.snapshot.sceneBeatAnchor ?? 0, energy: model.prefs.energy,
                    onOpen: model.editRunningScene, compact: compact
                )
                .environmentObject(model.live)

                if !compact {
                    if model.prefs.beatSource == .audio {
                        ListenTempoLine(tap: model.audioTap)
                    } else if model.prefs.beatSource == .rekordbox {
                        RekordboxTempoLine(listener: model.rekordbox)
                    } else {
                        Text(TempoWording.status(t, source: model.prefs.beatSource, listen: model.audioTap, rekordbox: model.rekordbox))
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        model.nudgeTempo(-1)
                    } label: {
                        Image(systemName: "minus").frame(width: 30, height: 22)
                    }
                    .accessibilityLabel("Decrease tempo")
                    Button {
                        model.tap()
                    } label: {
                        Text("TAP").font(.system(size: 14, weight: .semibold)).tracking(2).frame(maxWidth: .infinity, minHeight: 22)
                    }
                    .accessibilityLabel("Tap tempo")
                    Button {
                        model.nudgeTempo(1)
                    } label: {
                        Image(systemName: "plus").frame(width: 30, height: 22)
                    }
                    .accessibilityLabel("Increase tempo")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Spacer(minLength: 0)
                SectionLabel("Movement speed")
                SegmentedChoice(
                    options: Subdivision.rateOrder,
                    selection: Binding(
                        get: { live.snapshot.movementLocked ? .one : model.prefs.subdivision }, set: { model.setSubdivision($0) }),
                    label: \.label
                )
                .disabled(live.snapshot.movementLocked)
                .accessibilityLabel("Movement speed relative to the tempo")
                .help("×1 is the natural speed; ×2 speeds up, ×½ and ×¼ slow down. Everything stays locked to the BPM.")
                Text(
                    live.snapshot.movementLocked
                        ? String(localized: "Build → Drop follows the real tempo") : String(localized: "relative to the tempo")
                ).font(.system(size: 11)).foregroundStyle(Theme.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

}

struct TempoReadout: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    let onSetFirstBeat: () -> Void
    var compact = false
    var body: some View {
        let t = live.snapshot.tempo
        VStack(alignment: .leading, spacing: compact ? 8 : 16) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: "%.1f", t.bpm))
                    .font(.system(size: compact ? 44 : 64, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                Text("BPM").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(format: String(localized: "%.1f beats per minute"), t.bpm))

            HStack(spacing: 10) {
                LiveBeatMarks(state: model.live)
                Button(action: onSetFirstBeat) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(Color.white.opacity(0.05)))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(Theme.stroke))
                        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Restart from the scene's first beat")
                .help(
                    "Scene's first beat · R\nRestart from the first step of the whole scene, even in multi-bar cycles. The BPM and the grid of other Link devices stay unchanged."
                )
            }

        }
    }
}

enum TempoWording {
    @MainActor
    static func status(_ t: TempoSnapshot, source: BeatSource, listen: AudioTapListener, rekordbox: RekordboxListener) -> String {
        if source == .audio { return Self.listen(bpm: listen.bpm, locked: listen.locked, hearing: listen.hearsSound) }
        if source == .rekordbox { return RekordboxWording.short(rekordbox.status) }
        return t.kind == .link && t.peers > 0 ? String(localized: "Ableton Link · connected") : String(localized: "Internal tempo")
    }

    /// "Listen": the tempo heard while the beat is locked, "searching" while there is sound but no
    /// steady beat yet, "no signal" for silence or no audio at all.
    static func listen(bpm: Double?, locked: Bool, hearing: Bool) -> String {
        if locked, let bpm { return String(format: String(localized: "Listen · %.1f BPM"), bpm) }
        return hearing ? String(localized: "Listen · searching") : String(localized: "Listen · no signal")
    }

    static func listenColor(locked: Bool) -> Color { locked ? Theme.good : Theme.warn }

    /// "rekordbox": good while a track is followed and plays; a warning for everything else (a
    /// paused deck, no track, no analysis, a rekordbox that is not open or cannot be read).
    static func rekordboxColor(_ status: RekordboxStatus) -> Color {
        if case .following(let info) = status, info.playing { return Theme.good }
        return Theme.warn
    }
}

/// The Tempo pill for "Listen". It observes the listener, which reports about thirty times a second,
/// so it does not depend on the 30 Hz lighting frames.
struct ListenTempoPill: View {
    @ObservedObject var tap: AudioTapListener

    var body: some View {
        StatusPill(
            title: String(localized: "Tempo"),
            value: TempoWording.listen(bpm: tap.bpm, locked: tap.locked, hearing: tap.hearsSound),
            color: TempoWording.listenColor(locked: tap.locked))
    }
}

/// The status line of the Tempo panel for "Listen"; observes the listener like `ListenTempoPill`.
private struct ListenTempoLine: View {
    @ObservedObject var tap: AudioTapListener

    var body: some View {
        Text(TempoWording.listen(bpm: tap.bpm, locked: tap.locked, hearing: tap.hearsSound))
            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
    }
}

/// The Tempo pill for "rekordbox". It observes rekordbox's listener, whose status changes without a
/// lighting frame (a few times a second at most), the way `ListenTempoPill` observes the tap.
struct RekordboxTempoPill: View {
    @ObservedObject var listener: RekordboxListener

    var body: some View {
        StatusPill(
            title: String(localized: "Tempo"), value: RekordboxWording.short(listener.status),
            color: TempoWording.rekordboxColor(listener.status)
        )
        .help(RekordboxWording.detail(listener.status))
    }
}

/// The status line of the Tempo panel for "rekordbox"; observes the listener like `RekordboxTempoPill`.
private struct RekordboxTempoLine: View {
    @ObservedObject var listener: RekordboxListener

    var body: some View {
        Text(RekordboxWording.short(listener.status)).font(.system(size: 12)).foregroundStyle(Theme.secondary)
    }
}
