import Testing
@testable import UnifyAudioEverywhere

@Suite struct VolumeFollowerTests {
    /// When the last speaker joined long enough ago.
    private let start = ContinuousClock.now
    private var afterSettling: ContinuousClock.Instant { start + VolumeFollower.settleTime }

    /// A follower whose speakers joined at these levels, long enough ago.
    private func follower(_ levels: [String: Float]) -> VolumeFollower {
        var follower = VolumeFollower()
        #expect(follower.read(levels, at: start - VolumeFollower.joinTime) == nil)
        return follower
    }

    @Test func othersMoveByTheSameAmount() {
        var follower = follower(["kitchen": 0.5, "living": 0.25, "bedroom": 0.75])
        let change = follower.read(["kitchen": 0.625, "living": 0.25, "bedroom": 0.75], at: start)
        #expect(change == .init(amount: 0.125, levels: ["living": 0.375, "bedroom": 0.875]))
    }

    @Test func ignoresWhatItSetItself() {
        var follower = follower(["kitchen": 0.5, "living": 0.25])
        #expect(follower.read(["kitchen": 0.625, "living": 0.25], at: start) != nil)
        // The speaker still reports the old level, then the new one.
        #expect(follower.read(["kitchen": 0.625, "living": 0.25], at: start + .milliseconds(300)) == nil)
        #expect(follower.read(["kitchen": 0.625, "living": 0.375], at: start + .seconds(1)) == nil)
        #expect(follower.read(["kitchen": 0.625, "living": 0.375], at: afterSettling) == nil)
    }

    @Test func acceptsALevelThatASpeakerRounded() {
        var follower = follower(["kitchen": 0.5, "living": 0.25])
        #expect(follower.read(["kitchen": 0.625, "living": 0.25], at: start) != nil)
        #expect(follower.read(["kitchen": 0.625, "living": 0.4375], at: afterSettling) == nil)
        // From then on, that is its level.
        let change = follower.read(["kitchen": 0.625, "living": 0.5], at: afterSettling + .seconds(1))
        #expect(change == .init(amount: 0.0625, levels: ["kitchen": 0.6875]))
    }

    @Test func doesNotUndoAChangeThatASpeakerRefused() {
        var follower = follower(["kitchen": 0.5, "living": 0.25])
        #expect(follower.read(["kitchen": 0.625, "living": 0.25], at: start) != nil)
        #expect(follower.read(["kitchen": 0.625, "living": 0.25], at: afterSettling) == nil)
    }

    /// The speakers that follow may still report their old level.
    @Test func addsUpChangesThatComeQuickly() {
        var follower = follower(["kitchen": 0.5, "living": 0.25])
        #expect(follower.read(["kitchen": 0.625, "living": 0.25], at: start) != nil)
        let change = follower.read(["kitchen": 0.75, "living": 0.25], at: start + .seconds(1))
        #expect(change == .init(amount: 0.125, levels: ["living": 0.5]))
    }

    @Test func stopsAtSilentAndAtFull() {
        var follower = follower(["kitchen": 0.5, "living": 0.875, "bedroom": 1])
        let louder = follower.read(["kitchen": 0.75, "living": 0.875, "bedroom": 1], at: start)
        #expect(louder == .init(amount: 0.25, levels: ["living": 1]))

        var other = self.follower(["kitchen": 0.5, "living": 0.125])
        let quieter = other.read(["kitchen": 0.25, "living": 0.125], at: start)
        #expect(quieter == .init(amount: -0.25, levels: ["living": 0]))
    }

    /// A stereo pair, or the whole home in the Home app.
    @Test func speakersThatMoveTogetherAreLeftAlone() {
        var follower = follower(["left": 0.5, "right": 0.5, "kitchen": 0.25])
        let change = follower.read(["left": 0.75, "right": 0.75, "kitchen": 0.25], at: start)
        #expect(change == .init(amount: 0.25, levels: ["kitchen": 0.5]))
    }

    /// A speaker that joins reports full volume and then other levels, before its own.
    @Test func ignoresWhatSpeakersReportAfterOneJoins() {
        var follower = follower(["kitchen": 0.25])
        #expect(follower.read(["kitchen": 0.25, "living": 1], at: start) == nil)
        #expect(follower.read(["kitchen": 0.25, "living": 0.125], at: start + .seconds(5)) == nil)
        #expect(follower.read(["kitchen": 0.375, "living": 0.25], at: start + .seconds(8)) == nil)
        let later = start + VolumeFollower.joinTime
        let change = follower.read(["kitchen": 0.375, "living": 0.5], at: later)
        #expect(change == .init(amount: 0.25, levels: ["kitchen": 0.625]))
    }

    @Test func forgetsASpeakerThatLeft() {
        var follower = follower(["kitchen": 0.5, "living": 0.25])
        #expect(follower.read(["kitchen": 0.5], at: start) == nil)
        // It comes back at another level, which is not a change to follow.
        #expect(follower.read(["kitchen": 0.5, "living": 0.75], at: start + .seconds(60)) == nil)
    }

    @Test func ignoresTinyDifferences() {
        var follower = follower(["kitchen": 0.5, "living": 0.25])
        #expect(follower.read(["kitchen": 0.503, "living": 0.25], at: start) == nil)
    }
}
