import Foundation

/// Mean of the latest values written, over a fixed number of hops. Until it is full it averages
/// what it holds.
private struct MeanWindow: Sendable {
    private var values: [Double]
    private var index = 0
    private var count = 0
    private var sum = 0.0

    init(hops: Int) {
        values = [Double](repeating: 0, count: max(1, hops))
    }

    /// Nil before the first value.
    var mean: Double? { count == 0 ? nil : max(0, sum) / Double(count) }

    /// Forgets everything: `mean` is nil again.
    mutating func clear() {
        for i in values.indices { values[i] = 0 }
        index = 0
        count = 0
        sum = 0
    }

    mutating func write(_ value: Double) {
        sum += value - values[index]
        values[index] = value
        if count < values.count { count += 1 }
        index += 1
        if index == values.count {
            index = 0
            // Exact sum once per turn of the window, so rounding cannot accumulate.
            var exact = 0.0
            for value in values { exact += value }
            sum = exact
        }
    }
}

/// The true level of the audio in dBFS, and whether anything is playing.
///
/// Unlike `EnergyMeter` nothing here is a ratio against a running peak: a sine of amplitude 1
/// reads -3 dBFS on every track. One `OnsetFrame` (about 10 ms) at a time.
struct SoundMeter: Sendable {
    /// The level (dBFS) of the last `silenceSeconds` under which nothing is playing…
    static let silenceBelow = -45.0
    /// …and the level it has to pass, once silent, to count as sound again.
    static let soundAbove = -40.0
    /// Seconds of audio that decide between sound and silence.
    static let silenceSeconds = 0.05
    /// Seconds of sound the loudness is measured on.
    static let loudnessSeconds = 1.0
    /// Seconds of sound the bass is measured on: about one beat.
    static let bassSeconds = 0.5
    /// Seconds of silence after which the readings are forgotten. A cut or a pause shorter than this
    /// comes back at the level it left; after a longer one the next music is judged afresh, so a quiet
    /// intro after a loud ending does not read as loud.
    static let forgetSeconds = 8.0

    /// Nothing is playing. True before any sound.
    private(set) var silent = true

    /// The two limits as mean squares.
    private let silencePower: Double
    private let soundPower: Double

    /// Every hop, silent or not.
    private var recent: MeanWindow
    /// Only hops with sound in them, so the readings stay where they were through silence.
    private var full: MeanWindow
    private var low: MeanWindow
    /// Hops of silence in a row, and how many of them make the readings forget.
    private var silentHops = 0
    private let forgetHops: Int

    init(frameRate: Double) {
        silencePower = pow(10, Self.silenceBelow / 10)
        soundPower = pow(10, Self.soundAbove / 10)
        recent = MeanWindow(hops: Int((Self.silenceSeconds * frameRate).rounded()))
        full = MeanWindow(hops: Int((Self.loudnessSeconds * frameRate).rounded()))
        low = MeanWindow(hops: Int((Self.bassSeconds * frameRate).rounded()))
        forgetHops = max(1, Int((Self.forgetSeconds * frameRate).rounded()))
    }

    /// RMS of the mono mix over the last second of sound, dBFS. `AudioAnalysisStatus.noSound`
    /// before any sound and after `forgetSeconds` of silence.
    var loudness: Double { Self.decibels(full.mean) }

    /// RMS below 150 Hz over the last half second of sound, dBFS.
    var bass: Double { Self.decibels(low.mean) }

    mutating func add(_ frame: OnsetFrame) {
        // A hop that is not a number is silence, and is never stored.
        let usable = frame.power.isFinite && frame.lowPower.isFinite
        let power = usable ? max(0, frame.power) : 0
        recent.write(power)
        let level = recent.mean ?? 0
        if silent {
            if level > soundPower { silent = false }
        } else if level < silencePower {
            silent = true
        }
        if silent {
            if silentHops < forgetHops {
                silentHops += 1
                if silentHops == forgetHops {
                    full.clear()
                    low.clear()
                }
            }
        } else {
            silentHops = 0
        }
        // The hop's own level decides whether it is written, not `silent`: the 50 ms a cut takes to
        // read as silence stay out of the readings, and so does the gap between two sparse hits.
        guard power >= silencePower else { return }
        full.write(power)
        low.write(max(0, frame.lowPower))
    }

    private static func decibels(_ meanSquare: Double?) -> Double {
        guard let meanSquare else { return AudioAnalysisStatus.noSound }
        // No bass at all is a mean square of 0: the floor, not minus infinity.
        return max(AudioAnalysisStatus.noSound, 10 * log10(meanSquare))
    }
}
