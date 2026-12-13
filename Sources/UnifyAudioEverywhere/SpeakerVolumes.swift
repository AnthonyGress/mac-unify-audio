import UnifyAudioCore

/// Keeps every AirPlay speaker at the Mac's volume, or in `VolumeMode.independent`, each at its
/// own gap from it. In the first, a speaker whose volume is changed elsewhere, by Siri, on the
/// speaker or in the Home app, sets the Mac's volume, and the others follow. In the second, it
/// only changes its own gap. A speaker that joins never makes anything louder, and neither does
/// the output of this Mac.
struct SpeakerVolumes {
    enum Action: Equatable {
        /// Set these speakers, by ID, to these levels.
        case set([String: Float])
        /// Make this the Mac's volume.
        case setMaster(VolumeState)
    }

    /// How long a speaker may take to report a level that was set here.
    static let settleTime = Duration.seconds(2)
    /// How long speakers may report levels that aren't theirs after one joins. The new one
    /// reports full volume at first, and its own level some seconds later.
    static let joinTime = Duration.seconds(15)
    /// Speakers round levels to their own steps.
    static let tolerance: Float = 0.005

    private enum Speaker {
        case joining
        /// `level` was set or accepted here. Until `settling` passes, the speaker may still
        /// report an older one. `gap` is its difference from the Mac's volume, always 0 when synced.
        case controlled(level: Float, gap: Float, settling: ContinuousClock.Instant?)
    }

    /// Whether every speaker plays at the Mac's volume.
    private(set) var isSynced: Bool

    init(synced: Bool) { isSynced = synced }

    private var speakers: [String: Speaker] = [:]
    /// Until then, nothing is adopted from any speaker, because one joined.
    private var joiningUntil: ContinuousClock.Instant?
    /// The Mac's volume that the speakers were last set to.
    private var master: VolumeState?

    /// When to read the speakers again although none reported: a join window or a settling ends.
    var nextCheck: ContinuousClock.Instant? {
        joiningUntil ?? speakers.values.compactMap { speaker in
            if case .controlled(_, _, let settling) = speaker { settling } else { nil }
        }.min()
    }

    /// The Mac's volume changed, here or elsewhere. Returns the speakers to set.
    mutating func setMaster(_ master: VolumeState, at now: ContinuousClock.Instant) -> [String: Float] {
        // macOS reports the same volume more than once. Setting it again would undo a
        // speaker's rounding, and hide changes made elsewhere while it settles.
        if let old = self.master, old.muted == master.muted, abs(old.level - master.level) <= Self.tolerance {
            return [:]
        }
        self.master = master
        return move(Array(speakers.keys), at: master, now: now)
    }

    /// Takes the level each speaker reports now.
    mutating func read(_ levels: [String: Float], master: VolumeState, at now: ContinuousClock.Instant) -> Action? {
        speakers = speakers.filter { levels[$0.key] != nil }
        for id in levels.keys where speakers[id] == nil {
            speakers[id] = .joining
            joiningUntil = now + Self.joinTime
        }
        if let joiningUntil {
            if joiningUntil > now { return nil }
            self.joiningUntil = nil
        }

        let wasControlled = speakers.values.contains { if case .controlled = $0 { true } else { false } }
        var joined: [String: Float] = [:]
        var change: (moved: Float, level: Float)?
        for (id, level) in levels {
            var gap = newGap(at: level, master: master)
            if case .controlled(let known, let knownGap, let settling)? = speakers[id] {
                if let settling, settling > now { continue }
                // A speaker that was set may have rounded the level or refused it. Neither
                // is a change.
                let moved = settling == nil ? abs(level - known) : 0
                if isSynced, moved > max(Self.tolerance, change?.moved ?? 0) { change = (moved, level) }
                if moved <= Self.tolerance { gap = knownGap }
            } else {
                joined[id] = level
            }
            speakers[id] = .controlled(level: level, gap: gap, settling: nil)
        }

        if let change { return .setMaster(VolumeState(level: change.level, muted: false)) }
        guard let quietest = joined.values.min() else { return nil }
        if isSynced, !wasControlled, let lowered = Self.master(master, joining: quietest) {
            return .setMaster(lowered)
        }
        let set = move(Array(joined.keys), at: master, now: now)
        return set.isEmpty ? nil : .set(set)
    }

    /// Changes the mode. Going to synced brings every speaker to the Mac's volume, or the Mac's volume
    /// down to the quietest speaker, so nothing gets louder: the caller then sets the Mac's volume.
    /// Going to independent changes nothing, as every speaker is at the Mac's volume.
    @discardableResult
    mutating func setSynced(_ synced: Bool, master: VolumeState, at now: ContinuousClock.Instant) -> Action? {
        guard synced != isSynced else { return nil }
        isSynced = synced
        var levels: [Float] = []
        for (id, speaker) in speakers {
            guard case .controlled(let level, let gap, let settling) = speaker else { continue }
            levels.append(VolumeMode.level(gap, at: master))
            speakers[id] = .controlled(level: level, gap: 0, settling: settling)
        }
        guard synced else { return nil }
        if let quietest = levels.min(), master.level - quietest > Self.tolerance {
            return .setMaster(VolumeState(level: quietest, muted: master.muted))
        }
        let set = move(Array(speakers.keys), at: master, now: now)
        return set.isEmpty ? nil : .set(set)
    }

    /// The gap of a speaker at `level`: none when synced.
    private func newGap(at level: Float, master: VolumeState) -> Float {
        isSynced ? 0 : level - master.level
    }

    /// The Mac's volume once something at `level` starts to play at it, or nil to keep it.
    private static func master(_ master: VolumeState, joining level: Float) -> VolumeState? {
        master.level - level > tolerance ? VolumeState(level: level, muted: master.muted) : nil
    }

    /// The level of a speaker with this gap at this Mac volume.
    private static func target(_ gap: Float, at master: VolumeState) -> Float {
        master.muted ? 0 : VolumeMode.level(gap, at: master)
    }

    /// Sets the speakers that aren't at their level at this Mac volume already.
    private mutating func move(_ ids: [String], at master: VolumeState, now: ContinuousClock.Instant) -> [String: Float] {
        var set: [String: Float] = [:]
        for id in ids {
            guard case .controlled(let known, let gap, _)? = speakers[id] else { continue }
            let level = Self.target(gap, at: master)
            guard abs(known - level) > Self.tolerance else { continue }
            speakers[id] = .controlled(level: level, gap: gap, settling: now + Self.settleTime)
            set[id] = level
        }
        return set
    }
}
