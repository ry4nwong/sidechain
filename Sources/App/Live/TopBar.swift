import SwiftUI
import SidechainTempo
import SidechainCore
import SidechainEngine

struct TopBar: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var layout: LiveLayoutStore
    @EnvironmentObject private var palette: CommandPaletteState
    @EnvironmentObject private var live: LiveState

    /// How the bar's two rows change places: the one that comes slides in from above, the one that goes
    /// leaves the same way.
    private static let swap = AnyTransition.move(edge: .top).combined(with: .opacity)
    /// The rows are cut off a little outside the bar, not at its edge: a glow of a button is not, a
    /// row on its way out is.
    private static let clipMargin: CGFloat = 6
    /// Space between the wordmark, the row of controls and Blackout.
    private static let spacing: CGFloat = 10
    /// Room on either side of the wordmark in the narrowest window, where the controls reach all the
    /// way to it: the wordmark is in the middle between the window's margin and the first control.
    /// It is placed from the left, so a wider window adds room on its right only and it stays put.
    private static let wordmarkRoom: CGFloat = 18

    var body: some View {
        let s = live.snapshot
        HStack(spacing: Self.spacing) {
            Wordmark()
                .frame(width: 150, height: 32)
                .padding(.leading, Self.wordmarkRoom)
                .padding(.trailing, Self.wordmarkRoom - Self.spacing)
            // Between the wordmark and Blackout, which stay: the window's controls, or in Layout mode
            // the layout's.
            ZStack {
                if layout.editing {
                    LayoutBarControls().transition(Self.swap)
                } else {
                    controls(s).transition(Self.swap)
                }
            }
            .frame(maxWidth: .infinity, minHeight: Theme.Height.bar, maxHeight: Theme.Height.bar)
            .padding(.vertical, Self.clipMargin)
            .clipped()
            .padding(.vertical, -Self.clipMargin)
            // Also when the mode is switched from somewhere that does not animate it (the command search).
            .animation(LiveLayoutStore.animation, value: layout.editing)
            TopBlackoutButton(blackout: s.blackout, action: model.toggleBlackout)
        }
    }

    private func controls(_ s: EngineSnapshot) -> some View {
        // Pushed to the right by the frame, not by a spacer: a spacer keeps a width of its own, which
        // would stand between the wordmark and the first control in the narrowest window.
        HStack(spacing: Self.spacing) {
            if model.prefs.beatSource == .audio {
                ListenTempoPill(tap: model.audioTap)
            } else if model.prefs.beatSource == .rekordbox {
                RekordboxTempoPill(listener: model.rekordbox)
            } else {
                StatusPill(
                    title: String(localized: "Tempo"),
                    value: TempoWording.status(s.tempo, source: model.prefs.beatSource, listen: model.audioTap, rekordbox: model.rekordbox),
                    color: tempoColor(s.tempo))
            }
            LightsStatusPill(light: model.bluetoothLight, snapshot: s, text: dmxText(s), color: dmxColor(s))
            Button {
                layout.setEditing(true)
            } label: {
                Label("Layout", systemImage: "square.grid.2x2")
            }
            .buttonStyle(BarButtonStyle())
            .help("Move, resize and hide the panels of this window")
            Button {
                model.showSetup = true
            } label: {
                Label("Setup", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(BarButtonStyle())
            .accessibilityHint("Opens the setup for the DMX interface, lights and Link")
            Button {
                palette.isOpen.toggle()
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(BarButtonStyle(square: true))
            .keyboardShortcut("k", modifiers: .command)
            .help("Search scenes and actions · ⌘K")
            .accessibilityLabel("Search scenes and actions")
            AutoScenesButton()
            Button {
                s.stopped ? model.play() : model.pauseShow()
            } label: {
                Label(
                    s.stopped ? String(localized: "Play") : String(localized: "Pause"),
                    systemImage: s.stopped ? "play.fill" : "pause.fill")
            }
            .buttonStyle(BarButtonStyle(tint: Theme.lavender, prominent: s.stopped))
            .help(
                s.stopped
                    ? String(localized: "Starts the selected scene on the beat. A scene pad starts that scene.")
                    : String(localized: "Pauses the show: fades to dark in one beat. Play starts the same scene again."))
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func tempoColor(_ t: TempoSnapshot) -> Color {
        if model.prefs.beatSource == .audio { return TempoWording.listenColor(locked: model.audioTap.locked) }
        if model.prefs.beatSource == .rekordbox { return TempoWording.rekordboxColor(model.rekordbox.status) }
        return t.peers > 0 ? Theme.good : Theme.lavender
    }

    private func dmxText(_ s: EngineSnapshot) -> String {
        if s.armed { return s.sending ? (s.blackout ? "Blackout" : "Live") : String(localized: "Send error") }
        if s.outputRequested { return String(localized: "Reconnecting…") }
        return s.readiness == .ready ? String(localized: "Ready · off") : s.readiness.shortText
    }

    private func dmxColor(_ s: EngineSnapshot) -> Color {
        if s.armed { return s.sending ? Theme.good : Theme.bad }
        return s.readiness == .ready ? Theme.warn : Theme.idle
    }
}

/// The top bar's row in Layout mode: the hidden panels to put back, the presets and Done.
struct LayoutBarControls: View {
    @EnvironmentObject private var layout: LiveLayoutStore

    var body: some View {
        // One button per hidden panel; in a window too narrow for them, one menu that lists them.
        ViewThatFits(in: .horizontal) {
            row {
                ForEach(layout.layout.offeredPanels) { panel in
                    Button {
                        show(panel)
                    } label: {
                        Label(panel.title, systemImage: "plus")
                    }
                    .buttonStyle(BarButtonStyle())
                    .fixedSize()
                    .help("Shows this panel again, in a row of its own at the bottom")
                    .accessibilityLabel("Show \(panel.title)")
                }
            }
            row {
                Menu {
                    ForEach(layout.layout.offeredPanels) { panel in
                        Button(panel.title) { show(panel) }
                    }
                } label: {
                    Label("Add panel", systemImage: "plus")
                }
                .menuStyle(.button)
                .buttonStyle(BarButtonStyle())
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Shows a hidden panel again, in a row of its own at the bottom")
            }
        }
    }

    private func show(_ panel: LivePanel) { layout.update { $0.show(panel) } }

    private func row<Hidden: View>(@ViewBuilder hidden: () -> Hidden) -> some View {
        HStack(spacing: 10) {
            Text("Layout").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.lavender)
                .fixedSize()
                .padding(.leading, 8)
            // Takes the room that is left and no more: the hint is cut short before a button is.
            Text("Drag a panel to move it. Drag between two panels to resize.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            hidden()
            Menu {
                ForEach(LiveLayout.Preset.allCases) { preset in
                    Button(preset.title) { layout.apply(preset) }
                }
            } label: {
                Label("Presets", systemImage: "rectangle.3.group")
            }
            .menuStyle(.button)
            .buttonStyle(BarButtonStyle())
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Starts again from a ready-made layout")
            Button("Done") { layout.setEditing(false) }
                .buttonStyle(BarButtonStyle(tint: Theme.lavender, prominent: true))
                .fixedSize()
        }
    }
}

/// The Lights pill of the top bar. With lights on and no DMX interface, a connected Bluetooth light is
/// what is lit: the pill says so instead of "Reconnecting…".
private struct LightsStatusPill: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var light: BluetoothLightService
    let snapshot: EngineSnapshot
    let text: String
    let color: Color

    var body: some View {
        let bluetooth = !snapshot.armed && snapshot.outputRequested && model.bluetoothLightReady
        let shown = snapshot.blackout ? "Blackout" : String(localized: "Bluetooth only")
        StatusPill(title: String(localized: "Lights"), value: bluetooth ? shown : text, color: bluetooth ? Theme.good : color)
            .help(snapshot.readiness.message)
    }
}

/// Always in the top bar, whatever the layout and in Layout mode too: Esc engages it from anywhere, B
/// or a click resumes.
struct TopBlackoutButton: View {
    let blackout: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text("BLACKOUT").font(.system(size: 12.5, weight: .bold)).tracking(1.4)
                Text(blackout ? String(localized: "B · resume") : "Esc").font(.system(size: 10, weight: .medium))
            }
            .frame(width: 132, height: Theme.Height.bar)
            .foregroundStyle(blackout ? Color.black : Theme.bad)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.bad.opacity(blackout ? 0.9 : 0.13))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).strokeBorder(
                    Theme.bad.opacity(blackout ? 1 : 0.55))
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        }
        .buttonStyle(.plain).pointer()
        .accessibilityLabel(blackout ? String(localized: "Blackout on, press to resume") : "Blackout")
        .help("Esc always triggers blackout. B or click to resume.")
    }
}

/// A red frame around the whole window while blackout is on, visible from across the booth.
struct BlackoutFrame: View {
    @EnvironmentObject private var live: LiveState

    var body: some View {
        if live.snapshot.blackout {
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .strokeBorder(Theme.bad, lineWidth: 3)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

struct StatusPill: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8).shadow(color: color.opacity(0.7), radius: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(title.uppercased()).font(.system(size: 9.5, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.tertiary)
                Text(value).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: 240, minHeight: Theme.Height.bar, maxHeight: Theme.Height.bar, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).strokeBorder(Theme.stroke))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)")
    }
}
