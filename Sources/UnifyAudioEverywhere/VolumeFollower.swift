/// Makes the other speakers follow when the volume of one is changed elsewhere: by Siri,
/// on the speaker or in the Home app. All move by the same amount, so the balance
/// between them stays.
struct VolumeFollower {
    struct Change: Equatable {
        /// How far the volume moved, from -1 to 1.
        var amount: Float
        /// The levels to set, by speaker ID.
        var levels: [String: Float]
    }

    /// How long a speaker may take to report a level that was set here. Read again once
    /// it has passed.
    static let settleTime = Duration.seconds(2)
    /// How long speakers may report levels that aren't theirs after one joins. The new one
    /// reports silent or full volume at first, and its own level some seconds later.
    static let joinTime = Duration.seconds(15)
    /// Speakers round levels to their own steps.
    private static let tolerance: Float = 0.005

    /// What each speaker is at, or is going to be at.
    private var known: [String: Float] = [:]
    /// The speakers that were set here, and until when they may still report an old level.
    private var settling: [String: ContinuousClock.Instant] = [:]
    /// Until then, no change is followed, because a speaker joined.
    private var joiningUntil: ContinuousClock.Instant?

    /// Takes the level of each speaker as it reports it now. Returns what to set on the
    /// others if one was changed elsewhere.
    mutating func read(_ levels: [String: Float], at now: ContinuousClock.Instant) -> Change? {
        if Set(levels.keys) != Set(known.keys) { joiningUntil = now + Self.joinTime }
        if let joiningUntil, joiningUntil > now {
            known = levels
            settling = [:]
            return nil
        }

        var amount: Float = 0
        var steady: [String] = []
        for (id, level) in levels {
            if let until = settling[id] {
                if until > now {
                    steady.append(id)
                    continue
                }
                // It may have rounded the level, or not taken it. Neither is a change to follow.
                settling[id] = nil
                known[id] = level
            }
            let moved = level - (known[id] ?? level)
            known[id] = level
            if abs(moved) <= Self.tolerance { steady.append(id) }
            if abs(moved) > abs(amount) { amount = moved }
        }
        guard abs(amount) > Self.tolerance else { return nil }

        var change = Change(amount: amount, levels: [:])
        for id in steady {
            guard let old = known[id] else { continue }
            let new = min(max(old + amount, 0), 1)
            if new == old { continue }
            known[id] = new
            settling[id] = now + Self.settleTime
            change.levels[id] = new
        }
        return change
    }
}
