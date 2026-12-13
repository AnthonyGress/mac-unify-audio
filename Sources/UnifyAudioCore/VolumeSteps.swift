/// How far one key press moves the volume, in percent.
public enum StepSize: Int, CaseIterable, Sendable {
    case one = 1
    case two = 2
    case five = 5
    case eight = 8

    public static let standard = StepSize.five

    public var label: String { "\(rawValue)%" }
}

public enum VolumeKey: String, Codable, Sendable, Equatable {
    case up, down, mute
}

public struct VolumeState: Equatable, Sendable {
    public var level: Float
    public var muted: Bool

    public init(level: Float, muted: Bool) {
        self.level = min(max(level, 0), 1)
        self.muted = muted
    }

    public init(percent: Int, muted: Bool) {
        self.init(level: Float(percent) / 100, muted: muted)
    }

    public var percent: Int { Int((level * 100).rounded()) }

    /// The state after a key press. Levels move to the next multiple of the step,
    /// so with a 5% step, 78% goes up to 80% or down to 75%.
    /// Volume up unmutes; volume down while muted lowers the level and stays muted.
    public func applying(_ key: VolumeKey, step: StepSize) -> VolumeState {
        let step = step.rawValue
        switch key {
        case .up: return VolumeState(percent: (percent / step + 1) * step, muted: false)
        case .down: return VolumeState(percent: ((percent + step - 1) / step - 1) * step, muted: muted)
        case .mute: return VolumeState(level: level, muted: !muted)
        }
    }
}
