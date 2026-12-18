import SwiftUI
import RaysOutput
import RaysCore
import RaysControl
import RaysEngine

private let small = Font.system(size: 12)
private let note = Font.system(size: 11.5)

// MARK: - Patch editor

struct PatchEditor: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @Binding var draft: Patch
    @State private var profileID = "varytec.tri180.8"
    @State private var count = 1
    @State private var startAddress = 8
    @State private var universe: Int?
    @State private var showCustom = false
    @State private var showPresets = false

    private var library: ProfileLibrary { draft.library(base: model.library) }

    /// Sorted once per library change, not on every keystroke in the fixture list.
    @State private var orderedProfiles: [FixtureProfile] = []

    /// Universe the ENTTEC in use actually outputs (both ODE ports are on 1 here).
    private var nodeUniverse: Int {
        live.snapshot.network.target?.universes.first.map { Int($0.rawValue) } ?? 1
    }

    var body: some View {
        let issues = draft.validate(library: model.library)
        let nodeUniverses = Set(live.snapshot.network.target?.universes.map { Int($0.rawValue) } ?? [])
        VStack(alignment: .leading, spacing: 18) {
            if model.usingDefaultPatch {
                Label("Starting rig loaded at startup, not saved yet: confirm and save to use it.", systemImage: "exclamationmark.circle")
                    .font(small).foregroundStyle(Theme.warn)
            }

            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Add lights")
                    // Labels above their controls: one baseline for every control, and no label
                    // squeezed into wrapping in a longer language.
                    HStack(alignment: .bottom, spacing: 14) {
                        FieldColumn("Profile") {
                            Picker("Profile", selection: $profileID) {
                                ForEach(orderedProfiles) { p in
                                    Text("\(p.manufacturer) \(p.displayName)" + (p.isVerified ? " ✓" : "")).tag(p.id)
                                }
                            }
                            .labelsHidden()
                            .frame(minWidth: 240, maxWidth: .infinity)
                        }
                        FieldColumn("Quantity") {
                            HStack(spacing: 4) {
                                TextField("1–48", value: $count, format: .number)
                                    .textFieldStyle(.roundedBorder).frame(width: 44).monospacedDigit()
                                    .onChange(of: count) { _, n in count = min(48, max(1, n)) }
                                Stepper("Quantity", value: $count, in: 1...48).labelsHidden()
                            }
                        }
                        FieldColumn("Address") {
                            TextField("1–512", value: $startAddress, format: .number)
                                .textFieldStyle(.roundedBorder).frame(width: 60).monospacedDigit()
                        }
                        FieldColumn("Universe") {
                            UniversePicker(
                                selection: Binding(get: { universe ?? nodeUniverse }, set: { universe = $0 }),
                                nodeUniverses: nodeUniverses
                            )
                            .frame(width: 210)
                        }
                        Button("Add") {
                            if let p = library.profile(id: profileID), (1...512).contains(startAddress) {
                                draft.addGroup(profile: p, count: count, startAddress: startAddress, universe: universe ?? nodeUniverse)
                                startAddress = min(512, startAddress + p.footprint * count)
                            }
                        }
                        .buttonStyle(.borderedProminent).tint(Theme.lavender.opacity(0.6))
                    }
                    if let p = library.profile(id: profileID) {
                        Text(
                            "\(String(describing: p.footprint)) channels each · addresses \(String(describing: startAddress))–\(String(describing: startAddress + p.footprint * count - 1))"
                        )
                        .font(note).foregroundStyle(Theme.tertiary).lineLimit(1)
                    }
                    DisclosureGroup("Custom profile", isExpanded: $showCustom) {
                        CustomProfileEditor { profile in
                            draft.customProfiles.append(profile)
                            profileID = profile.id
                        }
                        .padding(.top, 8)
                    }
                    .font(small)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionLabel("Lights (\(String(describing: draft.fixtures.count)))")
                    Spacer()
                    if !draft.fixtures.isEmpty {
                        Button("Clear", role: .destructive) { draft.fixtures.removeAll() }
                    }
                }
                if draft.fixtures.isEmpty {
                    Text("No lights yet: add them above or load a ready-made rig below.")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.secondary)
                } else {
                    FixtureHeader()
                }
                ForEach($draft.fixtures) { $f in
                    FixtureRow(fixture: $f, profile: library.profile(id: f.profileID), nodeUniverses: nodeUniverses) {
                        draft.fixtures.removeAll { $0.id == f.id }
                    }
                }
                ForEach(issues, id: \.message) { i in
                    Label(i.message, systemImage: "xmark.octagon").font(.system(size: 12.5)).foregroundStyle(Theme.bad)
                }
            }

            DisclosureGroup("Ready-made rigs", isExpanded: $showPresets) {
                VStack(alignment: .leading, spacing: 12) {
                    PresetRow(title: VarytecRig.tri180TestTitle, lines: [VarytecRig.tri180TestInstruction]) {
                        draft = VarytecRig.tri180Test(universe: nodeUniverse)
                    }
                    PresetRow(title: VarytecRig.fullRigTitle, lines: VarytecRig.fullRigInstructions) {
                        draft = VarytecRig.referenceRig(universe: nodeUniverse)
                    }
                    // Offered only when the laser's profile is installed (it ships in Profiles/).
                    if library.profile(id: LaserRig.profileID) != nil {
                        PresetRow(title: LaserRig.laserOnlyTitle, lines: LaserRig.laserOnlyInstructions) {
                            draft = LaserRig.laserOnlyPatch(universe: nodeUniverse)
                        }
                    }
                    // The rope's rigs, offered when its profile is installed; the pair needs the laser's too.
                    if library.profile(id: RopeRig.profileID) != nil {
                        PresetRow(title: RopeRig.ropeOnlyTitle, lines: RopeRig.ropeOnlyInstructions) {
                            draft = RopeRig.ropeOnlyPatch(universe: nodeUniverse)
                        }
                        if library.profile(id: LaserRig.profileID) != nil {
                            PresetRow(title: RopeRig.laserAndRopeTitle, lines: RopeRig.laserAndRopeInstructions) {
                                draft = RopeRig.laserAndRopePatch(universe: nodeUniverse)
                            }
                        }
                    }
                }
                .padding(.top, 8)
            }

            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Quick test · 5 seconds")
                    HStack {
                        Button("Solid red") { model.engine.runDiagnostic(LightColor(1, 0, 0)) }
                        Button("Warm white") { model.engine.runDiagnostic(LightColor(0, 0, 0, 0.25)) }
                        if live.snapshot.isTesting { Button("End test") { model.engine.cancelDiagnostic() } }
                    }
                    .buttonStyle(.bordered)
                    .disabled(live.snapshot.readiness != .ready || live.snapshot.blackout)
                    Text(
                        String(
                            localized:
                                "Uses the saved rig and the master brightness. Afterwards the scene resumes, or the lights turn off if they were off before."
                        )
                    )
                    .font(note).foregroundStyle(Theme.tertiary)
                }
            }
        }
        .onAppear {
            orderedProfiles = library.pickerOrder
            // A new rig starts from the presets; an existing one from its list.
            if draft.fixtures.isEmpty { showPresets = true }
        }
        .onChange(of: draft.customProfiles.map(\.id)) { _, _ in orderedProfiles = library.pickerOrder }
        .onChange(of: model.library.profiles.map(\.id)) { _, _ in orderedProfiles = library.pickerOrder }
    }
}

/// Confirm and save, pinned under the Lights tab so it is always in view.
struct PatchSaveBar: View {
    @EnvironmentObject private var model: AppModel
    @Binding var draft: Patch
    @State private var saveMessage: String?

    var body: some View {
        let issues = draft.validate(library: model.library)
        let dirty = draft != model.patch
        HStack(spacing: 12) {
            Toggle(
                isOn: Binding(
                    get: { draft.isConfirmed(library: model.library) },
                    set: { draft.setConfirmed($0, library: model.library) })
            ) {
                Text("The lights are set like this (Mode DMX, CH Mode, Address)").font(.system(size: 13, weight: .semibold))
            }
            .toggleStyle(.checkbox)
            .disabled(draft.fixtures.isEmpty || !issues.isEmpty)
            .help(
                String(
                    localized: "Every change cancels the confirmation. At startup the output stays off: turn it on with “Turn lights on”."))
            Spacer()
            if let saveMessage {
                Text(saveMessage).font(small).foregroundStyle(Theme.secondary)
            } else if dirty || model.usingDefaultPatch {
                Text("Not saved").font(small).foregroundStyle(Theme.warn)
            }
            Button("Discard changes") {
                draft = model.patch; saveMessage = nil
            }.disabled(!dirty)
            Button("Save") {
                do {
                    try model.savePatch(draft); saveMessage = String(localized: "Saved.")
                } catch { saveMessage = error.localizedDescription }
            }
            .buttonStyle(.borderedProminent).tint(Theme.good.opacity(0.7))
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!issues.isEmpty || !(dirty || model.usingDefaultPatch))
        }
        .onChange(of: draft) { _, _ in saveMessage = nil }
    }
}

/// A small caption over one control of a form row; the caption never wraps.
private struct FieldColumn<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary)
                .lineLimit(1).fixedSize()
            content
        }
    }
}

/// Column titles over the fixture rows; widths match `FixtureRow`.
private struct FixtureHeader: View {
    var body: some View {
        HStack(spacing: 12) {
            Text("Name").frame(width: 160, alignment: .leading)
            Text("Model").frame(width: 230, alignment: .leading)
            Text("Universe").frame(width: 200, alignment: .leading)
            Text("Address")
            Spacer()
        }
        .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.tertiary)
    }
}

struct PresetRow: View {
    let title: String
    let lines: [String]
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                ForEach(lines, id: \.self) { Text($0).font(note).foregroundStyle(Theme.secondary) }
            }
            Spacer()
            Button("Load", action: action).help("Fills the draft: check it on the lights, confirm and save.")
        }
    }
}

struct UniversePicker: View {
    @Binding var selection: Int
    let nodeUniverses: Set<Int>

    var body: some View {
        Picker("Universe", selection: $selection) {
            ForEach(0...1, id: \.self) { u in
                Text(String(localized: "Art-Net universe \(String(describing: u))") + (nodeUniverses.contains(u) ? " · ENTTEC" : "")).tag(u)
            }
        }
        .labelsHidden()
    }
}

struct FixtureRow: View {
    @Binding var fixture: PatchedFixture
    let profile: FixtureProfile?
    let nodeUniverses: Set<Int>
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            TextField("Name", text: $fixture.label).textFieldStyle(.roundedBorder).frame(width: 160)
            Text(profile.map { "\($0.manufacturer) \($0.displayName)" } ?? String(localized: "Unknown profile"))
                .font(small).foregroundStyle(profile == nil ? Theme.bad : Theme.secondary)
                .frame(width: 230, alignment: .leading).lineLimit(1)
            UniversePicker(selection: $fixture.universe, nodeUniverses: nodeUniverses).frame(width: 200)
            Text("A").font(small).foregroundStyle(Theme.tertiary)
            TextField("1–512", value: $fixture.address, format: .number)
                .textFieldStyle(.roundedBorder).frame(width: 54).monospacedDigit()
            if let profile {
                Text("–\(String(format: "%03d", fixture.address + profile.footprint - 1))")
                    .font(small).monospacedDigit().foregroundStyle(Theme.tertiary)
            }
            Spacer()
            Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless).accessibilityLabel("Remove \(String(describing: fixture.label))")
        }
        .padding(.vertical, 4)
    }
}

struct CustomProfileEditor: View {
    let onAdd: (FixtureProfile) -> Void
    @State private var name = String(localized: "Manual")
    @State private var channels: [ChannelDefinition] = [.init(.red), .init(.green), .init(.blue)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(
                String(
                    localized:
                        "Map channel by channel following the light's manual. “Fixed value” is for things like an open shutter; unused channels stay at 0."
                )
            )
            .font(note).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
            TextField("Profile name", text: $name).textFieldStyle(.roundedBorder).frame(width: 260)
            ForEach(channels.indices, id: \.self) { i in
                HStack {
                    Text("Ch \(i + 1)").monospacedDigit().frame(width: 44, alignment: .leading)
                    Picker("Function", selection: $channels[i].kind) {
                        ForEach(ChannelKind.allCases, id: \.self) { k in Text(k.label).tag(k) }
                    }
                    .labelsHidden().frame(width: 220)
                    if channels[i].kind == .constant {
                        Stepper(
                            String(localized: "Value \(String(describing: channels[i].value))"),
                            value: Binding(
                                get: { Int(channels[i].value) }, set: { channels[i].value = UInt8(clamping: $0) }), in: 0...255)
                    }
                    Spacer()
                    Button {
                        channels.remove(at: i)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless).disabled(channels.count <= 1)
                }
            }
            HStack {
                Button("Add channel") { channels.append(.init(.ignore)) }.disabled(channels.count >= 64)
                Spacer()
                Button("Create profile") {
                    let p = FixtureProfile(
                        id: "custom." + UUID().uuidString.prefix(8).lowercased(), name: name,
                        manufacturer: String(localized: "Manual"),
                        mode: String(localized: "\(String(describing: channels.count)) channels"),
                        isGeneric: false, isVerified: false, channels: channels)
                    if p.problems.isEmpty { onAdd(p) }
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(Theme.panel))
    }
}
