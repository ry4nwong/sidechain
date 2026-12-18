import Foundation

// Placeholder for Auto scenes, which is built separately (AppModel+Auto.swift). It only keeps
// the flag, so the Stream Deck's Auto key has something to switch. Delete this file when the
// real `autoScenesOn` and `setAutoScenes(_:)` arrive.

/// The one `AppModel` of the app keeps its flag here: an extension cannot store it.
@MainActor private var autoScenesPlaceholder = false

extension AppModel {
    var autoScenesOn: Bool { autoScenesPlaceholder }

    func setAutoScenes(_ on: Bool) { autoScenesPlaceholder = on }
}
