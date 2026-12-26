import BlinkCore
import Foundation
import Testing
@testable import Blink

@Suite("Break days in the menu")
struct BreakDaysTextTests {
    private func text(breakDays: Int, short: Int = 0, movement: Int = 0, long: Int = 0, skipped: Int = 0) -> String {
        EngineSnapshot(
            settings: AppSettings(),
            summary: DailySummary(day: Date(timeIntervalSince1970: 1_800_000_000), shortCompleted: short,
                                  longCompleted: long, skipped: skipped, movementCompleted: movement),
            breakDays: breakDays, status: .running, shortRemaining: 1200, longRemaining: 7200,
            pendingBreak: nil, activeBreak: nil, isQuiet: false, quietUntil: nil
        ).breakDaysText
    }

    @Test("The line stays neutral until there is a break day")
    func beforeAnyBreakDay() {
        #expect(text(breakDays: 0) == "A little space between screens.")
        #expect(text(breakDays: 0, skipped: 4) == "A little space between screens.")
    }

    @Test("Before today's first break it shows the total, whatever was skipped")
    func beforeTodaysFirstBreak() {
        #expect(text(breakDays: 1) == "1 break day so far")
        #expect(text(breakDays: 12) == "12 break days so far")
        #expect(text(breakDays: 12, skipped: 4) == "12 break days so far")
    }

    @Test("After a break it shows the day and every kind of break finished today")
    func afterTodaysFirstBreak() {
        #expect(text(breakDays: 1, short: 1) == "Break day 1 · 1 break today")
        #expect(text(breakDays: 13, short: 1, movement: 1, long: 1) == "Break day 13 · 3 breaks today")
    }
}
