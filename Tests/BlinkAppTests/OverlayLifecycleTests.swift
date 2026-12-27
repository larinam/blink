import AppKit
import BlinkCore
import Testing
@testable import Blink

/// Opt-in native window checks. These briefly show this test process's overlays on
/// the currently connected displays; they never change display or system settings.
@Suite("Native overlay lifecycle", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["BLINK_NATIVE_CHECKS"] == "1"))
struct OverlayLifecycleTests {
    @Test("Every attached screen has dismissible controls and a click-through dimmer", arguments: [BreakKind.short, .movement, .long])
    @MainActor
    func connectedDisplaysAndRecreation(kind: BreakKind) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let baseline = Set(app.windows.map(ObjectIdentifier.init))
        let screens = NSScreen.screens
        #expect(!screens.isEmpty)
        let overlays = OverlayController()
        defer { overlays.hideAll() }
        overlays.showBreak(kind: kind, remaining: 90, duration: 900)
        let first = visiblePanels(excluding: baseline)
        #expect(first.count == screens.count * 2)
        for screen in screens {
            let dimmer = try #require(first.first { $0.ignoresMouseEvents && $0.frame == screen.frame })
            #expect(!dimmer.canBecomeKey)
            #expect(dimmer.backgroundColor.alphaComponent > 0 && dimmer.backgroundColor.alphaComponent < 1)
            let control = try #require(first.first { !$0.ignoresMouseEvents && screen.visibleFrame.contains($0.frame) })
            #expect(control.canBecomeKey)
            #expect(control.contentView != nil)
            #expect(control.collectionBehavior.contains(.fullScreenAuxiliary))
        }
        overlays.displaysChanged()
        let recreated = visiblePanels(excluding: baseline)
        #expect(recreated.count == screens.count * 2)
        #expect(first.allSatisfy { !$0.isVisible })
        let firstIDs = Set(first.map(ObjectIdentifier.init))
        #expect(recreated.allSatisfy { !firstIDs.contains(ObjectIdentifier($0)) })
        overlays.hideAll()
        #expect(visiblePanels(excluding: baseline).isEmpty)
        print("Verified overlay creation, recreation and cleanup on \(screens.count) attached displays.")
    }

    @Test("Blink cue stays on one display, cannot take focus, and cleans itself up")
    @MainActor
    func blinkCueLifecycle() throws {
        // A separate native event loop is necessary: Swift Testing's executor
        // cannot stand in for NSApplication.run() for animation completions.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [root.appendingPathComponent("scripts/check-blink-animation.sh").path]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let report = String(decoding: data, as: UTF8.self)
        print(report)
        #expect(process.terminationStatus == 0, Comment(rawValue: report))
    }

    @Test("The break day card is one click-through panel that yields to anything else")
    @MainActor
    func breakDayCard() throws {
        let baseline = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        let overlays = OverlayController()
        defer { overlays.hideAll() }
        let snapshot = EngineSnapshot(
            settings: AppSettings(), summary: DailySummary(day: .distantPast, shortCompleted: 2), breakDays: 13,
            status: .running, shortRemaining: 1200, longRemaining: 7200,
            pendingBreak: nil, activeBreak: nil, isQuiet: false, quietUntil: nil)
        func card() -> NSWindow? {
            visiblePanels(excluding: baseline).first { $0.frame.size == BreakDayView.size }
        }

        overlays.showBreakDay(snapshot)
        let first = try #require(card())
        #expect(first.ignoresMouseEvents && !first.canBecomeKey && !first.isKeyWindow)
        #expect(NSScreen.screens.contains { $0.visibleFrame.contains(first.frame) })
        // Repeated ticks keep the same card, and a scheduled cue does not cover it.
        overlays.showBreakDay(snapshot)
        overlays.showBlink()
        #expect(visiblePanels(excluding: baseline) == [first])
        overlays.displaysChanged()
        #expect(card() === first)
        overlays.dismissBreakDay()
        #expect(visiblePanels(excluding: baseline).isEmpty)

        let replacements: [(String, () -> Void)] = [
            ("prompt", { overlays.showPrompt(.short) }),
            ("break", { overlays.showBreak(kind: .short, remaining: 20, duration: 20) }),
            ("break preview", { overlays.previewBreak(.short) }),
            ("cue preview", { overlays.showBlink(isPreview: true) }),
        ]
        for (name, replace) in replacements {
            overlays.showBreakDay(snapshot)
            #expect(card() != nil)
            replace()
            #expect(card() == nil, Comment(rawValue: name))
            #expect(!visiblePanels(excluding: baseline).isEmpty, Comment(rawValue: name))
            overlays.hideAll()
        }
        overlays.showBreakDay(snapshot)
        overlays.hideAll()
        #expect(visiblePanels(excluding: baseline).isEmpty)
    }

    @Test("Every finished break shows the card until the user is back")
    @MainActor
    func breakDayCardFollowsTheModel() async throws {
        let baseline = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("BlinkBreakDay-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        @MainActor final class Input { var idle: TimeInterval = 100 }
        let input = Input()

        /// A model whose eye break finishes on its first tick.
        func model(continuing previous: EngineState? = nil, spoken: @escaping @MainActor (String) -> Void) throws -> AppModel {
            let now = Date()
            var engine = ReminderEngine(state: previous ?? EngineState(now: now), now: now)
            if previous == nil { engine.completeOnboarding(now: now) }
            var settings = engine.snapshot.settings
            settings.completionSoundEnabled = false
            settings.blinkEnabled = false
            try engine.updateSettings(settings, now: now)
            engine.startBreak(.short, now: now)
            engine.tick(now: now, elapsed: 19.999, unavailableElapsed: 0, idleSeconds: 0, isUnavailable: false)
            let store = StateStore(directory: directory)
            try store.save(engine.state)
            let monitor = SystemMonitor(sessionInfo: { [kCGSessionOnConsoleKey as String: true] },
                                        inputIdle: { MainActor.assumeIsolated { input.idle } },
                                        workspaceCenter: NotificationCenter())
            return AppModel(store: store, announcements: ReminderAnnouncer(speak: spoken), monitor: monitor)
        }

        var spoken: [String] = []
        let first = try model { spoken.append($0) }
        defer { first.stop() }
        try await Task.sleep(for: .milliseconds(20))
        first.tick()
        #expect(spoken == ["Eye break complete. Break day 1. First break today."])
        #expect(visiblePanels(excluding: baseline).count == 1)
        try await Task.sleep(for: .milliseconds(200))
        first.tick()
        #expect(visiblePanels(excluding: baseline).count == 1)
        input.idle = 0
        first.tick()
        #expect(visiblePanels(excluding: baseline).count == 1)
        try await Task.sleep(for: .seconds(BreakDayNotice.readingTime + 0.1))
        first.tick()
        #expect(visiblePanels(excluding: baseline).isEmpty)

        // A later break the same day leaves the count alone but shows it again.
        first.stop()
        input.idle = 100
        let saved = try #require(try StateStore(directory: directory).load())
        let second = try model(continuing: saved) { spoken.append($0) }
        defer { second.stop() }
        try await Task.sleep(for: .milliseconds(20))
        second.tick()
        #expect(second.snapshot.summary.shortCompleted == 2)
        #expect(second.snapshot.breakDays == 1)
        #expect(spoken.last == "Eye break complete. Break day 1. 2 breaks today.")
        #expect(visiblePanels(excluding: baseline).count == 1)
    }

    @Test("All break previews close without leaving any windows")
    @MainActor
    func previewLifecycle() {
        let baseline = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        let overlays = OverlayController()
        defer { overlays.hideAll() }
        overlays.previewBreak(.short)
        #expect(overlays.isPreviewing)
        overlays.endPreview()
        #expect(!overlays.isPreviewing)
        #expect(visiblePanels(excluding: baseline).isEmpty)
        overlays.previewBreak(.movement)
        #expect(overlays.isPreviewing)
        overlays.endPreview()
        #expect(!overlays.isPreviewing)
        #expect(visiblePanels(excluding: baseline).isEmpty)
        overlays.previewBreak(.long)
        #expect(overlays.isPreviewing)
        RunLoop.main.run(until: Date().addingTimeInterval(5.3))
        #expect(!overlays.isPreviewing)
        #expect(visiblePanels(excluding: baseline).isEmpty)
    }

    @MainActor
    private func visiblePanels(excluding baseline: Set<ObjectIdentifier>) -> [NSWindow] {
        NSApplication.shared.windows.filter {
            $0 is ReminderPanel && $0.isVisible && !baseline.contains(ObjectIdentifier($0))
        }
    }
}
