import Foundation

/// Every `UserDefaults` key the app uses, in one place. The raw values are what existing
/// installations already have on disk: never change them (a test pins each one). Most still carry
/// "LightSystem", the app's first name: they are storage names nobody sees.
public enum DefaultsKey {
    /// Set once the first launch has written its starting preferences (`ShowSession.applyAutomaticSetupIfNeeded`).
    public static let automaticSetup = "LightSystem.automaticSetup.v1"
    /// UUID of the custom scene or edited preset to restore at launch.
    public static let customScene = "LightSystem.customScene"
    /// Internal tempo kept when no Link peer or external clock was present at quit.
    public static let internalBPM = "LightSystem.internalBPM"
    /// Scene bank shown on the scene grid.
    public static let sceneBank = "LightSystem.sceneBank"
    /// Arrangement of the Live window panels (`LiveLayout` as JSON).
    public static let liveLayout = "LightSystem.liveLayout"
    /// Order and hidden faders of the performance panel (`LiveFaderLayout` as JSON).
    public static let liveFaders = "LightSystem.liveFaders"

    /// Set once the values saved under the app's earlier identifier were taken over (`EarlierDefaults`).
    public static let earlierDefaultsAdopted = "Sidechain.earlierDefaultsAdopted"

    public static let all = [
        automaticSetup, customScene, internalBPM, sceneBank, liveLayout, liveFaders, earlierDefaultsAdopted,
    ]
}

/// The values the app keeps in `UserDefaults` are filed under its bundle identifier. That changed
/// with the app's name, so at the first launch under the new one the values saved under the earlier
/// identifier are copied over, once. The earlier values are left where they are.
public enum EarlierDefaults {
    /// The app's bundle identifier (`BUNDLE_ID` in `Scripts/build-app.sh`; a test keeps the two equal).
    public static let currentDomain = "io.github.ry4nwong.sidechain"
    /// The app's bundle identifiers before this one, the latest first.
    public static let domains = ["io.github.gasparoff.rays"]
    /// Every identifier a running copy of the app may have: this build's, and a build from before
    /// the rename that is still open. Two copies must never drive the same DMX cable.
    public static let everyDomain = [currentDomain] + domains

    /// Copies the app's keys from the first earlier domain that has any of them, unless that was
    /// done before. Returns the keys copied.
    @discardableResult
    public static func adopt(into defaults: UserDefaults = .standard) -> [String] {
        guard !defaults.bool(forKey: DefaultsKey.earlierDefaultsAdopted) else { return [] }
        let saved = domains.lazy.compactMap { defaults.persistentDomain(forName: $0) }.first { values in
            DefaultsKey.all.contains { values[$0] != nil }
        }
        return adopt(saved ?? [:], into: defaults)
    }

    /// Copies each of the app's keys that `saved` has and `defaults` does not, and marks the job
    /// done. A key the new domain already has is never overwritten.
    @discardableResult
    static func adopt(_ saved: [String: Any], into defaults: UserDefaults) -> [String] {
        guard !defaults.bool(forKey: DefaultsKey.earlierDefaultsAdopted) else { return [] }
        var copied: [String] = []
        for key in DefaultsKey.all where key != DefaultsKey.earlierDefaultsAdopted {
            guard let value = saved[key], defaults.object(forKey: key) == nil else { continue }
            defaults.set(value, forKey: key)
            copied.append(key)
        }
        defaults.set(true, forKey: DefaultsKey.earlierDefaultsAdopted)
        return copied
    }
}

/// Names of in-process notifications, kept next to the defaults keys for the same reason.
public enum AppNotificationName {
    /// The scene editor asks its number fields to commit the text being typed.
    public static let sceneEditorCommitNumbers = "LightSystem.sceneEditor.commitNumbers"
}
