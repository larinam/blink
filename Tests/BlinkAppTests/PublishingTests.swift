import AppKit
import BlinkCore
import Combine
import CoreGraphics
import Testing
@testable import Blink

@Suite("Publishing to views and the menu bar", .serialized)
@MainActor
struct PublishingTests {
    /// Saved with only this schedule just above a minute boundary, so real time crosses it at once.
    private func withModel(crossing kind: BreakKind = .short, _ body: (AppModel) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("BlinkPublishing-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = StateStore(directory: directory)
        let now = Date()
        var engine = ReminderEngine(now: now)
        engine.completeOnboarding(now: now)
        var settings = engine.snapshot.settings
        settings.blinkEnabled = false
        settings.movementEnabled = true
        settings.shortInterval = kind == .short ? 1200 : 1230
        settings.movementInterval = kind == .movement ? 3600 : 3630
        settings.longInterval = kind == .long ? 7200 : 7230
        try engine.updateSettings(settings, now: now)
        engine.tick(now: now, elapsed: 599.999, unavailableElapsed: 0, idleSeconds: 0, isUnavailable: false)
        try store.save(engine.state)
        let monitor = SystemMonitor(sessionInfo: { [kCGSessionOnConsoleKey as String: true] },
                                    inputIdle: { 0 }, workspaceCenter: NotificationCenter())
        let model = AppModel(store: store, monitor: monitor)
        defer { model.stop() }
        try await body(model)
    }

    // Suspends rather than blocks: other tests time work on the main actor.
    private func crossMinute(_ model: AppModel) async throws {
        try await Task.sleep(for: .milliseconds(10))
        model.tick()
    }

    @Test("With the menu closed, any schedule's minute change reaches only the menu bar item", arguments: BreakKind.allCases)
    func minuteChangeWithMenuClosed(kind: BreakKind) async throws {
        try await withModel(crossing: kind) { model in
            func minutes(_ snapshot: EngineSnapshot) -> [Double] {
                BreakKind.allCases.map { ceil(snapshot.remaining(for: $0) / 60) }
            }
            model.hasVisibleCountdown = { false }
            var reported: [EngineSnapshot] = []
            var publishes = 0
            model.onChange = { reported.append($0) }
            let observer = model.objectWillChange.sink { publishes += 1 }
            defer { observer.cancel() }
            let before = minutes(model.snapshot)

            try await crossMinute(model)
            #expect(reported.count == 1)
            let after = minutes(try #require(reported.last))
            #expect(zip(BreakKind.allCases, zip(before, after)).filter { $1.0 != $1.1 }.map(\.0) == [kind])
            #expect(publishes == 0)

            // The same minute is reported once, although the views still hold the older snapshot.
            model.tick()
            #expect(reported.count == 1)
            #expect(publishes == 0)
        }
    }

    @Test("An open menu follows every tick, and opening it refreshes first")
    func menuOpen() async throws {
        try await withModel { model in
            var open = false
            model.hasVisibleCountdown = { open }
            try await crossMinute(model)
            #expect(model.snapshot.shortRemaining > 600)
            model.tick(forceInterface: true)
            #expect(model.snapshot.shortRemaining <= 600)

            open = true
            let shown = model.snapshot.shortRemaining
            try await Task.sleep(for: .milliseconds(10))
            model.tick()
            #expect(model.snapshot.shortRemaining < shown)
        }
    }

    @Test("Meaningful changes reach the views while the menu is closed")
    func semanticChangeWithMenuClosed() async throws {
        try await withModel { model in
            model.hasVisibleCountdown = { false }
            var reported: [EngineStatus] = []
            model.onChange = { reported.append($0.status) }
            model.quiet(minutes: nil)
            #expect(model.snapshot.isQuiet)
            model.resume()
            #expect(!model.snapshot.isQuiet)
            #expect(reported.suffix(2) == [.quiet, .running])
        }
    }
}
