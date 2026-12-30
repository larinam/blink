import Foundation

/// What the app is currently doing, for the menu bar item.
public enum EngineStatus: String, Codable, CaseIterable, Sendable, Equatable {
    case running
    case quiet
    case idle
    case onBreak
    case onboarding
}

/// A break whose countdown is running.
public struct ActiveBreak: Codable, Equatable, Sendable {
    public let kind: BreakKind
    public let remaining: TimeInterval

    public init(kind: BreakKind, remaining: TimeInterval) {
        self.kind = kind
        self.remaining = remaining
    }
}

/// Everything the interface renders. Derived from engine state, never from effects, so a
/// dropped or repeated effect cannot desync the display.
///
/// `shortRemaining`, `longRemaining` and `movementRemaining` are in *counted screen time*, not wall time: they
/// stop advancing while the user is idle, away, or on a break. Display them only when the
/// corresponding settings flag is on.
public struct EngineSnapshot: Equatable, Sendable {
    public let settings: AppSettings
    public let randomMovement: MovementActivity?

    public var presentationSettings: AppSettings {
        var result = settings
        if let randomMovement { result.movementActivity = randomMovement }
        return result
    }

    public let summary: DailySummary
    /// Days with at least one completed guided break, today included. Never decreases.
    public let breakDays: Int
    public let status: EngineStatus
    public let shortRemaining: TimeInterval
    public let longRemaining: TimeInterval
    public let movementRemaining: TimeInterval
    /// The prompt to show, or nil. Already accounts for quiet, grace, idle and priority —
    /// present it whenever it is non-nil and hide it whenever it is nil.
    public let pendingBreak: BreakKind?
    /// The prompt the user has yet to answer, even while a brief lock or the grace after it
    /// hides the prompt. Nil in quiet mode, where the prompt may never have been seen.
    let waitingBreak: BreakKind?
    public let activeBreak: ActiveBreak?
    public let isQuiet: Bool
    /// Expiry to display; nil while `isQuiet` means until manually resumed.
    public let quietUntil: Date?

    public init(
        settings: AppSettings,
        randomMovement: MovementActivity? = nil,
        summary: DailySummary,
        breakDays: Int = 0,
        status: EngineStatus,
        shortRemaining: TimeInterval,
        longRemaining: TimeInterval,
        movementRemaining: TimeInterval = 0,
        pendingBreak: BreakKind?,
        waitingBreak: BreakKind? = nil,
        activeBreak: ActiveBreak?,
        isQuiet: Bool,
        quietUntil: Date?
    ) {
        self.settings = settings
        self.randomMovement = randomMovement
        self.summary = summary
        self.breakDays = breakDays
        self.status = status
        self.shortRemaining = shortRemaining
        self.longRemaining = longRemaining
        self.movementRemaining = movementRemaining
        self.pendingBreak = pendingBreak
        self.waitingBreak = waitingBreak ?? pendingBreak
        self.activeBreak = activeBreak
        self.isQuiet = isQuiet
        self.quietUntil = quietUntil
    }
}

// MARK: - Which break asks

extension EngineSnapshot {
    public func remaining(for kind: BreakKind) -> TimeInterval {
        switch kind {
        case .short: shortRemaining
        case .movement: movementRemaining
        case .long: longRemaining
        }
    }

    /// The break that asks when `kind` comes due: `kind` itself, or a bigger break that asks
    /// close enough to take its place. The engine decides with this and the interface counts
    /// down with it, so a countdown always leads to the prompt it promises.
    public func breakAsking(for kind: BreakKind) -> BreakKind {
        guard settings.isEnabled(kind) else { return kind }
        // A prompt already shown stays until the bigger break is really due.
        let window = kind == waitingBreak ? 0 : settings.mergeWindow(for: kind)
        return BreakKind.allCases
            .filter { $0.priority < kind.priority && settings.isEnabled($0) }
            .map { breakAsking(for: $0) }
            .filter { abs(remaining(for: $0) - remaining(for: kind)) <= window }
            .min { remaining(for: $0) < remaining(for: $1) } ?? kind
    }

    /// The next break to ask, for the menu's summary and the menu bar item.
    public var nextScheduledBreak: BreakKind? {
        BreakKind.allCases
            .filter { settings.isEnabled($0) }
            .map { breakAsking(for: $0) }
            .min { (remaining(for: $0), $0.priority) < (remaining(for: $1), $1.priority) }
    }
}
