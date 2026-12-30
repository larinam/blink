import Foundation

/// The guided break kinds. Blink cues are not breaks and are not represented here.
public enum BreakKind: String, Codable, CaseIterable, Sendable, Equatable {
    case short
    case long
    /// A short time away from the screen to move, separate from the long rest.
    case movement

    /// Lower comes first: when breaks compete, long wins over movement and movement over eye.
    var priority: Int {
        switch self {
        case .long: 0
        case .movement: 1
        case .short: 2
        }
    }
}

/// What the user plans to do during a movement break. Presentation only: the engine never
/// counts repetitions, and the choice does not affect scheduling. Raw values are persisted.
public enum MovementActivity: String, Codable, CaseIterable, Sendable, Equatable {
    case sitUps
    case pushUps
    case squats
    case snatches
    case walk
    case stretch
    case rest
}
