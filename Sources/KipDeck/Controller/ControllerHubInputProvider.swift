import GameController
import QuartzCore
import StreamKit
import KipControllerTesterCore

/// Bridges KipDeck's `ControllerHub` (which owns `GCController` input handlers) to
/// KipControllerTester's `ControllerInputProvider`, so the embedded tester never
/// competes with KipDeck for `valueChangedHandler`.
///
/// One provider instance targets one connected controller. Devices that rely on KipDeck's
/// existing rumble / adaptive-trigger handling keep working because all feedback goes
/// through `ControllerHub` or the `GCController` it owns.
@MainActor
final class ControllerHubInputProvider: ControllerInputProvider {
    private let hub: ControllerHub
    private let controllerID: ConnectedController.ID
    private let deviceID: String

    private(set) var devices: [ControllerDeviceInfo] = []
    var onDevicesChanged: (([ControllerDeviceInfo]) -> Void)?
    var onSnapshot: ((String, ControllerSnapshot) -> Void)?

    private var isStarted = false
    private var stateObserverToken: UUID?
    private var controllersObserverToken: UUID?
    private var previousExtendedInputEnabled = false
    private var appliedAdaptiveTriggerSides: Set<AdaptiveTriggerSide> = []
    private var lightbarControllerID: ConnectedController.ID?
    private var originalLightColor: GCColor?

    init(hub: ControllerHub, controllerID: ConnectedController.ID) {
        self.hub = hub
        self.controllerID = controllerID
        self.deviceID = Self.deviceID(for: controllerID)
    }

    /// Stable provider-scoped id for a connected controller. Matches the id scheme used by
    /// the standalone `GameControllerInputProvider`.
    nonisolated static func deviceID(for controllerID: ConnectedController.ID) -> String {
        "gc-\(UInt(bitPattern: controllerID))"
    }

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true

        previousExtendedInputEnabled = hub.isExtendedInputEnabled
        if !previousExtendedInputEnabled,
           let controller = hub.controller(for: controllerID),
           controller.motion != nil {
            hub.setExtendedInputEnabled(true)
        }

        controllersObserverToken = hub.addControllersObserver { [weak self] controllers in
            self?.publishDevices(controllers)
        }

        let targetID = controllerID
        stateObserverToken = hub.addStateObserver { [weak self] id, state in
            guard id == targetID else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.handleState(state)
                }
            }
        }
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false

        if let stateObserverToken {
            hub.removeStateObserver(stateObserverToken)
            self.stateObserverToken = nil
        }
        if let controllersObserverToken {
            hub.removeControllersObserver(controllersObserverToken)
            self.controllersObserverToken = nil
        }

        for location in RumbleLocation.allCases {
            hub.stopRumble(controllerID: controllerID, location: location)
        }
        clearAppliedAdaptiveTriggers()
        restoreLightbar()

        if hub.isExtendedInputEnabled != previousExtendedInputEnabled {
            hub.setExtendedInputEnabled(previousExtendedInputEnabled)
        }
    }

    // MARK: - Devices

    private func publishDevices(_ controllers: [ConnectedController]) {
        guard isStarted else { return }
        let infos: [ControllerDeviceInfo]
        if let connected = controllers.first(where: { $0.id == controllerID }),
           let controller = hub.controller(for: controllerID) {
            infos = [Self.deviceInfo(for: connected, controller: controller, hub: hub, deviceID: deviceID)]
        } else {
            infos = []
        }
        devices = infos
        onDevicesChanged?(infos)
    }

    private static func deviceInfo(
        for connected: ConnectedController,
        controller: GCController,
        hub: ControllerHub,
        deviceID: String
    ) -> ControllerDeviceInfo {
        var info = GameControllerDeviceInspector.deviceInfo(for: controller, id: deviceID)
        info.name = connected.name
        info.battery = connected.batteryLevel.map {
            ControllerBattery(level: $0, state: batteryState(controller.battery?.batteryState))
        }
        // KipDeck's GamepadState only reports the standard buttons plus the touchpad click.
        info.capabilities.buttons.formIntersection(reportedButtons)
        info.capabilities.rumbleLocations = Set(
            hub.supportedRumbleLocations(for: connected.id).map(testerRumbleLocation)
        )
        return info
    }

    private static let reportedButtons: Set<ControllerButton> = [
        .a, .b, .x, .y,
        .dpadUp, .dpadDown, .dpadLeft, .dpadRight,
        .leftShoulder, .rightShoulder, .leftThumb, .rightThumb,
        .menu, .view, .home, .touchpad,
    ]

    private static func batteryState(_ state: GCDeviceBattery.State?) -> ControllerBatteryState {
        switch state {
        case .charging: .charging
        case .full: .full
        case .discharging: .discharging
        default: .unknown
        }
    }

    // MARK: - Input

    private func handleState(_ state: GamepadState) {
        guard isStarted else { return }
        onSnapshot?(deviceID, Self.snapshot(from: state))
    }

    private static func snapshot(from state: GamepadState) -> ControllerSnapshot {
        var buttons: Set<ControllerButton> = []
        let buttonMap: [(ControllerButton, GamepadButton)] = [
            (.a, .a), (.b, .b), (.x, .x), (.y, .y),
            (.leftShoulder, .leftShoulder), (.rightShoulder, .rightShoulder),
            (.leftThumb, .leftThumb), (.rightThumb, .rightThumb),
            (.menu, .menu), (.view, .view), (.home, .nexus),
            (.dpadUp, .dpadUp), (.dpadDown, .dpadDown),
            (.dpadLeft, .dpadLeft), (.dpadRight, .dpadRight),
        ]
        for (testerButton, streamButton) in buttonMap where state.isPressed(streamButton) {
            buttons.insert(testerButton)
        }

        var touchPrimary: SIMD2<Float>?
        var touchSecondary: SIMD2<Float>?
        if let touchpad = state.touchpad {
            if touchpad.buttonPressed { buttons.insert(.touchpad) }
            touchPrimary = touchpad.primary.map(touchPoint)
            touchSecondary = touchpad.secondary.map(touchPoint)
        }

        let gyro = state.motion?.rotationRate ?? .zero
        let accel = state.motion?.acceleration ?? .zero

        return ControllerSnapshot(
            buttons: buttons,
            leftStick: state.leftStickValue,
            rightStick: state.rightStickValue,
            leftTrigger: state.leftTriggerValue,
            rightTrigger: state.rightTriggerValue,
            timestamp: CACurrentMediaTime(),
            touchPrimary: touchPrimary,
            touchSecondary: touchSecondary,
            gyro: gyro,
            accel: accel
        )
    }

    /// StreamKit stores touchpad points as top-left-origin `0...1`; the tester expects
    /// GameController's `-1...1` coordinates with `(0, 0)` meaning no contact.
    private static func touchPoint(_ point: GamepadTouchPoint) -> SIMD2<Float> {
        SIMD2(point.x * 2 - 1, 1 - point.y * 2)
    }

    // MARK: - Rumble

    @discardableResult
    func startRumble(
        deviceID: String,
        location: ControllerRumbleLocation,
        intensity: Float,
        duration: TimeInterval
    ) -> Bool {
        guard deviceID == self.deviceID else { return false }
        return hub.playRumble(
            controllerID: controllerID,
            location: Self.streamRumbleLocation(location),
            intensity: intensity,
            duration: .seconds(duration)
        )
    }

    func stopRumble(deviceID: String, location: ControllerRumbleLocation) {
        guard deviceID == self.deviceID else { return }
        hub.stopRumble(controllerID: controllerID, location: Self.streamRumbleLocation(location))
    }

    private static func streamRumbleLocation(_ location: ControllerRumbleLocation) -> RumbleLocation {
        switch location {
        case .whole: .whole
        case .leftHandle: .leftHandle
        case .rightHandle: .rightHandle
        case .leftTrigger: .leftTrigger
        case .rightTrigger: .rightTrigger
        }
    }

    private static func testerRumbleLocation(_ location: RumbleLocation) -> ControllerRumbleLocation {
        switch location {
        case .whole: .whole
        case .leftHandle: .leftHandle
        case .rightHandle: .rightHandle
        case .leftTrigger: .leftTrigger
        case .rightTrigger: .rightTrigger
        }
    }

    // MARK: - Adaptive trigger (DualSense)

    @discardableResult
    func setAdaptiveTrigger(
        deviceID: String,
        side: AdaptiveTriggerSide,
        effect: AdaptiveTriggerEffect
    ) -> Bool {
        guard deviceID == self.deviceID,
              let controller = hub.controller(for: controllerID),
              let dualSense = controller.extendedGamepad as? GCDualSenseGamepad
        else { return false }

        let trigger = side == .left ? dualSense.leftTrigger : dualSense.rightTrigger
        func clamp(_ value: Float) -> Float { min(max(value, 0), 1) }

        switch effect {
        case .off:
            trigger.setModeOff()
        case let .feedback(startPosition, resistiveStrength):
            trigger.setModeFeedbackWithStartPosition(
                clamp(startPosition),
                resistiveStrength: clamp(resistiveStrength)
            )
        case let .weapon(startPosition, endPosition, resistiveStrength):
            let start = clamp(startPosition)
            guard start < 0.99 else { return false }
            let end = min(max(clamp(endPosition), start + 0.01), 1)
            trigger.setModeWeaponWithStartPosition(
                start,
                endPosition: end,
                resistiveStrength: clamp(resistiveStrength)
            )
        case let .vibration(startPosition, amplitude, frequency):
            trigger.setModeVibrationWithStartPosition(
                clamp(startPosition),
                amplitude: clamp(amplitude),
                frequency: clamp(frequency)
            )
        case let .slopeFeedback(startPosition, endPosition, startStrength, endStrength):
            let start = clamp(startPosition)
            guard start < 0.99 else { return false }
            let end = min(max(clamp(endPosition), start + 0.01), 1)
            trigger.setModeSlopeFeedback(
                startPosition: start,
                endPosition: end,
                startStrength: clamp(startStrength),
                endStrength: clamp(endStrength)
            )
        }

        appliedAdaptiveTriggerSides.insert(side)
        return true
    }

    private func clearAppliedAdaptiveTriggers() {
        guard !appliedAdaptiveTriggerSides.isEmpty else { return }
        if let controller = hub.controller(for: controllerID),
           let dualSense = controller.extendedGamepad as? GCDualSenseGamepad {
            for side in appliedAdaptiveTriggerSides {
                (side == .left ? dualSense.leftTrigger : dualSense.rightTrigger).setModeOff()
            }
        }
        appliedAdaptiveTriggerSides.removeAll()
    }

    // MARK: - Lightbar

    @discardableResult
    func setLightbarColor(deviceID: String, color: LightbarColor?) -> Bool {
        guard deviceID == self.deviceID,
              let controller = hub.controller(for: controllerID),
              let light = controller.light
        else { return false }

        if lightbarControllerID != controllerID {
            originalLightColor = light.color
            lightbarControllerID = controllerID
        }

        if let color {
            light.color = GCColor(
                red: min(max(color.red, 0), 1),
                green: min(max(color.green, 0), 1),
                blue: min(max(color.blue, 0), 1)
            )
        } else if let originalLightColor {
            light.color = originalLightColor
        } else {
            light.color = GCColor(red: 0, green: 0, blue: 1)
        }
        return true
    }

    private func restoreLightbar() {
        guard lightbarControllerID == controllerID else { return }
        if let controller = hub.controller(for: controllerID),
           let light = controller.light,
           let originalLightColor {
            light.color = originalLightColor
        }
        lightbarControllerID = nil
        originalLightColor = nil
    }
}
