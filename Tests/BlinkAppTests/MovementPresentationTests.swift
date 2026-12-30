import AppKit
import BlinkCore
import Testing
@testable import Blink

@Suite("Movement presentation")
struct MovementPresentationTests {
    @Test("Next-break summary respects disabled schedules and tie priority")
    func nextBreakSelection() {
        var settings = AppSettings()
        settings.movementEnabled = true
        #expect(snapshot(settings, short: 60, movement: 60, long: 60).nextScheduledBreak == .long)
        #expect(snapshot(settings, short: 600, movement: 600, long: 1200).nextScheduledBreak == .movement)
        #expect(snapshot(settings, short: 300, movement: 700, long: 1200).nextScheduledBreak == .short)
        settings.movementEnabled = false
        #expect(snapshot(settings, short: 600, movement: 0, long: 1200).nextScheduledBreak == .short)
        settings.shortEnabled = false
        settings.longEnabled = false
        #expect(snapshot(settings, short: 0, movement: 0, long: 0).nextScheduledBreak == nil)
    }

    @Test("A break that gives way counts down to the bigger one that will ask")
    func closeBreaksShareACountdown() {
        var settings = AppSettings()
        settings.movementEnabled = true
        let close = snapshot(settings, short: 60, movement: 360, long: 3600)
        #expect(close.nextScheduledBreak == .movement)
        #expect(close.breakAsking(for: .short) == .movement)
        #expect(close.breakAsking(for: .long) == .long)

        let apart = snapshot(settings, short: 60, movement: 361, long: 3600)
        #expect(apart.nextScheduledBreak == .short)
        #expect(apart.breakAsking(for: .short) == .short)

        // Never more than five minutes, however long the smaller break's interval.
        #expect(snapshot(settings, short: 1200, movement: 600, long: 900).breakAsking(for: .movement) == .long)
        #expect(snapshot(settings, short: 1200, movement: 600, long: 901).breakAsking(for: .movement) == .movement)
        // Of two bigger breaks, the first to ask.
        #expect(snapshot(settings, short: 600, movement: 400, long: 750).breakAsking(for: .short) == .movement)
    }

    @Test("Every break kind has an available native symbol")
    @MainActor
    func symbolsExist() {
        for kind in BreakKind.allCases {
            #expect(NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil) != nil)
        }
    }

    private func snapshot(_ settings: AppSettings, short: Double, movement: Double, long: Double) -> EngineSnapshot {
        EngineSnapshot(settings: settings, summary: DailySummary(), status: .running,
                       shortRemaining: short, longRemaining: long, movementRemaining: movement,
                       pendingBreak: nil, activeBreak: nil, isQuiet: false, quietUntil: nil)
    }
}
