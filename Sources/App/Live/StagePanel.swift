import SwiftUI
import SidechainTempo
import SidechainCore
import SidechainEngine

struct StagePanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    /// Lights selected by clicking them in the preview (fixture ids).
    @State private var selection: Set<String> = []

    var body: some View {
        let s = live.snapshot
        let selected = s.fixtures.filter { selection.contains($0.id) }
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.03), Color(white: 0.055)], startPoint: .top, endPoint: .bottom))
            LiveStageView(state: model.live, library: model.library, selection: selection) { id, extend in
                select(id, extend: extend)
            }
            .padding(.horizontal, 12)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            HStack(spacing: 8) {
                let isLive = s.armed && s.sending
                Text(isLive ? String(localized: "LIVE") : String(localized: "PREVIEW"))
                    .font(.system(size: 10.5, weight: .bold)).tracking(1.4)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(
                            isLive ? Theme.good.opacity(0.2) : Theme.lavender.opacity(0.18))
                    )
                    .foregroundStyle(isLive ? Theme.good : Theme.lavender)
                Text(stageCaption(s)).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                // Only while a scene would be moving: after Stop and in a blackout the stage is dark anyway.
                StillNote(still: s.still && !s.stopped && !s.blackout)
                if selected.isEmpty && !s.isDemo {
                    Spacer(minLength: 8)
                    Text("Click a light to control it · ⇧ for more")
                        .font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                }
            }
            .padding(14)
            if s.blackout {
                Text("BLACKOUT")
                    .font(.system(size: 34, weight: .semibold, design: .rounded)).tracking(6)
                    .foregroundStyle(Theme.bad.opacity(0.85))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            }
            if !selected.isEmpty {
                LightInspector(fixtures: selected) { selection = [] }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous).strokeBorder(Theme.stroke))
        .onChange(of: s.fixtures.map(\.id)) { _, ids in selection.formIntersection(ids) }
    }

    /// Click selects one light (or clears on a second click); Shift adds or removes; the empty stage clears.
    private func select(_ id: String?, extend: Bool) {
        guard let id else {
            if !extend { selection = [] }
            return
        }
        if extend {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        } else {
            selection = selection == [id] ? [] : [id]
        }
    }

    private func stageCaption(_ s: EngineSnapshot) -> String {
        if s.isDemo { return String(localized: "No lights set up") }
        return s.armed ? String(localized: "Same colors on the lights") : String(localized: "Lights off")
    }
}

/// Says on the stage why the lights do not move: Listen hears no music and the engine holds them
/// still (`EngineSnapshot.still`, "Hold still when the music stops").
///
/// The lights react to a silence at once; the note waits a moment, so the short gaps inside a sparse
/// track do not make it blink.
private struct StillNote: View {
    let still: Bool
    @State private var shown = false

    var body: some View {
        // Always there, so the task below has a view to belong to while the note is hidden.
        HStack(spacing: 0) {
            if shown {
                Text("No sound · lights hold still")
                    .font(.system(size: 12)).foregroundStyle(Theme.warn).lineLimit(1)
                    .help(
                        "Listen hears no music, so the lights hold a dim, still glow. Play a track, or turn off “Hold still when the music stops” in Setup › Controller to try scenes without music."
                    )
            }
        }
        .task(id: still) {
            guard still else {
                shown = false
                return
            }
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { shown = true }
        }
    }
}

/// Floating bar over the stage for the lights picked in the preview: what they are and where they
/// are patched, and the brightness of their position (combined with master brightness).
/// Per-light colour, Solo and Mute come with the group model of ADR 0005.
struct LightInspector: View {
    @EnvironmentObject private var model: AppModel
    let fixtures: [FixtureVisual]
    let onClose: () -> Void

    var body: some View {
        let roles = FixtureRole.allCases.filter { role in fixtures.contains { $0.role == role } }
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(detail).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            .frame(minWidth: 120, alignment: .leading)
            ForEach(roles) { role in
                LabeledSlider(
                    title: role.label,
                    value: Binding(get: { model.showSettings.level(role) }, set: { model.setLevel(role, $0) })
                )
                .frame(width: 170)
                .help("Brightness of the \(String(describing: role.label.lowercased())) light, combined with master brightness.")
            }
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).frame(width: 26, height: 26)
            }
            .buttonStyle(.plain).pointer()
            .foregroundStyle(Theme.secondary)
            .help("Deselect")
            .accessibilityLabel("Deselect the lights")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous).fill(Theme.panelRaised.opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous).strokeBorder(Theme.lavender.opacity(0.45)))
        .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selected lights")
    }

    private var title: String {
        fixtures.count == 1 ? fixtures[0].label : String(localized: "\(String(describing: fixtures.count)) lights")
    }

    private var detail: String {
        guard fixtures.count == 1, let f = fixtures.first else { return fixtures.map(\.label).joined(separator: " · ") }
        switch f.status {
        case .previewOnly: return String(localized: "Preview only · not in the patch")
        case .live, .off: return String(localized: "Universe \(String(describing: f.universe)) · DMX \(String(describing: f.address))")
        }
    }
}
