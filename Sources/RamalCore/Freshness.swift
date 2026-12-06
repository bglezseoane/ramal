/// Orders reads of the same thing started at different times, so a slow read
/// that began first cannot overwrite the result of one that began later.
public struct Freshness<Key: Hashable> {
    private var clock = 0
    private var accepted: [Key: Int] = [:]

    public init() {}

    /// A ticket for a read starting now.
    public mutating func begin() -> Int {
        clock += 1
        return clock
    }

    /// Whether a read of `key` that started at `ticket` is newer than the
    /// last one accepted for it; if so, it becomes the last one.
    public mutating func accept(_ key: Key, readAt ticket: Int) -> Bool {
        guard ticket > accepted[key, default: 0] else { return false }
        accepted[key] = ticket
        return true
    }
}
