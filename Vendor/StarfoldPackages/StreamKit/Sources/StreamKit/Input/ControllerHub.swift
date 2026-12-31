//
//  ControllerHub.swift
//  StreamKit
//
//  Created by Jiawen Sun on 2026/11/12.
//

import CoreHaptics
import Foundation
import GameController
import Observation
import os

@MainActor
@Observable
public final class ControllerHub {
    public let gamepadRouter: GamepadRouter
    public let xboxButtonSettings: XboxButtonSettings

    public var isDeviceRumbleEnabled = false
    public private(set) var isExtendedInputEnabled = false

    public private(set) var connectedControllers: [ConnectedController] = []
    public private(set) var isRoutingToGame: Bool
    public private(set) var activeInput: ActiveInput = .touch

    private let inputDestination: ControllerInputDestination
    private let inputQueue: DispatchQueue
    private let touchControllerCategory: String?
    private let log = Logger(category: .controllers)

    private var controllerSlots: [ObjectIdentifier: UInt8] = [:]
    private var controllers: [ObjectIdentifier: GCController] = [:]
    private var readingContexts: [ObjectIdentifier: ControllerReadingContext] = [:]
    private var touchControllerID: ObjectIdentifier?
    private var rumblePlayers: [ObjectIdentifier: RumblePlayer] = [:]
    private var deviceRumble: RumblePlayer?
    private var observers: [NSObjectProtocol] = []
    private let stateObservers = ControllerStateObserverRegistry()
    private var controllersObservers: [UUID: ControllersObserver] = [:]

    public init(controllerRouting: ControllerRouting, touchControllerCategory: String? = nil) {
        let gamepadRouter = GamepadRouter(controllerRouting: controllerRouting)
        let inputQueue = DispatchQueue(label: "StreamKit.controllers", qos: .userInteractive)
        self.gamepadRouter = gamepadRouter
        xboxButtonSettings = XboxButtonSettings()
        self.inputQueue = inputQueue
        self.touchControllerCategory = touchControllerCategory

        switch controllerRouting {
        case .direct:
            inputDestination = .router(gamepadRouter)
            isRoutingToGame = true
        case .gated:
            inputDestination = .gated(
                GatedControllerInput(inputQueue: inputQueue, gamepadRouter: gamepadRouter)
            )
            isRoutingToGame = false
        }

        GCController.shouldMonitorBackgroundEvents = true

        observeActiveInput()

        observeConnections()

        syncControllers()

        GCController.startWirelessControllerDiscovery {}
    }

    private func observeActiveInput() {
        gamepadRouter.setActiveInputHandler { [weak self] input in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.activeInput = input }
            }
        }
    }

    private func observeConnections() {
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            let observer = NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncControllers() }
            }
            observers.append(observer)
        }
    }

    private func syncControllers() {
        let current = GCController.controllers()
        let currentIDs = Set(current.map(ObjectIdentifier.init))

        for id in controllerSlots.keys where !currentIDs.contains(id) {
            detach(id)
        }

        if let touchControllerID, !currentIDs.contains(touchControllerID) {
            detachTouchController()
        }

        for controller in current {
            attach(controller)
            refreshBatteryLevel(of: controller)
        }

        xboxButtonSettings.setControllerConnected(!controllerSlots.isEmpty)

        notifyControllersChanged()
    }

    private func detach(_ id: ObjectIdentifier) {
        guard let slot = controllerSlots.removeValue(forKey: id) else { return }

        controllers[id] = nil
        readingContexts.removeValue(forKey: id)?.motion?.sensorsActive = false
        rumblePlayers[id]?.stop()
        rumblePlayers[id] = nil

        connectedControllers.removeAll { $0.id == id }

        let inputDestination = inputDestination
        inputQueue.async {
            inputDestination.update(slot: slot, state: nil)
        }

        if controllerSlots.isEmpty {
            gamepadRouter.use(.touch)
        }
    }

    private func detachTouchController() {
        touchControllerID = nil

        let inputDestination = inputDestination
        inputQueue.async {
            inputDestination.updateTouch(nil)
        }
    }

    private func attach(_ controller: GCController) {
        let isTouchController = controller.productCategory == touchControllerCategory

        if isTouchController {
            attachTouchController(controller)
        } else {
            attachPhysicalController(controller)
        }
    }

    private func attachTouchController(_ controller: GCController) {
        let id = ObjectIdentifier(controller)
        guard touchControllerID != id else { return }

        touchControllerID = id

        controller.handlerQueue = inputQueue

        let profile = controller.physicalInputProfile
        let inputDestination = inputDestination
        profile.valueDidChangeHandler = { @Sendable profile, _ in
            inputDestination.updateTouch(GamepadState(reading: profile))
        }

        nonisolated(unsafe) let initialProfile = profile
        inputQueue.async {
            inputDestination.attachTouch(initialProfile)
        }

        log.info("Touch controller attached to slot 0")
    }

    private func attachPhysicalController(_ controller: GCController) {
        let id = ObjectIdentifier(controller)
        guard let gamepad = controller.extendedGamepad,
            controllerSlots[id] == nil,
            let slot = freeSlot()
        else { return }

        controllerSlots[id] = slot
        controllers[id] = controller

        startReading(gamepad, of: controller, slot: slot)

        if let player = RumblePlayer(controller: controller) {
            rumblePlayers[id] = player
        }

        listConnected(controller, slot: slot)

        deviceRumble?.stop()

        gamepadRouter.use(.controller)

        log.info("Controller \(controller.vendorName ?? "?") → slot \(slot)")
    }

    private func freeSlot() -> UInt8? {
        let used = Set(controllerSlots.values)
        let slotCount: UInt8 = 4

        return (0..<slotCount).first { !used.contains($0) }
    }

    private func startReading(
        _ gamepad: GCExtendedGamepad,
        of controller: GCController,
        slot: UInt8
    ) {
        inputDestination.prepare(gamepad)

        controller.handlerQueue = inputQueue

        let context = ControllerReadingContext(
            controllerID: ObjectIdentifier(controller),
            slot: slot,
            destination: inputDestination,
            gamepad: gamepad,
            motion: controller.motion,
            stateObservers: stateObservers
        )
        readingContexts[ObjectIdentifier(controller)] = context
        context.installHandlers()
        controller.motion?.sensorsActive = isExtendedInputEnabled

        inputQueue.async {
            context.attachInitialState()
        }
    }

    private func listConnected(_ controller: GCController, slot: UInt8) {
        let entry = ConnectedController(
            id: ObjectIdentifier(controller),
            slot: slot,
            name: controller.vendorName ?? "Controller",
            batteryLevel: reportedBatteryLevel(of: controller)
        )
        connectedControllers.append(entry)
        connectedControllers.sort { $0.slot < $1.slot }
    }

    /// GameController reports 0 while the battery level is still unknown (or unavailable),
    /// which should not be shown as a real 0% charge.
    private func reportedBatteryLevel(of controller: GCController) -> Float? {
        guard let battery = controller.battery,
            battery.batteryState != .unknown,
            battery.batteryLevel > 0
        else { return nil }

        return battery.batteryLevel
    }

    private func refreshBatteryLevel(of controller: GCController) {
        let id = ObjectIdentifier(controller)
        guard let index = connectedControllers.firstIndex(where: { $0.id == id }) else { return }
        connectedControllers[index].batteryLevel = reportedBatteryLevel(of: controller)
    }

    public func checkControllers() {
        syncControllers()
    }

    // MARK: - Host integration (embedded controller tester)

    /// Called on the controller input queue for every fresh input sample of an attached controller.
    public typealias ControllerStateObserver = @Sendable (_ controllerID: ConnectedController.ID, _ state: GamepadState) -> Void

    /// Called on the main actor whenever the connected-controller list or its metadata changes.
    public typealias ControllersObserver = @MainActor (_ controllers: [ConnectedController]) -> Void

    /// The `GCController` backing a connected controller while it stays attached.
    public func controller(for id: ConnectedController.ID) -> GCController? {
        controllers[id]
    }

    /// Registers a raw state observer without taking over `GCController` input handlers.
    /// Returns a token used to remove the observer again.
    public func addStateObserver(_ observer: @escaping ControllerStateObserver) -> UUID {
        stateObservers.add(observer)
    }

    public func removeStateObserver(_ token: UUID) {
        stateObservers.remove(token)
    }

    /// Registers a connected-controller list observer. The observer is invoked immediately
    /// with the current list and again on every connect / disconnect / metadata refresh.
    public func addControllersObserver(_ observer: @escaping ControllersObserver) -> UUID {
        let token = UUID()
        controllersObservers[token] = observer
        observer(connectedControllers)
        return token
    }

    public func removeControllersObserver(_ token: UUID) {
        controllersObservers[token] = nil
    }

    private func notifyControllersChanged() {
        guard !controllersObservers.isEmpty else { return }
        let snapshot = connectedControllers
        for observer in controllersObservers.values {
            observer(snapshot)
        }
    }

    /// Actuator locations the given controller can drive independently.
    public func supportedRumbleLocations(for controllerID: ConnectedController.ID) -> Set<RumbleLocation> {
        guard let player = rumblePlayers[controllerID] else { return [] }
        let localities = player.supportedLocalities
        guard !localities.isEmpty else { return [] }

        var locations: Set<RumbleLocation> = [.whole]
        if localities.contains(.leftHandle) { locations.insert(.leftHandle) }
        if localities.contains(.rightHandle) { locations.insert(.rightHandle) }
        if localities.contains(.leftTrigger) { locations.insert(.leftTrigger) }
        if localities.contains(.rightTrigger) { locations.insert(.rightTrigger) }
        return locations
    }

    /// Plays a test vibration on one controller at one actuator location.
    @discardableResult
    public func playRumble(
        controllerID: ConnectedController.ID,
        location: RumbleLocation,
        intensity: Float,
        duration: Duration
    ) -> Bool {
        guard let player = rumblePlayers[controllerID] else { return false }

        switch location {
        case .whole:
            let effect = VibrationEffect(
                gamepadIndex: controllerSlots[controllerID] ?? 0,
                leftMotor: intensity,
                rightMotor: intensity,
                leftTrigger: 0,
                rightTrigger: 0,
                duration: duration
            )
            player.play(effect)
            return true
        case .leftHandle, .rightHandle, .leftTrigger, .rightTrigger:
            return player.play(locality: location.locality, intensity: intensity, duration: duration)
        }
    }

    public func stopRumble(controllerID: ConnectedController.ID, location: RumbleLocation) {
        guard let player = rumblePlayers[controllerID] else { return }

        switch location {
        case .whole:
            player.stop()
        case .leftHandle, .rightHandle, .leftTrigger, .rightTrigger:
            player.stop(locality: location.locality)
        }
    }

    /// Enables DualSense touchpad/motion capture only while a destination that
    /// consumes extended input (PlayStation Remote Play) is active.
    public func setExtendedInputEnabled(_ enabled: Bool) {
        guard isExtendedInputEnabled != enabled else { return }
        isExtendedInputEnabled = enabled

        let contexts = Array(readingContexts.values)
        for context in contexts {
            context.motion?.sensorsActive = enabled
        }

        inputQueue.async {
            for context in contexts {
                context.publish()
            }
        }
    }

    public func routeInput(toGame isPlaying: Bool) {
        guard case .gated(let input) = inputDestination else { return }

        isRoutingToGame = isPlaying

        if !isPlaying {
            stopRumble()
        }

        input.setPlaying(isPlaying)
    }

    public func useTouchControls() {
        gamepadRouter.use(.touch)
    }

    public func playRumble(_ effect: VibrationEffect) {
        let target = RumbleTarget(
            effect: effect,
            controllerSlots: Set(controllerSlots.values),
            isDeviceRumbleEnabled: isDeviceRumbleEnabled
        )

        switch target {
        case .controllers(let slot): playOnControllers(effect, slot: slot)
        case .device: deviceRumblePlayer()?.play(effect)
        case .nowhere: break
        }
    }

    private func playOnControllers(_ effect: VibrationEffect, slot: UInt8) {
        for (id, controllerSlot) in controllerSlots where controllerSlot == slot {
            rumblePlayers[id]?.play(effect)
        }
    }

    private func deviceRumblePlayer() -> RumblePlayer? {
        if deviceRumble == nil {
            deviceRumble = RumblePlayer(device: CHHapticEngine.capabilitiesForHardware())
        }

        return deviceRumble
    }

    /// Plays a short continuous rumble using only the left and right main motors.
    /// Repeated calls replace the previous pattern, which lets a stream feed
    /// continuously updated haptic intensities at a modest rate.
    public func playRumble(
        slot: UInt8,
        leftMotor: Float,
        rightMotor: Float,
        duration: Duration
    ) {
        let effect = VibrationEffect(
            gamepadIndex: slot,
            leftMotor: min(1, max(0, leftMotor)),
            rightMotor: min(1, max(0, rightMotor)),
            leftTrigger: 0,
            rightTrigger: 0,
            duration: duration
        )
        playRumble(effect)
    }

    public func testRumble(slot: UInt8) {
        let effect = VibrationEffect(
            gamepadIndex: slot,
            leftMotor: 0.8,
            rightMotor: 0.6,
            leftTrigger: 0.4,
            rightTrigger: 0.4,
            duration: .milliseconds(400)
        )
        playRumble(effect)
    }

    public func stopRumble() {
        for player in rumblePlayers.values {
            player.stop()
        }

        deviceRumble?.stop()
    }

    /// Applies PS5 adaptive-trigger effects to the DualSense assigned to player 1.
    /// Controllers that do not support adaptive triggers are ignored.
    public func applyTriggerEffects(_ effects: GamepadTriggerEffects) {
        for context in readingContexts.values where context.slot == 0 {
            guard let dualSense = context.gamepad as? GCDualSenseGamepad else { continue }
            DualSenseTriggerEffectMapper.apply(effects, to: dualSense)
        }
    }

    /// Turns adaptive-trigger effects off on every connected DualSense.
    public func clearTriggerEffects() {
        for context in readingContexts.values {
            guard let dualSense = context.gamepad as? GCDualSenseGamepad else { continue }
            DualSenseTriggerEffectMapper.apply(.off, to: dualSense)
        }
    }
}

private final class ControllerStateObserverRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var observers: [UUID: ControllerHub.ControllerStateObserver] = [:]

    func add(_ observer: @escaping ControllerHub.ControllerStateObserver) -> UUID {
        let token = UUID()
        lock.withLock { observers[token] = observer }
        return token
    }

    func remove(_ token: UUID) {
        lock.withLock { observers[token] = nil }
    }

    func notify(_ controllerID: ObjectIdentifier, state: GamepadState) {
        let current = lock.withLock { Array(observers.values) }
        guard !current.isEmpty else { return }
        for observer in current {
            observer(controllerID, state)
        }
    }
}

private final class ControllerReadingContext: @unchecked Sendable {
    let controllerID: ObjectIdentifier
    let slot: UInt8
    let destination: ControllerInputDestination
    let gamepad: GCExtendedGamepad
    let motion: GCMotion?
    let stateObservers: ControllerStateObserverRegistry

    init(
        controllerID: ObjectIdentifier,
        slot: UInt8,
        destination: ControllerInputDestination,
        gamepad: GCExtendedGamepad,
        motion: GCMotion?,
        stateObservers: ControllerStateObserverRegistry
    ) {
        self.controllerID = controllerID
        self.slot = slot
        self.destination = destination
        self.gamepad = gamepad
        self.motion = motion
        self.stateObservers = stateObservers
    }

    func attachInitialState() {
        destination.attach(slot: slot, gamepad: gamepad)
        publish()
    }

    func installHandlers() {
        gamepad.valueChangedHandler = { @Sendable [weak self] _, _ in
            self?.publish()
        }

        if let dualSense = gamepad as? GCDualSenseGamepad {
            installTouchpadHandlers(
                button: dualSense.touchpadButton,
                primary: dualSense.touchpadPrimary,
                secondary: dualSense.touchpadSecondary
            )
        } else if let dualShock = gamepad as? GCDualShockGamepad {
            installTouchpadHandlers(
                button: dualShock.touchpadButton,
                primary: dualShock.touchpadPrimary,
                secondary: dualShock.touchpadSecondary
            )
        }

        motion?.valueChangedHandler = { @Sendable [weak self] _ in
            self?.publish()
        }
    }

    func publish() {
        let state = GamepadState(reading: gamepad, motion: motion)
        destination.update(slot: slot, state: state)
        stateObservers.notify(controllerID, state: state)
    }

    private func installTouchpadHandlers(
        button: GCControllerButtonInput?,
        primary: GCControllerDirectionPad?,
        secondary: GCControllerDirectionPad?
    ) {
        button?.valueChangedHandler = { @Sendable [weak self] _, _, _ in
            self?.publish()
        }
        primary?.valueChangedHandler = { @Sendable [weak self] _, _, _ in
            self?.publish()
        }
        secondary?.valueChangedHandler = { @Sendable [weak self] _, _, _ in
            self?.publish()
        }
    }
}
