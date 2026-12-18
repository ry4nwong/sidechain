import Foundation

/// Second-order filter section (Audio EQ Cookbook, Butterworth Q), transposed direct form II.
struct Biquad: Sendable {
    var b0: Double
    var b1: Double
    var b2: Double
    var a1: Double
    var a2: Double

    static func lowPass(frequency: Double, sampleRate: Double) -> Biquad {
        let w = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(w) / (2 * 0.7071)
        let c = cos(w)
        let a0 = 1 + alpha
        return Biquad(b0: (1 - c) / 2 / a0, b1: (1 - c) / a0, b2: (1 - c) / 2 / a0, a1: -2 * c / a0, a2: (1 - alpha) / a0)
    }

    static func highPass(frequency: Double, sampleRate: Double) -> Biquad {
        let w = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(w) / (2 * 0.7071)
        let c = cos(w)
        let a0 = 1 + alpha
        return Biquad(b0: (1 + c) / 2 / a0, b1: -(1 + c) / a0, b2: (1 + c) / 2 / a0, a1: -2 * c / a0, a2: (1 - alpha) / a0)
    }
}

/// What one hop of audio (about 10 ms) looked like.
struct OnsetFrame: Equatable, Sendable {
    /// Onset strength of the kick band: how much its log energy rose in this hop.
    var low: Double
    /// Onset strength of the snare/hat band.
    var high: Double
    /// Largest absolute sample of the hop.
    var peak: Double
    /// Mean square of the kick band, smoothed over a few milliseconds.
    var lowPower: Double
    /// Mean square of the hop's samples as they came in, no filter: the true level of the hop.
    var power: Double = 0
}

/// Mono samples in, one `OnsetFrame` per hop out.
///
/// Two bands: below 150 Hz (kicks, sub-bass) and above 4 kHz (snares, claps, hats). Per band the
/// onset strength is the rise of the log energy since the previous hop, half-wave rectified. The
/// log is taken against a running peak of the band, so the result does not depend on the input
/// gain and anything more than about 20 dB under the recent peak counts for little.
struct OnsetDetector: Sendable {
    /// Samples per onset frame.
    let hop: Int

    /// Compression inside the log: `log(1 + gamma * power / peak)`.
    static let gamma = 100.0
    /// Rises smaller than this are ignored: energy ripple of sustained tones and steady noise.
    static let deadZone = 0.12
    /// Mean square below which a band counts as silent (-70 dBFS).
    static let powerFloor = 1e-7

    private let low: Biquad
    private let high: Biquad
    private let smoothing: Double
    private let peakDecay: Double

    // Filter state.
    private var lowZ1 = 0.0
    private var lowZ2 = 0.0
    private var highZ1 = 0.0
    private var highZ2 = 0.0
    private var smooth1 = 0.0
    private var smooth2 = 0.0

    // The hop being filled.
    private var fill = 0
    private var lowSum = 0.0
    private var highSum = 0.0
    private var powerSum = 0.0
    private var peak = 0.0

    // Previous hops.
    private var lowPrevious = 0.0
    private var highPrevious = 0.0
    private var highPreviousHop = 0.0
    private var lowPeak = OnsetDetector.powerFloor
    private var highPeak = OnsetDetector.powerFloor

    init(sampleRate: Double, hop: Int) {
        self.hop = hop
        low = Biquad.lowPass(frequency: 150, sampleRate: sampleRate)
        high = Biquad.highPass(frequency: min(4000, sampleRate * 0.2), sampleRate: sampleRate)
        // Two one-pole stages of 4 ms on the squared kick band: without them the energy of a
        // sustained bass note ripples at twice its frequency and aliases into the frame rate.
        smoothing = 1 - exp(-1 / (0.004 * sampleRate))
        // The running band peaks fall with a time constant of 4 s.
        peakDecay = exp(-Double(hop) / sampleRate / 4)
    }

    /// Consumes samples from `start` until the hop is full or `count` is reached. Returns how many
    /// were used, and the frame when a hop was completed.
    mutating func consume(_ samples: UnsafePointer<Float>, from start: Int, count: Int) -> (used: Int, frame: OnsetFrame?) {
        let used = min(hop - fill, count - start)
        let end = start + used
        // Locals keep the per-sample loop tight, also without optimisation.
        let lb0 = low.b0
        let lb1 = low.b1
        let lb2 = low.b2
        let la1 = low.a1
        let la2 = low.a2
        let hb0 = high.b0
        let hb1 = high.b1
        let hb2 = high.b2
        let ha1 = high.a1
        let ha2 = high.a2
        let k = smoothing
        var lz1 = lowZ1
        var lz2 = lowZ2
        var hz1 = highZ1
        var hz2 = highZ2
        var s1 = smooth1
        var s2 = smooth2
        var lowAcc = lowSum
        var highAcc = highSum
        var powerAcc = powerSum
        var top = peak
        var i = start
        while i < end {
            let x = Double(samples[i])
            let yl = lb0 * x + lz1
            lz1 = lb1 * x - la1 * yl + lz2
            lz2 = lb2 * x - la2 * yl
            let yh = hb0 * x + hz1
            hz1 = hb1 * x - ha1 * yh + hz2
            hz2 = hb2 * x - ha2 * yh
            s1 += k * (yl * yl - s1)
            s2 += k * (s1 - s2)
            lowAcc += s2
            highAcc += yh * yh
            powerAcc += x * x
            let magnitude = x < 0 ? -x : x
            if magnitude > top { top = magnitude }
            i += 1
        }
        lowZ1 = lz1
        lowZ2 = lz2
        highZ1 = hz1
        highZ2 = hz2
        smooth1 = s1
        smooth2 = s2
        lowSum = lowAcc
        highSum = highAcc
        powerSum = powerAcc
        peak = top
        fill += used
        guard fill == hop else { return (used, nil) }
        return (used, finishHop())
    }

    private mutating func finishHop() -> OnsetFrame {
        defer {
            fill = 0
            lowSum = 0
            highSum = 0
            powerSum = 0
            peak = 0
        }
        guard lowSum.isFinite, highSum.isFinite, powerSum.isFinite, peak.isFinite else {
            // A NaN or infinite sample: forget the filter state instead of carrying it forever.
            lowZ1 = 0
            lowZ2 = 0
            highZ1 = 0
            highZ2 = 0
            smooth1 = 0
            smooth2 = 0
            lowPrevious = 0
            highPrevious = 0
            highPreviousHop = 0
            return OnsetFrame(low: 0, high: 0, peak: 0, lowPower: 0)
        }
        let lowPower = lowSum / Double(hop)
        let highHop = highSum / Double(hop)
        // The bright band has no smoothing per sample: average two hops instead.
        let highPower = 0.5 * (highHop + highPreviousHop)
        lowPeak = max(lowPower, lowPeak * peakDecay, Self.powerFloor)
        highPeak = max(highPower, highPeak * peakDecay, Self.powerFloor)
        let lowRise = Self.rise(from: lowPrevious, to: lowPower, peak: lowPeak)
        let highRise = Self.rise(from: highPrevious, to: highPower, peak: highPeak)
        lowPrevious = lowPower
        highPrevious = highPower
        highPreviousHop = highHop
        return OnsetFrame(low: lowRise, high: highRise, peak: peak, lowPower: lowPower, power: powerSum / Double(hop))
    }

    private static func rise(from previous: Double, to current: Double, peak: Double) -> Double {
        let numerator = peak + gamma * current
        let denominator = peak + gamma * previous
        return max(0, log(numerator / denominator) - deadZone)
    }
}

/// Input level and bass intensity for the status.
struct EnergyMeter: Sendable {
    /// 0…1: largest recent sample, falling with a time constant of 0.3 s.
    private(set) var level = 0.0
    /// 0…1: recent bass level against its running peak.
    private(set) var energy = 0.0

    /// Bass quieter than this (RMS, about -22 dBFS) never reads as full energy. Without a floor this
    /// high the first bass of a track reads as 1.0 until a louder section arrives: measured on a
    /// mastered dubstep track, the intro's bass is near 0.02 and the drop's above 0.2. A set played
    /// 10 dB quieter than that still reaches 1.0 on its drops.
    static let bassFloor = 0.08

    private var window: [Double]
    private var index = 0
    private var sum = 0.0
    private var bass = 0.0
    private var bassPeak = 0.0
    private let levelDecay: Double
    private let attack: Double
    private let release: Double
    private let peakDecay: Double

    init(frameRate: Double) {
        window = [Double](repeating: 0, count: max(1, Int((0.5 * frameRate).rounded())))
        levelDecay = exp(-1 / (0.3 * frameRate))
        // Up within a beat when the bass comes in; down over a few seconds, so a sparse pattern
        // (one kick per bar) does not make the value jump with every hit.
        attack = 1 - exp(-1 / (0.05 * frameRate))
        release = 1 - exp(-1 / (2 * frameRate))
        // The peak falls with a time constant of 90 s: a breakdown of a minute still reads as
        // quiet against the drop before it, and a quieter track is at full scale after a few minutes.
        peakDecay = exp(-1 / (90 * frameRate))
    }

    mutating func add(_ frame: OnsetFrame) {
        level = min(1, max(frame.peak, level * levelDecay))
        // Mean bass power over half a second: about one beat.
        sum += frame.lowPower - window[index]
        window[index] = frame.lowPower
        index += 1
        if index == window.count {
            index = 0
            // Exact sum once per turn of the window, so rounding cannot accumulate.
            var exact = 0.0
            for value in window { exact += value }
            sum = exact
        }
        let rms = (max(0, sum) / Double(window.count)).squareRoot()
        bass += (rms > bass ? attack : release) * (rms - bass)
        bassPeak = max(bass, bassPeak * peakDecay)
        energy = min(1, max(0, bass / max(bassPeak, Self.bassFloor)))
    }
}

/// The latest onset values. Every value is written twice, so the newest `capacity` values are
/// always contiguous in memory and can be scanned without wrapping.
struct OnsetHistory: Sendable {
    let capacity: Int
    private var storage: [Double]
    private var write = 0
    /// Frames ever written; the newest frame has index `total - 1`.
    private(set) var total = 0

    init(capacity: Int) {
        self.capacity = max(1, capacity)
        storage = [Double](repeating: 0, count: self.capacity * 2)
    }

    /// Frames available, at most `capacity`.
    var count: Int { min(total, capacity) }

    mutating func append(_ value: Double) {
        storage[write] = value
        storage[write + capacity] = value
        write += 1
        if write == capacity { write = 0 }
        total += 1
    }

    /// Calls `body` with the latest `count` values, oldest first.
    func withLatest<R>(_ body: (UnsafePointer<Double>, Int) -> R) -> R {
        let available = count
        let start = write + capacity - available
        // `storage` is never empty, so it always has a base address.
        return storage.withUnsafeBufferPointer { body($0.baseAddress! + start, available) }
    }
}
