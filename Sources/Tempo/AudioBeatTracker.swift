import Foundation

/// Keeps a beat grid on the onset history.
///
/// Positions are in onset frames (fractional). The phase is measured by laying a train of pulses,
/// one per beat, over the last seconds of the history and finding the shift with the most onset
/// strength under it. The two bands are measured apart and each counts by how sharply it prefers
/// one shift: in house the kicks (low band) outvote the off-beat hats, in dubstep the snares and
/// hats (bright band) outvote a busy bass line.
///
/// Once the grid has been confirmed for a few seconds it is held, not chased:
/// - Every measurement is compared with what the grid was built on (`evidence`, 0…1: how much of
///   the onset strength that confirmed the grid is under the pulses now, band by band).
/// - Strong evidence near the grid moves it a fraction of the way. Weak evidence (a fill, a
///   riser, a breakdown, silence) moves nothing: the grid coasts and stays `locked`.
/// - Evidence somewhere else only counts when it has a good part of that strength in both
///   bands and stays in one place: for 1.5 s when it clearly outweighs what is left at the grid
///   (the music jumped), for 4 s when it merely matches it. Then the grid goes there at once.
/// - While the tempo is moving (`loosen`) the grid is followed closely again, as during the
///   search.
/// - After `maxHoldBeats` without confirmation the grid is no longer trusted and the search
///   starts over.
struct BeatTracker: Sendable {
    /// Seconds of history under the pulse train.
    static let window = 5.0
    /// Weight of each older pulse relative to the one after it.
    static let pulseDecay = 0.9
    /// Share of a phase error corrected per measurement, with full evidence.
    static let gain = 0.3
    /// Phase error (in beats) up to which a measurement agrees with the grid.
    static let tolerance = 0.12
    /// The pulse train has to stand out from the average by this factor to be believed.
    static let minContrast = 1.5
    /// Mean onset strength under the pulses below which there is nothing to align to.
    static let minStrength = 0.03
    /// How much more the kick band counts than the bright band at equal sharpness, when it
    /// repeats every beat (four on the floor).
    static let kickPreference = 8.0
    /// Mean onset strength below which a band has no say in the phase.
    static let bandFloor = 0.004

    /// Agreeing measurements before `locked`.
    static let lockCount = 4
    /// Agreeing measurements (4 s) before the grid is held against weak or scattered evidence.
    static let solidCount = 8
    /// Evidence below this moves a held grid not at all; from `fullEvidence` up it moves it fully.
    static let weakEvidence = 0.3
    static let fullEvidence = 0.6
    /// How fast the reference follows the onset strength under a confirmed grid, per measurement.
    static let referenceRate = 0.05
    /// Evidence a different phase needs before it counts against a held grid.
    static let contraryEvidence = 0.4
    /// Measurements in a row that have to point at the same different phase: when it clearly
    /// outweighs what is left at the grid, and when it only matches it (the grid may sit on a
    /// lesser part of the pattern, but a fill does not last four seconds in one place).
    static let contraryCount = 3
    static let patientCount = 8
    /// Beats a grid is trusted without confirmation: 32 bars, the longest usual breakdown
    /// (55 s at 140 BPM). The tempo rests at its long-term mean meanwhile; with the 0.05 BPM
    /// that is typically off by, the grid drifts about 5 % of a beat in that time, well inside
    /// `tolerance`, so the returning beat confirms it without a jump.
    static let maxHoldBeats = 128.0

    /// Position of the next beat to report; nil until a phase was found.
    private(set) var nextBeat: Double?
    private(set) var beatIndex = 0
    /// The grid is trusted: confirmed often enough, and not too long ago.
    private(set) var locked = false
    /// 0…1: how fully the last measurement confirmed the grid. 0 while it is held or searched for.
    private(set) var confirmation = 0.0
    private var lastBeat: Double?
    private var agreement = 0
    private var contrary = 0
    private var contraryPosition = 0.0
    /// Frame of the last confirmation.
    private var lastConfirmed = 0
    /// Onset strength per band that the grid was confirmed with (running mean).
    private var lowReference = 0.0
    private var highReference = 0.0
    private let windowFrames: Int
    private var lowTrain: [Double]
    private var highTrain: [Double]

    /// A shift of the pulse train (frames before the newest frame) and what lies under it.
    private struct Peak {
        var shift: Double
        /// Both bands, each scaled to a mean of 1 over all shifts.
        var value: Double
        /// Mean onset strength under the pulses, per band.
        var low: Double
        var high: Double
    }

    private struct Measurement {
        /// The best shift anywhere.
        var top: Peak
        /// The best shift within `tolerance` of the grid, if the grid has anything under it.
        var near: Peak?
    }

    init(frameRate: Double, slowestBPM: Double) {
        windowFrames = max(8, Int(Self.window * frameRate))
        let slowestPeriod = 60 / slowestBPM * frameRate
        lowTrain = [Double](repeating: 0, count: Int(slowestPeriod.rounded(.up)) + 4)
        highTrain = lowTrain
    }

    /// The tempo is moving: until the grid has been confirmed for a while again, every
    /// measurement is followed, as while searching. `locked` is kept.
    mutating func loosen() {
        agreement = min(agreement, Self.lockCount)
    }

    /// Nothing to measure (silence, no tempo support): the grid coasts.
    mutating func hold(newest: Int, period: Double) {
        confirmation = 0
        guard locked else {
            agreement = max(0, agreement - 2)
            return
        }
        if Double(newest - lastConfirmed) > Self.maxHoldBeats * period {
            locked = false
            agreement = 0
            contrary = 0
        }
    }

    /// Measures the phase and moves the grid. `restart` drops the grid and takes the phase as
    /// measured (after a tempo jump).
    mutating func correct(low: OnsetHistory, high: OnsetHistory, period: Double, restart: Bool) {
        let newest = low.total - 1
        if restart {
            agreement = 0
            contrary = 0
            locked = false
            confirmation = 0
        }
        // A grid counts as established after a few seconds of confirmation. Before that every
        // measurement is taken at face value, so a first guess is corrected quickly.
        let solid = !restart && locked && agreement >= Self.solidCount
        let grid = restart ? nil : nextBeat
        guard period >= 2, let found = measure(low: low, high: high, period: period, grid: grid, held: solid) else {
            hold(newest: newest, period: period)
            return
        }
        guard let next = nextBeat, !restart else {
            adopt(found.top, newest: newest, period: period, agreement: 1)
            return
        }
        let topError = Self.wrap(Double(newest) - found.top.shift - next, period)
        if abs(topError) > Self.tolerance * period {
            let topEvidence = evidence(found.top)
            if !solid || (topEvidence >= Self.contraryEvidence && inBothBands(found.top)) {
                // Clearly more than what is left at the grid: a few measurements are enough.
                let clear = !solid || topEvidence > (found.near.map { evidence($0) } ?? 0)
                elsewhere(found.top, newest: newest, period: period, solid: solid, clear: clear)
                return
            }
        }
        guard let near = found.near else {
            hold(newest: newest, period: period)
            return
        }
        let strength = evidence(near)
        let span = Self.fullEvidence - Self.weakEvidence
        let weight = solid ? min(1, max(0, (strength - Self.weakEvidence) / span)) : 1
        guard weight > 0 else {
            hold(newest: newest, period: period)
            return
        }
        let error = Self.wrap(Double(newest) - near.shift - next, period)
        place(next: next + Self.gain * weight * error, period: period)
        agreement = min(2 * Self.solidCount, agreement + 1)
        if agreement >= Self.lockCount { locked = true }
        contrary = 0
        confirmation = weight
        lastConfirmed = newest
        lowReference += Self.referenceRate * weight * (near.low - lowReference)
        highReference += Self.referenceRate * weight * (near.high - highReference)
    }

    /// 0…1: how much of the onset strength the grid was confirmed with lies under this shift. A
    /// band cannot make up for the other: bright hits elsewhere are not the kicks that are missing.
    private func evidence(_ peak: Peak) -> Double { evidence(low: peak.low, high: peak.high) }

    private func evidence(low: Double, high: Double) -> Double {
        let reference = lowReference + highReference
        guard reference > 0 else { return 1 }
        return (min(low, lowReference) + min(high, highReference)) / reference
    }

    /// A phase the music jumped to has kicks and bright hits, as the grid had: each band that
    /// carried a quarter or more of the reference has to be there at all (a tenth of its
    /// strength; another part of the track or another track balances them differently). A peak
    /// in one band only is that band wandering, such as a bass note between the beats.
    private func inBothBands(_ peak: Peak) -> Bool {
        let reference = lowReference + highReference
        let lowMatters = lowReference >= 0.25 * reference
        let highMatters = highReference >= 0.25 * reference
        return (!lowMatters || peak.low >= 0.1 * lowReference) && (!highMatters || peak.high >= 0.1 * highReference)
    }

    /// The best phase is not the grid's. When it stays in one place, go there.
    private mutating func elsewhere(_ peak: Peak, newest: Int, period: Double, solid: Bool, clear: Bool) {
        let position = Double(newest) - peak.shift
        let moved = Self.wrap(position - contraryPosition, period)
        contrary = contrary > 0 && abs(moved) <= Self.tolerance * period ? contrary + 1 : 1
        contraryPosition = position
        guard contrary >= (clear ? Self.contraryCount : Self.patientCount) else {
            hold(newest: newest, period: period)
            return
        }
        // Against an established grid this took strong evidence several times over: trust the
        // new grid at once. A grid that was still being found starts over.
        adopt(peak, newest: newest, period: period, agreement: solid ? Self.lockCount : 1)
    }

    /// Puts the grid on `peak` and takes its onset strength as the new reference.
    private mutating func adopt(_ peak: Peak, newest: Int, period: Double, agreement count: Int) {
        var next = Double(newest) - peak.shift
        while next <= Double(newest) { next += period }
        place(next: next, period: period)
        agreement = count
        locked = count >= Self.lockCount
        contrary = 0
        confirmation = 1
        lastConfirmed = newest
        lowReference = peak.low
        highReference = peak.high
    }

    /// `value` minus the nearest multiple of `period`: −period/2 … period/2.
    private static func wrap(_ value: Double, _ period: Double) -> Double {
        value - period * (value / period).rounded()
    }

    /// Sets the next beat, never closer than half a beat after the last one reported.
    private mutating func place(next: Double, period: Double) {
        var position = next
        if let last = lastBeat {
            while position < last + 0.5 * period { position += period }
        }
        nextBeat = position
    }

    /// The next beat at or before frame `newest`, if one is due.
    mutating func popBeat(upTo newest: Int, period: Double) -> (position: Double, index: Int)? {
        guard let next = nextBeat, next <= Double(newest), period >= 2 else { return nil }
        let index = beatIndex
        lastBeat = next
        nextBeat = next + period
        beatIndex += 1
        return (next, index)
    }

    /// Where the onsets put the beat, nil when they do not say.
    private mutating func measure(low: OnsetHistory, high: OnsetHistory, period: Double, grid: Double?, held: Bool) -> Measurement? {
        let steps = Int(period.rounded(.up)) + 2
        guard steps <= lowTrain.count, low.total == high.total else { return nil }
        let newest = low.total - 1
        return low.withLatest { lowEnvelope, count in
            high.withLatest { highEnvelope, _ in
                let span = min(count, windowFrames)
                let pulses = Int(Double(span - steps - 1) / period)
                guard pulses >= 2 else { return nil }
                let norm = Self.pulseTrain(lowEnvelope, count: count, period: period, steps: steps, pulses: pulses, into: &lowTrain)
                _ = Self.pulseTrain(highEnvelope, count: count, period: period, steps: steps, pulses: pulses, into: &highTrain)
                let everyBeat = Self.repetition(lowEnvelope, count: count, span: span, period: period)
                let gridShift = grid.map { Double(newest) - $0 }
                return pick(steps: steps, norm: norm, everyBeat: everyBeat, gridShift: gridShift, period: period, held: held)
            }
        }
    }

    /// The shifts both pulse trains agree on best: anywhere, and near the grid.
    ///
    /// Near a grid that is `held`, the shift is chosen by how much of the grid's own evidence is
    /// under it, and the closer to the grid the better: when the bands peak at different places
    /// (a bass note landing after the kick), the grid stays where it was built.
    private func pick(steps: Int, norm: Double, everyBeat: Double, gridShift: Double?, period: Double, held: Bool) -> Measurement? {
        // A kick on every beat is the beat. A kick band that does not repeat beat by beat (half
        // time, breakbeats, a wandering bass line) gets no more say than the bright band.
        let lowPreference = 1 + (Self.kickPreference - 1) * everyBeat * everyBeat
        // Shifts 1…steps-2 cover one whole beat and always have both neighbours.
        let shifts = 1...(steps - 2)
        var lowSum = 0.0
        var highSum = 0.0
        for shift in shifts {
            lowSum += lowTrain[shift]
            highSum += highTrain[shift]
        }
        let lowMean = lowSum / Double(shifts.count)
        let highMean = highSum / Double(shifts.count)
        // Each band is scaled to a mean of 1, so its peak says how sharply it prefers a shift.
        let lowScale = lowMean / norm >= Self.bandFloor ? lowPreference / lowMean : 0
        let highScale = highMean / norm >= Self.bandFloor ? 1 / highMean : 0
        let bands = (lowScale > 0 ? lowPreference : 0.0) + (highScale > 0 ? 1.0 : 0.0)
        guard bands > 0 else { return nil }
        let reach = Self.tolerance * period
        var top = 0
        var topValue = -Double.infinity
        var near = 0
        var nearValue = -Double.infinity
        for shift in shifts {
            let value = lowTrain[shift] * lowScale + highTrain[shift] * highScale
            if value > topValue {
                top = shift
                topValue = value
            }
            guard let gridShift else { continue }
            let distance = abs(Self.wrap(Double(shift) - gridShift, period)) / reach
            guard distance <= 1 else { continue }
            let prior = 1 - 0.5 * distance * distance
            let merit = held ? evidence(low: lowTrain[shift] / norm, high: highTrain[shift] / norm) * prior : value
            if merit > nearValue {
                near = shift
                nearValue = merit
            }
        }
        func peak(_ shift: Int) -> Peak? {
            let low = lowTrain[shift] / norm
            let high = highTrain[shift] / norm
            let value = lowTrain[shift] * lowScale + highTrain[shift] * highScale
            guard low + high >= Self.minStrength, value >= Self.minContrast * bands else { return nil }
            let left = lowTrain[shift - 1] * lowScale + highTrain[shift - 1] * highScale
            let right = lowTrain[shift + 1] * lowScale + highTrain[shift + 1] * highScale
            let curvature = left - 2 * value + right
            // Between frames only when this shift is a peak of its own.
            let isPeak = curvature < 0 && value >= left && value >= right
            let offset = isPeak ? max(-0.5, min(0.5, 0.5 * (left - right) / curvature)) : 0
            return Peak(shift: Double(shift) + offset, value: value, low: low, high: high)
        }
        guard top > 0, let best = peak(top) else { return nil }
        return Measurement(top: best, near: near > 0 ? peak(near) : nil)
    }

    /// 0…1: how alike the last `span` frames are to themselves one beat earlier.
    private static func repetition(_ envelope: UnsafePointer<Double>, count: Int, span: Int, period: Double) -> Double {
        let lag = Int(period)
        let fraction = period - Double(lag)
        let start = max(count - span, lag + 1)
        guard start < count else { return 0 }
        var cross = 0.0
        var recent = 0.0
        var earlier = 0.0
        var n = start
        while n < count {
            let now = envelope[n]
            let before = envelope[n - lag] * (1 - fraction) + envelope[n - lag - 1] * fraction
            cross += now * before
            recent += now * now
            earlier += before * before
            n += 1
        }
        let scale = (recent * earlier).squareRoot()
        return scale > 0 ? min(1, max(0, cross / scale)) : 0
    }

    /// Onset strength under a pulse train ending `shift` frames before the newest frame, for every
    /// shift below `steps`. Each pulse counts its onset strength s as s / (1 + s). Returns the sum
    /// of the pulse weights.
    private static func pulseTrain(
        _ envelope: UnsafePointer<Double>, count: Int, period: Double, steps: Int, pulses: Int, into out: UnsafeMutablePointer<Double>
    ) -> Double {
        var norm = 0.0
        var shift = 0
        while shift < steps {
            var sum = 0.0
            var weight = 1.0
            norm = 0
            var pulse = 0
            while pulse < pulses {
                let position = Double(count - 1 - shift) - Double(pulse) * period
                let base = Int(position)
                let fraction = position - Double(base)
                let after = base + 1 < count ? envelope[base + 1] : envelope[base]
                let strength = envelope[base] * (1 - fraction) + after * fraction
                // One vote per beat: a single huge hit (the first after a pause) must not
                // outweigh a row of ordinary ones.
                sum += weight * strength / (1 + strength)
                norm += weight
                weight *= pulseDecay
                pulse += 1
            }
            out[shift] = sum
            shift += 1
        }
        return norm
    }
}
