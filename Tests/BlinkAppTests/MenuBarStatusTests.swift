import AppKit
import BlinkCore
import Testing
@testable import Blink

@Suite("Menu bar item")
@MainActor
struct MenuBarStatusTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("The icon is replaced once per state change, including on return to an earlier state")
    func iconReplacement() {
        let button = NSButton()
        let status = MenuBarStatus(button: button)
        var engine = ReminderEngine(now: now)
        engine.completeOnboarding(now: now)

        /// Repeated refreshes of one state must keep the image that the first one set.
        func expectOneReplacement(_ symbol: String) {
            let previous = button.image
            status.show(engine.snapshot)
            let shown = button.image
            #expect(status.symbol == symbol)
            #expect(shown != nil && shown !== previous)
            #expect(shown?.isTemplate == true)
            for _ in 0..<3 { status.show(engine.snapshot) }
            #expect(button.image === shown)
        }

        expectOneReplacement("eye")
        engine.setQuiet(until: nil, now: now)
        expectOneReplacement("eye.slash")
        engine.resume(now: now)
        expectOneReplacement("eye")
        engine.startBreak(.short, now: now)
        expectOneReplacement("sun.horizon")
        engine.endBreakEarly(now: now)
        expectOneReplacement("eye")
    }

    @Test("A minute change updates the tooltip and accessibility value but not the icon")
    func minuteDetail() {
        let button = NSButton()
        let status = MenuBarStatus(button: button)
        var engine = ReminderEngine(now: now)
        engine.completeOnboarding(now: now)
        status.show(engine.snapshot)
        let icon = button.image
        #expect(button.toolTip == "Blink · Next eye break in about \(20.formatted()) minutes")

        engine.tick(now: now.addingTimeInterval(60), elapsed: 60, unavailableElapsed: 0, idleSeconds: 0, isUnavailable: false)
        status.show(engine.snapshot)
        #expect(button.toolTip == "Blink · Next eye break in about \(19.formatted()) minutes")
        #expect(button.accessibilityValue() as? String == "Next eye break in about \(19.formatted()) minutes")
        #expect(button.image === icon)
    }
}
