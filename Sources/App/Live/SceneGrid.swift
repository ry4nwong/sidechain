import SwiftUI
import SidechainTempo
import SidechainCore
import SidechainEngine

struct SceneGrid: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @ObservedObject var store: CustomScenesStore
    @State private var presetToReset: SceneID?
    @State private var showResetConfirmation = false
    @State private var bankEditor: BankEditorRequest?
    @State private var bankName = ""
    @State private var bankToDelete: SceneBankInfo?
    /// The pad whose Look and Laser pop-up is open.
    @State private var padSettings: SceneID?
    /// The own scene the user asked to delete, until the question is answered.
    @State private var sceneToDelete: CustomScene?

    /// The keys of the bank a new bank would start from, as `SceneBankInfo.keyRange` writes them
    /// (House when no bank is being created).
    private var newBankKeys: String {
        guard case .create(let origin) = bankEditor else { return SceneBankInfo.house.keyRange }
        return (SceneBankInfo.builtIn.first { $0.id == origin } ?? .house).keyRange
    }

    var body: some View {
        let s = live.snapshot
        let bank = model.sceneBankInfo
        let keys = bank.keyRange
        let hasLaser = model.patchedLaser != nil
        let tab = model.sceneTab
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                SectionLabel("Scenes")
                Spacer()
                HStack(spacing: 3) {
                    ForEach(store.sceneBanks) { bank in
                        Button {
                            model.setSceneBank(bank.id)
                        } label: {
                            Text(bank.name)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(tab == .bank(bank.id) ? Theme.text : Theme.secondary)
                                .padding(.horizontal, 12).padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: Theme.Radius.control)
                                        .fill(tab == .bank(bank.id) ? Theme.lavender.opacity(0.22) : .clear))
                        }
                        .buttonStyle(.plain).pointer()
                        .accessibilityLabel("Bank \(String(describing: bank.name))")
                        .accessibilityValue(tab == .bank(bank.id) ? String(localized: "selected") : "")
                        .contextMenu {
                            if !bank.id.isBuiltIn {
                                Button("Rename bank…") {
                                    bankName = bank.name
                                    bankEditor = .rename(bank.id)
                                }
                                Button("Delete bank…", role: .destructive) { bankToDelete = bank }
                            }
                        }
                    }
                    // The user's own scenes, as a tab beside the banks: there once there is one.
                    if !store.personalScenes.isEmpty {
                        Button {
                            model.showsMyScenes = true
                        } label: {
                            Text("My scenes")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(tab == .mine ? Theme.text : Theme.secondary)
                                .padding(.horizontal, 12).padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: Theme.Radius.control)
                                        .fill(tab == .mine ? Theme.amber.opacity(0.22) : .clear))
                        }
                        .buttonStyle(.plain).pointer()
                        .accessibilityLabel("My scenes")
                        .accessibilityValue(tab == .mine ? String(localized: "selected") : "")
                        .help("The scenes you made yourself. Keys 1–9 play them while this tab shows.")
                    }
                    Menu {
                        Button("New scene") { model.beginSceneEditing(nil) }
                        Divider()
                        ForEach(SceneBankInfo.builtIn) { origin in
                            Button(
                                String(localized: "New bank from \(origin.name) (\(String(describing: origin.pads.count)) pads)")
                            ) {
                                bankName = ""; bankEditor = .create(origin.id)
                            }
                            .disabled(!store.canAddSceneBank)
                        }
                    } label: {
                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.secondary).padding(.horizontal, 7).padding(.vertical, 5)
                    }
                    .menuStyle(.borderlessButton).pointer().menuIndicator(.hidden).fixedSize()
                    .help("New scene, or a new bank: its pads start from the House or EDM scenes and you edit them as you like.")
                    .accessibilityLabel("New scene or bank")
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(Theme.panel))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(Theme.stroke))
                .help(
                    "Choose a bank, then a scene. Switching banks keeps the current scene playing and doesn't change the BPM. Keys \(keys) and controller pads follow the selected bank."
                )
            }
            // The scenes file could not be read or written: said here, where the scenes are.
            if let error = store.error {
                HStack {
                    Text(error).font(.system(size: 11)).foregroundStyle(Theme.warn).lineLimit(1).help(error)
                    Button(store.fileIsUnreadable ? String(localized: "Keep a copy and save") : String(localized: "Try again")) {
                        if store.fileIsUnreadable { store.replaceUnreadableFile() } else { store.retrySave() }
                    }.buttonStyle(.link).pointer()
                }
            }
            if tab == .mine {
                ownScenes(s)
            } else {
                HStack(spacing: 12) {
                    // The pads the bank shows: six in House, Breakdown, Build and Drop in the EDM bank.
                    ForEach(Array(bank.pads.enumerated()), id: \.element) { index, scene in
                        let saved = store.preset(scene, bank: model.sceneBank)
                        let variants = model.variants(for: scene)
                        let active =
                            model.presetLook(scene).map { model.activeCustomSceneID == $0.id }
                            ?? (model.activeCustomSceneID == nil && s.scene == scene)
                        SceneCard(
                            scene: scene, modified: model.presetScene(scene), customized: saved != nil,
                            subtitle: FactoryScenes.subtitle(for: scene, in: bank),
                            shortcut: index + 1,
                            selected: active && !s.stopped && s.pendingScene == nil,
                            pending: active && s.pendingScene == scene,
                            countdown: model.live,
                            hasSettings: !variants.isEmpty || hasLaser, showingSettings: settingsOpen(scene),
                            action: { model.selectScene(scene) }, edit: { model.editPreset(scene) }
                        ) {
                            PadSettings {
                                if !variants.isEmpty {
                                    FieldColumn("Look") {
                                        PadVariantPicker(
                                            pad: FactoryScenes.scene(for: scene, in: bank).name, variants: variants, saved: saved?.id
                                        ) { chooseLook($0, for: scene, variants: variants, saved: saved?.id) }
                                    }
                                }
                                if hasLaser {
                                    let pad = LaserPad(bank: model.sceneBank, slot: scene)
                                    FieldColumn("Laser") {
                                        PadLaserPicker(
                                            pad: FactoryScenes.scene(for: scene, in: bank).name, looks: model.laserSettings.looks,
                                            assigned: model.laserSettings.assignedLookID(bank: pad.bank, slot: pad.slot),
                                            defaultLook: model.laserSettings.defaultLook
                                        ) { model.assignLaserLook($0, to: pad) }
                                    }
                                }
                            }
                        }
                        .contextMenu {
                            Button("Edit scene…") { model.editPreset(scene) }
                            Button("Make a personal copy…") { model.copyPreset(scene) }
                            // Ready-made variants of the pad: choosing one saves it as the pad's scene.
                            if !variants.isEmpty {
                                Menu("Variants") {
                                    ForEach(variants) { variant in
                                        Button {
                                            model.useVariant(variant)
                                        } label: {
                                            if saved?.id == variant.id {
                                                Label(variant.name, systemImage: "checkmark")
                                            } else {
                                                Text(verbatim: variant.name)
                                            }
                                        }
                                    }
                                }
                            }
                            if saved != nil {
                                Divider()
                                Button("Restore original preset…", role: .destructive) {
                                    presetToReset = scene; showResetConfirmation = true
                                }
                            }
                        }
                    }
                }
                .frame(height: 112)
            }
        }
        .confirmationDialog(
            "Delete “\(String(describing: sceneToDelete?.name ?? ""))”?",
            isPresented: Binding(get: { sceneToDelete != nil }, set: { if !$0 { sceneToDelete = nil } })
        ) {
            Button("Delete", role: .destructive) {
                if let scene = sceneToDelete { model.deleteCustomScene(scene) }
                sceneToDelete = nil
            }
            Button("Cancel", role: .cancel) { sceneToDelete = nil }
        } message: {
            Text("The scene and its tracks will be removed.")
        }
        .confirmationDialog("Restore the original preset?", isPresented: $showResetConfirmation) {
            Button("Restore original", role: .destructive) {
                if let slot = presetToReset { model.resetPreset(slot) }
                presetToReset = nil
            }
            Button("Cancel", role: .cancel) { presetToReset = nil }
        } message: {
            Text("Your changes to this preset will be removed. You can keep them first with Make a personal copy.")
        }
        .alert(
            bankEditor?.isCreate == true ? String(localized: "New bank") : String(localized: "Rename bank"),
            isPresented: Binding(get: { bankEditor != nil }, set: { if !$0 { bankEditor = nil } })
        ) {
            TextField("Name", text: $bankName)
            Button(bankEditor?.isCreate == true ? String(localized: "Create") : String(localized: "Rename")) {
                switch bankEditor {
                case .create(let origin): model.addSceneBank(name: bankName, origin: origin)
                case .rename(let id): model.renameSceneBank(id, to: bankName)
                case nil: break
                }
                bankEditor = nil
            }
            Button("Cancel", role: .cancel) { bankEditor = nil }
        } message: {
            Text(
                bankEditor?.isCreate == true
                    ? String(localized: "Keys \(newBankKeys) play its scenes. Edit each pad with the pencil.")
                    : String(localized: "The scenes of the bank stay as they are."))
        }
        .confirmationDialog(
            "Delete the bank “\(String(describing: bankToDelete?.name ?? ""))”?",
            isPresented: Binding(get: { bankToDelete != nil }, set: { if !$0 { bankToDelete = nil } })
        ) {
            Button("Delete", role: .destructive) {
                if let bank = bankToDelete { model.deleteSceneBank(bank.id) }
                bankToDelete = nil
            }
            Button("Cancel", role: .cancel) { bankToDelete = nil }
        } message: {
            Text("Its pads and their edits will be removed. Your personal scenes stay.")
        }
    }

    /// The narrowest and the widest an own scene's card is drawn.
    private static let ownCardWidths: ClosedRange<CGFloat> = 170...320

    /// My scenes: one card per scene of the user's own, in the order they were made. A few share the
    /// row like pads do (up to a pad's usual width); more than fit scroll sideways.
    private func ownScenes(_ s: EngineSnapshot) -> some View {
        let scenes = store.personalScenes
        return GeometryReader { room in
            let count = CGFloat(max(1, scenes.count))
            let share = (room.size.width - 12 * (count - 1)) / count
            let width = min(Self.ownCardWidths.upperBound, max(Self.ownCardWidths.lowerBound, share))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(scenes.enumerated()), id: \.element.id) { index, scene in
                        let active = model.activeCustomSceneID == scene.id
                        SceneCard(
                            scene: scene.base, modified: scene, customized: false, subtitle: scene.summary,
                            shortcut: SceneTab.key(forPersonalIndex: index),
                            selected: active && !s.stopped && s.pendingScene == nil,
                            pending: active && s.pendingScene == scene.base,
                            countdown: model.live, hasSettings: false, showingSettings: .constant(false),
                            action: { model.useCustomScene(scene) }, edit: { model.beginSceneEditing(scene) }
                        ) {
                            EmptyView()
                        }
                        .frame(width: width)
                        .contextMenu {
                            Button("Edit scene…") { model.beginSceneEditing(scene) }
                            Button("Duplicate") { store.duplicate(id: scene.id) }
                            Divider()
                            Button("Delete…", role: .destructive) { sceneToDelete = scene }
                        }
                    }
                }
            }
        }
        .frame(height: 112)
    }

    /// Whether the Look and Laser pop-up of `scene` is open: one pad's at a time.
    private func settingsOpen(_ scene: SceneID) -> Binding<Bool> {
        Binding(
            get: { padSettings == scene },
            set: { open in
                if open { padSettings = scene } else if padSettings == scene { padSettings = nil }
            })
    }

    /// A look was chosen in a pad's pop-up.
    private func chooseLook(_ look: EDMVariants.Look, for scene: SceneID, variants: [CustomScene], saved: UUID?) {
        switch look {
        case let .variant(id):
            if let variant = variants.first(where: { $0.id == id }) { model.useVariant(variant) }
        case .original:
            if EDMVariants.current(variants, saved: saved) == .own {
                // The user's own edit of the pad would be lost: ask first, as the menu does. The question
                // belongs to the window, so the pop-up closes before it is asked.
                padSettings = nil
                presetToReset = scene; showResetConfirmation = true
            } else {
                // Back from a variant: nothing of the user's is lost.
                model.resetPreset(scene)
            }
        case .own: break
        }
    }
}

/// The pop-up of a pad: its settings one under the other, in the app's dark look.
private struct PadSettings<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(14)
            .frame(width: 260)
            .background(Theme.panelRaised)
            .foregroundStyle(Theme.text)
            .preferredColorScheme(.dark)
    }
}

/// What the bank name alert is for.
private enum BankEditorRequest: Equatable {
    case create(SceneBank)
    case rename(SceneBank)

    var isCreate: Bool { if case .create = self { return true } else { return false } }
}

struct SceneCard<Settings: View>: View {
    let scene: SceneID
    let modified: CustomScene?
    let customized: Bool
    let subtitle: String
    /// The number key that plays the scene; nil for one without a key (the tenth own scene on).
    let shortcut: Int?
    let selected: Bool
    let pending: Bool
    /// 30 Hz state for the countdown ring of a queued scene (the card itself follows the stable controls).
    let countdown: LiveState
    /// Whether the pad has something to set in its pop-up: ready-made looks, or a laser in the rig.
    let hasSettings: Bool
    @Binding var showingSettings: Bool
    let action: () -> Void
    let edit: () -> Void
    /// What the pop-up shows. The card is a plain view: it is given the controls, not the model.
    @ViewBuilder let settings: () -> Settings

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: action) {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: (modified?.palette ?? scene.palette).map { $0.swiftUIColor.opacity(0.55) },
                                startPoint: .topLeading, endPoint: .bottomTrailing))
                    RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                        .fill(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(modified?.name ?? scene.title).font(.system(size: 17, weight: .semibold, design: .rounded)).lineLimit(1)
                            Spacer()
                            if let shortcut {
                                Text("\(shortcut)").font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Theme.text.opacity(0.6))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(RoundedRectangle(cornerRadius: Theme.Radius.chip).fill(.black.opacity(0.35)))
                            }
                        }
                        Text(
                            pending
                                ? (scene == .respiro ? String(localized: "On the first beat…") : String(localized: "On the next beat…"))
                                : subtitle
                        )
                        .font(.system(size: 11)).foregroundStyle(Theme.text.opacity(0.75)).lineLimit(1)
                    }
                    .padding(12)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                        .strokeBorder(
                            selected ? Theme.text.opacity(0.9) : (pending ? Theme.amber : Theme.stroke),
                            lineWidth: selected || pending ? 2 : 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.panel))
            }
            .buttonStyle(.plain).pointer()
            .accessibilityLabel("Scene \(String(describing: modified?.name ?? scene.title))")
            .accessibilityValue(selected ? String(localized: "active") : (pending ? String(localized: "waiting for the beat") : ""))
            .accessibilityHint(
                shortcut.map { String(localized: "Key \(String(describing: $0)). Use the pencil to edit the scene.") }
                    ?? String(localized: "Use the pencil to edit the scene."))

            if pending {
                PendingCountdownRing(state: countdown)
                    .padding(11)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
            }
            HStack(spacing: 6) {
                if customized {
                    Text("EDITED").font(.system(size: 8, weight: .semibold)).tracking(0.5)
                        .foregroundStyle(Theme.text.opacity(0.8))
                }
                if hasSettings {
                    Button {
                        showingSettings.toggle()
                    } label: {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 11, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(.black.opacity(0.35)))
                    }
                    .buttonStyle(.plain).pointer()
                    .accessibilityLabel("Look and laser of \(String(describing: modified?.name ?? scene.title))")
                    .help("Look and laser of this pad")
                    .popover(isPresented: $showingSettings, arrowEdge: .bottom, content: settings)
                    // A pad that has nothing left to set (another bank, no laser any more) forgets its pop-up.
                    .onDisappear { showingSettings = false }
                }
                Button(action: edit) {
                    Image(systemName: "pencil").font(.system(size: 11, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(.black.opacity(0.35)))
                }
                .buttonStyle(.plain).pointer()
                .accessibilityLabel("Edit preset \(String(describing: modified?.name ?? scene.title))")
                .help(
                    "Edit \(String(describing: modified?.name ?? scene.title)): colors, character and structure on the beat. Saves to the same button."
                )
            }.padding(8)
        }
        .foregroundStyle(Theme.text)
    }
}

/// Fills up while a queued scene waits for its beat; the scene starts when the ring closes.
struct PendingCountdownRing: View {
    @ObservedObject var state: LiveState

    var body: some View {
        let progress = state.snapshot.pendingProgress ?? 0
        ZStack {
            Circle().stroke(Color.white.opacity(0.22), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Theme.amber, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}

/// Which look a pad plays, in the pad's pop-up: the factory scene, one of its ready-made variants
/// (`EDMVariants`) or the user's own edit. Choosing a variant puts it on the pad at once.
struct PadVariantPicker: View {
    /// The pad's factory name ("Drop"), cut from the front of the variants' names.
    let pad: String
    let variants: [CustomScene]
    /// The scene saved for the pad, if any: a variant, or an edit of the user's.
    let saved: UUID?
    /// Called with what was chosen. Never with `.own`: that entry only says what plays.
    let choose: (EDMVariants.Look) -> Void

    var body: some View {
        let current = EDMVariants.current(variants, saved: saved)
        Dropdown(
            options: EDMVariants.looks(variants, saved: saved),
            selection: Binding(get: { current }, set: { look in if look != .own && look != current { choose(look) } }),
            label: name,
            title: String(localized: "Look of \(pad)")
        )
        .help("Try another look for this pad. The one you choose plays at once if the pad is playing, and Auto uses it too.")
    }

    private func name(_ look: EDMVariants.Look) -> String {
        switch look {
        case .original: return String(localized: "Original look")
        case .own: return String(localized: "Your own edit")
        case let .variant(id):
            guard let variant = variants.first(where: { $0.id == id }) else { return "" }
            // "Drop · Rainbow" in the Drop pad's pop-up reads "Rainbow".
            let prefix = pad + " · "
            return variant.name.hasPrefix(prefix) ? String(variant.name.dropFirst(prefix.count)) : variant.name
        }
    }
}

/// The laser look a pad plays, in the pad's pop-up: a list of the saved looks, and "Default"
/// for a pad without a look of its own, which plays the default look whatever that becomes (the same
/// choice as "Look for this pad" in the Laser panel).
///
/// A plain view: it is given the looks and says what was chosen. The app saves the choice for the pad
/// (`AppModel.assignLaserLook`), and a pad that is playing shows the new look at once.
struct PadLaserPicker: View {
    /// The pad's factory name ("Drop"), for assistive technologies.
    let pad: String
    let looks: [LaserLook]
    /// The pad's own look; nil for a pad that plays the default look.
    let assigned: UUID?
    let defaultLook: UUID?
    /// Called with the look chosen, or nil for "Default".
    let choose: (UUID?) -> Void

    var body: some View {
        Dropdown(
            options: [UUID?.none] + looks.map { UUID?.some($0.id) },
            selection: Binding(get: { assigned }, set: { id in if id != assigned { choose(id) } }),
            label: name,
            title: String(localized: "Laser look of \(pad)")
        )
        .help("What the laser shows while this pad plays.")
    }

    private func name(_ id: UUID?) -> String {
        if let id { return looks.first { $0.id == id }?.name ?? "" }
        return String(localized: "Default (\(looks.first { $0.id == defaultLook }?.name ?? ""))")
    }
}
