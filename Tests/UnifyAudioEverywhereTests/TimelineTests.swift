import Testing
@testable import UnifyAudioEverywhere

@Suite struct TimelineTests {
    /// Writes `count` frames whose samples are numbered from `first`.
    private func write(_ timeline: inout Timeline, _ first: Int, count: Int, sampleTime: Int64, frame: Int64) {
        let samples = (first..<(first + count)).flatMap { [Float($0), -Float($0)] }
        samples.withUnsafeBytes { timeline.write($0, sampleTime: sampleTime, frame: frame) }
    }

    /// Reads frames and returns the left channel, after checking the right one.
    private func read(_ timeline: inout Timeline, count: Int) -> [Float] {
        var samples = [Float](repeating: .nan, count: 2 * count)
        samples.withUnsafeMutableBufferPointer { timeline.read(into: $0) }
        for index in 0..<count { #expect(samples[2 * index + 1] == -samples[2 * index]) }
        return stride(from: 0, to: samples.count, by: 2).map { samples[$0] }
    }

    private func numbers(_ range: Range<Int>) -> [Float] { range.map(Float.init) }

    @Test func playsPacketsInOrder() {
        var timeline = Timeline()
        timeline.restart(at: 1000)
        write(&timeline, 1, count: 10, sampleTime: 0, frame: 1000)
        write(&timeline, 11, count: 10, sampleTime: 10, frame: 1010)
        #expect(read(&timeline, count: 5) == numbers(1..<6))
        #expect(read(&timeline, count: 15) == numbers(6..<21))
        #expect(timeline.position == 1020)
    }

    /// Host times are rounded to whole frames, which must not cause clicks.
    @Test func ignoresRoundingOfPacketTimes() {
        var timeline = Timeline()
        timeline.restart(at: 1000)
        write(&timeline, 1, count: 10, sampleTime: 0, frame: 1000)
        write(&timeline, 11, count: 10, sampleTime: 10, frame: 1011)
        write(&timeline, 21, count: 10, sampleTime: 20, frame: 1019)
        #expect(read(&timeline, count: 30) == numbers(1..<31))
    }

    @Test func aLostPacketIsSilentAndKeepsTheRestInPlace() {
        var timeline = Timeline()
        timeline.restart(at: 0)
        write(&timeline, 1, count: 10, sampleTime: 0, frame: 0)
        write(&timeline, 21, count: 10, sampleTime: 20, frame: 20)
        #expect(read(&timeline, count: 30) == numbers(1..<11) + [Float](repeating: 0, count: 10) + numbers(21..<31))
    }

    /// The device counts from 0 again after a pause. The delay must stay the same.
    @Test func aPauseDoesNotChangeTheDelay() {
        var timeline = Timeline()
        timeline.restart(at: 5000)
        for pause in 0..<5 {
            let frame = Int64(5000 + pause * 9600)
            write(&timeline, 1, count: 100, sampleTime: 0, frame: frame)
            #expect(timeline.position == frame)
            #expect(read(&timeline, count: 100) == numbers(1..<101))
            #expect(read(&timeline, count: 9500).allSatisfy { $0 == 0 })
        }
    }

    @Test func dropsSoundThatIsLateOrTooFarAhead() {
        var timeline = Timeline()
        timeline.restart(at: 100)
        write(&timeline, 1, count: 20, sampleTime: 0, frame: 90)
        #expect(read(&timeline, count: 12) == numbers(11..<21) + [0, 0])
        write(&timeline, 1, count: 20, sampleTime: 0, frame: 1_000_000)
        #expect(read(&timeline, count: 96_000).allSatisfy { $0 == 0 })
    }

    @Test func wrapsAroundWithoutRepeatingOldSound() {
        var timeline = Timeline()
        timeline.restart(at: 0)
        for packet in 0..<500 {
            write(&timeline, packet * 480 + 1, count: 480, sampleTime: Int64(packet * 480), frame: Int64(packet * 480))
            #expect(read(&timeline, count: 480) == numbers((packet * 480 + 1)..<((packet + 1) * 480 + 1)))
        }
        #expect(read(&timeline, count: 96_000).allSatisfy { $0 == 0 })
    }

    /// Speakers that took long to start can't play the first frames anymore.
    @Test func skippingForgetsWhatComesBefore() {
        var timeline = Timeline()
        timeline.restart(at: 0)
        write(&timeline, 1, count: 100, sampleTime: 0, frame: 0)
        timeline.skip(to: 40)
        #expect(timeline.position == 40)
        #expect(read(&timeline, count: 60) == numbers(41..<101))
        timeline.skip(to: 50)
        #expect(timeline.position == 100)
        // The same places in memory, one round later, must be silent.
        timeline.skip(to: 4 * Timeline.rate)
        #expect(read(&timeline, count: 40).allSatisfy { $0 == 0 })
    }
}
