import BlinkCore
import Foundation

extension BreakKind {
    var title: String {
        switch self {
        case .short: "Eye break"
        case .movement: "Movement break"
        case .long: "Long break"
        }
    }

    var symbol: String {
        switch self {
        case .short: "sun.horizon"
        case .movement: "figure.stand"
        case .long: "leaf"
        }
    }

    var priority: Int {
        switch self {
        case .long: 0
        case .movement: 1
        case .short: 2
        }
    }
}

extension MovementActivity {
    var label: String {
        switch self {
        case .sitUps: "10 sit-ups"
        case .pushUps: "10 push-ups"
        case .squats: "10 squats"
        case .snatches: "10 light kettlebell or dumbbell snatches"
        case .walk: "A short walk"
        case .stretch: "Gentle stretching"
        case .rest: "Just step away"
        }
    }

    var promptTitle: String {
        switch self {
        case .sitUps: "Try 10 sit-ups."
        case .pushUps: "Try 10 push-ups."
        case .squats: "Try 10 squats."
        case .snatches: "Try 5 light snatches per arm."
        case .walk: "Take a little walk."
        case .stretch: "Make room to stretch."
        case .rest: "A little space for you."
        }
    }

    var instruction: String {
        switch self {
        case .sitUps: "Try 10 sit-ups, at your own pace."
        case .pushUps: "Try 10 push-ups, at your own pace."
        case .squats: "Try 10 squats, at your own pace."
        case .snatches: "Try 5 snatches per arm with a light kettlebell or dumbbell."
        case .walk: "A short walk, at your own pace."
        case .stretch: "Gentle stretching, if comfortable."
        case .rest: "Simply step away from your screen."
        }
    }
}

extension EngineSnapshot {
    func remaining(for kind: BreakKind) -> Double {
        switch kind {
        case .short: shortRemaining
        case .movement: movementRemaining
        case .long: longRemaining
        }
    }

    /// The menu's running status. Counts break days without calling them consecutive, and
    /// says nothing about days or breaks that were missed.
    var breakDaysText: String {
        let today = summary.completed
        if today > 0 { return "\(breakDayTitle) · \(today) \(today == 1 ? "break" : "breaks") today" }
        if breakDays > 0 { return "\(breakDays) break \(breakDays == 1 ? "day" : "days") so far" }
        return "A little space between screens."
    }

    /// The break day card's two lines, which VoiceOver also hears when a break completes.
    var breakDayTitle: String { "Break day \(breakDays)" }
    var breaksTodayText: String {
        summary.completed == 1 ? "First break today." : "\(summary.completed) breaks today."
    }

    var nextScheduledBreak: BreakKind? {
        BreakKind.allCases.filter { settings.isEnabled($0) }.min { first, second in
            let lhs = remaining(for: first), rhs = remaining(for: second)
            return lhs == rhs ? first.priority < second.priority : lhs < rhs
        }
    }
}

extension AppSettings {
    var movementStartTitle: String {
        let minutes = movementDuration / 60
        if minutes >= 1, minutes.rounded(.towardZero) == minutes {
            return "Start \(String(format: "%g", minutes))-minute break"
        }
        return "Start \(clockText(movementDuration)) break"
    }
}
