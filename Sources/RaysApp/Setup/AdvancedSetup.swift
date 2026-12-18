import SwiftUI
import RaysOutput
import RaysCore
import RaysControl
import RaysEngine

private let small = Font.system(size: 12)
private let note = Font.system(size: 11.5)

// MARK: - Advanced

struct AdvancedSetup: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @State private var showLicense = false

    var body: some View {
        let t = live.snapshot.tempo
        SetupSections {
            LanguageSetup()
            SectionRule()
            SetupSection {
                SectionLabel("Ableton Link")
            } content: {
                Text(
                    t.kind == .link
                        ? (t.peers > 0
                            ? String(localized: "Connected · \(String(describing: t.peers)) peers")
                            : String(localized: "On · no peers (internal tempo)"))
                        : String(localized: "Unavailable: internal clock")
                )
                .font(.system(size: 14, weight: .semibold))
                // Beat and phase are left out on purpose: Setup gets change-only snapshots, not 30 Hz frames.
                Text(
                    String(
                        format: String(localized: "Tempo %.2f BPM · %@"), t.bpm,
                        t.isPlaying ? String(localized: "playing") : String(localized: "stopped"))
                )
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.secondary)
                Toggle(
                    String(localized: "Sync start/stop with the Link session"),
                    isOn: Binding(
                        get: { model.prefs.startStopSync }, set: { model.setStartStopSync($0) })
                )
                .font(small)
                MoreInfo {
                    Text(
                        String(
                            localized:
                                "The session tempo changes only with TAP, + or − (or by following the XDJ, if chosen). With other peers connected the change applies to everyone."
                        )
                    )
                }
            }
            SectionRule()
            SetupSection {
                SectionLabel("Shortcuts")
            } content: {
                Text(
                    String(
                        localized:
                            "Esc  instant blackout   ·   B  blackout on/off   ·   Space  lights on/off   ·   \(model.sceneBankInfo.keyRange)  scenes   ·   R  align downbeat   ·   ⌘.  close"
                    )
                )
                .font(.system(size: 12.5, design: .monospaced)).foregroundStyle(Theme.secondary)
            }
            SectionRule()
            SetupSection {
                SectionLabel("Licenses and information")
                Spacer()
                Button {
                    showLicense.toggle()
                } label: {
                    Label(
                        showLicense ? String(localized: "Hide licenses") : String(localized: "Show licenses"),
                        systemImage: showLicense ? "chevron.up" : "chevron.down")
                }
            } content: {
                if showLicense {
                    Text(
                        String(
                            localized:
                                "RAYS is open source under the MIT license: github.com/gasparoff/rays. The app includes the Ableton Link SDK (© Ableton AG, GNU GPL v2 or later) and standalone ASIO (Boost Software License 1.0), so the app as a whole is distributed under the GPL v2 or later, with its complete source at the address above. Pro DJ Link runs Beat Link (Deep Symmetry, Eclipse Public License 2.0) as a separate process. The license texts are in the app's Resources/Licenses folder."
                        )
                    )
                    .font(note).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(model.storageErrors, id: \.self) { e in
                    Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warn).font(small)
                }
                Text("Data saved in \(String(describing: model.store.directory.path))").font(note).foregroundStyle(Theme.tertiary)
            }
        }
    }
}

struct MIDIClockStatus: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        MIDIClockStatusBody(clock: model.midiClock)
    }
}

private struct MIDIClockStatusBody: View {
    @ObservedObject var clock: MIDIClockListener

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            Text(statusText).font(.system(size: 12)).foregroundStyle(clock.isLive ? Theme.good : Theme.secondary)
            MoreInfo {
                Text(
                    String(
                        localized:
                            "RAYS listens to MIDI Clock (24 pulses per beat, Start/Stop) on every MIDI input and passes it to Ableton Link, as it does with the console. The first beat after Start is the one of the bar. Experimental."
                    )
                )
            }
        }
    }

    private var statusText: String {
        if let e = clock.error { return e }
        if clock.isLive, let bpm = clock.lastBPM { return String(format: "MIDI Clock · %.1f BPM", bpm) }
        if clock.sourceNames.isEmpty { return String(localized: "No MIDI inputs") }
        return String(localized: "Waiting for Start + clock · inputs: \(String(describing: clock.sourceNames.joined(separator: ", ")))")
    }
}
