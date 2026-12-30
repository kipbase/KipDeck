import Foundation
import Observation
import StreamKit
import XboxKit

@MainActor
@Observable
final class StreamSession {
    let console: Console
    let renderer: StreamRenderer

    private(set) var phase: StreamPhase = .provisioning
    private(set) var startupStage: StreamStartupStage = .preparingConnection
    private(set) var statistics = StreamStatistics()
    private(set) var hasFirstFrame = false
    private(set) var isEnded = false
    private(set) var isStopping = false
    /// Whether the screen currently hosting the stream window supports HDR.
    private(set) var isHDRDisplayAvailable = false

    var modelName: String { console.modelName }

    @ObservationIgnored private let controller: StreamController
    @ObservationIgnored private let runtime: StreamRuntime
    @ObservationIgnored private let controllerHub: ControllerHub
    @ObservationIgnored private let rumbleEnabled: () -> Bool
    @ObservationIgnored private let onEnd: (StreamEndReason) -> Void
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private var runTask: Task<Void, Never>?

    var isStoppingOrEnded: Bool { isStopping || isEnded }

    init(
        console: Console,
        client: GSSVClient,
        target: StreamTarget,
        options: StreamOptions,
        account: XboxAccount,
        renderer: StreamRenderer,
        runtime: StreamRuntime,
        controllerHub: ControllerHub,
        rumbleEnabled: @escaping () -> Bool,
        onEnd: @escaping (StreamEndReason) -> Void
    ) {
        self.console = console
        self.renderer = renderer
        self.runtime = runtime
        self.controllerHub = controllerHub
        self.rumbleEnabled = rumbleEnabled
        self.onEnd = onEnd

        controller = StreamController(
            gssvClient: client,
            target: target,
            options: options,
            transferToken: { try await account.transferToken() }
        )
    }

    func start() {
        renderer.notifyFirstFrame { [weak self] in
            Task { @MainActor in
                self?.hasFirstFrame = true
            }
        }

        let controller = controller
        updatesTask = Task { [weak self] in
            for await update in controller.updates {
                guard let self else { break }
                self.handle(update)
            }
        }

        controllerHub.setExtendedInputEnabled(false)
        controllerHub.gamepadRouter.setDestination { [weak controller] slot, state in
            controller?.setGamepad(slot, state: state)
        }

        let renderer = renderer
        let runtime = runtime
        runTask = Task {
            await controller.start(sink: renderer, runtime: runtime)
        }
    }

    private func handle(_ update: StreamUpdate) {
        switch update {
        case .phase(let phase):
            self.phase = phase

            if case .ended(let reason) = phase, !isEnded {
                isEnded = true
                teardownInput()
                onEnd(reason)
            }
        case .startupStage(let stage):
            startupStage = stage
        case .statistics(let statistics):
            var snapshot = statistics
            snapshot.displayMs = renderer.displayLatencyMs
            snapshot.generatedFramesPerSecond = renderer.generatedFramesPerSecond
            snapshot.pictureEngine = renderer.pictureEngine
            snapshot.upscaledTo = renderer.upscaledTo
            snapshot.isToneMapped = renderer.isToneMapping
            self.statistics = snapshot
        case .vibration(let effect):
            if rumbleEnabled() {
                controllerHub.playRumble(effect)
            }
        case .videoSize, .dialog, .dialogDismissed, .touchControls, .runningTitle:
            break
        }
    }

    func setHDRDisplayAvailable(_ available: Bool, using settings: SettingsStore) {
        isHDRDisplayAvailable = available
        applyEnhancements(from: settings)
    }

    func applyEnhancements(from settings: SettingsStore) {
        renderer.setEnhancements(
            RenderEnhancements(
                isUpscaling: settings.metalFXUpscalingEnabled,
                sharpening: Float(settings.sharpening),
                fit: .fit,
                isToneMappingHDR: settings.hdrToneMappingEnabled && isHDRDisplayAvailable
            )
        )

        let frameGenerationEnabled = settings.frameGenerationEnabled && FrameGenerationSupport.isSupported
        renderer.setFrameGenerationEnabled(
            forThirtyFPSGames: frameGenerationEnabled,
            forSixtyFPSGames: frameGenerationEnabled
        )
    }

    private func teardownInput() {
        controllerHub.setExtendedInputEnabled(false)
        controllerHub.gamepadRouter.setDestination(nil)
        controllerHub.stopRumble()
    }

    func disconnect() {
        Task { await stop() }
    }

    func stop() async {
        guard !isStopping else { return }
        isStopping = true
        teardownInput()
        await controller.stop(reason: .userStopped)
    }

    /// Duration formatting helper for the waiting screen.
    func phaseDescription(_ l10n: AppLocalization) -> String {
        switch phase {
        case .provisioning: l10n.t("正在准备会话…")
        case .queued: l10n.t("正在排队…")
        case .connecting: l10n.t("正在连接主机…")
        case .streaming: l10n.t("已连接")
        case .ended: l10n.t("已断开")
        }
    }
}

extension Console {
    /// Xbox One family uses H.264 and is capped at 1080p in xHome streaming.
    var isXboxOneFamily: Bool {
        consoleType.lowercased().hasPrefix("xboxone")
    }

    var modelName: String {
        switch consoleType {
        case "XboxSeriesX": "XBOX Series X"
        case "XboxSeriesS": "XBOX Series S"
        case "XboxOneX": "XBOX One X"
        case "XboxOneS": "XBOX One S"
        case "XboxOne": "XBOX One"
        default: consoleType
        }
    }
}