import Foundation

/// Keeps a beat grid on the onset history.
///
/// Positions are in onset frames (fractional). The phase is measured by laying a train of pulses,
/// one per beat, over the last seconds of the history and finding the shift with the most onset
/// strength under it. The two bands are measured apart and each counts by how sharply it prefers
/// one shift: in house the kicks (low band) outvote the off-beat hats, in dubstep the snares and
/// hats (bright band) outvote a busy bass line. The grid then moves a fraction of the way to the
/// measured phase, so one odd measurement cannot make the beat jump.
struct BeatTracker: Sendable {
    /// Seconds of history under the pulse train.
    static let window = 5.0
    /// Weight of each older pulse relative to the one after it.
    static let pulseDecay = 0.9
    /// Share of a phase error corrected per measurement.
    static let gain = 0.3
    /// Phase error (in beats) up to which a measurement agrees with the grid.
    static let tolerance = 0.12
    /// The pulse train has to stand out from the average by this factor to be believed.
    static let minContrast = 1.5
    /// Mean onset strength under the pulses below which there is nothing to align to.
    static let minStrength = 0.05
    /// How much more the kick band counts than the bright band at equal sharpness, when it
    /// repeats every beat (four on the floor).
    static let kickPreference = 8.0
    /// Mean onset strength below which a band has no say in the phase.
    static let bandFloor = 0.004

    /// Position of the next beat to report; nil until a phase was found.
    private(set) var nextBeat: Double?
    private(set) var beatIndex = 0
    private(set) var locked = false
    private var lastBeat: Double?
    private var agreement = 0
    private var disagreement = 0
    private let windowFrames: Int
    private var lowTrain: [Double]
    private var highTrain: [Double]

    init(frameRate: Double, slowestBPM: Double) {
        windowFrames = max(8, Int(Self.window * frameRate))
        let slowestPeriod = 60 / slowestBPM * frameRate
        lowTrain = [Double](repeating: 0, count: Int(slowestPeriod.rounded(.up)) + 4)
        highTrain = lowTrain
    }

    /// Nothing reliable was heard: the grid coasts, the lock fades.
    mutating func miss() {
        agreement = max(0, agreement - 2)
        if agreement <= 1 { locked = false }
    }

    /// Measures the phase and moves the grid. `snap` moves it all the way (after a tempo jump).
    mutating func correct(low: OnsetHistory, high: OnsetHistory, period: Double, snap: Bool) {
        if snap {
            agreement = 0
            disagreement = 0
            locked = false
        }
        guard period >= 2, let measured = measure(low: low, high: high, period: period) else {
            miss()
            return
        }
        guard let next = nextBeat, !snap else {
            agreement = 1
            place(next: measured + period, period: period)
            return
        }
        var error = measured - next
        error -= period * (error / period).rounded()
        if abs(error) <= Self.tolerance * period {
            disagreement = 0
            agreement = min(8, agreement + 1)
            if agreement >= 4 { locked = true }
            place(next: next + Self.gain * error, period: period)
            return
        }
        miss()
        disagreement += 1
        if disagreement >= 4 {
            // Consistently elsewhere: the music moved (a cut, a new track). Go there.
            disagreement = 0
            place(next: next + error, period: period)
        } else {
            let limit = Self.tolerance * period
            place(next: next + Self.gain * max(-limit, min(limit, error)), period: period)
        }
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

    /// Position of the most recent beat according to the onsets, nil when they do not say.
    private mutating func measure(low: OnsetHistory, high: OnsetHistory, period: Double) -> Double? {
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
                return pickShift(steps: steps, norm: norm, everyBeat: everyBeat).map { Double(newest) - $0 }
            }
        }
    }

    /// The shift (frames before the newest frame) both pulse trains agree on best.
    private func pickShift(steps: Int, norm: Double, everyBeat: Double) -> Double? {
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
        var top = 1
        var topValue = -Double.infinity
        for shift in shifts {
            let value = lowTrain[shift] * lowScale + highTrain[shift] * highScale
            if value > topValue {
                top = shift
                topValue = value
            }
        }
        let strength = (lowTrain[top] + highTrain[top]) / norm
        guard strength >= Self.minStrength, topValue >= Self.minContrast * bands else { return nil }
        let left = lowTrain[top - 1] * lowScale + highTrain[top - 1] * highScale
        let right = lowTrain[top + 1] * lowScale + highTrain[top + 1] * highScale
        let curvature = left - 2 * topValue + right
        let shift = curvature < 0 ? max(-0.5, min(0.5, 0.5 * (left - right) / curvature)) : 0
        return Double(top) + shift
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
    /// shift below `steps`. Returns the sum of the pulse weights.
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
                sum += weight * (envelope[base] * (1 - fraction) + after * fraction)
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
