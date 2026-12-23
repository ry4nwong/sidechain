import SwiftUI
import SidechainEngine

private let small = Font.system(size: 12)

// MARK: - rekordbox (the DJ software on this Mac)

/// The rekordbox beat source in Setup › Controller. Reads the app's state for `RekordboxStatusView`.
struct RekordboxSetup: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        RekordboxSetupBody(listener: model.rekordbox)
    }
}

/// Observes rekordbox's listener itself: its status changes with the beat, and only this block
/// should redraw then.
private struct RekordboxSetupBody: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var listener: RekordboxListener

    var body: some View {
        RekordboxStatusView(status: listener.status, offsetMs: model.prefs.audioOffsetMs, setOffset: { model.setAudioOffset($0) })
    }
}

/// The rekordbox block, drawn from plain values: what Sidechain reads from rekordbox right now (the
/// track, the bar, the part), and "Light timing". Everything else is closed under "More info".
struct RekordboxStatusView: View {
    let status: RekordboxStatus
    /// "Light timing" in milliseconds; positive puts the lights later.
    let offsetMs: Double
    let setOffset: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            Text(RekordboxWording.detail(status))
                .font(small).monospacedDigit().foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
            LightTimingSetting(offsetMs: offsetMs, set: setOffset)
            MoreInfo {
                Text(String(localized: "Needs rekordbox \(RekordboxWording.supportedVersions) open on this Mac."))
                Text(
                    String(
                        localized:
                            "rekordbox must be re-signed once: quit it and run Scripts/resign-rekordbox.sh (see docs/rekordbox.md)."
                    )
                )
                Text(String(localized: "The scene follows the bass and the mids of each bar, and only while Auto is on."))
            }
        }
    }

    /// Good while a track is followed and plays, a warning when rekordbox cannot be followed, quiet
    /// for a deck that is paused or empty.
    private var color: Color {
        switch status {
        case .following(let info): return info.playing ? Theme.good : Theme.secondary
        case .off, .noTrack: return Theme.secondary
        case .notRunning, .unknownVersion, .notReadable, .noAnalysis: return Theme.warn
        }
    }
}
