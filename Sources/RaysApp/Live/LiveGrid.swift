import SwiftUI
import RaysEngine

/// Owns the Live window arrangement and the Layout mode flag; saves every change to UserDefaults.
@MainActor
final class LiveLayoutStore: ObservableObject {
    static let defaultsKey = DefaultsKey.liveLayout
    /// How Layout mode opens and closes, and how the panels settle after an edit.
    static let animation = Animation.snappy(duration: 0.25)

    /// A panel that is being dragged in Layout mode.
    struct Drag: Equatable {
        var panel: LivePanel
        /// How far the pointer has moved since it took the panel.
        var translation: CGSize
        /// Where the panel lands when it is let go; nil where it would go back to its place.
        var drop: LiveDrop?
    }

    @Published private(set) var layout: LiveLayout
    /// Layout mode. Set it with `setEditing`, which animates the change.
    @Published var editing = false {
        didSet { if !editing { drag = nil } }
    }
    @Published var drag: Drag?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        layout = LiveLayout.decodeSaved(defaults.data(forKey: Self.defaultsKey))
    }

    func setEditing(_ on: Bool) {
        guard on != editing else { return }
        withAnimation(Self.animation) { editing = on }
    }

    /// `animated: false` while an edge is dragged: the panels follow the pointer, they do not chase it.
    func update(animated: Bool = true, _ change: (inout LiveLayout) -> Void) {
        var next = layout
        change(&next)
        guard next != layout else { return }
        if animated {
            withAnimation(Self.animation) { layout = next }
        } else {
            layout = next
        }
        if let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    func apply(_ preset: LiveLayout.Preset) { update { $0 = preset.layout } }

    /// The dragged panel lands where the bar says, or goes back to its place.
    func endDrag() {
        guard let drag else { return }
        withAnimation(Self.animation) {
            if let drop = drag.drop { update { $0.place(drag.panel, drop.edge, of: drop.target) } }
            self.drag = nil
        }
    }
}

extension LivePanel {
    var title: String {
        switch self {
        case .tempo: return String(localized: "Tempo")
        case .stage: return String(localized: "Stage")
        case .scenes: return String(localized: "Scenes")
        case .customScenes: return String(localized: "My scenes")
        case .performance: return String(localized: "Performance")
        case .laser: return String(localized: "Laser")
        case .track: return String(localized: "Track")
        }
    }
}

extension LiveLayout.Preset {
    var title: String {
        switch self {
        case .classic: return String(localized: "Classic")
        case .tempoRight: return String(localized: "Tempo on the right")
        case .bigStage: return String(localized: "Big stage")
        case .minimal: return String(localized: "Minimal")
        }
    }
}

// MARK: - Grid

/// Lays the panels out row by row on the 12-column grid of `LiveLayout`.
/// Rows holding the stage take the free height, down to `minStageHeight`; the other rows keep their natural height.
///
/// In Layout mode a panel is dragged onto a side of another one (a bar shows where it lands) and the
/// edge between two panels of a row is dragged to resize them. Where a drag lands is worked out by
/// `LiveLayout`, from the frames collected here.
struct LiveGrid<PanelView: View>: View {
    let layout: LiveLayout
    var spacing: CGFloat = 14
    /// The stage row is never lower than this: when the panels need more height than the window has,
    /// the stage stops shrinking here and the window scrolls.
    var minStageHeight: CGFloat = 300
    @ViewBuilder let content: (LivePanel) -> PanelView

    @EnvironmentObject private var store: LiveLayoutStore
    /// Every panel's frame in the grid, collected in Layout mode only.
    @State private var frames: [LivePanel: CGRect] = [:]

    var body: some View {
        // One container for every panel, so a panel that changes row is the same view before and after:
        // it slides to its new place and keeps its state.
        PanelRows(rows: layout.rows, spacing: spacing, minFillHeight: minStageHeight) {
            ForEach(layout.slots) { slot in
                content(slot.panel)
                    .modifier(LayoutEditChrome(panel: slot.panel, frames: frames))
            }
        }
        .overlay(alignment: .topLeading) { marks }
        .coordinateSpace(name: LiveGridSpace.name)
        .onPreferenceChange(PanelFramesKey.self) { frames = $0 }
        // Also when the mode is switched from somewhere that does not animate it (the command search).
        .animation(LiveLayoutStore.animation, value: store.editing)
    }

    /// Over the panels: the edges to drag, and the bar that shows where a dragged panel lands.
    private var marks: some View {
        ZStack(alignment: .topLeading) {
            // As large as the grid, so the frames below are measured from its corner.
            Color.clear.allowsHitTesting(false)
            if store.editing, store.drag == nil {
                let width = frames.values.reduce(CGRect.null) { $0.union($1) }.width
                ForEach(layout.resizeHandles(frames: frames)) { handle in
                    ResizeHandle(panel: handle.panel, pitch: LiveLayout.columnPitch(rowWidth: width, gap: spacing))
                        .placed(handle.frame)
                        .transition(.opacity)
                }
            }
            if let drop = store.drag?.drop, let bar = layout.marker(for: drop, frames: frames, gap: spacing) {
                Capsule()
                    .fill(Theme.lavender)
                    .shadow(color: Theme.lavender.opacity(0.6), radius: 6)
                    .placed(bar)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .animation(.snappy(duration: 0.12), value: store.drag?.drop)
    }
}

private enum LiveGridSpace {
    static let name = "liveGrid"
}

/// Which panel a view of the grid shows, for `PanelRows`.
private struct PanelKey: LayoutValueKey {
    static let defaultValue: LivePanel? = nil
}

private struct PanelFramesKey: PreferenceKey {
    static let defaultValue: [LivePanel: CGRect] = [:]

    static func reduce(value: inout [LivePanel: CGRect], nextValue: () -> [LivePanel: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// At `frame`, measured from the top leading corner of the container.
    fileprivate func placed(_ frame: CGRect) -> some View {
        self.frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
    }
}

/// Every panel of the grid, placed by the rows of the layout: each panel is exactly `span` twelfths of
/// the width (gaps included), top aligned in its row. A row that holds the stage takes the height that
/// is left, and is never lower than `minFillHeight` or than its panels need.
private struct PanelRows: Layout {
    let rows: [[LivePanelSlot]]
    let spacing: CGFloat
    let minFillHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 1200
        let heights = rowHeights(width: width, height: proposal.height, views: views(subviews))
        return CGSize(width: width, height: heights.reduce(0, +) + gaps)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let views = views(subviews)
        let heights = rowHeights(width: bounds.width, height: bounds.height, views: views)
        var y = bounds.minY
        for (row, height) in zip(rows, heights) {
            var x = bounds.minX
            for slot in row {
                let width = LiveLayout.width(ofSpan: slot.span, rowWidth: bounds.width, gap: spacing)
                views[slot.panel]?.place(
                    at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
                x += width + spacing
            }
            y += height + spacing
        }
    }

    private var gaps: CGFloat { spacing * CGFloat(max(rows.count - 1, 0)) }

    /// By panel, not by position: a panel that draws nothing gives no view, and the others keep their places.
    private func views(_ subviews: Subviews) -> [LivePanel: LayoutSubview] {
        var views: [LivePanel: LayoutSubview] = [:]
        for view in subviews {
            if let panel = view[PanelKey.self] { views[panel] = view }
        }
        return views
    }

    /// The natural height of every row; with a height to fill, the rows that stretch share what is left.
    private func rowHeights(width: CGFloat, height: CGFloat?, views: [LivePanel: LayoutSubview]) -> [CGFloat] {
        var fills: [Bool] = []
        var heights: [CGFloat] = []
        for row in rows {
            let natural =
                row.map { slot -> CGFloat in
                    let width = LiveLayout.width(ofSpan: slot.span, rowWidth: width, gap: spacing)
                    return views[slot.panel]?.sizeThatFits(ProposedViewSize(width: width, height: nil)).height ?? 0
                }
                .max() ?? 0
            let fill = row.contains { $0.panel.fillsHeight }
            fills.append(fill)
            heights.append(fill ? max(natural, minFillHeight) : natural)
        }
        let stretching = CGFloat(fills.filter { $0 }.count)
        guard let height, stretching > 0 else { return heights }
        let spare = height - heights.reduce(0, +) - gaps
        guard spare > 0 else { return heights }
        return zip(heights, fills).map { $1 ? $0 + spare / stretching : $0 }
    }
}

// MARK: - Layout mode

/// In Layout mode: a dashed outline, one chip of tools, and the whole panel is a handle to drag it by.
/// The panel's own controls are covered, so none is pressed by accident; the lights keep running.
private struct LayoutEditChrome: ViewModifier {
    @EnvironmentObject private var store: LiveLayoutStore
    let panel: LivePanel
    let frames: [LivePanel: CGRect]

    func body(content: Content) -> some View {
        let lifted = store.drag?.panel == panel
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
        content
            .overlay {
                if store.editing {
                    shape
                        .strokeBorder(Theme.lavender.opacity(lifted ? 1 : 0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .overlay {
                if store.editing { dragSurface }
            }
            .overlay(alignment: .topTrailing) {
                if store.editing { PanelTools(panel: panel).padding(8).transition(.opacity) }
            }
            .background {
                if lifted { shape.fill(Theme.panel).shadow(color: .black.opacity(0.6), radius: 18, y: 8) }
            }
            .scaleEffect(lifted ? 0.97 : 1)
            .opacity(lifted ? 0.9 : 1)
            .animation(.snappy(duration: 0.15), value: lifted)
            // After the animation above: the panel follows the pointer, it does not chase it.
            .offset(lifted ? store.drag?.translation ?? .zero : .zero)
            // Outside the offset: the frame is the panel's place in the grid, not where it is dragged to.
            .background {
                if store.editing {
                    GeometryReader { geometry in
                        Color.clear.preference(key: PanelFramesKey.self, value: [panel: geometry.frame(in: .named(LiveGridSpace.name))])
                    }
                }
            }
            .zIndex(lifted ? 1 : 0)
            .layoutValue(key: PanelKey.self, value: panel)
    }

    private var dragSurface: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(LiveGridSpace.name))
                    .onChanged { value in
                        let drop = store.layout.drop(of: panel, at: value.location, frames: frames)
                        let drag = LiveLayoutStore.Drag(panel: panel, translation: value.translation, drop: drop)
                        if store.drag != drag { store.drag = drag }
                    }
                    .onEnded { _ in store.endDrag() }
            )
            .modifier(LayoutCursor(kind: .move))
            .accessibilityElement()
            .accessibilityLabel(String(localized: "\(panel.title) panel"))
            .accessibilityHint("Drag onto a side of another panel to move it there")
            .accessibilityActions {
                if store.layout.canShift(panel, by: -1) {
                    Button("Move earlier") { store.update { $0.shift(panel, by: -1) } }
                }
                if store.layout.canShift(panel, by: 1) {
                    Button("Move later") { store.update { $0.shift(panel, by: 1) } }
                }
                if panel.canHide {
                    Button("Hide") { store.update { $0.hide(panel) } }
                }
            }
    }
}

/// The one chip of a panel in Layout mode, over the surface it is dragged by: hide it, and on the
/// performance panel (which cannot be hidden) choose its faders.
private struct PanelTools: View {
    @EnvironmentObject private var store: LiveLayoutStore
    @EnvironmentObject private var faders: LiveFaderStore
    let panel: LivePanel

    var body: some View {
        HStack(spacing: 2) {
            if panel == .performance {
                tool("slider.horizontal.3", label: String(localized: "Customize faders…")) { faders.showingSettings = true }
            }
            if panel.canHide {
                tool("eye.slash", label: String(localized: "Hide \(panel.title)")) { store.update { $0.hide(panel) } }
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Theme.text)
        .padding(3)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.panelRaised))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).strokeBorder(Theme.lavender.opacity(0.5)))
        .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
    }

    private func tool(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 26, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The edge between `panel` and its right-hand neighbour: a strip in the gap, dragged left or right, a
/// column at a time.
private struct ResizeHandle: View {
    @EnvironmentObject private var store: LiveLayoutStore
    /// The panel on the left of the edge.
    let panel: LivePanel
    /// One column and one gap of the row, in points.
    let pitch: CGFloat
    /// The panel's span when the drag began.
    @State private var start: Int?
    @State private var hovered = false

    var body: some View {
        let span = store.layout.span(of: panel) ?? LiveLayout.minSpan
        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
            .fill(Theme.lavender.opacity(start != nil || hovered ? 1 : 0.6))
            .frame(width: 3, height: 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .gesture(
                // In the grid's space: the strip moves with the edge, the pointer's travel must not.
                DragGesture(minimumDistance: 1, coordinateSpace: .named(LiveGridSpace.name))
                    .onChanged { value in
                        let from = start ?? span
                        start = from
                        let wanted = LiveLayout.span(from, draggedBy: value.translation.width, pitch: pitch)
                        store.update(animated: false) { $0.setSpan(wanted, of: panel) }
                    }
                    .onEnded { _ in start = nil }
            )
            .modifier(LayoutCursor(kind: .resize))
            .help("Drag to resize the two panels")
            .accessibilityElement()
            .accessibilityLabel(String(localized: "Width of \(panel.title)"))
            .accessibilityValue(String(localized: "\(span) of \(LiveLayout.columns) columns"))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: store.update { $0.setSpan(span + 1, of: panel) }
                case .decrement: store.update { $0.setSpan(span - 1, of: panel) }
                @unknown default: break
                }
            }
    }
}

/// The pointer over what is dragged in Layout mode: a hand over a panel, a left-right arrow over an edge.
private struct LayoutCursor: ViewModifier {
    enum Kind { case move, resize }
    let kind: Kind
    /// macOS 14 only: whether this view has pushed its cursor, so it is popped once and only once.
    @State private var pushed = false

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.pointerStyle(kind == .move ? .grabIdle : .columnResize)
        } else if kind == .resize {
            content
                .onHover { inside in
                    guard inside != pushed else { return }
                    pushed = inside
                    if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                }
                .onDisappear {
                    guard pushed else { return }
                    pushed = false
                    NSCursor.pop()
                }
        } else {
            // Panels lie under the edges and the chips: pushed cursors would not unwind in order there.
            content
        }
    }
}

/// Shown under the top bar while Layout mode is on: presets, hidden panels and Done.
struct LayoutEditBar: View {
    @EnvironmentObject private var store: LiveLayoutStore

    var body: some View {
        HStack(spacing: 10) {
            Text("Layout").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.lavender)
            Text("Drag a panel to move it. Drag between two panels to resize.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
            Spacer(minLength: 8)
            ForEach(store.layout.hiddenPanels) { panel in
                Button {
                    store.update { $0.show(panel) }
                } label: {
                    Label(panel.title, systemImage: "plus")
                }
                .accessibilityLabel("Show \(panel.title)")
            }
            Menu {
                ForEach(LiveLayout.Preset.allCases) { preset in
                    Button(preset.title) { store.apply(preset) }
                }
            } label: {
                Text("Presets")
            }
            .fixedSize()
            Button("Done") { store.setEditing(false) }
                .buttonStyle(.borderedProminent).tint(Theme.lavender.opacity(0.8))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.lavender.opacity(0.06)))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .strokeBorder(Theme.lavender.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }
}
