import Foundation

/// One look at the onset history: which tempo fits best, and how well the current one still fits.
struct TempoMeasurement: Equatable, Sendable {
    /// Best tempo in the search range and its score (0…1, mean autocorrelation at whole beats).
    var bestBPM: Double
    var bestScore: Double
    /// Best tempo within `TempoFollower.closeRange` of the tempo asked for, and its score.
    var closeBPM: Double?
    var closeScore: Double
    /// Mean onset strength (both bands) of the last two seconds: near zero when nothing is hitting.
    var activity: Double
}

/// Tempo from the autocorrelation of the onset history, per band.
///
/// A candidate tempo is scored by the autocorrelation at one, two, three, four and eight beats.
/// A half-time pattern (kick on 1, snare on 3) has little at one beat but a lot at two, four and
/// eight, so it still scores for the real tempo; with a search range narrower than an octave,
/// half and double tempo cannot both be candidates.
struct TempoEstimator: Sendable {
    /// Candidate spacing in BPM; the peak is refined by parabolic interpolation.
    static let step = 0.2
    /// Lags, in beats, that a candidate is scored on. Eight beats is two bars: a tempo that is
    /// off by a third (three against two, common in bass lines) does not repeat there.
    static let teeth = [1, 2, 3, 4, 8]
    /// The teeth every measurement needs; longer ones join when the history covers them.
    static let requiredBeats = 4
    /// Seconds of overlap a lag needs to be trusted.
    static let minOverlap = 1.5
    /// Weight of the oldest frame of a full window (the newest has 1): recent music counts more,
    /// so a tempo change shows up before the whole window has turned over.
    static let taperFloor = 0.25

    let frameRate: Double
    let range: ClosedRange<Double>
    /// Frames needed before the first measurement.
    let minFrames: Int
    private let maxLag: Int
    /// Largest lag the current measurement could compute.
    private var validLag = 0
    private let candidateCount: Int
    private let capacity: Int
    private let activityFrames: Int

    // Scratch, allocated once.
    private var taper: [Double]
    private var work: [Double]
    private var denominators: [Double]
    private var denominatorsFor = -1
    private var correlation: [Double]
    private var bandCorrelation: [Double]
    private var scores: [Double]

    init(frameRate: Double, range: ClosedRange<Double>, capacity: Int) {
        self.frameRate = frameRate
        self.range = range
        self.capacity = capacity
        let slowestPeriod = 60 / range.lowerBound * frameRate
        let longest = Double(Self.teeth.max() ?? Self.requiredBeats)
        maxLag = min(capacity - 1, Int((longest * slowestPeriod).rounded(.up)) + 1)
        let requiredLag = Int((Double(Self.requiredBeats) * slowestPeriod).rounded(.up)) + 1
        minFrames = min(capacity, requiredLag + Int(Self.minOverlap * frameRate))
        candidateCount = Int(((range.upperBound - range.lowerBound) / Self.step).rounded(.down)) + 1
        activityFrames = max(1, Int(2 * frameRate))
        taper = [Double](repeating: 1, count: capacity)
        work = [Double](repeating: 0, count: capacity)
        denominators = [Double](repeating: 1, count: maxLag + 1)
        correlation = [Double](repeating: 0, count: maxLag + 1)
        bandCorrelation = correlation
        scores = [Double](repeating: 0, count: candidateCount)
    }

    /// Nil until the histories are long enough.
    mutating func measure(low: OnsetHistory, high: OnsetHistory, near current: Double?) -> TempoMeasurement? {
        guard low.count >= minFrames, low.count <= capacity, low.total == high.total else { return nil }
        validLag = min(maxLag, low.count - Int(Self.minOverlap * frameRate))
        // Each band is correlated with itself only. Summing the bands first would also correlate
        // kicks with hats, and a kick-hat-kick-hat pattern then fits two thirds of the tempo as well.
        var activity = 0.0
        var bands = 0.0
        let lowPeriodic = low.withLatest { envelope, count in
            activity += prepare(envelope, count: count)
            return Self.autocorrelate(work, count: count, maxLag: validLag, denominators: denominators, into: &correlation)
        }
        if lowPeriodic { bands += 1 }
        let highPeriodic = high.withLatest { envelope, count in
            activity += prepare(envelope, count: count)
            return Self.autocorrelate(work, count: count, maxLag: validLag, denominators: denominators, into: &bandCorrelation)
        }
        if highPeriodic { bands += 1 }
        guard bands > 0 else {
            return TempoMeasurement(bestBPM: range.lowerBound, bestScore: 0, closeBPM: nil, closeScore: 0, activity: activity)
        }
        // A band without any onsets says nothing; the other one then counts alone.
        for lag in 0...validLag {
            let lowValue = lowPeriodic ? correlation[lag] : 0
            let highValue = highPeriodic ? bandCorrelation[lag] : 0
            correlation[lag] = (lowValue + highValue) / bands
        }
        score()
        return pick(near: current, activity: activity)
    }

    /// Fills `work` with the smoothed, tapered, mean-free envelope. Returns the recent activity.
    private mutating func prepare(_ envelope: UnsafePointer<Double>, count: Int) -> Double {
        if denominatorsFor != count {
            // Only while the window is still filling: afterwards the taper never changes.
            let slope = (1 - Self.taperFloor) / Double(capacity)
            for n in 0..<count { taper[n] = 1 - slope * Double(count - 1 - n) }
            Self.taperOverlap(taper, count: count, maxLag: validLag, into: &denominators)
            denominatorsFor = count
        }
        var weighted = 0.0
        var weights = 0.0
        var recent = 0.0
        let recentStart = max(0, count - activityFrames)
        for n in 0..<count {
            let before = envelope[max(0, n - 1)]
            let after = envelope[min(count - 1, n + 1)]
            let smooth = 0.25 * before + 0.5 * envelope[n] + 0.25 * after
            work[n] = smooth
            weighted += taper[n] * smooth
            weights += taper[n]
            if n >= recentStart { recent += envelope[n] }
        }
        let mean = weights > 0 ? weighted / weights : 0
        for n in 0..<count { work[n] = taper[n] * (work[n] - mean) }
        return recent / Double(count - recentStart)
    }

    /// Sum of taper products per lag: the weight an autocorrelation sum was computed with.
    private static func taperOverlap(_ taper: UnsafePointer<Double>, count: Int, maxLag: Int, into out: UnsafeMutablePointer<Double>) {
        var lag = 0
        while lag <= maxLag {
            var sum = 0.0
            var n = lag
            while n < count {
                sum += taper[n] * taper[n - lag]
                n += 1
            }
            out[lag] = sum
            lag += 1
        }
    }

    /// Normalised autocorrelation for lags 0…maxLag. False when the envelope is flat.
    private static func autocorrelate(
        _ x: UnsafePointer<Double>, count: Int, maxLag: Int, denominators: UnsafePointer<Double>, into out: UnsafeMutablePointer<Double>
    ) -> Bool {
        var zero = 0.0
        var n = 0
        while n < count {
            zero += x[n] * x[n]
            n += 1
        }
        let reference = denominators[0] > 0 ? zero / denominators[0] : 0
        guard reference > 1e-12 else { return false }
        out[0] = 1
        var lag = 1
        while lag <= maxLag {
            var sum = 0.0
            n = lag
            while n < count {
                sum += x[n] * x[n - lag]
                n += 1
            }
            let weight = denominators[lag]
            out[lag] = weight > 0 ? sum / weight / reference : 0
            lag += 1
        }
        return true
    }

    private func bpm(at index: Double) -> Double { range.lowerBound + index * Self.step }

    /// Scores every candidate tempo: mean autocorrelation at the teeth the history covers.
    private mutating func score() {
        for index in 0..<candidateCount {
            let period = 60 / bpm(at: Double(index)) * frameRate
            var sum = 0.0
            var used = 0
            for beats in Self.teeth {
                let lag = period * Double(beats)
                let base = Int(lag)
                guard base + 1 <= validLag else { continue }
                let fraction = lag - Double(base)
                sum += correlation[base] * (1 - fraction) + correlation[base + 1] * fraction
                used += 1
            }
            scores[index] = used > 0 ? sum / Double(used) : 0
        }
    }

    private func pick(near current: Double?, activity: Double) -> TempoMeasurement {
        let best = peak(from: 0, through: candidateCount - 1)
        var measurement = TempoMeasurement(bestBPM: best.bpm, bestScore: best.score, closeBPM: nil, closeScore: 0, activity: activity)
        if let current {
            let lowIndex = ((current - TempoFollower.closeRange - range.lowerBound) / Self.step).rounded(.up)
            let highIndex = ((current + TempoFollower.closeRange - range.lowerBound) / Self.step).rounded(.down)
            let from = max(0, Int(lowIndex))
            let through = min(candidateCount - 1, Int(highIndex))
            if from <= through {
                let close = peak(from: from, through: through)
                measurement.closeBPM = close.bpm
                measurement.closeScore = close.score
            }
        }
        return measurement
    }

    /// Highest score in an index range, refined between candidates.
    private func peak(from: Int, through: Int) -> (bpm: Double, score: Double) {
        var top = from
        for index in from...through where scores[index] > scores[top] { top = index }
        guard top > 0, top < candidateCount - 1 else { return (bpm(at: Double(top)), scores[top]) }
        let left = scores[top - 1]
        let right = scores[top + 1]
        let curvature = left - 2 * scores[top] + right
        guard curvature < 0 else { return (bpm(at: Double(top)), scores[top]) }
        let shift = max(-0.5, min(0.5, 0.5 * (left - right) / curvature))
        return (refine(bpm(at: Double(top) + shift)), scores[top] - 0.25 * (left - right) * shift)
    }

    /// Sharpens a candidate tempo on the autocorrelation peaks at two and more beats.
    ///
    /// The candidate scores read the autocorrelation between whole lags, which pulls them a few
    /// tenths of a BPM towards tempos whose beat is a whole number of frames. The peak position
    /// at a long lag, found by parabolic interpolation, is several times finer.
    private func refine(_ bpm: Double) -> Double {
        let period = 60 / bpm * frameRate
        var weighted = 0.0
        var weights = 0.0
        for multiple in Self.teeth where multiple >= 2 {
            let center = period * Double(multiple)
            let reach = 2 + Int(0.01 * center)
            let from = max(1, Int(center.rounded()) - reach)
            let through = min(validLag - 1, Int(center.rounded()) + reach)
            guard from < through else { continue }
            var top = from
            for lag in from...through where correlation[lag] > correlation[top] { top = lag }
            // A maximum on the edge of the search is the slope of something else.
            guard top > from, top < through, correlation[top] > 0 else { continue }
            let left = correlation[top - 1]
            let right = correlation[top + 1]
            let curvature = left - 2 * correlation[top] + right
            guard curvature < 0 else { continue }
            let shift = max(-0.5, min(0.5, 0.5 * (left - right) / curvature))
            let weight = Double(multiple) * correlation[top]
            weighted += weight * (Double(top) + shift) / Double(multiple)
            weights += weight
        }
        guard weights > 0 else { return bpm }
        let refined = 60 * frameRate / (weighted / weights)
        return min(range.upperBound, max(range.lowerBound, refined))
    }
}

/// Decides which measured tempo to believe: small moves are followed at once, a different tempo
/// has to persist before it replaces the current one.
struct TempoFollower: Sendable {
    enum Outcome: Equatable, Sendable {
        /// No tempo yet.
        case searching
        /// The current tempo still fits (and may have moved a little).
        case steady
        /// A new tempo was adopted: the beat phase has to be found again.
        case jumped
        /// Nothing in the audio supports any tempo right now: keep the last one.
        case unreliable
    }

    /// Score needed to adopt a tempo.
    static let acquireScore = 0.11
    /// Score needed to keep following the current tempo.
    static let keepScore = 0.07
    /// A best tempo this close (BPM) is the same tempo, drifting.
    static let closeRange = 2.5
    /// Relative distance a tempo fader can cover: a new tempo this near is adopted quickly.
    static let faderRange = 0.09
    /// How much better a far-away tempo has to score than the current one.
    static let farAdvantage = 1.25
    /// Agreement between consecutive measurements of a candidate (BPM).
    static let agreement = 1.5
    /// Mean onset strength below which the audio counts as having no beat at all.
    static let minActivity = 0.01

    /// A different tempo has to score at least this share of what the current one usually scores.
    static let jumpShare = 0.5
    /// Share of the usual score below which a close measurement does not move the tempo, and
    /// from which it moves it fully.
    static let doubtfulScore = 0.5
    static let clearScore = 0.8
    /// Measurements (30 s) the held tempo is averaged over, and how far (BPM) the tempo may be
    /// from that mean before the mean starts over.
    static let steadyLength = 60
    static let steadyRange = 0.3

    private(set) var bpm: Double?
    private var candidate = 0.0
    private var candidateCount = 0
    /// What a close measurement usually scores (running mean).
    private var usualScore = 0.0
    /// Mean of the tempo over up to `steadyLength` measurements, restarted when the tempo moves.
    private var steady = 0.0
    private var steadyCount = 0

    /// `holding`: the beat grid is trusted but the music is not confirming it right now (a
    /// breakdown). The tempo then rests at its long-term mean, unless a measurement is as clear
    /// as they usually are.
    mutating func update(_ measurement: TempoMeasurement, holding: Bool = false) -> Outcome {
        guard measurement.activity >= Self.minActivity else {
            candidateCount = 0
            return bpm == nil ? .searching : .unreliable
        }
        let strong = measurement.bestScore >= Self.acquireScore
        guard let current = bpm else {
            guard strong else {
                candidateCount = 0
                return .searching
            }
            // Three measurements in a row, or two when the beat is unmistakable.
            let needed = measurement.bestScore >= 2 * Self.acquireScore ? 2 : 3
            guard note(measurement.bestBPM) >= needed else { return .searching }
            return adopt(measurement.bestBPM)
        }
        let closeFits = measurement.closeScore >= Self.keepScore
        if closeFits, abs(measurement.bestBPM - current) <= Self.closeRange {
            candidateCount = 0
            follow(measurement.bestBPM, score: measurement.bestScore, holding: holding)
            return .steady
        }
        if strong, measurement.bestScore >= Self.jumpShare * usualScore {
            let near = abs(measurement.bestBPM / current - 1) <= Self.faderRange
            let convincing = near || !closeFits || measurement.bestScore >= Self.farAdvantage * measurement.closeScore
            if convincing {
                if note(measurement.bestBPM) >= (near ? 2 : 4) { return adopt(measurement.bestBPM) }
            } else {
                candidateCount = 0
            }
        } else {
            candidateCount = 0
        }
        guard closeFits, let close = measurement.closeBPM else { return .unreliable }
        follow(close, score: measurement.closeScore, holding: holding)
        return .steady
    }

    /// Moves towards a tempo measured close by: half way when the measurement scores as it
    /// usually does, less when it scores worse, not at all at half the usual score. A window
    /// that is mostly breakdown, or in which the beat has only just come back, says little about
    /// the tempo; a fader move in the middle of a drop keeps scoring well.
    private mutating func follow(_ measured: Double, score: Double, holding: Bool) {
        guard let current = bpm else { return }
        let usual = usualScore > 0 ? score / usualScore : 1
        let clear = min(1, max(0, (usual - Self.doubtfulScore) / (Self.clearScore - Self.doubtfulScore)))
        if holding, clear < 1 {
            bpm = steady
            return
        }
        let next = current + 0.5 * clear * (measured - current)
        bpm = next
        usualScore += (usualScore > 0 ? 0.1 * clear : 1) * (score - usualScore)
        guard clear > 0 else { return }
        // The mean of the tempo since it last moved for real. Single measurements wander by a
        // tenth of a BPM with the drum pattern; over 55 s of coasting that would be 40 ms.
        if abs(next - steady) > Self.steadyRange { steadyCount = 0 }
        steadyCount = min(steadyCount + 1, Self.steadyLength)
        steady += (next - steady) / Double(steadyCount)
    }

    /// Counts consecutive measurements that agree on a candidate.
    private mutating func note(_ value: Double) -> Int {
        if candidateCount > 0, abs(value - candidate) <= Self.agreement {
            candidateCount += 1
        } else {
            candidateCount = 1
        }
        candidate = value
        return candidateCount
    }

    private mutating func adopt(_ value: Double) -> Outcome {
        bpm = value
        steady = value
        steadyCount = 1
        usualScore = 0
        candidateCount = 0
        return .jumped
    }
}
