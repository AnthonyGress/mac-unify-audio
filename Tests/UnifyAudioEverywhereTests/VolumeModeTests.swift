import Testing
import UnifyAudioCore
@testable import UnifyAudioEverywhere

@Suite struct VolumeModeTests {
    private let master = VolumeState(level: 0.5, muted: false)

    private func state(_ level: Float, muted: Bool = false) -> VolumeState {
        VolumeState(level: level, muted: muted)
    }

    @Test func syncedFollowsTheMac() {
        #expect(VolumeMode.synced.localState(at: master) == master)
        let muted = state(0.25, muted: true)
        #expect(VolumeMode.synced.localState(at: muted) == muted)
    }

    @Test func independentKeepsTheGapBothWays() {
        #expect(VolumeMode.independent(localGap: -0.25).localState(at: master) == state(0.25))
        #expect(VolumeMode.independent(localGap: -0.25).localState(at: state(0.75)) == state(0.5))
        #expect(VolumeMode.independent(localGap: 0.25).localState(at: master) == state(0.75))
        #expect(VolumeMode.independent(localGap: 0.25).localState(at: state(0.25)) == state(0.5))
    }

    @Test func theGapStopsAtTheEndsAndComesBack() {
        let quieter = VolumeMode.independent(localGap: -0.5)
        #expect(quieter.localState(at: state(0.25)) == state(0))
        #expect(quieter.localState(at: state(1)) == state(0.5))
        let louder = VolumeMode.independent(localGap: 0.5)
        #expect(louder.localState(at: state(0.75)) == state(1))
        #expect(louder.localState(at: state(0.25)) == state(0.75))
    }

    @Test func atZeroEverythingIsOff() {
        #expect(VolumeMode.independent(localGap: 0.5).localState(at: state(0)) == state(0))
        #expect(VolumeMode.level(0.5, at: state(0)) == 0)
    }

    @Test func independentKeepsTheMacMuted() {
        let muted = state(0.5, muted: true)
        #expect(VolumeMode.independent(localGap: -0.25).localState(at: muted) == state(0.25, muted: true))
    }

    @Test func aQuieterOutputOfThisMacLowersTheMacWhenSynced() {
        let muted = state(0.5, muted: true)
        #expect(VolumeMode.synced.joiningLocal(at: 0.25, master: muted, afterRestart: false)
            == .lowerMaster(state(0.25, muted: true)))
    }

    @Test func aLouderOutputOfThisMacFollowsTheMacWhenSynced() {
        #expect(VolumeMode.synced.joiningLocal(at: 0.75, master: master, afterRestart: false) == .follow)
        #expect(VolumeMode.synced.joiningLocal(at: 0.498, master: master, afterRestart: false) == .follow)
    }

    /// No other output moves, and nothing gets louder.
    @Test func anIndependentOutputKeepsItsLevel() {
        let mode = VolumeMode.independent(localGap: -0.25)
        #expect(mode.joiningLocal(at: 0.125, master: master, afterRestart: false)
            == .keep(.independent(localGap: -0.375)))
        #expect(mode.joiningLocal(at: 0.75, master: master, afterRestart: false)
            == .keep(.independent(localGap: 0.25)))
        #expect(VolumeMode.independent(localGap: 0.25).localState(at: master) == state(0.75))
    }

    /// The Mac's volume can read full for a moment then, so the gap that was set stays.
    @Test func afterARestartAnOutputAtTheMacPlusTheGapFollows() {
        #expect(VolumeMode.independent(localGap: -0.25).joiningLocal(at: 0.25, master: master, afterRestart: true)
            == .follow)
    }

    @Test func afterARestartAnOutputThatWouldGetLouderLowersTheMacByTheGap() {
        // The Mac reads full, and the output was at 0.25 with a gap of -0.25: the Mac was at 0.5.
        #expect(VolumeMode.independent(localGap: -0.25).joiningLocal(at: 0.25, master: state(1), afterRestart: true)
            == .lowerMaster(state(0.5)))
    }

    @Test func afterARestartAnOutputPinnedAtFullByTheGapFollows() {
        #expect(VolumeMode.independent(localGap: 0.75).joiningLocal(at: 1, master: master, afterRestart: true)
            == .follow)
    }

    @Test func afterARestartTheMacNeverGoesBelowZero() {
        #expect(VolumeMode.independent(localGap: 0.5).joiningLocal(at: 0.25, master: state(0.75), afterRestart: true)
            == .lowerMaster(state(0)))
    }

    @Test func theGapPutsTheOutputAtALevel() {
        let mode = VolumeMode.independent(localGap: 0).settingLocal(0.25, at: master)
        #expect(mode == .independent(localGap: -0.25))
        #expect(mode?.localState(at: master) == state(0.25))
    }

    /// The output can't be moved off 0 there, so a slider must not leave a gap behind.
    @Test func noGapPutsTheOutputAnywhereAtAMacVolumeOfZero() {
        #expect(VolumeMode.independent(localGap: 0).settingLocal(0.6, at: state(0)) == nil)
    }

    @Test func syncedHasNoGapToSet() {
        #expect(VolumeMode.synced.settingLocal(0.25, at: master) == nil)
    }
}
