import EverywhereProtocol

/// The last few seconds of sound from the driver, placed by time. Frame numbers count
/// 1/48000 s of host time, so a pause or a lost packet becomes silence of the right
/// length and never changes the delay.
struct Timeline {
    typealias Frame = Int64

    static let rate = Int64(UAE_SAMPLE_RATE)
    static let channels = Int(UAE_CHANNELS)
    private static let capacity = 4 * Int(rate)
    /// How far packets may be from where the device's sample count puts them (10 ms).
    private static let tolerance = rate / 100

    private var samples = [Float](repeating: 0, count: capacity * channels)
    /// The next frame to read.
    private(set) var position: Frame = 0
    private(set) var lateFrames = 0
    /// Frame number minus the device's sample time, while the device keeps running.
    private var offset: Int64?

    /// Forgets everything and continues from this frame.
    mutating func restart(at frame: Frame) {
        samples = [Float](repeating: 0, count: samples.count)
        position = frame
        lateFrames = 0
        offset = nil
    }

    /// Continues from a later frame and forgets what comes before it.
    mutating func skip(to frame: Frame) {
        guard frame > position else { return }
        for index in 0..<min(frame - position, Int64(Self.capacity)) {
            let slot = Self.slot(position + index)
            for channel in 0..<Self.channels { samples[slot + channel] = 0 }
        }
        position = frame
    }

    /// Adds interleaved samples that belong at `frame`. Sound that is too late to play
    /// is dropped.
    mutating func write(_ bytes: UnsafeRawBufferPointer, sampleTime: Int64, frame: Frame) {
        // Times are rounded, so within one run, count samples instead. That avoids
        // clicks between packets.
        if let offset, abs(sampleTime + offset - frame) <= Self.tolerance {} else { offset = frame - sampleTime }
        let start = sampleTime + offset!
        let count = bytes.count / (Self.channels * MemoryLayout<Float>.stride)
        let end = position + Int64(Self.capacity)
        lateFrames += Int(min(max(position - start, 0), Int64(count)))
        for index in 0..<count where start + Int64(index) >= position && start + Int64(index) < end {
            let slot = Self.slot(start + Int64(index))
            for channel in 0..<Self.channels {
                samples[slot + channel] = bytes.loadUnaligned(
                    fromByteOffset: (index * Self.channels + channel) * MemoryLayout<Float>.stride, as: Float.self)
            }
        }
    }

    /// Reads the next `output.count / channels` frames. Frames that never arrived are silent.
    mutating func read(into output: UnsafeMutableBufferPointer<Float>) {
        for index in 0..<(output.count / Self.channels) {
            let slot = Self.slot(position + Int64(index))
            for channel in 0..<Self.channels {
                output[index * Self.channels + channel] = samples[slot + channel]
                samples[slot + channel] = 0
            }
        }
        position += Int64(output.count / Self.channels)
    }

    private static func slot(_ frame: Frame) -> Int { Int(frame % Int64(capacity)) * channels }
}
