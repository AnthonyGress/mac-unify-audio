import UnifyAudioCore

/// How the outputs of AirPlay Everywhere follow the Mac's volume.
public enum VolumeMode: Equatable, Sendable {
    /// Every output plays at the Mac's volume. A change on one AirPlay speaker becomes the Mac's volume.
    case synced
    /// Every output keeps its own difference from the Mac's volume, and the volume keys move them all
    /// together. The output of this Mac keeps `localGap`, set with its slider in the menu. The AirPlay
    /// speakers' differences live in `SpeakerVolumes`, as macOS forgets the speakers when the app quits.
    case independent(localGap: Float)

    private var localGap: Float {
        if case .independent(let gap) = self { gap } else { 0 }
    }

    /// The level of an output that keeps `gap` from the Mac's volume. Stops at 0 and 1, and the gap comes
    /// back when the Mac's volume moves away. 0 at a Mac volume of 0, whatever the gap: 0 means off.
    /// Ignores mute: callers apply it.
    static func level(_ gap: Float, at master: VolumeState) -> Float {
        master.level == 0 ? 0 : min(1, max(0, master.level + gap))
    }

    /// The volume of the output of this Mac at this Mac volume, with the Mac's mute.
    func localState(at master: VolumeState) -> VolumeState {
        VolumeState(level: Self.level(localGap, at: master), muted: master.muted)
    }

    /// What happens when the output of this Mac, now at some level, starts to play along. Nothing gets
    /// louder.
    enum LocalJoin: Equatable {
        /// It plays at its level at the Mac's volume, which is no louder.
        case follow
        /// It keeps its level, which this mode's gap gives. No other output moves.
        case keep(VolumeMode)
        /// The Mac's volume comes down to this, which puts the output at its level.
        case lowerMaster(VolumeState)
    }

    /// With independent volumes the output keeps its level, as a speaker that joins does. When synced,
    /// and after Core Audio restarted, when the Mac's volume can read full for a moment, the Mac's volume
    /// comes down instead if the output would get louder (never below 0, keeping the Mac's mute).
    func joiningLocal(at level: Float, master: VolumeState, afterRestart: Bool) -> LocalJoin {
        if case .independent = self, !afterRestart { return .keep(.independent(localGap: level - master.level)) }
        guard localState(at: master).level - level > SpeakerVolumes.tolerance else { return .follow }
        return .lowerMaster(VolumeState(level: max(0, level - localGap), muted: master.muted))
    }

    /// The mode that puts the output of this Mac at `level`. Nil at a Mac volume of 0, where the output
    /// stays at 0 whatever the gap, and for `.synced`, which has no gap.
    func settingLocal(_ level: Float, at master: VolumeState) -> VolumeMode? {
        guard case .independent = self, master.level != 0 else { return nil }
        return .independent(localGap: level - master.level)
    }
}
