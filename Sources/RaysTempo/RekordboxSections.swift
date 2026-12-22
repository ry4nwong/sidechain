import Foundation

/// Names every bar of a track Breakdown, Build or Drop from the bass in it.
///
/// The rule, in plain English (the bass of a bar is `RekordboxBar.bass`, 0...255):
///
/// 1. **How heavy is heavy in this track.** Sort the bass of all bars and take the value
///    `heavyPercentile` of the way up (0.85: 85 % of the bars have that much bass or less). That is
///    `top`. A track without bars, or whose `top` is 0, is Breakdown throughout.
/// 2. **Heavy and light bars.** A bar is *heavy* when its bass is at least `enterShare` of `top`,
///    and *light* when it is under `leaveShare` of `top`. A bar between the two is neither.
/// 3. **Stretches.** Walking from the first bar, a stretch starts at a bar when it and the bars
///    after it, `enterBars` in all, are heavy: one loud bar alone starts nothing. A stretch ends
///    before a bar when it and the bars after it, `leaveBars` in all, are light: a dip shorter than
///    that stays inside the stretch. At the end of the track, where fewer than `leaveBars` bars
///    remain, the stretch ends when all that remain are light.
/// 4. **Drop or lead-in.** Every stretch has a mean bass. The stretch with the largest mean is a
///    Drop, and so is every stretch whose mean is at least `dropShare` of that one. A lighter
///    stretch is a lead-in and is Build.
/// 5. **The build before a drop.** The bars right before each Drop, up to `buildBars` of them and
///    never reaching back into another Drop, are Build whatever their bass.
/// 6. Every other bar is Breakdown.
///
/// What follows from it: a track whose bass never changes is one Drop from start to end, and a
/// track whose build carries as much bass as its drop has that build called a Drop.
///
/// Tuning: raise `enterShare` or `enterBars` when a Drop starts too early; lower `leaveShare` or
/// raise `leaveBars` when a Drop ends on a short gap in the bass; raise `dropShare` when a lead-in
/// is called a Drop; `buildBars` is how long the Build before a Drop lasts. Keep `leaveShare` below
/// `enterShare`, so that no bar is heavy and light at once. `RekordboxSectionsTests` holds the
/// values and checks the rule against five real tracks.
public enum RekordboxSections {
    /// How far up the sorted bass of a track `top` is taken, 0...1.
    public static let heavyPercentile = 0.85
    /// A bar is heavy from this share of `top`.
    public static let enterShare = 0.70
    /// How many heavy bars in a row start a stretch.
    public static let enterBars = 3
    /// A bar is light under this share of `top`.
    public static let leaveShare = 0.65
    /// How many light bars in a row end a stretch.
    public static let leaveBars = 3
    /// A stretch is a Drop from this share of the heaviest stretch's mean bass.
    public static let dropShare = 0.80
    /// How many bars before a Drop are Build.
    public static let buildBars = 8

    /// The part of every bar, in order, from the bass of every bar. A bass that is not a number, or
    /// is below 0, counts as 0.
    public static func parts(bass: [Double]) -> [TrackPart] {
        let count = bass.count
        guard count > 0 else { return [] }
        let levels = bass.map { $0.isFinite && $0 > 0 ? $0 : 0 }
        var parts = [TrackPart](repeating: .breakdown, count: count)

        // 1. `top`.
        let top = levels.sorted()[Int(heavyPercentile * Double(count - 1))]
        guard top > 0 else { return parts }

        // 2. Heavy and light bars.
        let heavyFrom = enterShare * top
        let lightUnder = leaveShare * top
        let heavy = levels.map { $0 >= heavyFrom }
        let light = levels.map { $0 < lightUnder }

        // 3. Which bars are in a stretch.
        var inStretch = [Bool](repeating: false, count: count)
        var inside = false
        var bar = 0
        while bar < count {
            if !inside {
                guard bar + enterBars <= count, heavy[bar..<(bar + enterBars)].allSatisfy({ $0 }) else {
                    bar += 1
                    continue
                }
                inside = true
            }
            let ends: Bool
            if bar + leaveBars <= count {
                ends = light[bar..<(bar + leaveBars)].allSatisfy { $0 }
            } else {
                ends = light[bar...].allSatisfy { $0 }
            }
            if ends {
                // The stretch ends before this bar. The bar is not passed: it is looked at again,
                // from outside, as the possible start of the next stretch.
                inside = false
                continue
            }
            inStretch[bar] = true
            bar += 1
        }

        // 4. Every stretch with its mean bass: a Drop, or a lead-in (Build).
        var stretches: [(bars: Range<Int>, mean: Double)] = []
        bar = 0
        while bar < count {
            guard inStretch[bar] else {
                bar += 1
                continue
            }
            var end = bar
            while end < count, inStretch[end] { end += 1 }
            let sum = levels[bar..<end].reduce(0, +)
            stretches.append((bars: bar..<end, mean: sum / Double(end - bar)))
            bar = end
        }
        let best = stretches.map(\.mean).max() ?? 0
        let dropFrom = dropShare * best
        for stretch in stretches {
            let part: TrackPart = stretch.mean >= dropFrom ? .drop : .build
            for index in stretch.bars { parts[index] = part }
        }

        // 5. The bars before every Drop are Build, back to another Drop at most.
        for first in 0..<count where parts[first] == .drop && (first == 0 || parts[first - 1] != .drop) {
            var index = first - 1
            while index >= 0, first - index <= buildBars, parts[index] != .drop {
                parts[index] = .build
                index -= 1
            }
        }

        // 6. Every bar that was not named is still Breakdown.
        return parts
    }

    /// Writes `parts(bass:)` into the bars of a map.
    public static func apply(to map: inout RekordboxTrackMap) {
        let parts = Self.parts(bass: map.bars.map(\.bass))
        for index in map.bars.indices { map.bars[index].part = parts[index] }
    }
}
