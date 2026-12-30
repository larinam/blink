import Foundation
import Testing
@testable import BlinkCore

/// Breaks that fall close together: one prompt instead of two, quiet minutes after every
/// answer, and time away that counts for the breaks it covers.
@Suite("Close breaks")
struct CloseBreaksTests {
    private func moving(_ change: (inout AppSettings) -> Void = { _ in }) -> AppSettings {
        var settings = AppSettings()
        settings.movementEnabled = true
        change(&settings)
        return settings
    }

    /// Works for `duration`, finishing every eye break that asks and nothing else.
    private func rest(_ harness: inout Harness, for duration: TimeInterval) {
        for _ in 0..<Int(duration) {
            harness.work(1)
            guard harness.snapshot.pendingBreak == .short else { continue }
            harness.startBreak(.short)
            harness.work(20)
        }
    }

    // MARK: - One prompt

    @Test("An eye break due just before movement gives way to it, recording nothing")
    func eyeGivesWayToMovement() {
        var harness = Harness(settings: moving())
        rest(&harness, for: 2100)
        // Resets the eye schedule alone, so eye falls due at 55 minutes and movement at 60.
        harness.locked(30)
        harness.work(1200)
        #expect(harness.snapshot.pendingBreak == nil)
        #expect(harness.snapshot.shortRemaining == 1200)

        harness.work(299)
        #expect(harness.snapshot.pendingBreak == nil)
        harness.work(1)
        #expect(harness.snapshot.pendingBreak == .movement)
        #expect(harness.snapshot.summary.shortCompleted == 1)
        #expect(harness.snapshot.summary.skipped == 0)
    }

    @Test("An eye break still asks when the bigger break is more than five minutes away")
    func eyeAsksWhenMovementIsFar() {
        var harness = Harness(settings: moving { $0.movementInterval = 1501 })
        harness.work(1200)
        #expect(harness.snapshot.pendingBreak == .short)
    }

    @Test("A bigger break also covers a smaller one due just after it")
    func biggerBreakCoversTheNextFewMinutes() {
        var harness = Harness(settings: moving { $0.shortInterval = 1500; $0.movementInterval = 1200 })
        harness.work(1200)
        #expect(harness.snapshot.pendingBreak == .movement)
        #expect(harness.snapshot.shortRemaining == 1500)
    }

    @Test("A break gives way only to one that will really ask within five minutes")
    func delaysDoNotChain() {
        // Movement at 24 minutes gives way to long at 28, which is too far from eye at 20.
        var harness = Harness(settings: moving { $0.movementInterval = 1440; $0.longInterval = 1680 })
        #expect(harness.snapshot.nextScheduledBreak == .short)
        harness.work(1200)
        #expect(harness.snapshot.pendingBreak == .short)
        harness.skip()

        harness.work(479)
        #expect(harness.snapshot.pendingBreak == nil)
        harness.work(1)
        #expect(harness.snapshot.pendingBreak == .long)
    }

    @Test("A prompt already on screen stays until the bigger break is due")
    func visiblePromptStays() {
        var harness = Harness(settings: moving { $0.movementInterval = 1600 })
        harness.work(1200)
        #expect(harness.snapshot.pendingBreak == .short)

        harness.work(399)
        #expect(harness.snapshot.pendingBreak == .short)
        harness.work(1)
        #expect(harness.snapshot.pendingBreak == .movement)
    }

    @Test("A brief lock or a relaunch does not remove a prompt that a bigger break is close to")
    func visiblePromptSurvivesABriefLock() {
        var harness = Harness(settings: moving { $0.movementInterval = 1600 })
        harness.work(1340)
        #expect(harness.snapshot.pendingBreak == .short)

        var relaunched = Harness(resuming: harness.engine.state, at: harness.now)
        relaunched.work(10)
        #expect(relaunched.snapshot.pendingBreak == .short)

        harness.locked(5)
        harness.work(1)
        // Still settling, and the menu already names the prompt that is about to return.
        #expect(harness.snapshot.pendingBreak == nil)
        #expect(harness.snapshot.nextScheduledBreak == .short)
        harness.work(10)
        #expect(harness.snapshot.pendingBreak == .short)
        harness.work(249)
        #expect(harness.snapshot.pendingBreak == .movement)
    }

    @Test("A prompt hidden by quiet mode gives way like one that never appeared")
    func hiddenPromptGivesWay() {
        var harness = Harness(settings: moving { $0.movementInterval = 1600 })
        harness.setQuiet(minutes: nil)
        harness.work(1400)
        harness.resume()
        harness.work(199)
        #expect(harness.snapshot.pendingBreak == nil)
        harness.work(1)
        #expect(harness.snapshot.pendingBreak == .movement)
    }

    @Test("A disabled bigger break never takes a smaller one's place")
    func disabledBreakDoesNotCover() {
        var harness = Harness(settings: moving { $0.movementEnabled = false; $0.movementInterval = 1300 })
        harness.work(1200)
        #expect(harness.snapshot.pendingBreak == .short)
    }

    @Test("The window shrinks for short intervals")
    func windowScalesDown() {
        // Every four minutes: a quarter is one minute, so a movement break 61 s later is too far.
        var harness = Harness(settings: moving { $0.shortInterval = 240; $0.movementInterval = 301 })
        harness.work(240)
        #expect(harness.snapshot.pendingBreak == .short)

        harness = Harness(settings: moving { $0.shortInterval = 240; $0.movementInterval = 300 })
        harness.work(240)
        #expect(harness.snapshot.pendingBreak == nil)
        harness.work(60)
        #expect(harness.snapshot.pendingBreak == .movement)
    }

    @Test("Breaks set exactly one window apart keep the same next break on every tick", arguments: [(1200, 1500), (1500, 1800), (600, 750)])
    func roundingDoesNotFlipTheNextBreak(short: TimeInterval, movement: TimeInterval) {
        var harness = Harness(settings: moving { $0.shortInterval = short; $0.movementInterval = movement })
        var changes = 0
        // Real timers never tick on whole seconds.
        while harness.snapshot.pendingBreak == nil {
            if harness.snapshot.nextScheduledBreak != .movement { changes += 1 }
            harness.tick(step: 1.0037)
        }
        #expect(changes == 0)
        #expect(harness.snapshot.pendingBreak == .movement)
    }

    // MARK: - Quiet minutes after an answer

    @Test("Skipping a long break is not followed by the movement break it nearly met")
    func skippedLongIsFollowedByQuiet() {
        var harness = Harness(settings: moving { $0.movementInterval = 7215 })
        rest(&harness, for: 7200)
        #expect(harness.snapshot.pendingBreak == .long)
        harness.skip()
        #expect(harness.snapshot.summary.skipped == 1)

        harness.work(1199)
        #expect(harness.snapshot.pendingBreak == nil)
        harness.work(1)
        #expect(harness.snapshot.pendingBreak == .short)
    }

    @Test("A snoozed movement break returns after five minutes with nothing in between")
    func snoozeIsNotInterrupted() {
        var harness = Harness(settings: moving { $0.movementInterval = 800 })
        harness.work(850)
        #expect(harness.snapshot.pendingBreak == .movement)
        harness.snooze()

        // Eye was 350 s away and would have asked right after the snoozed prompt.
        harness.work(299)
        #expect(harness.snapshot.pendingBreak == nil)
        harness.work(1)
        #expect(harness.snapshot.pendingBreak == .movement)
        #expect(harness.snapshot.shortRemaining == 1200)
    }

    @Test("Snooze keeps its five minutes when a bigger break takes the snoozed one's place")
    func snoozeBringsTheBiggerBreakForward() {
        var harness = Harness(settings: moving { $0.movementInterval = 1700 })
        harness.work(1200)
        #expect(harness.snapshot.pendingBreak == .short)
        harness.snooze()
        #expect(harness.snapshot.nextScheduledBreak == .movement)
        #expect(harness.snapshot.movementRemaining == 300)

        harness.work(299)
        #expect(harness.snapshot.pendingBreak == nil)
        harness.work(1)
        #expect(harness.snapshot.pendingBreak == .movement)
        #expect(harness.snapshot.shortRemaining == 1200)
    }

    @Test("Snooze also brings the long break forward when movement is close too")
    func snoozeBringsTheLongBreakForward() {
        var harness = Harness(settings: moving { $0.movementInterval = 1570; $0.longInterval = 1900 })
        harness.work(1500)
        #expect(harness.snapshot.pendingBreak == .short)
        harness.snooze()
        #expect(harness.snapshot.nextScheduledBreak == .long)
        #expect(harness.snapshot.longRemaining == 300)
        harness.work(300)
        #expect(harness.snapshot.pendingBreak == .long)
    }

    @Test("Snooze leaves a bigger break alone when it is not close to the snoozed one's return")
    func snoozeLeavesDistantBreaksAlone() {
        var harness = Harness(settings: moving { $0.movementInterval = 1801 })
        harness.work(1200)
        harness.snooze()
        #expect(harness.snapshot.movementRemaining == 601)
        harness.work(300)
        #expect(harness.snapshot.pendingBreak == .short)
    }

    @Test("Finishing or ending any break holds the others for five minutes", arguments: [true, false])
    func answeredBreakHoldsOthers(finished: Bool) {
        var harness = Harness(settings: moving { $0.movementInterval = 1000 })
        harness.work(900)
        harness.startBreak(.short)
        harness.work(finished ? 20 : 10)
        if !finished { harness.endBreakEarly() }

        #expect(harness.snapshot.movementRemaining == 300)
        #expect(harness.snapshot.shortRemaining == 1200)
        #expect(harness.snapshot.longRemaining == 7200 - 900)
        harness.work(299)
        #expect(harness.snapshot.pendingBreak == nil)
        harness.work(1)
        #expect(harness.snapshot.pendingBreak == .movement)
    }

    @Test("A long break waiting behind a break started by hand returns after the quiet minutes")
    func waitingLongBreakReturns() {
        var harness = Harness(settings: moving())
        rest(&harness, for: 7200)
        #expect(harness.snapshot.pendingBreak == .long)
        harness.startBreak(.short)
        harness.work(20)

        #expect(harness.snapshot.pendingBreak == nil)
        harness.work(299)
        #expect(harness.snapshot.pendingBreak == nil)
        harness.work(1)
        #expect(harness.snapshot.pendingBreak == .long)
    }

    @Test("The quiet minutes never stretch a break past its own interval")
    func holdRespectsShortIntervals() {
        var harness = Harness(settings: moving { $0.shortInterval = 120 })
        harness.startBreak(.movement)
        harness.work(60)
        #expect(harness.snapshot.shortRemaining == 120)
    }

    @Test("A switched-off break started by hand gives the full quiet minutes")
    func switchedOffBreakStillGivesQuiet() {
        var harness = Harness(settings: moving { $0.shortEnabled = false; $0.shortInterval = 60; $0.movementInterval = 1000 })
        harness.work(990)
        harness.startBreak(.short)
        harness.work(20)
        #expect(harness.snapshot.movementRemaining == 300)
    }

    // MARK: - Time away

    @Test("Five minutes locked or asleep covers every break; five idle minutes do not")
    func lockCoversLongBreak() {
        var locked = Harness(settings: moving())
        locked.work(1000)
        locked.locked(299)
        #expect(locked.snapshot.longRemaining == 7200 - 1000)
        locked.locked(1)
        #expect(locked.snapshot.longRemaining == 7200)
        #expect(locked.snapshot.movementRemaining == 3600)
        #expect(locked.snapshot.shortRemaining == 1200)
        // Scheduling credit only.
        #expect(locked.snapshot.summary.completed == 0)

        var asleep = Harness(settings: moving())
        asleep.work(1000)
        asleep.slept(300)
        #expect(asleep.snapshot.longRemaining == 7200)

        var idle = Harness(settings: moving())
        idle.work(1000)
        idle.sitIdle(899)
        #expect(idle.snapshot.longRemaining == 7200 - 1000)
        idle.sitIdle(1)
        #expect(idle.snapshot.longRemaining == 7200)
    }

    @Test("A longer long break needs as long away, up to fifteen minutes", arguments: [(600, 600), (1800, 900)])
    func lockMustMatchTheLongBreak(duration: TimeInterval, needed: TimeInterval) {
        var harness = Harness(settings: moving { $0.longDuration = duration })
        harness.work(1000)
        harness.locked(needed - 1)
        #expect(harness.snapshot.longRemaining == 7200 - 1000)
        harness.locked(1)
        #expect(harness.snapshot.longRemaining == 7200)
    }

    @Test("Locking the Mac for a waiting break's length answers its prompt")
    func leavingAnswersThePrompt() {
        for (away, answered) in [(59.0, false), (60, true)] {
            var harness = Harness(settings: moving())
            rest(&harness, for: 7200)
            #expect(harness.snapshot.pendingBreak == .long)
            harness.locked(away)
            harness.work(11)
            #expect((harness.snapshot.pendingBreak == nil) == answered)
            #expect(harness.snapshot.longRemaining == (answered ? 7200 - 11 : 0))
            #expect(harness.snapshot.summary.longCompleted == 0)
            #expect(harness.snapshot.summary.skipped == 0)
        }
    }

    @Test("A prompt for a longer break needs as long away")
    func leavingMustLastAsLongAsTheBreak() {
        var harness = Harness(settings: moving { $0.shortEnabled = false; $0.movementDuration = 180 })
        harness.work(3600)
        #expect(harness.snapshot.pendingBreak == .movement)
        harness.locked(179)
        #expect(harness.snapshot.movementRemaining == 0)
        harness.locked(1)
        #expect(harness.snapshot.movementRemaining == 3600)
        // Movement never counts as the long break.
        #expect(harness.snapshot.longRemaining == 3600)
    }

    @Test("Leaving a waiting prompt is followed by the quiet minutes too, locked or asleep", arguments: [60, 299], [true, false])
    func leavingIsFollowedByQuiet(away: TimeInterval, asleep: Bool) {
        // Eye has waited six minutes and movement is ten seconds away.
        var harness = Harness(settings: moving { $0.movementInterval = 1570 })
        harness.work(1560)
        #expect(harness.snapshot.pendingBreak == .short)
        if asleep { harness.slept(away) } else { harness.locked(away) }
        #expect(harness.snapshot.shortRemaining == 1200)
        #expect(harness.snapshot.movementRemaining == 300)
    }

    @Test("Leaving a waiting long prompt covers every break, also when asleep")
    func sleepAnswersALongPrompt() {
        var harness = Harness(settings: moving { $0.shortEnabled = false; $0.longInterval = 1200 })
        harness.work(1200)
        harness.slept(60)
        #expect(harness.snapshot.longRemaining == 1200)
        #expect(harness.snapshot.movementRemaining == 3600)
    }

    @Test("A prompt for a break shorter than a minute still needs a minute away")
    func leavingNeedsAMinute() {
        var harness = Harness(settings: moving { $0.shortEnabled = false; $0.movementEnabled = false; $0.longDuration = 30 })
        harness.work(7200)
        harness.locked(59)
        #expect(harness.snapshot.longRemaining == 0)
        harness.locked(1)
        #expect(harness.snapshot.longRemaining == 7200)
    }

    @Test("Idle minutes before a lock do not take away its credit", arguments: [(250, 60, false), (10, 295, true)])
    func lockAfterIdleStillAnswers(idle: TimeInterval, away: TimeInterval, asleep: Bool) {
        var harness = Harness(settings: moving { $0.shortEnabled = false; $0.movementEnabled = false })
        harness.work(7195)
        harness.sitIdle(idle)
        #expect(harness.snapshot.pendingBreak == .long)
        if asleep { harness.slept(away) } else { harness.locked(away) }
        #expect(harness.snapshot.longRemaining == 7200)
    }

    @Test("Idle minutes before a lock do not stretch the quiet minutes after it", arguments: [true, false])
    func idleBeforeALockDoesNotStretchTheHold(asleep: Bool) {
        var harness = Harness(settings: moving { $0.movementEnabled = false; $0.longInterval = 1620 })
        harness.work(1370)
        harness.sitIdle(200)
        #expect(harness.snapshot.pendingBreak == .short)
        if asleep { harness.slept(299) } else { harness.locked(299) }
        #expect(harness.snapshot.longRemaining == 300)
    }

    @Test("After detected idleness, a lock still needs its own minute to answer a prompt")
    func lockAfterDetectedIdle() {
        var harness = Harness(settings: moving { $0.shortEnabled = false; $0.movementEnabled = false })
        harness.work(7200)
        harness.sitIdle(300)
        harness.locked(59)
        #expect(harness.snapshot.longRemaining == 0)
        harness.locked(1)
        #expect(harness.snapshot.longRemaining == 7200)
    }

    @Test("A minute locked also answers a break that quiet mode hides")
    func leavingAnswersAHiddenPrompt() {
        var harness = Harness(settings: moving { $0.shortEnabled = false; $0.movementEnabled = false })
        harness.setQuiet(minutes: nil)
        harness.work(7200)
        harness.locked(60)
        #expect(harness.snapshot.longRemaining == 7200)
    }

    @Test("A prompt earned only by idle minutes is withdrawn with them")
    func idleRollbackWithdrawsThePrompt() {
        var harness = Harness(settings: moving { $0.shortEnabled = false; $0.movementEnabled = false })
        harness.work(7100)
        harness.sitIdle(200)
        #expect(harness.snapshot.pendingBreak == .long)
        harness.sitIdle(100)
        #expect(harness.snapshot.longRemaining == 100)

        harness.work(99)
        #expect(harness.snapshot.pendingBreak == nil)
        harness.work(1)
        #expect(harness.snapshot.pendingBreak == .long)
    }

    // MARK: - Any settings, any answers

    @Test("The next break shown in the menu is the one that asks, when it says it will", arguments: 0..<200)
    func forecastMatchesTheEngine(seed: Int) throws {
        var random = SeededRandom(seed: UInt64(seed))
        var harness = Harness(settings: randomSettings(&random))
        for _ in 0..<20 {
            harness.work(Double(Int.random(in: 0...600, using: &random)), step: 20)
            answer(&harness, &random)
            guard harness.snapshot.pendingBreak == nil else { continue }

            let next = try #require(harness.snapshot.nextScheduledBreak)
            let expected = harness.snapshot.remaining(for: next)
            let rows = Dictionary(uniqueKeysWithValues: BreakKind.allCases.map {
                ($0, harness.snapshot.remaining(for: harness.snapshot.breakAsking(for: $0)))
            })
            // The menu's rows never promise an earlier prompt than its summary does.
            #expect(rows.allSatisfy { !harness.snapshot.settings.isEnabled($0.key) || $0.value >= expected })

            if expected > 1 { harness.work(expected - 1, step: 20) }
            #expect(expected < 1 || harness.snapshot.pendingBreak == nil)
            harness.work(1)
            #expect(harness.snapshot.pendingBreak == next)
        }
    }

    @Test("No answer is followed by another prompt within the quiet minutes", arguments: 0..<200)
    func quietAfterEveryAnswer(seed: Int) {
        var random = SeededRandom(seed: UInt64(seed))
        var harness = Harness(settings: randomSettings(&random))
        let settings = harness.snapshot.settings
        let quiet = min(300, BreakKind.allCases.filter(settings.isEnabled).map(settings.interval(for:)).min() ?? 300)
        for _ in 0..<40 {
            harness.work(Double(Int.random(in: 0...600, using: &random)), step: 20)
            guard answer(&harness, &random) else { continue }
            harness.work(quiet - 1, step: 20)
            #expect(harness.snapshot.pendingBreak == nil)
        }
    }

    /// Whole-second timings, from every couple of minutes to every couple of hours.
    private func randomSettings(_ random: inout SeededRandom) -> AppSettings {
        moving {
            $0.shortInterval = Double(Int.random(in: 120...2400, using: &random))
            $0.movementInterval = Double(Int.random(in: 120...5400, using: &random))
            $0.longInterval = Double(Int.random(in: 120...9000, using: &random))
            $0.shortEnabled = Int.random(in: 0..<5, using: &random) > 0
            $0.movementEnabled = Int.random(in: 0..<5, using: &random) > 0
            $0.longEnabled = !($0.shortEnabled || $0.movementEnabled) || Int.random(in: 0..<5, using: &random) > 0
        }
    }

    /// Answers a visible prompt, or sometimes starts a break by hand. Returns whether it did.
    @discardableResult
    private func answer(_ harness: inout Harness, _ random: inout SeededRandom) -> Bool {
        let waiting = harness.snapshot.pendingBreak
        let choice = Int.random(in: 0..<6, using: &random)
        if waiting != nil, choice == 0 { harness.snooze(); return true }
        if waiting != nil, choice == 1 { harness.skip(); return true }
        guard waiting != nil || choice == 2 else { return false }
        let kind = waiting ?? BreakKind.allCases.randomElement(using: &random)!
        harness.startBreak(kind)
        if choice == 3 {
            harness.work(5)
            harness.endBreakEarly()
        } else {
            harness.work(harness.snapshot.settings.duration(for: kind))
        }
        return true
    }
}

/// SplitMix64, so a failing seed reproduces.
private struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
