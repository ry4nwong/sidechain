import Foundation

/// Names every bar of a track Breakdown, Build or Drop from the low end and the mids in it.
///
/// Why two bands: the low end alone is not enough. A fakeout before a drop often keeps a heavy low
/// rumble while everything else stops, and the drop itself may be carried by the mids with only a
/// moderate low end. A drop is where **both** are there.
///
/// The rule, in plain English (`RekordboxBar.bass` is a bar's low end, `RekordboxBar.mid` its mids,
/// both 0...255):
///
/// 1. **How heavy is heavy in this track.** Sort the low end of all bars and take the value
///    `heavyPercentile` of the way up (0.85: 85 % of the bars have that much or less): that is the
///    track's top low end. The same for the mids. A track without bars, or whose top of either band
///    is 0 (no waveform), is Breakdown throughout.
/// 2. **Heavy and light bars.** A bar is *heavy* when its low end is at least `enterLowShare` of the
///    top low end **and** its mids are at least `enterMidShare` of the top mids. It is *light* when
///    its low end is under `leaveLowShare` of its top **or** its mids are under `leaveMidShare` of
///    theirs. A bar between the two is neither.
/// 3. **Stretches.** Walking from the first bar, a stretch starts at a bar when it and the bars
///    after it, `enterBars` in all, are heavy: one loud bar alone starts nothing. A stretch ends
///    before a bar when it and the bars after it, `leaveBars` in all, are light: a dip shorter than
///    that stays inside the stretch. At the end of the track, where fewer than `leaveBars` bars
///    remain, the stretch ends when all that remain are light.
/// 4. **Drop or lead-in.** Every bar has a weight: the mean of its low end and its mids, each as a
///    share of its top and counted up to 1.5. Every stretch has a mean weight. The stretch with the
///    largest mean is a Drop, and so is every stretch whose mean is at least `dropShare` of that
///    one. A lighter stretch is a lead-in and is Build.
/// 5. **The build before a drop.** The bars right before each Drop, up to `buildBars` of them and
///    never reaching back into another Drop, are Build whatever is in them. A fakeout before a drop
///    is therefore Build.
/// 6. Every other bar is Breakdown.
///
/// What follows from it: a track whose sound never changes is one Drop from start to end, and a
/// track whose build is as full as its drop has that build called a Drop.
///
/// Tuning: raise `enterLowShare`, `enterMidShare` or `enterBars` when a Drop starts too early (a
/// fakeout that still reads as a Drop usually wants a higher `enterMidShare`); lower the two leave
/// shares or raise `leaveBars` when a Drop ends on a short gap; raise `dropShare` when a lead-in is
/// called a Drop; `buildBars` is how long the Build before a Drop lasts. Keep each leave share below
/// its enter share, so that no bar is heavy and light at once. `RekordboxSectionsTests` holds the
/// values and checks the rule against six real tracks.
public enum RekordboxSections {
    /// How far up the sorted values of a band its top is taken, 0...1.
    public static let heavyPercentile = 0.85
    /// A bar is heavy from this share of the top low end, and this share of the top mids.
    public static let enterLowShare = 0.70
    public static let enterMidShare = 0.50
    /// How many heavy bars in a row start a stretch.
    public static let enterBars = 3
    /// A bar is light under this share of the top low end, or under this share of the top mids.
    public static let leaveLowShare = 0.65
    public static let leaveMidShare = 0.45
    /// How many light bars in a row end a stretch.
    public static let leaveBars = 3
    /// A stretch is a Drop from this share of the heaviest stretch's mean weight.
    public static let dropShare = 0.85
    /// How many bars before a Drop are Build.
    public static let buildBars = 8
    /// A band counts towards a bar's weight up to this many times its top.
    static let weightLimit = 1.5

    /// The two numbers of the rule the user may move: how much bass and how much of the mids a bar
    /// needs to count towards a Drop, each as a share of the track's top (0.70 = 70 %). Higher is
    /// stricter: fewer bars are heavy, so a Drop starts later or a busy build is no Drop at all.
    ///
    /// A bar stops counting `leaveGap` below each line. Values are kept to `range` in steps of
    /// `step`. Saved in the preferences; a file without them, or with something else in their place,
    /// gives the standard ones.
    public struct Settings: Codable, Equatable, Sendable {
        public static let range: ClosedRange<Double> = 0.20...1.20
        public static let step = 0.05
        /// A bar is light this far under a line.
        public static let leaveGap = 0.05

        public private(set) var lowShare: Double
        public private(set) var midShare: Double

        /// The tuned values: 70 % of the bass, 50 % of the mids.
        public static let standard = Settings(lowShare: RekordboxSections.enterLowShare, midShare: RekordboxSections.enterMidShare)

        public init(lowShare: Double, midShare: Double) {
            self.lowShare = Self.limited(lowShare, standard: RekordboxSections.enterLowShare)
            self.midShare = Self.limited(midShare, standard: RekordboxSections.enterMidShare)
        }

        public var leaveLowShare: Double { lowShare - Self.leaveGap }
        public var leaveMidShare: Double { midShare - Self.leaveGap }

        /// Inside `range`, on a multiple of `step`; a value that is not a number is the standard one.
        private static func limited(_ value: Double, standard: Double) -> Double {
            guard value.isFinite else { return standard }
            let stepped = (value / step).rounded() * step
            return (min(max(stepped, range.lowerBound), range.upperBound) * 100).rounded() / 100
        }

        private enum CodingKeys: String, CodingKey { case lowShare = "bass", midShare = "mids" }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let low = (try? c.decodeIfPresent(Double.self, forKey: .lowShare)) ?? nil
            let mid = (try? c.decodeIfPresent(Double.self, forKey: .midShare)) ?? nil
            self.init(lowShare: low ?? RekordboxSections.enterLowShare, midShare: mid ?? RekordboxSections.enterMidShare)
        }
    }

    /// The top of each band of a track (step 1 of the rule): what "100 %" of the bass and of the
    /// mids is in this track. 0 for a track without bars.
    public static func tops(low: [Double], mid: [Double]) -> (low: Double, mid: Double) {
        let count = low.count
        guard count > 0 else { return (0, 0) }
        func clean(_ value: Double) -> Double { value.isFinite && value > 0 ? value : 0 }
        let index = Int(heavyPercentile * Double(count - 1))
        let lows = low.map(clean).sorted()
        let mids = (0..<count).map { $0 < mid.count ? clean(mid[$0]) : 0 }.sorted()
        return (lows[index], mids[index])
    }

    /// The part of every bar, in order, from the low end and the mids of every bar. A value that is
    /// not a number, or is below 0, counts as 0, and so does a bar `mid` has no value for.
    public static func parts(low: [Double], mid: [Double], settings: Settings = .standard) -> [TrackPart] {
        let count = low.count
        guard count > 0 else { return [] }
        func clean(_ value: Double) -> Double { value.isFinite && value > 0 ? value : 0 }
        let lows = low.map(clean)
        let mids = (0..<count).map { $0 < mid.count ? clean(mid[$0]) : 0 }
        var parts = [TrackPart](repeating: .breakdown, count: count)

        // 1. The top of each band.
        let index = Int(heavyPercentile * Double(count - 1))
        let topLow = lows.sorted()[index]
        let topMid = mids.sorted()[index]
        guard topLow > 0, topMid > 0 else { return parts }

        // 2. Heavy and light bars.
        var heavy = [Bool](repeating: false, count: count)
        var light = [Bool](repeating: false, count: count)
        var weight = [Double](repeating: 0, count: count)
        for bar in 0..<count {
            heavy[bar] = lows[bar] >= settings.lowShare * topLow && mids[bar] >= settings.midShare * topMid
            light[bar] = lows[bar] < settings.leaveLowShare * topLow || mids[bar] < settings.leaveMidShare * topMid
            weight[bar] = (min(lows[bar] / topLow, weightLimit) + min(mids[bar] / topMid, weightLimit)) / 2
        }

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

        // 4. Every stretch with its mean weight: a Drop, or a lead-in (Build).
        var stretches: [(bars: Range<Int>, mean: Double)] = []
        bar = 0
        while bar < count {
            guard inStretch[bar] else {
                bar += 1
                continue
            }
            var end = bar
            while end < count, inStretch[end] { end += 1 }
            let sum = weight[bar..<end].reduce(0, +)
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

    /// Writes `parts(low:mid:settings:)` into the bars of a map.
    public static func apply(to map: inout RekordboxTrackMap, settings: Settings = .standard) {
        let parts = Self.parts(low: map.bars.map(\.bass), mid: map.bars.map(\.mid), settings: settings)
        for index in map.bars.indices { map.bars[index].part = parts[index] }
    }
}
