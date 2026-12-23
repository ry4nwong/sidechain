import Foundation
import SidechainCore

/// The patch the app starts with, and what happened while it was loaded.
public struct LaunchPatch: Equatable, Sendable {
    public var patch: Patch
    /// The starting rig is shown but could not be written to `patch.json`: Setup offers to save it.
    public var unsaved: Bool
    /// Messages for the user (a patch that cannot be read, a rig that cannot be saved).
    public var errors: [String]

    public init(patch: Patch, unsaved: Bool = false, errors: [String] = []) {
        self.patch = patch
        self.unsaved = unsaved
        self.errors = errors
    }
}

extension ConfigStore {
    /// Loads `patch.json` for a launch.
    /// - No file yet (first launch): the starting rig (`RigAutoSetup.startingRig`, the laser alone)
    ///   is saved **unconfirmed** and returned. Without the laser's profile the patch is empty and
    ///   nothing is saved, so a later launch that has the profile still gets the rig.
    /// - A file that cannot be read: the empty patch and a message. The file is left alone.
    /// - The original single-lamp bench patch: upgraded to the Varytec reference rig, after a
    ///   one-time copy to `patch.before-full-rig.json`.
    /// - The "Laser + rope" rig as it was saved when its laser was drawn beside the arch: the laser is
    ///   drawn inside the arch, as the preset draws it now (`RopeRig.redrawn`), and the file is updated.
    ///   Nothing that reaches a light changes, and the patch stays confirmed.
    /// - Any other saved patch, also an empty one: returned as it is.
    public func launchPatch(library: ProfileLibrary) -> LaunchPatch {
        guard hasSavedPatch else { return startingPatch(library: library) }
        var patch = Patch.empty
        do {
            patch = try loadPatch()
        } catch {
            let reason = error.localizedDescription
            let message = String(localized: "Could not read patch.json: \(String(describing: reason)). The real patch stays empty.")
            return LaunchPatch(patch: .empty, errors: [message])
        }
        if let redrawn = RopeRig.redrawn(patch) {
            // Only where the stage draws the laser changes; if the file cannot be written the launch
            // still shows the new drawing and the next launch tries again.
            patch = redrawn
            try? savePatch(redrawn)
        }
        guard let ready = RigAutoSetup.preparedRig(replacing: patch, library: library) else { return LaunchPatch(patch: patch) }
        do {
            let backup = directory.appendingPathComponent("patch.before-full-rig.json")
            if !FileManager.default.fileExists(atPath: backup.path) {
                try FileManager.default.copyItem(at: patchURL, to: backup)
            }
            try savePatch(ready)
            patch = ready
        } catch {
            return LaunchPatch(patch: patch, errors: [Self.automaticRigError(error)])
        }
        return LaunchPatch(patch: patch)
    }

    private func startingPatch(library: ProfileLibrary) -> LaunchPatch {
        guard let rig = RigAutoSetup.startingRig(library: library) else { return LaunchPatch(patch: .empty) }
        do {
            try savePatch(rig)
            return LaunchPatch(patch: rig)
        } catch {
            return LaunchPatch(patch: rig, unsaved: true, errors: [Self.automaticRigError(error)])
        }
    }

    private static func automaticRigError(_ error: Error) -> String {
        String(localized: "Automatic rig: \(String(describing: error.localizedDescription))")
    }
}
