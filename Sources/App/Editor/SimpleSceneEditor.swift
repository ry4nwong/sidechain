import SwiftUI
import SidechainCore
import SidechainEngine

/// The scene editor's one screen: the live preview, then the scene's three colors, its rhythm, its
/// feel and, for a pad on a rig with a laser, the pad's laser look. Everything else (tracks, targets,
/// hit shapes, zones) is the full editor, behind "Advanced" in the header.
///
/// It edits the same draft as the full editor, through the same session: undo, Save and Cancel are
/// shared, and switching between the two loses nothing. The rules of a simple scene are
/// `SimpleScene` (SidechainCore); this view only shows them.
struct SimpleSceneEditor: View {
    let session: SceneEditorSession
    let live: LiveState
    let controls: LiveState

    /// Height of the row of cards under the preview.
    private static let cardsHeight: CGFloat = 200

    var body: some View {
        GeometryReader { area in
            VStack(spacing: 14) {
                EditorStagePanel(live: live, controls: controls, target: nil, trackName: nil, onToggleRole: { _ in })
                    .frame(height: max(140, area.size.height - Self.cardsHeight - 14))
                HStack(alignment: .top, spacing: 14) {
                    SimpleSceneCards(session: session)
                    SimpleLaserCard(session: session)
                }
                .frame(height: Self.cardsHeight)
            }
        }
        .padding(14)
    }
}

/// Colors, Rhythm and Feel: the three cards that need nothing but the draft. A plain view of the
/// session, so it can be drawn off-screen without the app model.
struct SimpleSceneCards: View {
    @ObservedObject var session: SceneEditorSession

    var body: some View {
        let draft = session.draft
        let simple = draft.simple
        HStack(alignment: .top, spacing: 14) {
            colors(simple: simple != nil).frame(width: 300)
            rhythm(draft, simple)
            feel(simple).frame(width: 230)
        }
    }

    // MARK: Colors

    private func colors(simple: Bool) -> some View {
        EditorCard {
            VStack(alignment: .leading, spacing: 12) {
                InspectorHeading(String(localized: "Colors"))
                HStack(spacing: 10) {
                    ForEach(0..<CustomScene.colorCount, id: \.self) { i in
                        ColorWell(
                            index: i,
                            color: Binding(
                                get: { [session] in i < session.draft.colors.count ? session.draft.colors[i].swiftUIColor : .black },
                                set: { [session] in session.setColor(i, SceneRGB(color: $0)) }))
                    }
                }
                if simple { note(String(localized: "The hits take the three colors in turn.")) }
            }
        }
    }

    // MARK: Rhythm

    private func rhythm(_ draft: CustomScene, _ simple: SimpleScene?) -> some View {
        EditorCard {
            VStack(alignment: .leading, spacing: 12) {
                InspectorHeading(String(localized: "Rhythm"), detail: simple?.rhythm?.hint)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(SceneRhythm.allCases) { rhythm in
                        ChipButton(title: rhythm.title, selected: simple?.rhythm == rhythm) { session.setRhythm(rhythm) }
                            .help(rhythm.hint)
                    }
                }
                if let simple {
                    SimpleStepRow(steps: simple.steps) { session.cycleSimpleStep($0) }
                    note(String(localized: "One bar. Click a step: full hit, soft hit, off."))
                } else {
                    note(Self.fullEditorNote(draft))
                }
            }
        }
    }

    /// Why the bar is not shown, and what a click on a rhythm or a feel does.
    static func fullEditorNote(_ draft: CustomScene) -> String {
        guard let program = draft.program else {
            return String(localized: "Plays the built-in \(draft.base.title) movement. A rhythm or a feel here replaces it.")
        }
        return String(
            localized:
                "Made in the full editor (\(String(describing: program.tracks.count)) tracks). A rhythm or a feel here replaces them.")
    }

    // MARK: Feel

    private func feel(_ simple: SimpleScene?) -> some View {
        EditorCard {
            VStack(alignment: .leading, spacing: 12) {
                InspectorHeading(String(localized: "Feel"))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6) {
                    ForEach(SceneFeel.allCases) { feel in
                        ChipButton(title: feel.title, selected: simple?.feel == feel) { session.setFeel(feel) }
                            .help(feel.hint)
                    }
                }
                if let feel = simple?.feel { note(feel.hint) }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Theme.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The bar of a simple scene: sixteen steps in four beats. A click cycles a step full, soft, off.
private struct SimpleStepRow: View {
    let steps: [Double]
    let cycle: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(steps.indices, id: \.self) { index in
                let level = steps[index]
                Button {
                    cycle(index)
                } label: {
                    RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                        .fill(fill(level, onBeat: index % SimpleScene.stepsPerBeat == 0))
                        .frame(maxWidth: .infinity).frame(height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointer()
                // A wider gap before each beat, so the four beats read as four groups.
                .padding(.leading, index > 0 && index % SimpleScene.stepsPerBeat == 0 ? 6 : 0)
                .accessibilityLabel("Step \(String(describing: index + 1))")
                .accessibilityValue(
                    level >= 0.999 ? String(localized: "full hit") : (level > 0 ? String(localized: "soft hit") : String(localized: "off")))
            }
        }
    }

    private func fill(_ level: Double, onBeat: Bool) -> Color {
        if level >= 0.999 { return Theme.lavender.opacity(0.95) }
        if level > 0 { return Theme.lavender.opacity(0.42) }
        return Color.white.opacity(onBeat ? 0.085 : 0.05)
    }
}

/// The laser look of the pad being edited: the same setting as in the pad's pop-up on the main window.
/// Shown for a pad's scene on a rig with a laser; a personal scene plays the default look.
private struct SimpleLaserCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: SceneEditorSession

    var body: some View {
        let scene = session.draft
        if let slot = scene.presetSlot, model.patchedLaser != nil {
            let pad = LaserPad(bank: scene.presetBank, slot: slot)
            EditorCard {
                VStack(alignment: .leading, spacing: 12) {
                    InspectorHeading(String(localized: "Laser"))
                    PadLaserPicker(
                        pad: scene.name, looks: model.laserSettings.looks,
                        assigned: model.laserSettings.assignedLookID(bank: pad.bank, slot: pad.slot),
                        defaultLook: model.laserSettings.defaultLook
                    ) { model.assignLaserLook($0, to: pad) }
                    Text("Saved at once, like on the pad.").font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: 230)
        }
    }
}
