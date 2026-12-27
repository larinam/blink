import AppKit
import BlinkCore

/// Announces transitions, never countdown ticks or silent blink cues. Posting an
/// accessibility announcement leaves focus alone and does nothing without VoiceOver.
@MainActor
final class ReminderAnnouncer {
    private let speak: @MainActor (String) -> Void
    private var visiblePrompt: BreakKind?

    init(speak: @escaping @MainActor (String) -> Void = ReminderAnnouncer.post) {
        self.speak = speak
    }

    func update(_ snapshot: EngineSnapshot, unavailable: Bool, previewing: Bool, openHint: String) {
        let canPresent = !unavailable && !previewing && snapshot.activeBreak == nil
            && snapshot.status != .idle && snapshot.status != .onboarding && !snapshot.isQuiet
        updatePrompt(canPresent ? snapshot.pendingBreak : nil, openHint: openHint)
    }

    func updatePrompt(_ kind: BreakKind?, openHint: String) {
        guard kind != visiblePrompt else { return }
        visiblePrompt = kind
        if let kind { speak("Your \(kind.title.lowercased()) is ready. \(openHint) Choose Start, Snooze, or Skip.") }
    }

    func settingsSaved() { speak("Settings saved.") }

    /// `counted` is the snapshot that includes this break, or nil if today's counters do not.
    func completed(_ kind: BreakKind, counted: EngineSnapshot? = nil, unavailable: Bool) {
        // Quiet mode still permits explicitly started breaks and their chime.
        // Give VoiceOver the same completion signal for those voluntary breaks.
        guard !unavailable else { return }
        speak("\(kind.title) complete." + (counted.map { " \($0.breakDayTitle). \($0.breaksTodayText)" } ?? ""))
    }

    private static func post(_ text: String) {
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}
