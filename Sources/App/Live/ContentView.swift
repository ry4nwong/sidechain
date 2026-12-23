import SwiftUI
import SidechainTempo
import SidechainCore
import SidechainEngine

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var layoutStore = LiveLayoutStore()
    @StateObject private var faderStore = LiveFaderStore()
    @StateObject private var palette = CommandPaletteState()

    var body: some View {
        WindowTransitionFrame(state: model.editorWindow) {
            // The editor takes the whole window while editing (one window, one engine).
            if let session = model.editorSession {
                SceneEditorView(
                    session: session, live: model.live, controls: model.controls, window: model.editorWindow,
                    onToggleBlackout: { [weak model] in model?.toggleBlackout() }
                )
                .equatable()
            } else {
                GeometryReader { geometry in dashboard(compact: geometry.size.height < 980) }
                    .overlay { BlackoutFrame() }
                    .overlay {
                        if palette.isOpen { CommandPalette().environmentObject(model.customScenes) }
                    }
                    .environmentObject(layoutStore)
                    .environmentObject(faderStore)
                    .environmentObject(palette)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .foregroundStyle(Theme.text)
        .sheet(isPresented: $model.showSetup) {
            SetupView(initialDraft: model.patch)
                .interactiveDismissDisabled()
                .environmentObject(model)
                // Setup reads only status (output, readiness, tests): the change-only snapshot keeps
                // its forms from re-rendering 30 times a second.
                .environmentObject(model.controls)
        }
    }

    /// The top bar stays where it is; the panels under it scroll when they do not fit, so a panel that
    /// ends up under the window's lower edge (the laser at the bottom of a tall layout) is reached by
    /// scrolling, not by making the window taller. While everything fits, the panels are as tall as the
    /// room under the bar and the stage takes what is left.
    /// The saved layout, without the Track panel while there is no track to draw: it shows what
    /// rekordbox plays. In Layout mode it is there whatever the beat source, to be moved or hidden.
    private var shownLayout: LiveLayout {
        let layout = layoutStore.layout
        return model.prefs.beatSource == .rekordbox || layoutStore.editing ? layout : layout.hiding([.track])
    }

    private func dashboard(compact: Bool) -> some View {
        let gap: CGFloat = compact ? 10 : 14, edge: CGFloat = compact ? 14 : 18
        return VStack(spacing: 0) {
            VStack(spacing: gap) {
                TopBar()
            }
            .padding([.horizontal, .top], edge)
            GeometryReader { room in
                ScrollView(.vertical) {
                    VStack(spacing: gap) {
                        LiveGrid(layout: shownLayout, spacing: gap) { panel in
                            switch panel {
                            case .tempo: TempoPanel(compact: compact)
                            case .stage: StagePanel()
                            case .scenes: SceneGrid(store: model.customScenes)
                            // Retired: the store never keeps it in the layout (`LiveLayout.current`).
                            case .customScenes: EmptyView()
                            case .performance: ControlBar()
                            case .laser: LaserPanel()
                            case .track: TrackPanel(listener: model.rekordbox)
                            }
                        }
                        if !layoutStore.layout.contains(.stage) { Spacer(minLength: 0) }
                    }
                    // The gap under the bar is part of what scrolls: at rest the fade below lies over
                    // nothing, and a panel on its way up dims into the bar instead of being cut off.
                    .padding(.top, gap)
                    .padding([.horizontal, .bottom], edge)
                    // At least as tall as the room: the scroll view measures its content without a height,
                    // but this frame then places it at the room's height, so the stage row (the one row
                    // that stretches) takes what is left instead of resting at its minimum.
                    .frame(minHeight: room.size.height)
                }
                .overlay(alignment: .top) {
                    LinearGradient(colors: [Theme.background, Theme.background.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: gap)
                        .allowsHitTesting(false)
                }
            }
        }
        .environmentObject(model.controls)
        .environmentObject(layoutStore)
    }
}

// MARK: - Controls

struct ControlBar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View { ControlBarContent(light: model.bluetoothLight) }
}

/// Observes the Bluetooth light as well, so the bar shows lights on when it is the only light that is lit.
private struct ControlBarContent: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var faders: LiveFaderStore
    @ObservedObject var light: BluetoothLightService

    var body: some View {
        let s = live.snapshot
        PerformanceControls(
            state: PerformanceControlState(
                master: model.prefs.master, energy: model.prefs.energy,
                show: model.showSettings, faderSetup: model.faderSetup,
                faders: faders.layout.visible(in: model.faderSetup), blackout: s.blackout, armed: s.armed,
                outputRequested: s.outputRequested, live: s.isLive, readiness: s.readiness,
                bluetooth: s.outputRequested && model.bluetoothLightReady),
            onMaster: model.setMaster, onWhite: model.setWhiteLevel, onEnergy: model.setEnergy,
            onLevel: { model.setLevel(group: $0, $1) }, onOutput: model.toggleOutput,
            onBuild: model.setBuildDropHeld, onFlash: model.engine.setAccent)
    }
}
