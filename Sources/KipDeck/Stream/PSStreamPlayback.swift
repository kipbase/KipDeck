import Foundation
import Observation
import PSKit
import QuartzCore
import StreamKit

private final class PSRendererVideoSink: PSVideoFrameSink, @unchecked Sendable {
    private let renderer: StreamRenderer

    init(renderer: StreamRenderer) {
        self.renderer = renderer
    }

    func receive(_ frame: PSVideoFrame) {
        renderer.render(
            frame.pixelBuffer,
            timing: DecodedFrameTiming(
                rtpTimestamp: UInt32(truncatingIfNeeded: frame.presentationTime.value),
                arrival: CACurrentMediaTime()
            )
        )
    }
}

@MainActor
@Observable
final class PSStreamPlayback {
    let console: PSConsole
    let renderer: StreamRenderer

    private(set) var phase: PSStreamPhase = .connecting
    private(set) var setupStage: PSStreamSetupStage = .preparingSession
    private(set) var hasFirstFrame = false
    private(set) var statistics = PSStreamStatistics()

    @ObservationIgnored private let session: PSStreamSession
    @ObservationIgnored private let onEnd: (String?) -> Void
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var isStopping = false

    var modelName: String {
        switch console.model {
        case .playStation5: "PlayStation 5"
        case .playStation4: "PlayStation 4"
        case .playStation4Pro: "PlayStation 4 Pro"
        }
    }

    init(
        console: PSConsole,
        renderer: StreamRenderer,
        quality: ConsoleQualityOption = .automatic,
        onEnd: @escaping (String?) -> Void
    ) throws {
        self.console = console
        self.renderer = renderer
        self.onEnd = onEnd
        self.session = try PSStreamSession(console: console, resolution: quality.playStationStreamResolution)
        session.setVideoSink(PSRendererVideoSink(renderer: renderer))
        renderer.notifyFirstFrame { [weak self] in
            Task { @MainActor in
                self?.hasFirstFrame = true
            }
        }
    }

    func start() {
        runTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.session.start()
                self.phase = .waitingForFirstFrame
                self.setupStage = self.session.setupStage
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                    let current = self.session.phase
                    self.phase = current
                    self.setupStage = self.session.setupStage
                    let currentStatistics = self.session.statistics
                    if currentStatistics != self.statistics {
                        self.statistics = currentStatistics
                    }
                    if case .failed(let error) = current {
                        self.finish(error: Self.message(for: error))
                        return
                    }
                    if let lastFrame = self.session.mostRecentFrameTime,
                       Date().timeIntervalSinceReferenceDate - lastFrame > 5 {
                        self.finish(error: "PlayStation 串流画面已中断。")
                        return
                    }
                }
            } catch {
                self.phase = .failed((error as? PSStreamError) ?? .connectionFailed(error.localizedDescription))
                self.finish(error: error.localizedDescription)
            }
        }
    }

    /// Entry point used by `ControllerHub.gamepadRouter`; safe to call from the input queue.
    nonisolated func receiveGamepad(slot: UInt8, state: GamepadState?) {
        guard slot == 0 else { return }
        session.send(state?.psControllerState() ?? .neutral)
    }

    func applyEnhancements(from settings: SettingsStore) {
        renderer.setEnhancements(
            RenderEnhancements(
                isUpscaling: settings.metalFXUpscalingEnabled,
                sharpening: Float(settings.sharpening),
                fit: .fit,
                isToneMappingHDR: false
            )
        )
    }

    func disconnect() {
        guard !isStopping else { return }
        isStopping = true
        runTask?.cancel()
        Task { [session] in
            await session.stop()
            await MainActor.run { [weak self] in
                self?.onEnd(nil)
            }
        }
    }

    private static func message(for error: PSStreamError) -> String {
        switch error {
        case .remotePlayEnded:
            return "主机端已结束远程游玩。"
        case .connectionFailed(let message):
            return message
        default:
            return "PlayStation 串流连接失败。"
        }
    }

    private func finish(error: String?) {
        guard !isStopping else { return }
        isStopping = true
        runTask?.cancel()
        Task { [session] in
            await session.stop()
            await MainActor.run { [weak self] in
                self?.onEnd(error)
            }
        }
    }
}


private extension ConsoleQualityOption {
    var playStationStreamResolution: PSStreamResolution {
        switch self {
        case .p720: .r720p
        case .p1080, .p1440, .automatic: .r1080p
        }
    }
}
