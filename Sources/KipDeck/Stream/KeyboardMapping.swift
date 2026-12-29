import AppKit
import Carbon.HIToolbox
import Foundation
import StreamKit

/// A gamepad action that can be driven by a keyboard key.
enum GamepadMappingAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case leftStickUp
    case leftStickDown
    case leftStickLeft
    case leftStickRight
    case rightStickUp
    case rightStickDown
    case rightStickLeft
    case rightStickRight
    case dpadUp
    case dpadDown
    case dpadLeft
    case dpadRight
    case a
    case b
    case x
    case y
    case leftShoulder
    case rightShoulder
    case leftTrigger
    case rightTrigger
    case menu
    case view
    case leftThumb
    case rightThumb

    var id: String { rawValue }

    func title(_ l10n: AppLocalization) -> String {
        switch self {
        case .leftStickUp: l10n.t("左摇杆 ↑")
        case .leftStickDown: l10n.t("左摇杆 ↓")
        case .leftStickLeft: l10n.t("左摇杆 ←")
        case .leftStickRight: l10n.t("左摇杆 →")
        case .rightStickUp: l10n.t("右摇杆 ↑")
        case .rightStickDown: l10n.t("右摇杆 ↓")
        case .rightStickLeft: l10n.t("右摇杆 ←")
        case .rightStickRight: l10n.t("右摇杆 →")
        case .dpadUp: l10n.t("方向键 ↑")
        case .dpadDown: l10n.t("方向键 ↓")
        case .dpadLeft: l10n.t("方向键 ←")
        case .dpadRight: l10n.t("方向键 →")
        case .a: l10n.t("A 键")
        case .b: l10n.t("B 键")
        case .x: l10n.t("X 键")
        case .y: l10n.t("Y 键")
        case .leftShoulder: l10n.t("左肩键 (LB)")
        case .rightShoulder: l10n.t("右肩键 (RB)")
        case .leftTrigger: l10n.t("左扳机 (LT)")
        case .rightTrigger: l10n.t("右扳机 (RT)")
        case .menu: l10n.t("菜单键 (Menu)")
        case .view: l10n.t("视图键 (View)")
        case .leftThumb: l10n.t("左摇杆按下 (LS)")
        case .rightThumb: l10n.t("右摇杆按下 (RS)")
        }
    }

    var control: GamepadControl {
        switch self {
        case .leftStickUp: .leftStick(x: 0, y: 1)
        case .leftStickDown: .leftStick(x: 0, y: -1)
        case .leftStickLeft: .leftStick(x: -1, y: 0)
        case .leftStickRight: .leftStick(x: 1, y: 0)
        case .rightStickUp: .rightStick(x: 0, y: 1)
        case .rightStickDown: .rightStick(x: 0, y: -1)
        case .rightStickLeft: .rightStick(x: -1, y: 0)
        case .rightStickRight: .rightStick(x: 1, y: 0)
        case .dpadUp: .button(.dpadUp)
        case .dpadDown: .button(.dpadDown)
        case .dpadLeft: .button(.dpadLeft)
        case .dpadRight: .button(.dpadRight)
        case .a: .button(.a)
        case .b: .button(.b)
        case .x: .button(.x)
        case .y: .button(.y)
        case .leftShoulder: .button(.leftShoulder)
        case .rightShoulder: .button(.rightShoulder)
        case .leftTrigger: .leftTrigger
        case .rightTrigger: .rightTrigger
        case .menu: .button(.menu)
        case .view: .button(.view)
        case .leftThumb: .button(.leftThumb)
        case .rightThumb: .button(.rightThumb)
        }
    }
}

/// One editable row in the keyboard mapping table.
struct KeyboardKeyBinding: Codable, Equatable, Sendable {
    var keyCode: UInt16
    var action: GamepadMappingAction

    func keyName(_ l10n: AppLocalization) -> String {
        KeyboardKeyNames.name(for: keyCode, localization: l10n)
    }
}

extension Array where Element == KeyboardKeyBinding {
    /// The default mapping follows Starfold's `KeyboardGamepad` layout.
    static let kipDeckDefaults: [KeyboardKeyBinding] = [
        .init(keyCode: 13, action: .leftStickUp),       // W
        .init(keyCode: 0, action: .leftStickLeft),      // A
        .init(keyCode: 1, action: .leftStickDown),      // S
        .init(keyCode: 2, action: .leftStickRight),     // D
        .init(keyCode: 34, action: .rightStickUp),      // I
        .init(keyCode: 38, action: .rightStickLeft),    // J
        .init(keyCode: 40, action: .rightStickDown),    // K
        .init(keyCode: 37, action: .rightStickRight),   // L
        .init(keyCode: 126, action: .dpadUp),           // ↑
        .init(keyCode: 125, action: .dpadDown),         // ↓
        .init(keyCode: 123, action: .dpadLeft),         // ←
        .init(keyCode: 124, action: .dpadRight),        // →
        .init(keyCode: 49, action: .a),                 // Space
        .init(keyCode: 53, action: .b),                 // Esc
        .init(keyCode: 51, action: .b),                 // Delete
        .init(keyCode: 3, action: .x),                  // F
        .init(keyCode: 15, action: .y),                 // R
        .init(keyCode: 12, action: .leftShoulder),      // Q
        .init(keyCode: 14, action: .rightShoulder),     // E
        .init(keyCode: 6, action: .leftTrigger),        // Z
        .init(keyCode: 8, action: .rightTrigger),       // C
        .init(keyCode: 36, action: .menu),              // Return
        .init(keyCode: 48, action: .view),              // Tab
        .init(keyCode: 56, action: .leftThumb),         // Left Shift
        .init(keyCode: 9, action: .rightThumb),         // V
    ]

    var streamKitBindings: [RawKeyBinding] {
        map { RawKeyBinding(keyCode: $0.keyCode, control: $0.action.control) }
    }
}

enum KeyboardKeyNames {
    private static let specialKeyNames: [UInt16: String] = [
        36: "Return",
        48: "Tab",
        49: "空格",
        51: "Delete",
        53: "Esc",
        56: "左 Shift",
        60: "右 Shift",
        117: "Forward Delete",
        115: "Home",
        119: "End",
        116: "Page Up",
        121: "Page Down",
        123: "←",
        124: "→",
        125: "↓",
        126: "↑",
    ]

    static func name(for keyCode: UInt16, localization: AppLocalization) -> String {
        if let special = specialKeyNames[keyCode] {
            return localization.t(special)
        }
        if let translated = layoutName(for: keyCode) {
            return translated
        }
        return localization.f("键码 %@", String(keyCode))
    }

    private static func layoutName(for keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else {
            return nil
        }

        let data = Unmanaged<CFData>.fromOpaque(layoutData).takeUnretainedValue() as Data
        var deadKeyState: UInt32 = 0
        var characters = [UniChar](repeating: 0, count: 4)
        var length = 0

        let status = data.withUnsafeBytes { rawBuffer -> OSStatus in
            guard let layout = rawBuffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else {
                return -1
            }
            return UCKeyTranslate(
                layout,
                keyCode,
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                characters.count,
                &length,
                &characters
            )
        }

        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: characters, count: length).uppercased()
        return text.isEmpty ? nil : text
    }

    /// Whether the key code belongs to a modifier key that only fires `flagsChanged`.
    static func isModifierKey(_ keyCode: UInt16) -> Bool {
        modifierFlag(for: keyCode) != nil
    }

    static func modifierFlag(for keyCode: UInt16) -> NSEvent.ModifierFlags? {
        switch keyCode {
        case 56, 60: .shift
        case 58, 61: .option
        case 59, 62: .control
        case 63: .function
        default: nil
        }
    }
}