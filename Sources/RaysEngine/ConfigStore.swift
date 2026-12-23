import Foundation
import RaysOutput
import RaysTempo
import RaysCore
import RaysControl

/// Which output driver the engine uses and each driver's settings.
///
/// A fresh install starts on the Open DMX cable (`startingDriverID`). Saved preferences keep the
/// driver they name, Art-Net included: the id is always written. Preferences without a driver id
/// (no `output` key, written before drivers could be chosen) get the starting driver as well.
/// `OutputDriverRegistry.defaultDriverID` is something else: the driver built for an id nobody knows.
public struct OutputSettings: Codable, Equatable, Sendable {
    /// The driver of a fresh install: the USB-to-DMX cable (FTDI) this fork is used with.
    public static let startingDriverID = OpenDMXDriver.driverID

    public var driverID = OutputSettings.startingDriverID
    public var sacn = SACNDriver.Configuration()
    public var dmxUSBPro = DMXUSBProDriver.Configuration()
    /// Open DMX cable (FTDI). Only written to the file once it differs from the defaults, so
    /// settings that never used the cable keep the keys they had.
    public var openDMX = OpenDMXDriver.Configuration()

    public init() {}

    enum CodingKeys: String, CodingKey { case driverID, sacn, dmxUSBPro, openDMX }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = OutputSettings()
        driverID = (try? c.decodeIfPresent(String.self, forKey: .driverID)) ?? d.driverID
        sacn = (try? c.decodeIfPresent(SACNDriver.Configuration.self, forKey: .sacn)) ?? d.sacn
        dmxUSBPro = (try? c.decodeIfPresent(DMXUSBProDriver.Configuration.self, forKey: .dmxUSBPro)) ?? d.dmxUSBPro
        openDMX = (try? c.decodeIfPresent(OpenDMXDriver.Configuration.self, forKey: .openDMX)) ?? d.openDMX
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(driverID, forKey: .driverID)
        try c.encode(sacn, forKey: .sacn)
        try c.encode(dmxUSBPro, forKey: .dmxUSBPro)
        if openDMX != OpenDMXDriver.Configuration() { try c.encode(openDMX, forKey: .openDMX) }
    }

    /// Registry with every driver the app offers, configured from these settings.
    public var registry: OutputDriverRegistry {
        var r = OutputDriverRegistry.builtIn
        let sacn = self.sacn, usb = self.dmxUSBPro, cable = self.openDMX
        r.register(.init(id: SACNDriver.driverID, name: "sACN (E1.31)") { SACNDriver(transport: $0, interfaces: $1, configuration: sacn) })
        r.register(.init(id: DMXUSBProDriver.driverID, name: "ENTTEC DMX USB Pro") { _, _ in DMXUSBProDriver(configuration: usb) })
        r.register(.init(id: OpenDMXDriver.driverID, name: "Open DMX cable (FTDI)") { _, _ in OpenDMXDriver(configuration: cable) })
        return r
    }
}

/// Ableton Link is always active. Auto/xdj adds the bundled Beat Link master follower;
/// midiClock follows MIDI beat clock from any MIDI input (off unless chosen);
/// audio ("Listen") follows the music this Mac plays to an audio output: the beat source of a
/// fresh install (`Preferences.beatSource`), and what a missing or unknown saved value becomes;
/// rekordbox: the tempo, the beat and the part of the track come from rekordbox running on this Mac.
public enum BeatSource: String, Codable, CaseIterable, Sendable {
    case auto, link, xdj, midiClock, audio, rekordbox

    /// Sources that run the Pro DJ Link (Beat Link) listener.
    public var usesProDJLink: Bool { self == .auto || self == .xdj }
}

/// User preferences. Persist the user's output intent, never transient connection/diagnostic state.
public struct Preferences: Codable, Equatable, Sendable {
    public var scene: SceneID = .ambra
    /// Fresh installs start low; existing saved values are kept.
    public var master: Double = 0.25
    public var energy: Double = 0.5
    public var subdivision: Subdivision = .one
    public var preferredNodeIdentity: String?
    public var manualIP: String?
    public var startStopSync = false
    /// Fresh installs listen to the music (rekordbox with a controller sends no tempo). A saved
    /// source is kept, "auto" included: the value is always written.
    public var beatSource: BeatSource = .audio
    public var xdjDeck = 0
    /// Restore output after discovery on launch. Old preferences remain preview-only until enabled.
    public var outputEnabled = false
    public var blackout = false
    public var output = OutputSettings()
    /// "Listen": UID of the audio output whose music is followed. Nil follows the system output.
    public var audioDeviceUID: String?
    /// "Listen": which channel pair of that output is heard. 0 = channels 1–2 (the master output
    /// of a DJ controller), 1 = channels 3–4 (usually the headphone cue), and so on.
    public var audioChannel: Int {
        get { storedAudioChannel ?? 0 }
        set { storedAudioChannel = Self.audioChannels.contains(newValue) && newValue != 0 ? newValue : nil }
    }
    /// Nil for channels 1–2, so preferences that never used another pair are written without the key.
    private var storedAudioChannel: Int?
    /// Channel pairs that can be saved (up to 64 channels).
    public static let audioChannels = 0...31
    /// "Listen": moves the lights against the beats heard, in milliseconds. Positive = lights later,
    /// negative = lights earlier (for the delay of the DMX output, or of the speakers). 0 by default.
    public var audioOffsetMs: Double {
        get { storedAudioOffsetMs ?? 0 }
        set {
            let limited = newValue.isFinite ? min(max(newValue, Self.audioOffsetRange.lowerBound), Self.audioOffsetRange.upperBound) : 0
            storedAudioOffsetMs = limited == 0 ? nil : limited
        }
    }
    /// Nil at 0, so preferences that never moved the offset are written without the key.
    private var storedAudioOffsetMs: Double?
    public static let audioOffsetRange = AudioBeatFollower.offsetRange
    /// "Listen": how far the music's loudness pushes Energy above the fader, 0…1. 0 = off.
    /// Nothing is added below "Build starts at", this much at "Drop starts at" (`AutoThresholds.drive`).
    public var audioEnergyAmount: Double {
        get { storedAudioEnergyAmount ?? Self.defaultAudioEnergyAmount }
        set {
            let limited = newValue.isFinite ? min(max(newValue, 0), 1) : Self.defaultAudioEnergyAmount
            storedAudioEnergyAmount = limited == Self.defaultAudioEnergyAmount ? nil : limited
        }
    }
    /// Nil at the default, so the key is only written once the user chose another amount.
    private var storedAudioEnergyAmount: Double?
    public static let defaultAudioEnergyAmount = 0.4
    /// Auto: the music picks the scene (see `AutoScenes`). Off until the user turns it on.
    public var autoScenes: Bool {
        get { storedAutoScenes ?? false }
        set { storedAutoScenes = newValue ? true : nil }
    }
    /// Nil while off, so preferences that never used Auto are written without the key.
    private var storedAutoScenes: Bool?
    /// Auto: the pad of the selected bank that each level plays.
    public var autoScenePads: AutoScenePads {
        get { storedAutoScenePads ?? AutoScenePads() }
        set { storedAutoScenePads = newValue == AutoScenePads() ? nil : newValue }
    }
    /// Nil at the default pads (1, 3 and 6), so the key is only written once another pad was chosen.
    private var storedAutoScenePads: AutoScenePads?
    /// Auto: where "Build" and "Drop" begin on the meter of the true loudness (`SoundReading.level`).
    /// Saved as `soundThresholds`. Thresholds saved as `autoThresholds` were on another scale (the
    /// bass against its recent peak): that key is neither read nor written.
    public var autoThresholds: AutoThresholds {
        get { storedAutoThresholds ?? AutoThresholds() }
        set { storedAutoThresholds = newValue == AutoThresholds() ? nil : newValue }
    }
    /// Nil at the default thresholds, so the key is only written once one was moved.
    private var storedAutoThresholds: AutoThresholds?
    /// rekordbox beat source: how much bass and how much of the mids a bar needs to count towards a
    /// Drop (`RekordboxSections.Settings`). Saved as `rekordboxDrop`.
    public var rekordboxDrop: RekordboxSections.Settings {
        get { storedRekordboxDrop ?? .standard }
        set { storedRekordboxDrop = newValue == .standard ? nil : newValue }
    }
    /// Nil at the standard values, so the key is only written once a line was moved.
    private var storedRekordboxDrop: RekordboxSections.Settings?
    /// "Listen": while nothing plays, the lights hold a still, dim glow instead of running the
    /// scene. On unless the user turns it off (to try scenes without music).
    public var stillInSilence: Bool {
        get { storedStillInSilence ?? true }
        set { storedStillInSilence = newValue ? nil : false }
    }
    /// Nil while on, so preferences that never turned it off are written without the key.
    private var storedStillInSilence: Bool?
    /// Stream Deck: use a connected Stream Deck MK.2. On unless the user turns it off.
    public var streamDeckEnabled: Bool {
        get { storedStreamDeckEnabled ?? true }
        set { storedStreamDeckEnabled = newValue ? nil : false }
    }
    /// Nil while on, so preferences that never turned the deck off are written without the key.
    private var storedStreamDeckEnabled: Bool?
    /// Stream Deck: brightness of the keys in percent, 10…100.
    public var streamDeckBrightness: Int {
        get { storedStreamDeckBrightness ?? Self.defaultStreamDeckBrightness }
        set {
            let range = Self.streamDeckBrightnessRange
            let limited = min(max(newValue, range.lowerBound), range.upperBound)
            storedStreamDeckBrightness = limited == Self.defaultStreamDeckBrightness ? nil : limited
        }
    }
    /// Nil at the default, so the key is only written once the user chose another brightness.
    private var storedStreamDeckBrightness: Int?
    public static let defaultStreamDeckBrightness = 70
    /// Never below 10 %: darker keys cannot be read and look like a deck that is off.
    public static let streamDeckBrightnessRange = 10...100
    /// Stream Deck: what each key does. The standard layout until the user rearranges it in Setup.
    public var streamDeckKeys: StreamDeckKeys {
        get { storedStreamDeckKeys ?? .standard }
        set { storedStreamDeckKeys = newValue == .standard ? nil : newValue }
    }
    /// Nil at the standard layout, so the key is only written once a key was changed.
    private var storedStreamDeckKeys: StreamDeckKeys?
    /// Bluetooth light: one patched light mirrored to a Bluetooth controller. Off until the user turns it on.
    public var bluetoothLight: BluetoothLightSettings {
        get { storedBluetoothLight ?? BluetoothLightSettings() }
        set { storedBluetoothLight = newValue == BluetoothLightSettings() ? nil : newValue }
    }
    /// Nil at the defaults, so preferences that never used the Bluetooth light are written without the key.
    private var storedBluetoothLight: BluetoothLightSettings?

    public init() {}

    /// Listed by hand because the `stored…` values are saved under the names of their public
    /// properties. A value without a case here would be neither saved nor loaded.
    enum CodingKeys: String, CodingKey {
        case scene, master, energy, subdivision, preferredNodeIdentity, manualIP, startStopSync, beatSource, xdjDeck
        case outputEnabled, blackout, output, audioDeviceUID
        case storedAudioChannel = "audioChannel"
        case storedAudioOffsetMs = "audioOffsetMs"
        case storedAudioEnergyAmount = "audioEnergyAmount"
        case storedAutoScenes = "autoScenes"
        case storedAutoScenePads = "autoScenePads"
        case storedAutoThresholds = "soundThresholds"
        case storedRekordboxDrop = "rekordboxDrop"
        case storedStillInSilence = "stillInSilence"
        case storedStreamDeckEnabled = "streamDeckEnabled"
        case storedStreamDeckBrightness = "streamDeckBrightness"
        case storedStreamDeckKeys = "streamDeckKeys"
        case storedBluetoothLight = "bluetoothLight"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Preferences()
        scene = (try? c.decodeIfPresent(SceneID.self, forKey: .scene)) ?? d.scene
        master = (try? c.decodeIfPresent(Double.self, forKey: .master)) ?? d.master
        energy = (try? c.decodeIfPresent(Double.self, forKey: .energy)) ?? d.energy
        subdivision = (try? c.decodeIfPresent(Subdivision.self, forKey: .subdivision)) ?? d.subdivision
        preferredNodeIdentity = try? c.decodeIfPresent(String.self, forKey: .preferredNodeIdentity)
        manualIP = try? c.decodeIfPresent(String.self, forKey: .manualIP)
        startStopSync = (try? c.decodeIfPresent(Bool.self, forKey: .startStopSync)) ?? d.startStopSync
        beatSource = (try? c.decodeIfPresent(BeatSource.self, forKey: .beatSource)) ?? d.beatSource
        let deck = (try? c.decodeIfPresent(Int.self, forKey: .xdjDeck)) ?? d.xdjDeck
        xdjDeck = (0...4).contains(deck) ? deck : d.xdjDeck
        outputEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .outputEnabled)) ?? d.outputEnabled
        blackout = (try? c.decodeIfPresent(Bool.self, forKey: .blackout)) ?? d.blackout
        output = (try? c.decodeIfPresent(OutputSettings.self, forKey: .output)) ?? d.output
        let device = try? c.decodeIfPresent(String.self, forKey: .audioDeviceUID)
        audioDeviceUID = device?.isEmpty == false ? device : nil
        audioChannel = (try? c.decodeIfPresent(Int.self, forKey: .storedAudioChannel)) ?? d.audioChannel
        audioOffsetMs = (try? c.decodeIfPresent(Double.self, forKey: .storedAudioOffsetMs)) ?? d.audioOffsetMs
        audioEnergyAmount = (try? c.decodeIfPresent(Double.self, forKey: .storedAudioEnergyAmount)) ?? d.audioEnergyAmount
        autoScenes = (try? c.decodeIfPresent(Bool.self, forKey: .storedAutoScenes)) ?? d.autoScenes
        autoScenePads = (try? c.decodeIfPresent(AutoScenePads.self, forKey: .storedAutoScenePads)) ?? d.autoScenePads
        autoThresholds = (try? c.decodeIfPresent(AutoThresholds.self, forKey: .storedAutoThresholds)) ?? d.autoThresholds
        rekordboxDrop = (try? c.decodeIfPresent(RekordboxSections.Settings.self, forKey: .storedRekordboxDrop)) ?? d.rekordboxDrop
        stillInSilence = (try? c.decodeIfPresent(Bool.self, forKey: .storedStillInSilence)) ?? d.stillInSilence
        streamDeckEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .storedStreamDeckEnabled)) ?? d.streamDeckEnabled
        streamDeckBrightness = (try? c.decodeIfPresent(Int.self, forKey: .storedStreamDeckBrightness)) ?? d.streamDeckBrightness
        streamDeckKeys = (try? c.decodeIfPresent(StreamDeckKeys.self, forKey: .storedStreamDeckKeys)) ?? d.streamDeckKeys
        bluetoothLight = (try? c.decodeIfPresent(BluetoothLightSettings.self, forKey: .storedBluetoothLight)) ?? d.bluetoothLight
    }
}

/// Atomic JSON persistence in Application Support/RAYS.
public struct ConfigStore: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// Folder name inside Application Support.
    public static let directoryName = "RAYS"
    /// Folder name used before the project was called RAYS. Moved once by `resolveDirectory(in:)`.
    public static let legacyDirectoryName = "Light System"

    /// `Application Support/RAYS`, after moving an existing `Application Support/Light System` there.
    /// Resolved once per launch.
    public static let defaultDirectory: URL = {
        let base =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return resolveDirectory(in: base)
    }()

    /// Returns `base/RAYS`. When only the legacy `base/Light System` folder exists, it is moved to
    /// `base/RAYS` and a symbolic link is left at the old path, so an older build still finds the same
    /// files. If the move fails the legacy folder is used as it is: saved data is never left behind.
    public static func resolveDirectory(in base: URL, fileManager: FileManager = .default) -> URL {
        let current = base.appendingPathComponent(directoryName, isDirectory: true)
        let legacy = base.appendingPathComponent(legacyDirectoryName, isDirectory: true)
        if fileManager.fileExists(atPath: current.path) { return current }
        // A link at the legacy path is the one left by an earlier migration, never data to move.
        let legacyIsLink = (try? fileManager.destinationOfSymbolicLink(atPath: legacy.path)) != nil
        var isDirectory: ObjCBool = false
        guard !legacyIsLink, fileManager.fileExists(atPath: legacy.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { return current }
        do {
            try fileManager.moveItem(at: legacy, to: current)
        } catch {
            return legacy
        }
        try? fileManager.createSymbolicLink(atPath: legacy.path, withDestinationPath: directoryName)
        return current
    }

    public var patchURL: URL { directory.appendingPathComponent("patch.json") }
    public var preferencesURL: URL { directory.appendingPathComponent("preferences.json") }
    public var profilesDirectory: URL { directory.appendingPathComponent("Profiles", isDirectory: true) }
    public var controllersDirectory: URL { directory.appendingPathComponent("Controllers", isDirectory: true) }
    public var midiURL: URL { directory.appendingPathComponent("midi.json") }

    /// False on a fresh machine: `launchPatch(library:)` then saves the starting rig, unconfirmed.
    public var hasSavedPatch: Bool { FileManager.default.fileExists(atPath: patchURL.path) }

    public func loadMIDIMap() -> MIDIMap {
        var issue: String?
        return loadMIDIMap(issue: &issue)
    }

    /// Like `loadMIDIMap()`, but a `midi.json` that exists and cannot be decoded is first copied aside
    /// (see `preserveUnreadable(_:)`), so the next save cannot silently destroy the learned mappings.
    /// `issue` receives a user-facing message in that case.
    public func loadMIDIMap(issue: inout String?) -> MIDIMap {
        decodeKeepingUnreadable(MIDIMap.self, from: midiURL, issue: &issue) ?? MIDIMap()
    }

    public func saveMIDIMap(_ map: MIDIMap) throws { try write(map, to: midiURL) }

    public func loadPatch() throws -> Patch {
        guard FileManager.default.fileExists(atPath: patchURL.path) else { return .empty }
        return try JSONDecoder().decode(Patch.self, from: Data(contentsOf: patchURL))
    }

    public func savePatch(_ patch: Patch) throws { try write(patch, to: patchURL) }

    public func loadPreferences() -> Preferences {
        var issue: String?
        return loadPreferences(issue: &issue)
    }

    /// Like `loadPreferences()`, but an undecodable `preferences.json` is copied aside first and
    /// reported through `issue`.
    public func loadPreferences(issue: inout String?) -> Preferences {
        decodeKeepingUnreadable(Preferences.self, from: preferencesURL, issue: &issue) ?? Preferences()
    }

    public func savePreferences(_ prefs: Preferences) throws { try write(prefs, to: preferencesURL) }

    /// Laser looks and their pad assignments, next to `show.json`.
    public var laserURL: URL { directory.appendingPathComponent("laser.json") }

    public func loadLaserSettings() -> LaserSettings {
        var issue: String?
        return loadLaserSettings(issue: &issue)
    }

    /// A missing `laser.json` gives the starter looks. One that exists and cannot be decoded is copied
    /// aside first and reported through `issue`, so the next save cannot silently destroy the user's looks.
    public func loadLaserSettings(issue: inout String?) -> LaserSettings {
        decodeKeepingUnreadable(LaserSettings.self, from: laserURL, issue: &issue) ?? LaserSettings()
    }

    public func saveLaserSettings(_ settings: LaserSettings) throws { try write(settings, to: laserURL) }

    /// Decodes `url`. A missing file returns nil quietly; a file that exists but does not decode is
    /// preserved with `preserveUnreadable(_:)` and described in `issue`, then nil is returned.
    private func decodeKeepingUnreadable<T: Decodable>(_ type: T.Type, from url: URL, issue: inout String?) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            let name = url.lastPathComponent
            if let copy = preserveUnreadable(url) {
                issue = String(
                    localized:
                        "\(String(describing: name)) could not be read. RAYS kept a copy as \(String(describing: copy.lastPathComponent)) and started with defaults."
                )
            } else {
                issue = String(localized: "\(String(describing: name)) could not be read and RAYS started with defaults.")
            }
            return nil
        }
    }

    /// Copies an unreadable file next to itself as `<name>.unreadable[-n].json` and returns the copy.
    /// An existing copy is never overwritten, so the first damaged version always survives.
    @discardableResult
    public func preserveUnreadable(_ url: URL) -> URL? {
        let base = url.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        for n in 0..<100 {
            let suffix = n == 0 ? "" : "-\(n)"
            let copy = directory.appendingPathComponent("\(base).unreadable\(suffix).json")
            if fm.fileExists(atPath: copy.path) { continue }
            return (try? fm.copyItem(at: url, to: copy)) != nil ? copy : nil
        }
        return nil
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
