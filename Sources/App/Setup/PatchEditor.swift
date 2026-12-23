import SwiftUI
import SidechainOutput
import SidechainCore
import SidechainControl
import SidechainEngine

private let small = Font.system(size: 12)
private let note = Font.system(size: 11.5)

// MARK: - Patch editor

/// Reads the app's state for `PatchPanel`.
struct PatchEditor: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @Binding var draft: Patch

    var body: some View {
        let snapshot = live.snapshot
        let universes = snapshot.output.target?.universes.map { Int($0.rawValue) } ?? []
        PatchPanel(
            draft: $draft,
            baseLibrary: model.library,
            startingRig: model.usingDefaultPatch,
            // The universe the cable sends.
            nodeUniverse: universes.first ?? 1,
            nodeUniverses: Set(universes),
            canTest: snapshot.readiness == .ready && !snapshot.blackout,
            isTesting: snapshot.isTesting,
            runTest: { model.engine.runDiagnostic($0) },
            endTest: { model.engine.cancelDiagnostic() })
    }
}

/// The Lights tab, drawn from plain values: the lights of the rig first, then the ready-made rigs and
/// the quick test. The form that adds lights stays closed until "Add light" is pressed.
struct PatchPanel: View {
    @Binding var draft: Patch
    let baseLibrary: ProfileLibrary
    /// The starting rig is loaded and has never been saved.
    let startingRig: Bool
    let nodeUniverse: Int
    let nodeUniverses: Set<Int>
    let canTest: Bool
    let isTesting: Bool
    let runTest: (LightColor) -> Void
    let endTest: () -> Void

    @State private var profileID = "varytec.tri180.8"
    @State private var count = 1
    @State private var startAddress = 8
    @State private var universe: Int?
    /// The form that adds lights: closed until "Add light" is pressed.
    @State var showAdd = false
    @State private var showCustom = false
    @State private var showPresets = false

    private var library: ProfileLibrary { draft.library(base: baseLibrary) }

    /// Sorted once per library change, not on every keystroke in the fixture list.
    @State private var orderedProfiles: [FixtureProfile] = []

    var body: some View {
        let issues = draft.validate(library: baseLibrary)
        SetupSections {
            SetupSection {
                SectionLabel("Lights (\(String(describing: draft.fixtures.count)))")
                Spacer()
                if !draft.fixtures.isEmpty {
                    Button("Clear", role: .destructive) { draft.fixtures.removeAll() }
                }
                Button {
                    showAdd.toggle()
                } label: {
                    Label(
                        showAdd ? String(localized: "Done") : String(localized: "Add light"),
                        systemImage: showAdd ? "checkmark" : "plus")
                }
            } content: {
                if startingRig {
                    Label(
                        "Starting rig loaded at startup, not saved yet: confirm and save to use it.", systemImage: "exclamationmark.circle"
                    )
                    .font(small).foregroundStyle(Theme.warn)
                }
                if showAdd { addForm }
                if draft.fixtures.isEmpty {
                    Text("No lights yet: press Add light, or load a ready-made rig below.")
                        .font(small).foregroundStyle(Theme.secondary)
                } else {
                    VStack(alignment: .leading, spacing: Theme.Space.tight) {
                        FixtureHeader()
                        ForEach($draft.fixtures) { $f in
                            FixtureRow(fixture: $f, profile: library.profile(id: f.profileID), nodeUniverses: nodeUniverses) {
                                draft.fixtures.removeAll { $0.id == f.id }
                            }
                        }
                    }
                }
                ForEach(issues, id: \.message) { i in
                    Label(i.message, systemImage: "xmark.octagon").font(small).foregroundStyle(Theme.bad)
                }
            }

            SectionRule()
            SetupSection {
                SectionLabel("Ready-made rigs")
                Spacer()
                Button {
                    showPresets.toggle()
                } label: {
                    Label(
                        showPresets ? String(localized: "Hide rigs") : String(localized: "Show rigs"),
                        systemImage: showPresets ? "chevron.up" : "chevron.down")
                }
            } content: {
                if showPresets {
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
            }

            SectionRule()
            SetupSection {
                SectionLabel("Quick test · 5 seconds")
            } content: {
                HStack {
                    Button("Solid red") { runTest(LightColor(1, 0, 0)) }
                    Button("Warm white") { runTest(LightColor(0, 0, 0, 0.25)) }
                    if isTesting { Button("End test", action: endTest) }
                }
                .disabled(!canTest)
                Text(
                    String(
                        localized:
                            "Uses the saved rig and the master brightness. Afterwards the scene resumes, or the lights turn off if they were off before."
                    )
                )
                .font(note).foregroundStyle(Theme.tertiary)
            }
        }
        .onAppear {
            orderedProfiles = library.pickerOrder
            // A new rig starts from the presets; an existing one from its list.
            if draft.fixtures.isEmpty { showPresets = true }
        }
        .onChange(of: draft.customProfiles.map(\.id)) { _, _ in orderedProfiles = library.pickerOrder }
        .onChange(of: baseLibrary.profiles.map(\.id)) { _, _ in orderedProfiles = library.pickerOrder }
    }

    /// The form that adds lights to the list: closed until "Add light" is pressed.
    private var addForm: some View {
        Panel {
            VStack(alignment: .leading, spacing: Theme.Space.row) {
                SectionLabel("Add lights")
                // Labels above their controls: one baseline for every control, and no label
                // squeezed into wrapping in a longer language.
                HStack(alignment: .bottom, spacing: 14) {
                    FieldColumn("Profile") {
                        Dropdown(
                            options: orderedProfiles.map(\.id),
                            selection: $profileID,
                            label: { id in
                                guard let p = library.profile(id: id) else { return id }
                                return "\(p.manufacturer) \(p.displayName)" + (p.isVerified ? " ✓" : "")
                            },
                            title: String(localized: "Profile")
                        )
                        .frame(minWidth: 240, maxWidth: .infinity)
                    }
                    FieldColumn("Quantity") {
                        HStack(spacing: 4) {
                            TextField("1–48", value: $count, format: .number)
                                .fieldStyle().frame(width: 44).monospacedDigit()
                                .onChange(of: count) { _, n in count = min(48, max(1, n)) }
                            Stepper("Quantity", value: $count, in: 1...48).labelsHidden()
                        }
                    }
                    FieldColumn("Address") {
                        TextField("1–512", value: $startAddress, format: .number)
                            .fieldStyle().frame(width: 60).monospacedDigit()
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
                    .buttonStyle(ControlButtonStyle(kind: .accent(Theme.lavender)))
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
    }
}

/// Reads the app's state for `PatchSavePanel`.
struct PatchSaveBar: View {
    @EnvironmentObject private var model: AppModel
    @Binding var draft: Patch

    var body: some View {
        PatchSavePanel(
            draft: $draft, saved: model.patch, baseLibrary: model.library, startingRig: model.usingDefaultPatch,
            save: { try model.savePatch($0) })
    }
}

/// Confirm and save, pinned under the Lights tab so it is always in view.
struct PatchSavePanel: View {
    @Binding var draft: Patch
    let saved: Patch
    let baseLibrary: ProfileLibrary
    let startingRig: Bool
    let save: (Patch) throws -> Void

    @State private var saveMessage: String?

    var body: some View {
        let issues = draft.validate(library: baseLibrary)
        let dirty = draft != saved
        HStack(spacing: 12) {
            Toggle(
                isOn: Binding(
                    get: { draft.isConfirmed(library: baseLibrary) },
                    set: { draft.setConfirmed($0, library: baseLibrary) })
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("I've set the mode and address on each light to match this list").font(.system(size: 13, weight: .semibold))
                    Text("The app cannot see the lights, so the output stays off until this is ticked.")
                        .font(note).foregroundStyle(Theme.tertiary)
                }
            }
            .toggleStyle(CheckStyle())
            .disabled(draft.fixtures.isEmpty || !issues.isEmpty)
            .help(
                String(
                    localized: "Every change cancels the confirmation. At startup the output stays off: turn it on with “Turn lights on”."))
            Spacer()
            if let saveMessage {
                Text(saveMessage).font(small).foregroundStyle(Theme.secondary)
            } else if dirty || startingRig {
                Text("Not saved").font(small).foregroundStyle(Theme.warn)
            }
            Button("Discard changes") {
                draft = saved; saveMessage = nil
            }.disabled(!dirty)
            Button("Save") {
                do {
                    try save(draft); saveMessage = String(localized: "Saved.")
                } catch { saveMessage = error.localizedDescription }
            }
            .buttonStyle(ControlButtonStyle(kind: .accent(Theme.good)))
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!issues.isEmpty || !(dirty || startingRig))
        }
        .onChange(of: draft) { _, _ in saveMessage = nil }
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
        Dropdown(
            options: [0, 1], selection: $selection,
            label: { u in
                let name = String(localized: "Universe \(String(describing: u))")
                return nodeUniverses.contains(u) ? name + String(localized: " · on the cable") : name
            },
            title: String(localized: "Universe"))
    }
}

struct FixtureRow: View {
    @Binding var fixture: PatchedFixture
    let profile: FixtureProfile?
    let nodeUniverses: Set<Int>
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            TextField("Name", text: $fixture.label).fieldStyle().frame(width: 160)
            Text(profile.map { "\($0.manufacturer) \($0.displayName)" } ?? String(localized: "Unknown profile"))
                .font(small).foregroundStyle(profile == nil ? Theme.bad : Theme.secondary)
                .frame(width: 230, alignment: .leading).lineLimit(1)
            UniversePicker(selection: $fixture.universe, nodeUniverses: nodeUniverses).frame(width: 200)
            Text("A").font(small).foregroundStyle(Theme.tertiary)
            TextField("1–512", value: $fixture.address, format: .number)
                .fieldStyle().frame(width: 54).monospacedDigit()
            if let profile {
                Text("–\(String(format: "%03d", fixture.address + profile.footprint - 1))")
                    .font(small).monospacedDigit().foregroundStyle(Theme.tertiary)
            }
            Spacer()
            Button(role: .destructive, action: onDelete) { Image(systemName: "trash").foregroundStyle(Theme.secondary) }
                .buttonStyle(.plain).pointer().accessibilityLabel("Remove \(String(describing: fixture.label))")
        }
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
            TextField("Profile name", text: $name).fieldStyle().frame(width: 260)
            ForEach(channels.indices, id: \.self) { i in
                HStack {
                    Text("Ch \(i + 1)").monospacedDigit().frame(width: 44, alignment: .leading)
                    Dropdown(
                        options: Array(ChannelKind.allCases), selection: $channels[i].kind, label: { $0.label },
                        title: String(localized: "Function")
                    )
                    .frame(width: 220)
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
                    .buttonStyle(.plain).pointer().foregroundStyle(Theme.secondary).disabled(channels.count <= 1)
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
