import Foundation

/// Fixed-size buffer of mono samples between an audio IO thread (one writer) and an analysis
/// queue (one reader), for the "Listen" beat source.
///
/// The writer averages one or two channels into the ring and stamps each block with the time of
/// its first frame. The reader takes everything that is waiting, with the time of the first
/// sample it gets. When the reader falls behind, the oldest samples are dropped and counted.
///
/// `write` is safe to call from a realtime thread: it does not allocate, and it holds the lock
/// only while copying one block. `read` allocates its result before it takes the lock.
///
/// `@unchecked Sendable`: `storage` and every mutable property are only read or written while
/// holding `lock` (an `os_unfair_lock`, which passes the waiter's priority on to the holder).
public final class AudioSampleRing: @unchecked Sendable {
    public struct Chunk: Equatable, Sendable {
        public var samples: [Float]
        /// Time of `samples[0]`, in seconds on the clock the writer uses.
        public var time: TimeInterval
        /// Samples lost just before this chunk because the reader was too slow.
        public var dropped: Int
    }

    public let capacity: Int
    public let sampleRate: Double

    private let storage: UnsafeMutablePointer<Float>
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    /// Frames written since the start; also the index of the next frame to write.
    private var written = 0
    /// Index of the next frame to read.
    private var readIndex = 0
    /// Index and time of the first frame of the newest block.
    private var anchorFrame = 0
    private var anchorTime: TimeInterval = 0
    private var dropped = 0

    /// - Parameters:
    ///   - capacity: frames kept at most (at least 1).
    ///   - sampleRate: frames per second, used to time samples inside a block.
    public init(capacity: Int, sampleRate: Double) {
        self.capacity = max(1, capacity)
        self.sampleRate = sampleRate > 0 ? sampleRate : 1
        storage = .allocate(capacity: self.capacity)
        storage.initialize(repeating: 0, count: self.capacity)
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
    }

    deinit {
        storage.deallocate()
        lock.deallocate()
    }

    /// Frames written since the start. Lets the owner see whether audio is arriving at all.
    public var framesWritten: Int64 {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return Int64(written)
    }

    /// Adds `frames` frames: the average of `left` and `right`, or `left` alone when `right` is nil.
    /// Frame `i` is read at `left[i * leftStride]` (stride 1 for a buffer of its own, the channel
    /// count for an interleaved buffer). `time` is the time of the first frame, in seconds.
    public func write(
        left: UnsafePointer<Float>, leftStride: Int, right: UnsafePointer<Float>?, rightStride: Int, frames: Int,
        time: TimeInterval
    ) {
        guard frames > 0 else { return }
        // A block longer than the ring keeps its end.
        let skipped = max(0, frames - capacity)
        let kept = frames - skipped
        os_unfair_lock_lock(lock)
        anchorFrame = written
        anchorTime = time
        var slot = (written + skipped) % capacity
        var source = skipped
        if let right {
            for _ in 0..<kept {
                let l = left[source * leftStride]
                let r = right[source * rightStride]
                storage[slot] = (l + r) * 0.5
                source += 1
                slot += 1
                if slot == capacity { slot = 0 }
            }
        } else {
            for _ in 0..<kept {
                storage[slot] = left[source * leftStride]
                source += 1
                slot += 1
                if slot == capacity { slot = 0 }
            }
        }
        written += frames
        let oldest = written - capacity
        if readIndex < oldest {
            dropped += oldest - readIndex
            readIndex = oldest
        }
        os_unfair_lock_unlock(lock)
    }

    /// Everything written since the last read, or nil when nothing is waiting.
    public func read() -> Chunk? {
        os_unfair_lock_lock(lock)
        let waiting = written - readIndex
        os_unfair_lock_unlock(lock)
        guard waiting > 0 else { return nil }
        var time: TimeInterval = 0
        var lost = 0
        // The array is allocated here, outside the lock. More frames may have arrived since the
        // count above; they stay for the next read.
        let samples = [Float](unsafeUninitializedCapacity: waiting) { buffer, count in
            os_unfair_lock_lock(lock)
            // The writer may have pushed `readIndex` forward, never back, so `waiting` still fits.
            let n = min(waiting, written - readIndex)
            let first = readIndex % capacity
            let head = min(n, capacity - first)
            if let base = buffer.baseAddress {
                base.initialize(from: storage + first, count: head)
                (base + head).initialize(from: storage, count: n - head)
            }
            let offset = Double(readIndex - anchorFrame)
            time = anchorTime + offset / sampleRate
            lost = dropped
            dropped = 0
            readIndex += n
            os_unfair_lock_unlock(lock)
            count = n
        }
        return samples.isEmpty ? nil : Chunk(samples: samples, time: time, dropped: lost)
    }
}
