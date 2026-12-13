import Testing
import UnifyAudioCore
@testable import UnifyAudioEverywhere

@Suite struct SpeakerVolumesTests {
    /// When the last speaker joined long enough ago.
    private let start = ContinuousClock.now
    private var afterJoining: ContinuousClock.Instant { start + SpeakerVolumes.joinTime }
    private var afterSettling: ContinuousClock.Instant { start + SpeakerVolumes.settleTime }
    private let master = VolumeState(level: 0.5, muted: false)

    /// Speakers that joined long enough ago and sit at the Mac's volume.
    private func volumes(_ ids: String...) -> SpeakerVolumes {
        var volumes = SpeakerVolumes(synced: true)
        let levels = Dictionary(uniqueKeysWithValues: ids.map { ($0, master.level) })
        #expect(volumes.read(levels, master: master, at: start - SpeakerVolumes.joinTime) == nil)
        #expect(volumes.read(levels, master: master, at: start) == nil)
        return volumes
    }

    @Test func theFirstSpeakersLowerTheMacToTheQuietest() {
        var volumes = SpeakerVolumes(synced: true)
        let levels: [String: Float] = ["kitchen": 0.25, "living": 0.75]
        #expect(volumes.read(levels, master: master, at: start) == nil)
        let quietest = VolumeState(level: 0.25, muted: false)
        #expect(volumes.read(levels, master: master, at: afterJoining) == .setMaster(quietest))
        #expect(volumes.setMaster(quietest, at: afterJoining) == ["living": 0.25])
    }

    @Test func theFirstSpeakersComeDownToAQuieterMac() {
        var volumes = SpeakerVolumes(synced: true)
        let levels: [String: Float] = ["kitchen": 0.625, "living": 0.75]
        #expect(volumes.read(levels, master: master, at: start) == nil)
        #expect(volumes.read(levels, master: master, at: afterJoining) == .set(["kitchen": 0.5, "living": 0.5]))
    }

    @Test func theFirstSpeakersKeepTheMacMuted() {
        var volumes = SpeakerVolumes(synced: true)
        let muted = VolumeState(level: 0.5, muted: true)
        #expect(volumes.setMaster(muted, at: start) == [:])
        let levels: [String: Float] = ["kitchen": 0.25, "living": 0.75]
        #expect(volumes.read(levels, master: muted, at: start) == nil)
        let quietest = VolumeState(level: 0.25, muted: true)
        #expect(volumes.read(levels, master: muted, at: afterJoining) == .setMaster(quietest))
        #expect(volumes.setMaster(quietest, at: afterJoining) == ["kitchen": 0, "living": 0])
    }

    @Test func aSpeakerThatJoinsLaterMatchesTheOthers() {
        var volumes = volumes("kitchen")
        let levels: [String: Float] = ["kitchen": 0.5, "living": 0.25]
        #expect(volumes.read(levels, master: master, at: start) == nil)
        #expect(volumes.read(levels, master: master, at: afterJoining) == .set(["living": 0.5]))
    }

    /// A speaker that joins reports full volume and then other levels, before its own.
    @Test func nothingIsAdoptedWhileOneJoins() {
        var volumes = volumes("kitchen")
        #expect(volumes.read(["kitchen": 0.5, "living": 1], master: master, at: start) == nil)
        #expect(volumes.read(["kitchen": 0.75, "living": 0.125], master: master, at: start + .seconds(5)) == nil)
        // The Mac's volume still reaches the speakers that were there.
        let louder = VolumeState(level: 0.625, muted: false)
        #expect(volumes.setMaster(louder, at: start + .seconds(6)) == ["kitchen": 0.625])
        let levels: [String: Float] = ["kitchen": 0.625, "living": 0.25]
        #expect(volumes.read(levels, master: louder, at: afterJoining) == .set(["living": 0.625]))
    }

    @Test func eachJoinStartsTheWaitAgain() {
        var volumes = SpeakerVolumes(synced: true)
        #expect(volumes.read(["kitchen": 0.5], master: master, at: start) == nil)
        let second = start + .seconds(10)
        #expect(volumes.read(["kitchen": 0.5, "living": 1], master: master, at: second) == nil)
        #expect(volumes.read(["kitchen": 0.5, "living": 0.25], master: master, at: afterJoining) == nil)
        #expect(volumes.nextCheck == second + SpeakerVolumes.joinTime)
    }

    @Test func aChangeElsewhereBecomesTheMacVolume() {
        var volumes = volumes("kitchen", "living", "bedroom")
        let siri = VolumeState(level: 0.625, muted: false)
        let levels: [String: Float] = ["kitchen": 0.625, "living": 0.5, "bedroom": 0.5]
        #expect(volumes.read(levels, master: master, at: start) == .setMaster(siri))
        #expect(volumes.setMaster(siri, at: start) == ["living": 0.625, "bedroom": 0.625])
    }

    /// A stereo pair, or the whole home in the Home app.
    @Test func speakersThatMoveTogetherAreOneChange() {
        var volumes = volumes("left", "right", "kitchen")
        let pair = VolumeState(level: 0.75, muted: false)
        let levels: [String: Float] = ["left": 0.75, "right": 0.75, "kitchen": 0.5]
        #expect(volumes.read(levels, master: master, at: start) == .setMaster(pair))
        #expect(volumes.setMaster(pair, at: start) == ["kitchen": 0.75])
    }

    @Test func ignoresWhatItSetItself() {
        var volumes = volumes("kitchen", "living")
        let louder = VolumeState(level: 0.75, muted: false)
        #expect(volumes.setMaster(louder, at: start) == ["kitchen": 0.75, "living": 0.75])
        #expect(volumes.nextCheck == afterSettling)
        // The speakers still report the old level, then the new one.
        #expect(volumes.read(["kitchen": 0.5, "living": 0.5], master: louder, at: start + .milliseconds(300)) == nil)
        #expect(volumes.read(["kitchen": 0.75, "living": 0.5], master: louder, at: start + .seconds(1)) == nil)
        #expect(volumes.read(["kitchen": 0.75, "living": 0.75], master: louder, at: afterSettling) == nil)
        #expect(volumes.nextCheck == nil)
    }

    @Test func acceptsWhatASpeakerMadeOfALevel() {
        var volumes = volumes("kitchen", "living")
        let louder = VolumeState(level: 0.7, muted: false)
        #expect(volumes.setMaster(louder, at: start) == ["kitchen": 0.7, "living": 0.7])
        // The kitchen rounds the level, and the living room keeps its own.
        let levels: [String: Float] = ["kitchen": 0.6875, "living": 0.5]
        #expect(volumes.read(levels, master: louder, at: afterSettling) == nil)
        #expect(volumes.read(levels, master: louder, at: afterSettling + .seconds(1)) == nil)
        #expect(volumes.setMaster(louder, at: afterSettling + .seconds(1)) == [:])
        // From then on, those are their levels.
        let siri = VolumeState(level: 0.8125, muted: false)
        let moved: [String: Float] = ["kitchen": 0.8125, "living": 0.5]
        #expect(volumes.read(moved, master: louder, at: afterSettling + .seconds(2)) == .setMaster(siri))
    }

    @Test func muteSilencesTheSpeakersAndSiriTurnsThemBackOn() {
        var volumes = volumes("kitchen", "living")
        let muted = VolumeState(level: 0.5, muted: true)
        #expect(volumes.setMaster(muted, at: start) == ["kitchen": 0, "living": 0])
        #expect(volumes.read(["kitchen": 0, "living": 0], master: muted, at: afterSettling) == nil)
        let siri = VolumeState(level: 0.125, muted: false)
        let levels: [String: Float] = ["kitchen": 0.125, "living": 0]
        #expect(volumes.read(levels, master: muted, at: afterSettling + .seconds(1)) == .setMaster(siri))
        #expect(volumes.setMaster(siri, at: afterSettling + .seconds(1)) == ["living": 0.125])
    }

    @Test func forgetsASpeakerThatLeft() {
        var volumes = volumes("kitchen", "living")
        #expect(volumes.read(["kitchen": 0.5], master: master, at: start) == nil)
        // It comes back at another level, which is not a change made elsewhere.
        let back: [String: Float] = ["kitchen": 0.5, "living": 0.75]
        let later = start + .seconds(60)
        #expect(volumes.read(back, master: master, at: later) == nil)
        #expect(volumes.read(back, master: master, at: later + SpeakerVolumes.joinTime) == .set(["living": 0.5]))
    }

    @Test func ignoresTinyDifferences() {
        var volumes = volumes("kitchen", "living")
        #expect(volumes.read(["kitchen": 0.503, "living": 0.5], master: master, at: start) == nil)
        #expect(volumes.setMaster(VolumeState(level: 0.502, muted: false), at: start) == [:])
    }

    // MARK: - Independent

    /// Speakers that joined long enough ago at these levels, with the Mac at `master`.
    private func independent(_ levels: [String: Float]) -> SpeakerVolumes {
        var volumes = SpeakerVolumes(synced: false)
        #expect(volumes.read(levels, master: master, at: start - SpeakerVolumes.joinTime) == nil)
        #expect(volumes.read(levels, master: master, at: start) == nil)
        return volumes
    }

    @Test func aChangeOnOneSpeakerMovesNothingElse() {
        var volumes = independent(["kitchen": 0.5, "living": 0.5])
        let levels: [String: Float] = ["kitchen": 0.75, "living": 0.5]
        #expect(volumes.read(levels, master: master, at: start) == nil)
        #expect(volumes.nextCheck == nil)
        // The Mac moves them all, and each keeps its own gap.
        let quieter = VolumeState(level: 0.25, muted: false)
        #expect(volumes.setMaster(quieter, at: start) == ["kitchen": 0.5, "living": 0.25])
    }

    @Test func aSpeakerThatFinishesJoiningKeepsItsLevel() {
        var volumes = SpeakerVolumes(synced: false)
        let levels: [String: Float] = ["kitchen": 0.25, "living": 0.75]
        #expect(volumes.read(levels, master: master, at: start) == nil)
        #expect(volumes.read(levels, master: master, at: afterJoining) == nil)
        let louder = VolumeState(level: 0.625, muted: false)
        #expect(volumes.setMaster(louder, at: afterJoining) == ["kitchen": 0.375, "living": 0.875])
    }

    @Test func aSpeakerThatJoinsWhileTheMacIsMutedIsSilencedAndComesBack() {
        var volumes = SpeakerVolumes(synced: false)
        let muted = VolumeState(level: 0.5, muted: true)
        let levels: [String: Float] = ["kitchen": 0.25, "living": 0.75]
        #expect(volumes.read(levels, master: muted, at: start) == nil)
        #expect(volumes.read(levels, master: muted, at: afterJoining) == .set(["kitchen": 0, "living": 0]))
        let unmuted = VolumeState(level: 0.5, muted: false)
        #expect(volumes.setMaster(unmuted, at: afterJoining) == ["kitchen": 0.25, "living": 0.75])
    }

    @Test func aSpeakerThatJoinsWhileTheMacIsAtZeroIsSilenced() {
        var volumes = SpeakerVolumes(synced: false)
        let off = VolumeState(level: 0, muted: false)
        let levels: [String: Float] = ["kitchen": 0.25]
        #expect(volumes.read(levels, master: off, at: start) == nil)
        #expect(volumes.read(levels, master: off, at: afterJoining) == .set(["kitchen": 0]))
    }

    @Test func gapsStopAtTheEndsAndComeBack() {
        var volumes = independent(["kitchen": 0.25, "living": 0.75])
        let high = VolumeState(level: 0.875, muted: false)
        #expect(volumes.setMaster(high, at: start) == ["kitchen": 0.625, "living": 1])
        let zero = VolumeState(level: 0, muted: false)
        #expect(volumes.setMaster(zero, at: afterSettling) == ["kitchen": 0, "living": 0])
        #expect(volumes.setMaster(master, at: afterSettling) == ["kitchen": 0.25, "living": 0.75])
    }

    @Test func settlingWithARoundedLevelKeepsTheGap() {
        var volumes = independent(["kitchen": 0.5, "living": 0.25])
        let louder = VolumeState(level: 0.7, muted: false)
        #expect(volumes.setMaster(louder, at: start).count == 2)
        // The kitchen rounds the level.
        let levels: [String: Float] = ["kitchen": 0.6875, "living": 0.45]
        #expect(volumes.read(levels, master: louder, at: afterSettling) == nil)
        let next = VolumeState(level: 0.5, muted: false)
        #expect(volumes.setMaster(next, at: afterSettling + .seconds(1)) == ["kitchen": 0.5, "living": 0.25])
    }

    @Test func switchingToSyncedLowersTheMacToTheQuietest() {
        var volumes = independent(["kitchen": 0.25, "living": 0.75])
        let quietest = VolumeState(level: 0.25, muted: false)
        #expect(volumes.setSynced(true, master: master, at: start) == .setMaster(quietest))
        #expect(volumes.isSynced)
        #expect(volumes.setMaster(quietest, at: start) == ["living": 0.25])
        // From then on, a change elsewhere becomes the Mac's volume.
        let siri = VolumeState(level: 0.5, muted: false)
        #expect(volumes.read(["kitchen": 0.5, "living": 0.25], master: quietest, at: afterSettling) == .setMaster(siri))
    }

    @Test func switchingToSyncedBringsLouderSpeakersDownWhenNoneIsQuieter() {
        var volumes = independent(["kitchen": 0.5, "living": 0.75])
        #expect(volumes.setSynced(true, master: master, at: start) == .set(["living": 0.5]))
        #expect(volumes.setSynced(true, master: master, at: start) == nil)
    }

    @Test func switchingToIndependentChangesNothing() {
        var volumes = volumes("kitchen", "living")
        #expect(volumes.setSynced(false, master: master, at: start) == nil)
        #expect(!volumes.isSynced)
        #expect(volumes.nextCheck == nil)
        #expect(volumes.read(["kitchen": 0.75, "living": 0.5], master: master, at: start) == nil)
        #expect(volumes.setMaster(VolumeState(level: 0.25, muted: false), at: start) == ["kitchen": 0.5, "living": 0.25])
    }
}
