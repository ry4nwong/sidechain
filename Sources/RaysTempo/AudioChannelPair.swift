import Foundation

/// Where a stereo pair of an audio output sits among the output's streams, for the "Listen" beat
/// source. An output has one or more streams, each with its own channels; a DJ controller with
/// master on 1–2 and headphone cue on 3–4 shows up as one stream of four channels or as two
/// streams of two.
public struct AudioChannelPair: Equatable, Sendable {
    /// The pair that is used: 0 = channels 1–2, 1 = channels 3–4, and so on.
    public var pair: Int
    /// Index of the stream that holds the pair's first channel.
    public var stream: Int
    /// The pair's first channel, counted inside that stream from 0.
    public var left: Int
    /// The second channel inside the same stream. Nil when the stream ends after `left`: the
    /// first channel is then used alone.
    public var right: Int?

    /// Finds `pair` in an output whose streams have `streams` channels each. A pair the output
    /// does not have falls back to channels 1–2. Nil when the output has no channels at all.
    public static func locate(pair: Int, streams: [Int]) -> AudioChannelPair? {
        let total = channels(streams)
        guard total > 0 else { return nil }
        let used = (0..<count(streams: streams)).contains(pair) ? pair : 0
        let first = used * 2
        var base = 0
        for (index, size) in streams.enumerated() where size > 0 {
            if first < base + size {
                let left = first - base
                return AudioChannelPair(pair: used, stream: index, left: left, right: left + 1 < size ? left + 1 : nil)
            }
            base += size
        }
        return nil
    }

    /// Pairs an output with these streams offers. A last odd channel counts as a pair of its own.
    public static func count(streams: [Int]) -> Int { (channels(streams) + 1) / 2 }

    private static func channels(_ streams: [Int]) -> Int { streams.reduce(0) { $0 + max(0, $1) } }
}
