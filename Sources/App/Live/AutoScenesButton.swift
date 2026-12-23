import SwiftUI
import SidechainEngine

/// Always in the top bar, whatever the layout: gives the choice of scene to the music, or takes it
/// back. Shows whether Auto is on and the part of the track it reads (Breakdown, Build, Drop).
struct AutoScenesButton: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        // The listener reports thirty times a second: it is observed only while Auto follows it.
        if model.prefs.autoScenes, model.prefs.beatSource == .audio {
            ListeningAutoScenesButton(tap: model.audioTap)
        } else if model.prefs.autoScenes, model.prefs.beatSource == .rekordbox {
            RekordboxAutoScenesButton(listener: model.rekordbox)
        } else {
            // Auto off, or on with a source that does not follow the music ("Needs Listen").
            AutoScenesFace(
                status: AutoScenesStatus(on: model.prefs.autoScenes, listening: false, hearing: false, level: model.autoLevel),
                rekordbox: model.prefs.beatSource == .rekordbox
            ) { model.setAutoScenes(!model.autoScenesOn) }
        }
    }
}

/// Auto on with Listen: observes the listener for "waiting for music" against the level. Auto
/// follows whenever Listen hears music (`AppModel.autoScenesHearing`); a locked beat is not needed.
private struct ListeningAutoScenesButton: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var tap: AudioTapListener

    var body: some View {
        AutoScenesFace(
            status: AutoScenesStatus(on: true, listening: true, hearing: model.autoScenesHearing, level: model.autoLevel)
        ) { model.setAutoScenes(false) }
    }
}

/// Auto on with rekordbox: observes its listener for "waiting for music" (no track with a map, or a
/// deck that stands still) against the part of the track that plays.
private struct RekordboxAutoScenesButton: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var listener: RekordboxListener

    var body: some View {
        AutoScenesFace(
            status: AutoScenesStatus(on: true, listening: true, hearing: model.autoScenesHearing, level: model.autoLevel)
        ) { model.setAutoScenes(false) }
    }
}

private struct AutoScenesFace: View {
    let status: AutoScenesStatus
    /// rekordbox is the beat source: Auto does not need Listen, and its help says so.
    var rekordbox = false
    let action: () -> Void

    private var on: Bool { status != .off }

    /// Filled while Auto follows the music; outlined while it is on but has nothing to follow.
    private var following: Bool {
        if case .following = status { return true }
        return false
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text("AUTO").font(.system(size: 12.5, weight: .bold)).tracking(1.4)
                Text(status.label).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(statusColor)
            }
            .padding(.horizontal, 6)
            .frame(width: 108, height: Theme.Height.bar)
            .foregroundStyle(following ? Color.black : (on ? Theme.good : Theme.secondary))
            .background(shape.fill(following ? Theme.good.opacity(0.9) : (on ? Theme.good.opacity(0.13) : Theme.panel)))
            .overlay(shape.strokeBorder(on ? Theme.good.opacity(following ? 1 : 0.55) : Theme.stroke))
            .contentShape(shape)
        }
        .buttonStyle(.plain).pointer()
        .accessibilityLabel(String(localized: "Auto scenes"))
        .accessibilityValue(on ? String(localized: "on") + ", " + status.label : String(localized: "off"))
        .help(helpText)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous) }

    private var statusColor: Color {
        switch status {
        case .off: return Theme.tertiary
        case .needsListen, .waiting: return Theme.warn
        case .following: return Color.black.opacity(0.75)
        }
    }

    private var helpText: String {
        switch status {
        case .off:
            if rekordbox {
                return String(
                    localized:
                        "Auto: the music picks the scene. Breakdowns, builds and drops each play a pad of the selected bank. rekordbox says which part plays."
                )
            }
            return String(
                localized:
                    "Auto: the music picks the scene. Breakdowns, builds and drops each play a pad of the selected bank. Choose the pads in Setup › Controller. Needs the Listen beat source."
            )
        case .needsListen:
            return String(
                localized:
                    "Auto is on, but it needs the Listen beat source to hear the music. Choose Listen in Setup › Controller. Until then the scene stays as it is."
            )
        case .waiting:
            return String(localized: "Auto is on and waiting for music. Until it hears some, the scene stays as it is.")
        case .following:
            return String(
                localized:
                    "Auto is on: the music picks the scene. Press a scene pad, Stop or Build → Drop to take over. Press Auto again to hand the choice back to the music."
            )
        }
    }
}
