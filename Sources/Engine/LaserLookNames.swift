import Foundation
import SidechainCore

extension LaserSettings {
    /// A name for a new look that no saved look has yet: the cleaned `base`, or `base` with " 2", " 3"…
    /// when it is taken (compared without case). Never longer than `maxNameLength`.
    public func uniqueLookName(_ base: String) -> String {
        let clean = Self.cleanName(base)
        let taken = Set(looks.map { $0.name.lowercased() })
        guard taken.contains(clean.lowercased()) else { return clean }
        var n = 2
        while true {
            let suffix = " \(n)"
            let room = max(1, Self.maxNameLength - suffix.count)
            let candidate = String(clean.prefix(room)).trimmingCharacters(in: .whitespaces) + suffix
            if !taken.contains(candidate.lowercased()) { return candidate }
            n += 1
        }
    }
}
