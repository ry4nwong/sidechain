import AppKit
import SwiftUI

extension View {
    /// The pointing hand over a control that is clicked: buttons, switches, dropdowns, pads. A
    /// disabled control keeps the arrow. Sliders, faders, text fields and the drag surfaces of
    /// Layout mode have cursors of their own and do not use this.
    func pointer() -> some View { modifier(PointerModifier()) }
}

private struct PointerModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    /// macOS 14 only: this view has pushed the hand and owes a pop.
    @State private var pushed = false

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(isEnabled ? .link : nil)
        } else {
            content
                .onHover { inside in show(inside && isEnabled) }
                .onChange(of: isEnabled) { _, enabled in if !enabled { show(false) } }
                .onDisappear { show(false) }
        }
    }

    /// Pushes the hand once and pops it once, however the hover events arrive.
    private func show(_ hand: Bool) {
        guard hand != pushed else { return }
        pushed = hand
        if hand { NSCursor.pointingHand.push() } else { NSCursor.pop() }
    }
}
