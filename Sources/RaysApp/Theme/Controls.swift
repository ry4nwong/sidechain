import AppKit
import SwiftUI

// The app's own switch, button, dropdown and tick, drawn in the theme's colours. Setup applies the
// button and the switch to everything inside it (`SetupView`), so a panel only names a style when it
// wants a different one.

// MARK: - Button

/// A button of the panels: one height, one corner, three weights.
struct ControlButtonStyle: ButtonStyle {
    enum Kind {
        /// A quiet raised button.
        case normal
        /// The one action of its row, filled with a colour.
        case accent(Color)
    }

    var kind: Kind = .normal

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind)
    }

    /// A view of its own, to read whether the button is enabled.
    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(text)
                .padding(.horizontal, 11)
                .frame(height: Theme.Height.control)
                .background(shape.fill(fill))
                .overlay(shape.strokeBorder(Color.white.opacity(accent == nil ? 0.1 : 0)))
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.4)
                .pointer()
        }

        private var accent: Color? {
            if case let .accent(color) = kind { return color }
            return nil
        }

        private var text: Color {
            if accent != nil { return .black.opacity(0.85) }
            return configuration.role == .destructive ? Theme.bad : Theme.text
        }

        private var fill: Color {
            if let accent { return accent.opacity(configuration.isPressed ? 0.7 : 0.9) }
            return Color.white.opacity(configuration.isPressed ? 0.16 : 0.08)
        }
    }
}

// MARK: - Switch

/// An on/off switch: the label, then the switch. With `.labelsHidden()` the switch stands alone.
struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration)
    }

    private struct Face: View {
        let configuration: ToggleStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            Button {
                configuration.isOn.toggle()
            } label: {
                HStack(spacing: 10) {
                    configuration.label
                    Capsule()
                        .fill(configuration.isOn ? Theme.lavender.opacity(0.9) : Color.white.opacity(0.14))
                        .frame(width: 34, height: 20)
                        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                            Circle().fill(configuration.isOn ? Color.white : Theme.secondary).frame(width: 16, height: 16).padding(2)
                        }
                        .overlay(Capsule().strokeBorder(Color.white.opacity(configuration.isOn ? 0 : 0.1)))
                        .animation(.easeOut(duration: 0.12), value: configuration.isOn)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointer()
            .opacity(isEnabled ? 1 : 0.4)
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(configuration.isOn ? Text("On") : Text("Off"))
        }
    }
}

/// A tick box: the box, then the label.
struct CheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration)
    }

    private struct Face: View {
        let configuration: ToggleStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
            Button {
                configuration.isOn.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    shape.fill(configuration.isOn ? Theme.good.opacity(0.9) : Color.white.opacity(0.08))
                        .frame(width: 18, height: 18)
                        .overlay(shape.strokeBorder(Color.white.opacity(configuration.isOn ? 0 : 0.22)))
                        .overlay {
                            if configuration.isOn {
                                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Color.black.opacity(0.85))
                            }
                        }
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
                    configuration.label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointer()
            .opacity(isEnabled ? 1 : 0.4)
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(configuration.isOn ? Text("On") : Text("Off"))
        }
    }
}

// MARK: - Dropdown

/// A choice from a list: a button in the theme's colours that opens the system menu under it.
///
/// Pure SwiftUI until it is pressed, like `SegmentedChoice`: no platform control sits in the panel.
struct Dropdown<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String
    /// Read by assistive technologies in place of a visible caption.
    var title: String = ""

    @Environment(\.isEnabled) private var isEnabled
    @State private var anchor = MenuAnchor.Box()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        Button(action: open) {
            HStack(spacing: 8) {
                Text(label(selection)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.secondary)
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 10)
            .frame(height: Theme.Height.control)
            .background(shape.fill(Color.white.opacity(0.06)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.1)))
            .contentShape(shape)
        }
        .buttonStyle(.plain).pointer()
        .background(MenuAnchor(box: anchor))
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(title)
        .accessibilityValue(label(selection))
    }

    private func open() {
        guard let view = anchor.view else { return }
        let target = MenuTarget { index in
            if options.indices.contains(index) { selection = options[index] }
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (index, option) in options.enumerated() {
            let item = NSMenuItem(title: label(option), action: #selector(MenuTarget.pick(_:)), keyEquivalent: "")
            item.tag = index
            item.target = target
            item.state = option == selection ? .on : .off
            menu.addItem(item)
        }
        menu.minimumWidth = view.bounds.width
        // Under the button, left edges together. Tracking runs inside this call, which keeps `target` alive.
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.height + 4 : -4), in: view)
    }
}

private final class MenuTarget: NSObject {
    let pick: (Int) -> Void
    init(pick: @escaping (Int) -> Void) { self.pick = pick }
    @objc func pick(_ item: NSMenuItem) { pick(item.tag) }
}

/// An empty view behind the button: where the menu opens.
private struct MenuAnchor: NSViewRepresentable {
    final class Box {
        weak var view: NSView?
    }

    let box: Box

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { box.view = view }
}

// MARK: - Text field

/// A text field in the theme's colours, the same height and corners as a `Dropdown` beside it.
struct FieldStyle: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        content
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .frame(height: Theme.Height.control)
            .background(shape.fill(Color.black.opacity(0.28)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.12)))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

extension View {
    /// Draws a `TextField` as a field of the panels (`FieldStyle`).
    func fieldStyle() -> some View { modifier(FieldStyle()) }
}

// MARK: - Sections of Setup

/// A tab of Setup: its sections one under the other with the same gap, parted by `SectionRule`.
struct SetupSections<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.section) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The hairline between two sections of a tab.
struct SectionRule: View {
    var body: some View { Rectangle().fill(Theme.stroke).frame(height: 1) }
}

/// One section of a tab: a header row (the title, and what switches or opens the section on its
/// right), then its lines with the same gap between them. Flat: only a form that opens inside a
/// section is drawn as a card (`Panel`).
struct SetupSection<Header: View, Content: View>: View {
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            // One height for every header, with or without a control in it.
            HStack(spacing: 12) { header }.frame(minHeight: Theme.Height.control)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Small pieces

/// A small caption over one control of a form row; the caption never wraps.
struct FieldColumn<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.tight) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary)
                .lineLimit(1).fixedSize()
            content
        }
    }
}

/// The long explanation of a panel, closed until it is asked for.
struct MoreInfo<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.tight) {
            Button {
                open.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "info.circle")
                    Text("More info")
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .semibold))
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointer()
            .accessibilityValue(open ? Text("Open") : Text("Closed"))
            if open {
                VStack(alignment: .leading, spacing: Theme.Space.tight) { content }
                    .font(.system(size: 11.5)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
