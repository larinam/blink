import Foundation

/// The scheduling engine.
///
/// The engine accepts a movement picker, never reads a clock, never starts a
/// timer and never touches disk. Every instant and duration is supplied by the adapter,
/// which makes the whole of the requirements' scheduling behaviour reproducible in tests.
///
/// Two clocks are in play and they are not interchangeable:
///
/// - `elapsed` is monotonic and includes system sleep. Durations — break countdowns, the
///   resume grace, absence lengths — use it, so an NTP step or a daylight-saving change
///   cannot disturb them.
/// - `now` is wall clock. Only the local day and the quiet-mode expiry use it, because
///   both are things the user reads off a calendar or the menu bar.
///
/// Counted screen time is a third notion, layered on `elapsed`: the app running, the Mac
/// unlocked and awake, and the user neither on a break nor idle.
public struct ReminderEngine: Sendable {
    public private(set) var state: EngineState
    private let calendar: Calendar
    private let pickMovement: @Sendable () -> MovementActivity

    /// Restores saved progress. Time while the app was closed is neither counted screen
    /// time nor credited rest: nothing accrues for the gap, and a break that was running
    /// at quit resumes with exactly the remaining duration it had, its countdown starting
    /// again only now that the process is running.
    public init(
        state: EngineState = EngineState(), now: Date = Date(), calendar: Calendar = .current,
        pickMovement: @escaping @Sendable () -> MovementActivity = { MovementActivity.allCases.randomElement() ?? .squats }
    ) {
        self.pickMovement = pickMovement
        self.state = state
        self.calendar = calendar
        // Decoded state is not trusted to be meaningful, only to be well-formed.
        self.state.normalize(now: now, calendar: calendar)
        prepareMovement()
        self.state.absence = nil
        self.state.countedSinceLastInput = 0
        // Launch is a resume: give an already-overdue prompt the same settling time as one
        // surfacing after quiet mode, rather than flashing it during startup.
        self.state.graceRemaining = SchedulingConstants.resumeGrace
        rollOverDayIfNeeded(now: now)
        expireQuietIfNeeded(now: now)
    }

    // MARK: - Reading

    public var snapshot: EngineSnapshot {
        EngineSnapshot(
            settings: state.settings,
            randomMovement: state.randomMovement,
            summary: state.summary,
            breakDays: state.breakDays,
            status: status,
            shortRemaining: state.short.remaining,
            longRemaining: state.long.remaining,
            movementRemaining: state.movement.remaining,
            pendingBreak: canPresent ? state.dueBreak : nil,
            waitingBreak: state.quietActive ? nil : state.dueBreak,
            activeBreak: state.activeBreak,
            isQuiet: state.quietActive,
            quietUntil: state.quietUntil
        )
    }

    private var status: EngineStatus {
        if !state.settings.onboardingComplete { return .onboarding }
        if state.activeBreak != nil { return .onBreak }
        if state.quietActive { return .quiet }
        if state.absence != nil { return .idle }
        return .running
    }

    /// Whether a reminder may be shown at all. Quiet mode and absences hide reminders
    /// without stopping the schedules underneath them.
    private var canPresent: Bool {
        state.settings.onboardingComplete
            && !state.quietActive
            && state.graceRemaining <= 0
            && state.activeBreak == nil
            && state.absence == nil
    }

    // MARK: - Ticking

    /// Advances the engine. Safe to call at any rate: because `elapsed` is monotonic, a
    /// coalesced or delayed timer changes the resolution of the countdowns but not their
    /// correctness.
    ///
    /// - Parameters:
    ///   - now: wall clock, for the local day and quiet expiry.
    ///   - elapsed: monotonic seconds since the previous tick, including any sleep.
    ///   - unavailableElapsed: the portion of `elapsed` observed locked, asleep, with the
    ///     display off, or with the session switched away. Clamped to `0...elapsed`.
    ///   - idleSeconds: seconds since the last keyboard or pointer input.
    ///   - isUnavailable: availability at `now`, which tells the engine whether an
    ///     absence is still open.
    @discardableResult
    public mutating func tick(
        now: Date,
        elapsed: TimeInterval,
        unavailableElapsed: TimeInterval,
        idleSeconds: TimeInterval,
        isUnavailable: Bool
    ) -> [EngineEffect] {
        var elapsed = sanitized(elapsed)
        var unavailable = min(sanitized(unavailableElapsed), elapsed)
        let idleSeconds = sanitized(idleSeconds)

        // Decay first: a delayed tick that also expires the quiet period would otherwise
        // grant ten seconds of grace and subtract the whole interval from it in one go.
        state.graceRemaining = max(0, state.graceRemaining - elapsed)
        rollOverDayIfNeeded(now: now)
        expireQuietIfNeeded(now: now)

        guard state.settings.onboardingComplete else { return [] }

        var effects: [EngineEffect] = []

        // A running break consumes the front of the window. Its countdown uses raw
        // `elapsed`, so a break the user walked away from still finishes while the Mac
        // sleeps, and no counted screen time accrues meanwhile — which is what pauses the
        // long schedule during a short break.
        if let active = state.activeBreak {
            state.absence = nil
            guard active.remaining <= elapsed else {
                state.activeBreak = ActiveBreak(kind: active.kind, remaining: active.remaining - elapsed)
                return []
            }
            effects += completeBreak(
                active,
                now: now,
                elapsed: elapsed,
                unavailableElapsed: unavailable,
                isUnavailable: isUnavailable
            )
            // Whatever is left of the window is ordinary time and is evaluated below, so a
            // single coarse tick behaves exactly like the many fine ticks it stands in for.
            unavailable -= min(unavailable, active.remaining)
            elapsed -= active.remaining
        }

        let idleDetected = state.settings.idleDetectionEnabled && idleSeconds >= SchedulingConstants.idleThreshold
        let stillAbsent = isUnavailable || idleDetected
        // `unavailable > 0` matters on its own: the adapter reports a whole sleep span on
        // the wake tick, by which time the Mac is available again. Without this the
        // absence would go unnoticed and its scheduling credit lost.
        if stillAbsent || unavailable > 0 {
            continueAbsence(unavailable: unavailable, elapsed: elapsed, idleDetected: idleDetected, stillAbsent: stillAbsent)
        }
        guard !stillAbsent else { return effects }
        endAbsenceIfNeeded()

        accrue(max(0, elapsed - unavailable), idleSeconds: idleSeconds)
        evaluateDueBreak()
        if let cue = evaluateBlinkCue() { effects.append(cue) }
        return effects
    }

    // MARK: - Commands

    /// Starts a break, whether from the prompt or the menu's Start controls. The countdown
    /// begins here and nowhere else: a prompt never starts itself.
    public mutating func startBreak(_ kind: BreakKind, now: Date) {
        rollOverDayIfNeeded(now: now)
        guard state.settings.onboardingComplete, state.activeBreak == nil else { return }
        state.dueBreak = nil
        state.absence = nil
        state.activeBreak = ActiveBreak(kind: kind, remaining: state.settings.duration(for: kind))
        prepareMovement()
    }

    /// Defers the pending occurrence by five minutes of counted screen time — not wall
    /// time, so a snoozed prompt does not resurface while the user is away from the desk.
    public mutating func snooze(now: Date) {
        rollOverDayIfNeeded(now: now)
        guard let due = state.dueBreak else { return }
        state.summary.snoozed += 1
        // Five counted minutes from *now*, not from when the prompt first appeared —
        // otherwise snoozing a prompt that sat unanswered leaves it instantly overdue.
        reschedule(due, after: SchedulingConstants.snoozeCredit)
        state.dueBreak = nil
        holdOtherBreaks(after: due)
        // A bigger break may be about to take the snoozed one's place. It then asks at the
        // time Snooze promised, rather than some minutes after it.
        let asking = snapshot.breakAsking(for: due)
        if asking != due { reschedule(asking, after: SchedulingConstants.snoozeCredit) }
    }

    /// Dismisses the pending occurrence and schedules its next normal interval. No rest is
    /// recorded, and other breaks keep their progress apart from the quiet minutes that
    /// follow every answer.
    public mutating func skip(now: Date) {
        rollOverDayIfNeeded(now: now)
        guard let due = state.dueBreak else { return }
        state.summary.skipped += 1
        restartSchedule(for: due)
        holdOtherBreaks(after: due)
    }

    /// Ends a running break before its timer finishes. Counted as skipped: the timer did
    /// not complete, so no rest is credited.
    public mutating func endBreakEarly(now: Date) {
        rollOverDayIfNeeded(now: now)
        guard let active = state.activeBreak else { return }
        state.activeBreak = nil
        state.summary.skipped += 1
        restartSchedule(for: active.kind)
        holdOtherBreaks(after: active.kind)
        clearPostBreakAccrual()
    }

    /// Enters quiet mode until `until`, or indefinitely when it is nil. Eligible screen
    /// time keeps accumulating; only presentation stops.
    public mutating func setQuiet(until: Date?, now: Date) {
        rollOverDayIfNeeded(now: now)
        // Never leave a break running invisibly behind a quiet period.
        if state.activeBreak != nil { endBreakEarly(now: now) }
        state.quietActive = true
        state.quietUntil = until
    }

    public mutating func resume(now: Date) {
        rollOverDayIfNeeded(now: now)
        guard state.quietActive else { return }
        state.quietActive = false
        state.quietUntil = nil
        state.graceRemaining = SchedulingConstants.resumeGrace
    }

    /// Applies validated settings, restarting only the schedules whose timing or
    /// enablement changed. Onboarding completion is carried forward regardless of the
    /// incoming value, so "Restore recommended defaults" cannot send the user back
    /// through onboarding.
    public mutating func updateSettings(_ settings: AppSettings, now: Date) throws {
        rollOverDayIfNeeded(now: now)
        var incoming = try settings.validated()
        incoming.onboardingComplete = state.settings.onboardingComplete

        let previous = state.settings
        state.settings = incoming
        if incoming.scheduleChanged(.short, from: previous) { restartSchedule(for: .short) }
        if incoming.scheduleChanged(.long, from: previous) { restartSchedule(for: .long) }
        if incoming.scheduleChanged(.movement, from: previous) { restartSchedule(for: .movement) }
        prepareMovement()
        if incoming.blinkScheduleChanged(from: previous) { state.blink.restart(interval: incoming.blinkInterval) }
    }

    /// Finishes onboarding and starts every schedule fresh. Scheduling does nothing before
    /// this is called.
    public mutating func completeOnboarding(now: Date) {
        state.settings.onboardingComplete = true
        state.short.restart(interval: state.settings.shortInterval)
        state.long.restart(interval: state.settings.longInterval)
        restartSchedule(for: .movement)
        state.blink.restart(interval: state.settings.blinkInterval)
        state.dueBreak = nil
        state.activeBreak = nil
        state.absence = nil
        state.countedSinceLastInput = 0
        state.graceRemaining = 0
        rollOverDayIfNeeded(now: now)
    }

    // MARK: - Breaks

    private mutating func prepareMovement() {
        guard state.settings.randomizeMovement else {
            state.randomMovement = nil
            return
        }
        if state.randomMovement == nil, state.dueBreak == .movement || state.activeBreak?.kind == .movement {
            state.randomMovement = pickMovement()
        }
    }

    /// Retires a break whose timer ran out inside this tick's window.
    private mutating func completeBreak(
        _ active: ActiveBreak,
        now: Date,
        elapsed: TimeInterval,
        unavailableElapsed: TimeInterval,
        isUnavailable: Bool
    ) -> [EngineEffect] {
        // The timer ran out `active.remaining` seconds into this window, which for a wake
        // tick is an hour ago rather than now. Both the chime and the day the completion
        // belongs to depend on that instant, not on the instant the tick arrived.
        let completedAt = now.addingTimeInterval(active.remaining - elapsed)
        // Unavailable time sits at the front of the window, so the timer was audible only
        // if it outlasted that. The `isUnavailable` term adds nothing for a window that is
        // wholly unavailable, and is kept only because erring towards silence is far better
        // than chiming into a sleeping Mac.
        let completedWhileAvailable = !isUnavailable && active.remaining > unavailableElapsed

        state.activeBreak = nil
        // Today's counters only. A break that ran out before midnight belongs to a day
        // whose summary has already been discarded.
        if state.summary.covers(completedAt, calendar: calendar) {
            if state.summary.completed == 0 { state.breakDays += 1 }
            state.summary.recordCompletion(of: active.kind)
        }
        creditBreak(active.kind)
        clearPostBreakAccrual()

        // No chime into a sleeping or locked Mac, and never replayed on wake.
        return completedWhileAvailable ? [.breakCompleted(active.kind)] : []
    }

    /// Resets the schedules that a finished break, or leaving the Mac for as long, covers.
    private mutating func creditBreak(_ kind: BreakKind) {
        switch kind {
        case .short:
            restartSchedule(for: .short)
        case .long:
            // A long break resets every break schedule.
            restartSchedule(for: .short)
            restartSchedule(for: .long)
            restartSchedule(for: .movement)
        case .movement:
            // Movement also rests the eyes and leaves long-break progress intact.
            restartSchedule(for: .short)
            restartSchedule(for: .movement)
        }
        holdOtherBreaks(after: kind)
    }

    /// Gives the user a few quiet minutes after answering a prompt or ending a break. Never
    /// holds a break past the answered one's own return, where the two would simply meet
    /// again, nor past its own normal interval.
    private mutating func holdOtherBreaks(after kind: BreakKind) {
        // A switched-off break started by hand has no return to meet.
        let nextReturn = state.settings.isEnabled(kind) ? state.schedule(for: kind).remaining : .infinity
        let quiet = min(SchedulingConstants.quietAfterAnswer, nextReturn)
        for other in BreakKind.allCases where other != kind && state.settings.isEnabled(other) {
            let hold = min(quiet, state.settings.interval(for: other))
            if state.schedule(for: other).remaining < hold { reschedule(other, after: hold) }
        }
    }

    /// Break time is not counted screen time, so nothing accrued during it may later be
    /// rolled back by idle detection — which is what stops a finished long break from
    /// immediately rewinding the schedule it just reset.
    private mutating func clearPostBreakAccrual() {
        state.dueBreak = nil
        state.countedSinceLastInput = 0
        state.blink.restart(interval: state.settings.blinkInterval)
    }

    /// Makes `kind` due after `delay` more counted seconds, keeping its accrued time for the
    /// idle rollback.
    private mutating func reschedule(_ kind: BreakKind, after delay: TimeInterval) {
        switch kind {
        case .short: state.short.target = state.short.accrued + delay
        case .long: state.long.target = state.long.accrued + delay
        case .movement: state.movement.target = state.movement.accrued + delay
        }
    }

    private mutating func restartSchedule(for kind: BreakKind) {
        switch kind {
        case .short: state.short.restart(interval: state.settings.shortInterval)
        case .long: state.long.restart(interval: state.settings.longInterval)
        case .movement:
            state.movement.restart(interval: state.settings.movementInterval)
            if state.activeBreak?.kind != .movement { state.randomMovement = nil }
        }
        if state.dueBreak == kind { state.dueBreak = nil }
    }

    // MARK: - Absences

    private mutating func continueAbsence(
        unavailable: TimeInterval,
        elapsed: TimeInterval,
        idleDetected: Bool,
        stillAbsent: Bool
    ) {
        var absence = state.absence ?? Absence()
        // Noted before the resets and the rollback below can clear it.
        if unavailable > 0, absence.unavailableSeconds == 0 { absence.waitingBreak = state.dueBreak }
        absence.unavailableSeconds += unavailable
        // A tick the absence outlives belongs to it whole; one it ends inside contributes
        // only its unavailable part, the rest being screen time about to be counted.
        absence.totalSeconds += stillAbsent ? elapsed : unavailable

        if idleDetected && !absence.idleDetected {
            absence.idleDetected = true
            // The absence began at the last input, so the time already counted since then
            // has to come back off — but only as much as was actually counted. After a
            // sleep span the engine credited nothing, and removes nothing.
            let rollback = min(SchedulingConstants.idleThreshold, state.countedSinceLastInput)
            state.short.rollBack(rollback)
            state.long.rollBack(rollback)
            state.movement.rollBack(rollback)
            state.blink.rollBack(rollback)
            absence.totalSeconds += rollback
            state.countedSinceLastInput = 0
            // A break that came due only because of those minutes is not owed after all.
            if let due = state.dueBreak, !state.schedule(for: due).isDue { state.dueBreak = nil }
        }

        if !absence.didResetShort
            && (absence.unavailableSeconds >= SchedulingConstants.unavailableShortReset || absence.idleDetected) {
            absence.didResetShort = true
            restartSchedule(for: .short)
        }
        // An idle detection already means five minutes without input.
        if !absence.didResetMovement
            && (absence.totalSeconds >= SchedulingConstants.movementReset || absence.idleDetected) {
            absence.didResetMovement = true
            restartSchedule(for: .movement)
        }
        // Being locked or asleep is certain time away, so it covers a long break sooner than
        // missing input does.
        let lockCoversLong = absence.unavailableSeconds >= max(SchedulingConstants.movementReset, state.settings.longDuration)
        if !absence.didResetBoth && (lockCoversLong || absence.totalSeconds >= SchedulingConstants.bothReset) {
            absence.didResetBoth = true
            restartSchedule(for: .short)
            restartSchedule(for: .long)
            restartSchedule(for: .movement)
        }
        // Leaving for as long as a waiting prompt asks for is taking that break.
        if let waiting = absence.waitingBreak,
           absence.unavailableSeconds >= max(SchedulingConstants.promptAnsweredByLeaving, state.settings.duration(for: waiting)) {
            absence.waitingBreak = nil
            creditBreak(waiting)
            // As after a finished break: idle detected later in this absence must not roll
            // back time from before it, which would stretch the quiet minutes.
            state.countedSinceLastInput = 0
        }

        state.absence = absence
    }

    private mutating func endAbsenceIfNeeded() {
        guard state.absence != nil else { return }
        state.absence = nil
        state.countedSinceLastInput = 0
        // The user has just come back from a rest; the next cue is a full interval away.
        state.blink.restart(interval: state.settings.blinkInterval)
        state.graceRemaining = SchedulingConstants.resumeGrace
    }

    // MARK: - Accrual and due evaluation

    private mutating func accrue(_ countable: TimeInterval, idleSeconds: TimeInterval) {
        if state.settings.shortEnabled { state.short.accrued += countable }
        if state.settings.longEnabled { state.long.accrued += countable }
        if state.settings.movementEnabled { state.movement.accrued += countable }
        if state.settings.blinkEnabled { state.blink.accrued += countable }
        // Can never exceed the time since the last input, which is what keeps the idle
        // rollback honest across sleep and lock.
        state.countedSinceLastInput = min(state.countedSinceLastInput + countable, idleSeconds)
    }

    /// Presents one break at a time. When two fall close together the smaller gives way: it is
    /// consumed and given a fresh interval, with no completion and no skip recorded — the
    /// user was never offered it, and the bigger break gives at least the same rest.
    private mutating func evaluateDueBreak() {
        func isDue(_ kind: BreakKind) -> Bool { state.settings.isEnabled(kind) && state.schedule(for: kind).isDue }
        guard BreakKind.allCases.contains(where: isDue) else { return }

        let current = snapshot
        for kind in BreakKind.allCases {
            let asking = current.breakAsking(for: kind)
            if asking != kind, min(current.remaining(for: kind), current.remaining(for: asking)) <= 0 {
                restartSchedule(for: kind)
            }
        }
        state.dueBreak = BreakKind.allCases.filter(isDue).min { $0.priority < $1.priority }
        prepareMovement()
    }

    private mutating func evaluateBlinkCue() -> EngineEffect? {
        guard state.settings.blinkEnabled, state.blink.isDue else { return nil }
        // Reset before deciding whether to show it: a cue that lands during a prompt or a
        // quiet period is discarded, never queued for later.
        state.blink.restart(interval: state.settings.blinkInterval)
        guard canPresent, state.dueBreak == nil else { return nil }
        return .blink
    }

    // MARK: - Wall-clock bookkeeping

    private mutating func rollOverDayIfNeeded(now: Date) {
        guard !state.summary.covers(now, calendar: calendar) else { return }
        // Counters only. Schedule progress deliberately survives midnight.
        state.summary = DailySummary(now: now, calendar: calendar)
    }

    private mutating func expireQuietIfNeeded(now: Date) {
        guard state.quietActive, let until = state.quietUntil, now >= until else { return }
        state.quietActive = false
        state.quietUntil = nil
        state.graceRemaining = SchedulingConstants.resumeGrace
    }

    private func sanitized(_ value: TimeInterval) -> TimeInterval {
        value.isFinite ? max(0, value) : 0
    }
}
