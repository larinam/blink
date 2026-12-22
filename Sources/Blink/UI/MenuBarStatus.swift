import AppKit
import BlinkCore

/// Shows the engine's state in the menu bar item's icon, tooltip and accessibility value.
@MainActor
final class MenuBarStatus {
    private let button: NSButton
    private(set) var symbol: String?

    init(button: NSButton) { self.button = button }

    func show(_ snapshot: EngineSnapshot) {
        let status = snapshot.status
        let symbol = status == .quiet ? "eye.slash" : status == .onBreak ? "sun.horizon" : "eye"
        // Replacing the image redraws the menu bar item, so do it only for a new symbol.
        if self.symbol != symbol {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Blink eye care")
            image?.isTemplate = true
            button.image = image
            self.symbol = symbol
        }
        let detail = detail(snapshot)
        button.toolTip = "Blink · \(detail)"
        button.setAccessibilityValue(detail)
    }

    private func detail(_ snapshot: EngineSnapshot) -> String {
        switch snapshot.status {
        case .quiet:
            return snapshot.quietUntil.map { "Quiet until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Quiet until resumed"
        case .idle: return "Away · timers paused"
        case .onBreak: return "Break in progress"
        case .onboarding: return "Set up your eye care reminders"
        case .running:
            if snapshot.pendingBreak != nil { return "Your break is ready" }
            if let next = snapshot.nextScheduledBreak {
                return "Next \(next.title.lowercased()) in about \(ceil(snapshot.remaining(for: next) / 60).formatted(.number.precision(.fractionLength(0)))) minutes"
            }
            return snapshot.settings.blinkEnabled ? "Blink cues are running" : "Reminders are off"
        }
    }
}
