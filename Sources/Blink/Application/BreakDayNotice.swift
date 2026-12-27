import BlinkCore
import Foundation

/// Decides when the break day card, shown after each completed break, is on screen.
///
/// A break ends while the user is looking away, or has left, so the card waits for keyboard
/// or pointer input and only then starts to time out. It is hidden while nobody can see it
/// and shown again on return. Anything that needs its place ends it for good.
struct BreakDayNotice {
    /// How long the card stays once the user is back.
    static let readingTime: TimeInterval = 4
    /// How long it stays without any input. Away detection normally hides it sooner, so this
    /// matters only when that is off, where someone reading would otherwise keep it all day.
    static let longestWait: TimeInterval = 300

    private var isWaiting = false
    private var shownAt: TimeInterval?
    private var returnedAt: TimeInterval?

    mutating func breakCounted() {
        self = BreakDayNotice()
        isWaiting = true
    }

    /// Whether the card should be on screen now.
    ///
    /// - Parameters:
    ///   - time: monotonic seconds, on the same clock for every call.
    ///   - idleSeconds: seconds since the last keyboard or pointer input.
    ///   - canPresent: false while the Mac is unavailable or a preview is showing.
    mutating func update(
        _ snapshot: EngineSnapshot, time: TimeInterval, idleSeconds: @autoclosure () -> TimeInterval, canPresent: Bool
    ) -> Bool {
        guard isWaiting else { return false }
        // The day is over, or the user or a reminder has moved on.
        guard snapshot.summary.completed > 0, !snapshot.isQuiet,
              snapshot.activeBreak == nil, snapshot.pendingBreak == nil else { return finish() }
        guard canPresent, snapshot.status == .running else {
            shownAt = nil
            returnedAt = nil
            return false
        }
        let shownAt = shownAt ?? time
        self.shownAt = shownAt
        if returnedAt == nil, idleSeconds() < time - shownAt { returnedAt = time }
        if let returnedAt, time - returnedAt >= Self.readingTime { return finish() }
        return time - shownAt < Self.longestWait ? true : finish()
    }

    private mutating func finish() -> Bool {
        self = BreakDayNotice()
        return false
    }
}
