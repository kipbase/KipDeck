import GameController

/// Haptic actuator location exposed to integrations that drive one controller directly
/// (such as the embedded KipControllerTester).
public enum RumbleLocation: String, CaseIterable, Sendable {
    case whole
    case leftHandle
    case rightHandle
    case leftTrigger
    case rightTrigger

    var locality: GCHapticsLocality {
        switch self {
        case .whole: .default
        case .leftHandle: .leftHandle
        case .rightHandle: .rightHandle
        case .leftTrigger: .leftTrigger
        case .rightTrigger: .rightTrigger
        }
    }
}
