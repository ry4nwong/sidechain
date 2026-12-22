import SwiftUI
import RaysOutput
import RaysCore
import RaysControl
import RaysEngine

private let small = Font.system(size: 12)
private let note = Font.system(size: 11.5)

// MARK: - Controller (Stream Deck, beat source, MIDI controllers)

struct ControllerSetup: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var midi: MIDIService
    /// The list that assigns MIDI controls: closed until "Assign controls" is pressed.
    @State private var showAssignments = false

    var body: some View {
        SetupSections {
            StreamDeckSetup()
            SectionRule()
            beatSource
            // Auto's settings sit under the source that tells it the part of the track. Listen has
            // the loudness meter and its thresholds; with rekordbox the bars decide, so only the
            // pads and the Energy boost are left to choose.
            if model.prefs.beatSource == .audio {
                SectionRule()
                AutoScenesSetup(tap: model.audioTap)
            } else if model.prefs.beatSource == .rekordbox {
                SectionRule()
                RekordboxAutoSetup()
            }
            SectionRule()
            midiControllers
        }
        .onAppear { midi.rescan() }
        .onDisappear { midi.learn(nil) }
    }

    /// Where the beat comes from, and the settings of the source chosen.
    private var beatSource: some View {
        SetupSection {
            SectionLabel("Beat source")
        } content: {
            SegmentedChoice(
                options: [BeatSource.auto, .link, .xdj, .midiClock, .audio, .rekordbox],
                selection: Binding(get: { model.prefs.beatSource }, set: { model.setBeatSource($0) })
            ) { source in
                switch source {
                case .auto: return String(localized: "Automatic")
                case .link: return String(localized: "Link only")
                case .xdj: return String(localized: "Console")
                case .midiClock: return String(localized: "MIDI Clock")
                case .audio: return String(localized: "Listen")
                case .rekordbox: return String(localized: "rekordbox")
                }
            }
            .frame(width: 540)
            .help(
                String(
                    localized:
                        "Automatic looks for a Pro DJ Link console and sends its tempo and beats to Ableton Link. Without a console it uses Link or the internal tempo."
                )
            )
            if model.prefs.beatSource == .midiClock {
                MIDIClockStatus()
            } else if model.prefs.beatSource == .audio {
                AudioListenStatus()
            } else if model.prefs.beatSource == .rekordbox {
                RekordboxSetup()
            } else if model.prefs.beatSource != .link {
                // Automatic and Console: the deck of the Pro DJ Link console to follow.
                HStack(spacing: 14) {
                    SegmentedChoice(
                        options: [0, 1, 2], selection: Binding(get: { model.prefs.xdjDeck }, set: { model.setXDJDeck($0) })
                    ) { $0 == 0 ? String(localized: "Auto master") : String(localized: "Deck \(String(describing: $0))") }
                    .frame(width: 300)
                    XDJStatusText()
                }
                MoreInfo {
                    Text(
                        String(
                            localized:
                                "The built-in Beat Link detects the console and follows the playing master deck. BPM and beats go to Ableton Link without opening Beat Link Trigger or Carabiner. Connect the console, the Mac and the DMX node to the switch; Wi-Fi stays free for the Internet."
                        )
                    )
                }
            } else {
                Text("Ableton Link is on. The direct connection to the console is disabled.")
                    .font(note).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// MIDI controllers: what is connected, and the list that assigns a control to each function.
    private var midiControllers: some View {
        let routed = midi.connectedControllers.compactMap { c in c.profile.map { (name: c.name, profile: $0) } }
        let learnOnly = midi.connectedControllers.filter { $0.profile == nil }.map(\.name)
        let connected = midi.connectedNames + midi.connectedControllers.map(\.name)
        return SetupSection {
            SectionLabel("MIDI controllers")
            Spacer()
            Button {
                showAssignments.toggle()
                if !showAssignments { midi.learn(nil) }
            } label: {
                Label(
                    showAssignments ? String(localized: "Done") : String(localized: "Assign controls"),
                    systemImage: showAssignments ? "checkmark" : "slider.horizontal.3")
            }
        } content: {
            if connected.isEmpty {
                Label("No MIDI controller connected", systemImage: "cable.connector.slash").font(small).foregroundStyle(Theme.tertiary)
            } else {
                Label(
                    "Connected · \(String(describing: connected.joined(separator: ", ")))",
                    systemImage: "checkmark.circle.fill"
                )
                .font(small).foregroundStyle(Theme.good)
            }
            ForEach(routed, id: \.name) { c in ProfileGuide(portName: c.name, profile: c.profile) }
            if !learnOnly.isEmpty {
                Label(
                    "Learn only · \(String(describing: learnOnly.joined(separator: ", ")))",
                    systemImage: "dot.radiowaves.left.and.right"
                )
                .font(small).foregroundStyle(Theme.secondary)
            }
            if let error = midi.error { Text(error).font(note).foregroundStyle(Theme.warn) }
            if let pickup = midi.pickupMessage { Text(pickup).font(note).foregroundStyle(Theme.amber) }
            if showAssignments { assignments }
            MoreInfo {
                Text(
                    "To assign a control: press “Learn”, then move it on the controller. Faders take over when they reach the value on screen."
                )
                Text("Layouts live in Controllers/ inside the app and in Application Support/RAYS/Controllers.")
            }
        }
    }

    /// One row per function, with the control assigned to it and "Learn": a form that opens in the
    /// section, so it is drawn as a card.
    private var assignments: some View {
        Panel {
            VStack(alignment: .leading, spacing: Theme.Space.row) {
                Toggle(
                    String(localized: "Listen to every MIDI input for “Learn”"),
                    isOn: Binding(get: { midi.map.learnFromAllInputs }, set: { midi.setLearnFromAllInputs($0) })
                )
                .font(small)
                .help(
                    String(
                        localized:
                            "Off: RAYS listens only to the controllers described in Controllers/. On: every other MIDI input too, so you can assign functions with “Learn”."
                    )
                )
                ForEach(ControlGroup.allCases) { group in
                    VStack(alignment: .leading, spacing: Theme.Space.tight) {
                        Text(group.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.lavender)
                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible())], alignment: .leading, spacing: 8
                        ) {
                            ForEach(group.actions) { action in LearnRow(action: action) }
                        }
                    }
                }
                if let learned = midi.lastLearned {
                    Label(learned, systemImage: "checkmark").font(small).foregroundStyle(Theme.good)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Console status on its own: it changes on every beat, and only this line should redraw then.
private struct XDJStatusText: View {
    @EnvironmentObject private var xdj: XDJBeatListener

    var body: some View {
        Text(status).font(small).foregroundStyle(xdj.isLive ? Theme.good : Theme.secondary)
    }

    private var status: String {
        if let error = xdj.error { return error }
        if xdj.isLive, let b = xdj.lastBeat {
            return String(format: String(localized: "%@ · %.1f BPM · beat %d"), b.deviceName, b.bpm, b.beatWithinBar)
        }
        let others = xdj.seenDecks.keys.sorted().map { "deck \($0)" }
        return others.isEmpty
            ? String(localized: "Waiting") : String(localized: "Waiting · seen: \(String(describing: others.joined(separator: ", ")))")
    }
}

// MARK: - Listen (music played by this Mac)

struct AudioListenStatus: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        AudioListenStatusBody(tap: model.audioTap)
    }
}

/// Reads the app's state for `ListenPanel`. Observes the listener itself: its values change about
/// thirty times a second, and only this block should redraw then.
private struct AudioListenStatusBody: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var tap: AudioTapListener

    var body: some View {
        ListenPanel(
            outputs: outputChoices,
            outputName: { uid in
                if uid.isEmpty { return String(localized: "System output") }
                return tap.devices.first { $0.uid == uid }?.name ?? String(localized: "Saved output · disconnected")
            },
            output: model.prefs.audioDeviceUID ?? "",
            pairs: pairs,
            pair: model.prefs.audioChannel,
            level: tap.level,
            status: statusText,
            statusColor: statusColor,
            tempo: tempoText,
            hasTempo: tap.bpm != nil,
            lock: lockText,
            lockColor: lockColor,
            error: tap.error,
            offsetMs: model.prefs.audioOffsetMs,
            energyAmount: model.prefs.audioEnergyAmount,
            // While music plays, how much of the amount the music adds right now: nothing below "Build
            // starts at", all of it from "Drop starts at" (`AppModel.musicEnergyBoost`).
            energyNow: model.autoScenesHearing ? model.musicEnergyBoost : nil,
            still: model.prefs.stillInSilence,
            setOutput: { model.setAudioDevice($0.isEmpty ? nil : $0) },
            setPair: { model.setAudioChannel($0) },
            setOffset: { model.setAudioOffset($0) },
            setEnergy: { model.setAudioEnergyAmount($0) },
            setStill: { model.setStillInSilence($0) }
        )
        .onAppear { tap.refreshDevices() }
    }

    /// System output, the devices found, and the saved one while it is unplugged.
    private var outputChoices: [String] {
        let found = tap.devices.map(\.uid)
        let saved = model.prefs.audioDeviceUID.map { found.contains($0) ? [] : [$0] } ?? []
        return [""] + found + saved
    }

    /// Pairs of the output in use, and the saved pair even when that output does not have it.
    private var pairs: [Int] {
        let offered = tap.source?.pairs ?? 1
        let count = max(1, offered, model.prefs.audioChannel + 1)
        return Array(0..<count)
    }

    private var statusText: String {
        guard tap.isRunning, let source = tap.source else { return String(localized: "Not listening") }
        let channels = AudioTapListener.channelLabel(pair: source.pair)
        let place = String(localized: "\(String(describing: source.deviceName)) · channels \(String(describing: channels))")
        if !tap.isReceiving { return String(localized: "No audio arriving · \(String(describing: place))") }
        if tap.level <= 0 { return String(localized: "Silence · \(String(describing: place))") }
        return place
    }

    private var statusColor: Color {
        guard tap.isRunning else { return Theme.secondary }
        if !tap.isReceiving { return Theme.warn }
        return tap.level > 0 ? Theme.good : Theme.secondary
    }

    private var tempoText: String {
        guard let bpm = tap.bpm else { return String(localized: "— BPM") }
        return String(format: String(localized: "%.1f BPM"), bpm)
    }

    private var lockText: String {
        if tap.locked { return String(localized: "Locked") }
        return tap.hearsSound ? String(localized: "Searching") : String(localized: "No signal")
    }

    private var lockColor: Color {
        if tap.locked { return Theme.good }
        return tap.hearsSound ? Theme.amber : Theme.secondary
    }
}

/// The Listen block, drawn from plain values: where it listens, what it hears and three settings.
/// Every long explanation is closed under "More info".
struct ListenPanel: View {
    let outputs: [String]
    let outputName: (String) -> String
    let output: String
    let pairs: [Int]
    let pair: Int
    /// The level of what is heard, 0…1.
    let level: Double
    let status: String
    let statusColor: Color
    let tempo: String
    let hasTempo: Bool
    let lock: String
    let lockColor: Color
    let error: String?
    /// "Light timing" in milliseconds; positive puts the lights later.
    let offsetMs: Double
    /// "Energy boost": 0 (off) … 1.
    let energyAmount: Double
    /// How much of the boost the music adds now, 0…1; nil while there is no music to judge.
    let energyNow: Double?
    let still: Bool
    let setOutput: (String) -> Void
    let setPair: (Int) -> Void
    let setOffset: (Double) -> Void
    let setEnergy: (Double) -> Void
    let setStill: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            HStack(alignment: .bottom, spacing: 14) {
                FieldColumn("Audio output") {
                    Dropdown(
                        options: outputs, selection: Binding(get: { output }, set: setOutput), label: outputName,
                        title: String(localized: "Audio output")
                    )
                    .frame(width: 260)
                }
                FieldColumn("Channels") {
                    Dropdown(
                        options: pairs, selection: Binding(get: { pair }, set: setPair),
                        label: { pair in String(localized: "Channels \(String(describing: AudioTapListener.channelLabel(pair: pair)))") },
                        title: String(localized: "Channels")
                    )
                    .frame(width: 150)
                    .help(
                        String(
                            localized:
                                "On a DJ controller, channels 1–2 are usually the master output and 3–4 the headphone cue."
                        )
                    )
                }
            }
            HStack(spacing: 10) {
                AudioLevelMeter(level: level).frame(width: 260, height: 8)
                Text(status).font(small).foregroundStyle(statusColor).lineLimit(1)
            }
            // "140.0 BPM · Locked".
            HStack(spacing: 8) {
                Text(tempo).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(hasTempo ? Theme.text : Theme.tertiary)
                Text(lock).font(small).foregroundStyle(lockColor)
            }
            .accessibilityElement(children: .combine)
            if let error {
                Text(error).font(note).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
            LightTimingSetting(offsetMs: offsetMs, set: setOffset)
            SettingSlider(
                title: String(localized: "Energy boost"), value: energyAmount, range: 0...1, step: 0.05, text: energyText, set: setEnergy)
            Toggle(String(localized: "Hold still when the music stops"), isOn: Binding(get: { still }, set: setStill))
                .font(small)
            MoreInfo {
                Text(
                    String(
                        localized:
                            "RAYS hears what this Mac plays to the chosen output: no microphone and no cable. It finds the tempo and the beats in the music and keeps the lights on them, also when you move the tempo fader. Press R on the first beat of a bar so the lights count the bar with you. macOS asks once for permission to capture audio. If the meter stays empty while music plays, allow RAYS in System Settings › Privacy & Security › Screen & System Audio Recording, then choose Listen again."
                    )
                )
                explained(
                    "Light timing", "If the lights hit after the beat you hear, move this left. If they hit before it, move it right.")
                explained(
                    "Energy boost",
                    "Loud music pushes Energy up by itself: nothing in a breakdown, all of this amount in a drop. Your Energy fader stays where you put it. Off: only the fader counts."
                )
                explained(
                    "Hold still when the music stops",
                    "When you cut the music or a track ends, the lights ease to a dim, still glow and the laser goes dark, instead of flashing on with no sound. Turn it off to try scenes without music."
                )
            }
        }
    }

    /// A setting's name, then what it does.
    private func explained(_ title: String.LocalizationValue, _ text: String.LocalizationValue) -> some View {
        (Text(String(localized: title)).fontWeight(.semibold).foregroundColor(Theme.secondary) + Text(verbatim: ": ")
            + Text(String(localized: text)))
    }

    /// "Up to +40 %", and while music plays how much of it the music adds right now.
    private var energyText: String {
        let percent = Int((energyAmount * 100).rounded())
        if percent == 0 { return String(localized: "Off") }
        // The percent sign stays out of the localized text: there it would be a format character.
        let amount = "\(percent) %"
        guard let energyNow else { return String(localized: "Up to +\(amount)") }
        let now = "\(Int((energyNow * 100).rounded())) %"
        return String(localized: "Up to +\(amount) · +\(now) now")
    }
}

/// One setting on a row: its name, a slider that moves in steps (without a tick mark for each one)
/// and what it is set to.
struct SettingSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let text: String
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(small).frame(width: 150, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { set(($0 / step).rounded() * step) }), in: range)
                .frame(width: 220)
                .accessibilityLabel(title)
                .accessibilityValue(text)
            Text(text).font(small).monospacedDigit().foregroundStyle(Theme.secondary)
        }
    }
}

/// "Light timing": moves the lights against the beats of the music, in steps of 5 ms within
/// `Preferences.audioOffsetRange`. One setting, shown for Listen and for rekordbox.
struct LightTimingSetting: View {
    /// Milliseconds; positive puts the lights later.
    let offsetMs: Double
    let set: (Double) -> Void

    var body: some View {
        SettingSlider(
            title: String(localized: "Light timing"), value: offsetMs, range: Preferences.audioOffsetRange, step: 5, text: text, set: set)
    }

    private var text: String {
        let ms = Int(offsetMs.rounded())
        if ms == 0 { return String(localized: "On the beat") }
        let size = String(abs(ms))
        return ms < 0 ? String(localized: "\(size) ms earlier") : String(localized: "\(size) ms later")
    }
}

/// Horizontal bar, 0…1.
private struct AudioLevelMeter: View {
    let level: Double

    var body: some View {
        GeometryReader { geo in
            let filled = geo.size.width * CGFloat(min(1, max(0, level)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(level > 0.95 ? Theme.warn : Theme.good).frame(width: filled)
            }
        }
        .animation(.linear(duration: 0.1), value: level)
        .accessibilityLabel("Audio level")
        .accessibilityValue("\(String(describing: Int((level * 100).rounded()))) percent")
    }
}

struct LearnRow: View {
    @EnvironmentObject private var midi: MIDIService
    @EnvironmentObject private var model: AppModel
    let action: ControlAction

    private var title: String {
        action.sceneIndex.map { model.sceneTitle(SceneID.allCases[$0]) } ?? action.label
    }

    var body: some View {
        let isLearning = midi.learning == action
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1).frame(width: 150, alignment: .leading)
            Text(
                isLearning
                    ? (action.isContinuous ? String(localized: "Move a fader…") : String(localized: "Press a button…"))
                    : (midi.effectiveControl(action)?.label ?? "—")
            )
            .font(small).foregroundStyle(isLearning ? Theme.amber : Theme.secondary)
            .lineLimit(1).frame(width: 120, alignment: .leading)
            Button(isLearning ? String(localized: "Cancel") : String(localized: "Learn")) { midi.learn(isLearning ? nil : action) }
                .controlSize(.small)
            if midi.map.control(for: action) != nil, !isLearning {
                Button {
                    midi.unbind(action)
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless).accessibilityLabel("Remove assignment \(String(describing: title))")
            }
        }
    }
}
