import Foundation
import Testing
@testable import BlinkCore

/// The running count of days with at least one completed guided break.
@Suite("Break days")
struct BreakDayTests {
    private static let day: TimeInterval = 86_400

    private func completeBreak(_ kind: BreakKind = .short, in harness: inout Harness) {
        harness.startBreak(kind)
        harness.work(harness.snapshot.settings.duration(for: kind))
        #expect(harness.snapshot.activeBreak == nil)
    }

    @Test("The first completed break of a day counts, and later ones do not count again")
    func countsOncePerDay() {
        var harness = Harness()
        #expect(harness.snapshot.breakDays == 0)

        for kind in [BreakKind.short, .movement, .long, .short] {
            completeBreak(kind, in: &harness)
            #expect(harness.snapshot.breakDays == 1)
        }
        #expect(harness.snapshot.summary.completed >= 3)
    }

    @Test("Any kind of completed break makes a break day", arguments: BreakKind.allCases)
    func everyKindCounts(kind: BreakKind) {
        var settings = AppSettings()
        settings.movementEnabled = true
        var harness = Harness(settings: settings)
        completeBreak(kind, in: &harness)
        #expect(harness.snapshot.summary.completed == 1)
        #expect(harness.snapshot.breakDays == 1)
    }

    @Test("Skipping, snoozing and ending early neither add nor remove a break day")
    func otherActionsLeaveTheCountAlone() {
        var harness = Harness()
        func declineEverything() {
            harness.work(1210)
            #expect(harness.snapshot.pendingBreak == .short)
            harness.snooze()
            harness.work(310)
            harness.skip()
            harness.startBreak(.short)
            harness.work(5)
            harness.endBreakEarly()
        }

        declineEverything()
        #expect(harness.snapshot.summary.skipped == 2)
        #expect(harness.snapshot.breakDays == 0)

        completeBreak(in: &harness)
        declineEverything()
        #expect(harness.snapshot.breakDays == 1)
    }

    @Test("Midnight keeps the count, and the next day's first break adds to it")
    func midnightKeepsTheCount() {
        var harness = Harness(start: Harness.date(year: 2026, month: 9, day: 10, hour: 23, minute: 50))
        completeBreak(in: &harness)
        harness.work(900)
        #expect(harness.snapshot.summary.completed == 0)
        #expect(harness.snapshot.breakDays == 1)

        completeBreak(in: &harness)
        #expect(harness.snapshot.breakDays == 2)
    }

    @Test("Days away and days without a finished break cost nothing")
    func gapsCostNothing() {
        var harness = Harness()
        completeBreak(in: &harness)

        harness.slept(3 * Self.day)
        #expect(harness.snapshot.breakDays == 1)
        harness.work(1210)
        harness.skip()
        harness.slept(Self.day)
        #expect(harness.snapshot.breakDays == 1)

        completeBreak(in: &harness)
        #expect(harness.snapshot.breakDays == 2)
    }

    @Test("A natural absence is not a break day")
    func absenceIsNotABreakDay() {
        var harness = Harness()
        harness.work(600)
        harness.locked(1200, step: 10)
        harness.work(60)
        #expect(harness.snapshot.breakDays == 0)
    }

    @Test("A break that ran out before midnight follows today's counters and adds nothing")
    func completionFoundAfterMidnight() {
        var harness = Harness(
            settings: AppSettings(longDuration: 900), start: Harness.date(year: 2026, month: 9, day: 10, hour: 23)
        )
        harness.startBreak(.long)
        harness.work(60)
        harness.slept(9 * 3600)
        #expect(harness.snapshot.activeBreak == nil)
        #expect(harness.snapshot.breakDays == 0)
    }

    @Test("Each counted break is noticed once, including the first after a busier day")
    func newCompletions() {
        let day = Harness.start, nextDay = day.addingTimeInterval(Self.day)
        let three = DailySummary(day: day, shortCompleted: 2, longCompleted: 1)
        #expect(three.hasNewCompletion(since: DailySummary(day: day, shortCompleted: 2)))
        #expect(!three.hasNewCompletion(since: three))
        #expect(!DailySummary(day: day, shortCompleted: 3, skipped: 1, snoozed: 1).hasNewCompletion(since: three))
        #expect(!DailySummary(day: nextDay).hasNewCompletion(since: three))
        #expect(DailySummary(day: nextDay, shortCompleted: 1).hasNewCompletion(since: three))
    }

    @Test("The count survives relaunches, on the same day and after a gap")
    func survivesRelaunch() throws {
        var harness = Harness()
        completeBreak(in: &harness)

        func relaunch(after gap: TimeInterval) throws {
            let data = try JSONEncoder().encode(harness.engine.state)
            let state = try JSONDecoder().decode(EngineState.self, from: data)
            harness = Harness(resuming: state, at: harness.now.addingTimeInterval(gap))
        }

        try relaunch(after: 60)
        completeBreak(in: &harness)
        #expect(harness.snapshot.breakDays == 1)

        try relaunch(after: 5 * Self.day)
        #expect(harness.snapshot.breakDays == 1)
        completeBreak(in: &harness)
        #expect(harness.snapshot.breakDays == 2)
    }

    @Test("Changing settings leaves the count alone")
    func settingsLeaveTheCountAlone() throws {
        var harness = Harness()
        completeBreak(in: &harness)
        try harness.updateSettings(.fast())
        #expect(harness.snapshot.breakDays == 1)
    }

    // MARK: - Saved state

    /// Removes the key that builds before the break day count never wrote.
    private func legacyState(_ state: EngineState) throws -> EngineState {
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        #expect(object.removeValue(forKey: "breakDays") != nil)
        return try JSONDecoder().decode(EngineState.self, from: JSONSerialization.data(withJSONObject: object))
    }

    @Test("Older state with no completed break starts at zero and keeps its progress")
    func legacyStateStartsAtZero() throws {
        var harness = Harness()
        harness.work(500)
        var upgraded = Harness(resuming: try legacyState(harness.engine.state), at: harness.now)
        #expect(upgraded.snapshot.breakDays == 0)
        #expect(upgraded.snapshot.shortRemaining == 700)

        completeBreak(in: &upgraded)
        #expect(upgraded.snapshot.breakDays == 1)
    }

    @Test("Older state that already has a completed break starts at one", arguments: [60, 86_400] as [TimeInterval])
    func legacyStateKeepsItsDay(gap: TimeInterval) throws {
        var harness = Harness()
        completeBreak(in: &harness)
        var upgraded = Harness(resuming: try legacyState(harness.engine.state), at: harness.now.addingTimeInterval(gap))
        #expect(upgraded.snapshot.breakDays == 1)

        completeBreak(in: &upgraded)
        #expect(upgraded.snapshot.breakDays == (gap < 3600 ? 1 : 2))
    }

    @Test("A negative count is repaired")
    func negativeCountIsRepaired() {
        var state = EngineState(now: Harness.start, calendar: Harness.calendar)
        state.breakDays = -4
        #expect(Harness(resuming: state, at: Harness.start).snapshot.breakDays == 0)
    }
}
