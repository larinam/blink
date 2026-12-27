import BlinkCore
import Foundation
import Testing
@testable import Blink

@Suite("Break day card timing")
struct BreakDayNoticeTests {
    /// Advances one second at a time, as the app's timer does.
    private final class Session {
        var notice = BreakDayNotice()
        var time: TimeInterval = 1000
        var idle: TimeInterval = 20

        init() { notice.breakCounted() }

        func tick(_ snapshot: EngineSnapshot = snapshot(), input: Bool = false, canPresent: Bool = true) -> Bool {
            time += 1
            idle = input ? 0 : idle + 1
            return notice.update(snapshot, time: time, idleSeconds: idle, canPresent: canPresent)
        }

        /// Ticks until the card closes, returning how many ticks showed it.
        func ticksShown(limit: Int = 1000, input: Bool = false) -> Int {
            var count = 0
            while count < limit, tick(input: input) { count += 1 }
            return count
        }
    }

    private static func snapshot(
        completed: Int = 1, status: EngineStatus = .running, pending: BreakKind? = nil,
        active: ActiveBreak? = nil, quiet: Bool = false
    ) -> EngineSnapshot {
        EngineSnapshot(settings: AppSettings(), summary: DailySummary(day: .distantPast, shortCompleted: completed),
                       breakDays: 13, status: status, shortRemaining: 1200, longRemaining: 7200,
                       pendingBreak: pending, activeBreak: active, isQuiet: quiet, quietUntil: nil)
    }

    @Test("Nothing shows until a break is counted")
    func idleByDefault() {
        var notice = BreakDayNotice()
        let isShown = notice.update(Self.snapshot(), time: 1, idleSeconds: 0, canPresent: true)
        #expect(!isShown)
    }

    @Test("The card waits for input, then stays long enough to read and never returns")
    func waitsForInput() {
        let session = Session()
        for _ in 0..<60 { #expect(session.tick()) }
        #expect(session.tick(input: true))
        // One key press is enough; the user may then sit still and read.
        #expect(session.ticksShown() == Int(BreakDayNotice.readingTime) - 1)
        for _ in 0..<10 { #expect(!session.tick(input: true)) }
    }

    @Test("Someone who never stopped typing still gets time to read it")
    func inputThroughout() {
        let session = Session()
        #expect(session.ticksShown(input: true) >= Int(BreakDayNotice.readingTime))
        #expect(!session.tick(input: true))
    }

    @Test("Without input or away detection it closes after the longest wait")
    func longestWait() {
        let session = Session()
        #expect(session.ticksShown() == Int(BreakDayNotice.longestWait))
        #expect(!session.tick())
    }

    @Test("It hides while the Mac is unavailable or idle and greets the user on return")
    func returnsAfterAbsence() {
        for away in [(status: EngineStatus.running, canPresent: false), (status: .idle, canPresent: true)] {
            let session = Session()
            #expect(session.tick())
            for _ in 0..<1000 {
                #expect(!session.tick(Self.snapshot(status: away.status), canPresent: away.canPresent))
            }
            // Unlocking is input too, but it comes before the card is visible.
            #expect(session.tick(input: true))
            for _ in 0..<20 { #expect(session.tick()) }
            #expect(session.tick(input: true))
            #expect(session.ticksShown() == Int(BreakDayNotice.readingTime) - 1)
        }
    }

    @Test("A break finished while the Mac is locked is shown on return")
    func finishedWhileLocked() {
        let session = Session()
        for _ in 0..<100 { #expect(!session.tick(canPresent: false)) }
        #expect(session.tick(input: true))
    }

    @Test("Each counted break shows the card again")
    func laterBreaks() {
        let session = Session()
        for completed in 2...4 {
            while session.tick(Self.snapshot(completed: completed - 1), input: true) {}
            #expect(!session.tick(Self.snapshot(completed: completed - 1), input: true))
            session.notice.breakCounted()
            #expect(session.tick(Self.snapshot(completed: completed)))
        }
    }

    @Test("Midnight, quiet mode, a new break or a due reminder ends it for good", arguments: [
        snapshot(completed: 0), snapshot(status: .quiet, quiet: true), snapshot(pending: .long),
        snapshot(status: .onBreak, active: ActiveBreak(kind: .short, remaining: 20)),
    ])
    func endsForGood(interruption: EngineSnapshot) {
        // Also while hidden, so nothing stale appears on return.
        for visibleFirst in [true, false] {
            let session = Session()
            #expect(session.tick(canPresent: visibleFirst) == visibleFirst)
            #expect(!session.tick(interruption, canPresent: visibleFirst))
            for _ in 0..<10 { #expect(!session.tick()) }
        }
    }
}
