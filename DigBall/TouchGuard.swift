/// One cue per touch: `begin()` is true only for the first event of a touch,
/// until `end()` is called when that touch finishes or is cancelled.
struct TouchGuard {
    private(set) var isActive = false

    mutating func begin() -> Bool {
        guard !isActive else { return false }
        isActive = true
        return true
    }

    mutating func end() { isActive = false }
}
