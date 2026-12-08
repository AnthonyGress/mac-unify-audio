import Testing
@testable import UnifyAudioCore

@Suite struct VolumeStepsTests {
    private func levels(from percent: Int, _ key: VolumeKey, _ step: StepSize) -> [Int] {
        var state = VolumeState(percent: percent, muted: false)
        var result: [Int] = []
        while true {
            let next = state.applying(key, step: step)
            if next.percent == state.percent { return result }
            result.append(next.percent)
            state = next
        }
    }

    @Test func movesToTheNextMultipleOfTheStep() {
        let state = VolumeState(level: 0.778, muted: false)
        #expect(state.applying(.up, step: .five).percent == 80)
        #expect(state.applying(.down, step: .five).percent == 75)
        #expect(state.applying(.up, step: .one).percent == 79)
        #expect(state.applying(.down, step: .one).percent == 77)
    }

    @Test(arguments: [StepSize.one, .two, .five])
    func evenStepsReachEveryMultipleInBothDirections(step: StepSize) {
        let multiples = Array(stride(from: 0, through: 100, by: step.rawValue))
        #expect(levels(from: 0, .up, step) == Array(multiples.dropFirst()))
        #expect(levels(from: 100, .down, step) == Array(multiples.dropLast().reversed()))
    }

    @Test func eightPercentStillReachesFullAndZero() {
        #expect(levels(from: 0, .up, .eight) == [8, 16, 24, 32, 40, 48, 56, 64, 72, 80, 88, 96, 100])
        #expect(levels(from: 100, .down, .eight) == [96, 88, 80, 72, 64, 56, 48, 40, 32, 24, 16, 8, 0])
    }

    /// Displays report a requested 50% as, for example, 50.4%.
    @Test func smallReadBackErrorsDoNotWasteAKeyPress() {
        #expect(VolumeState(level: 0.504, muted: false).applying(.down, step: .five).percent == 45)
        #expect(VolumeState(level: 0.496, muted: false).applying(.up, step: .five).percent == 55)
    }

    @Test func levelStaysInRange() {
        #expect(VolumeState(level: 1, muted: false).applying(.up, step: .five).level == 1)
        #expect(VolumeState(level: 0, muted: false).applying(.down, step: .five).level == 0)
        #expect(VolumeState(level: 1.4, muted: false).level == 1)
        #expect(VolumeState(level: -0.2, muted: false).level == 0)
    }

    @Test func muteTogglesAndKeepsTheLevel() {
        let muted = VolumeState(level: 0.6, muted: false).applying(.mute, step: .five)
        #expect(muted == VolumeState(level: 0.6, muted: true))
        #expect(muted.applying(.mute, step: .five) == VolumeState(level: 0.6, muted: false))
    }

    @Test func upUnmutesAndDownDoesNot() {
        let muted = VolumeState(level: 0.5, muted: true)
        #expect(!muted.applying(.up, step: .five).muted)
        #expect(muted.applying(.down, step: .five).muted)
    }
}
