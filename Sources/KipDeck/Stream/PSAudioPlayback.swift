import AVFAudio
import CoreAudio
import Foundation
import PSKit

/// Plays decoded PS5 game audio through AVAudioEngine. Frames arrive as
/// interleaved signed 16-bit little-endian PCM and are converted to the
/// player node's float format on a serial audio queue.
///
/// The player also tracks how much audio is still queued ahead of the render
/// position (plus hardware output latency) so the video sink can delay frames
/// by the same amount and keep audio/video aligned.
final class PSAudioPlayer: PSAudioFrameSink, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.kipbase.KipDeck.ps-audio", qos: .userInteractive)
    private let stateLock = NSLock()
    private var active = true
    private var hasLatency = false
    private var smoothedLatency = 0.0
    private var volume: Float = 1
    private var outputDeviceUID: String?

    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    private var format: AVAudioFormat?
    private var scheduledFrames: Int64 = 0
    private var overflowLogged = false

    /// Hard cap on queued audio before stale buffers are dropped, matching
    /// Chiaki's "clear queue when it exceeds 3x buffer" safety valve.
    private static let maximumQueuedSeconds = 0.15

    func start() {
        stateLock.withLock { active = true }
    }

    /// Sets the stream volume in 0...1 and applies it to the output mixer.
    func setVolume(_ value: Float) {
        let clamped = min(1, max(0, value))
        stateLock.withLock { volume = clamped }
        queue.async { [weak self] in
            guard let self else { return }
            let current = self.stateLock.withLock { self.volume }
            self.engine?.mainMixerNode.outputVolume = current
        }
    }

    /// Selects a CoreAudio output device by UID; nil selects the system default.
    func setOutputDevice(uid: String?) {
        let normalized = uid?.isEmpty == true ? nil : uid
        let changed = stateLock.withLock { () -> Bool in
            guard outputDeviceUID != normalized else { return false }
            outputDeviceUID = normalized
            return true
        }
        guard changed else { return }
        queue.async { [weak self] in
            guard let self, let format = self.format else { return }
            let sampleRate = format.sampleRate
            let channels = Int(format.channelCount)
            self.cleanup()
            _ = self.rebuild(sampleRate: sampleRate, channels: channels)
        }
    }

    /// Current smoothed audio output latency in milliseconds, when playing.
    var audioLatencyMs: Double? {
        stateLock.withLock {
            guard active, hasLatency else { return nil }
            return smoothedLatency * 1000
        }
    }

    func receive(_ frame: PSAudioFrame) {
        guard !frame.pcm.isEmpty, frame.channelCount > 0, frame.sampleRate > 0 else { return }
        let isActive = stateLock.withLock { active }
        guard isActive else { return }
        let pcm = frame.pcm
        let sampleRate = frame.sampleRate
        let channels = frame.channelCount
        queue.async { [weak self] in
            guard let self, self.stateLock.withLock({ self.active }) else { return }
            self.enqueue(pcm: pcm, sampleRate: sampleRate, channels: channels)
        }
    }

    func stop() {
        stateLock.withLock { active = false }
        queue.async { [weak self] in
            self?.cleanup()
        }
    }

    /// Estimated time between receiving an audio frame and hearing it through
    /// the current output device. Video compensation is capped at roughly one
    /// 60 fps frame so we don't trade a little A/V skew for excessive input lag.
    func videoSyncDelay() -> Double {
        stateLock.withLock {
            guard active, hasLatency else { return 0 }
            return min(max(smoothedLatency, 0), Self.maximumVideoSyncDelay)
        }
    }

    private static let maximumVideoSyncDelay = 0.016

    private func enqueue(pcm: Data, sampleRate: Double, channels: Int) {
        let bytesPerFrame = channels * 2
        let frameCount = pcm.count / bytesPerFrame
        guard frameCount > 0 else { return }

        let needsRebuild = engine == nil
            || format == nil
            || format!.sampleRate != sampleRate
            || Int(format!.channelCount) != channels
            || engine?.isRunning != true
        if needsRebuild {
            guard rebuild(sampleRate: sampleRate, channels: channels) else { return }
        }
        guard let engine, let node, let format else { return }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
              let channelData = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(frameCount)

        pcm.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for frame in 0..<frameCount {
                for channel in 0..<channels {
                    let offset = (frame * channels + channel) * 2
                    let rawSample = UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
                    let sample = Int16(bitPattern: rawSample)
                    channelData[channel][frame] = Float(sample) / 32_768.0
                }
            }
        }

        let maximumFrames = Int64(sampleRate * Self.maximumQueuedSeconds)
        let queuedBefore = queuedFrames(node: node)
        if queuedBefore > maximumFrames {
            if !overflowLogged {
                print("[KipDeck] PS audio queue backlog \(Int(Double(queuedBefore) / sampleRate * 1000)) ms; dropping stale audio")
                overflowLogged = true
            }
            node.stop()
            scheduledFrames = 0
        } else if queuedBefore < maximumFrames / 2 {
            overflowLogged = false
        }

        if !engine.isRunning {
            try? engine.start()
        }
        node.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        scheduledFrames += Int64(frameCount)
        if !node.isPlaying {
            node.play()
        }
        updateLatency(node: node, sampleRate: sampleRate)
    }

    private func queuedFrames(node: AVAudioPlayerNode) -> Int64 {
        guard let renderTime = node.lastRenderTime,
              renderTime.isSampleTimeValid,
              let playerTime = node.playerTime(forNodeTime: renderTime),
              playerTime.isSampleTimeValid
        else { return scheduledFrames }
        // A negative sampleTime means the player has not reached sample 0 yet;
        // those pending frames still contribute to how long new audio waits.
        return max(0, scheduledFrames - playerTime.sampleTime)
    }

    private func updateLatency(node: AVAudioPlayerNode, sampleRate: Double) {
        let queuedFrames = queuedFrames(node: node)
        let queuedSeconds = Double(queuedFrames) / sampleRate
        // Fetch every time: the value changes when the output device changes.
        let deviceLatency = max(0, node.outputPresentationLatency)
        let target = min(max(queuedSeconds + deviceLatency, 0), 0.25)
        stateLock.withLock {
            if !hasLatency {
                smoothedLatency = target
                hasLatency = true
            } else {
                smoothedLatency += (target - smoothedLatency) * 0.12
            }
        }
    }

    private func rebuild(sampleRate: Double, channels: Int) -> Bool {
        cleanup()
        guard let newFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: AVAudioChannelCount(channels),
            interleaved: false
        ) else { return false }
        let newEngine = AVAudioEngine()
        let selectedUID = stateLock.withLock { outputDeviceUID }
        if let selectedUID,
           let deviceID = AudioOutputDevices.deviceID(forUID: selectedUID),
           let audioUnit = newEngine.outputNode.audioUnit
        {
            var currentDevice = deviceID
            let status = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &currentDevice,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            if status != noErr {
                print("[KipDeck] PS audio output device selection failed (status \(status))")
            }
        }
        let newNode = AVAudioPlayerNode()
        newEngine.attach(newNode)
        newEngine.connect(newNode, to: newEngine.mainMixerNode, format: newFormat)
        newEngine.mainMixerNode.outputVolume = stateLock.withLock { volume }
        newEngine.prepare()
        do {
            try newEngine.start()
        } catch {
            print("[KipDeck] PS audio engine start failed: \(error)")
            return false
        }
        engine = newEngine
        node = newNode
        format = newFormat
        scheduledFrames = 0
        return true
    }

    private func cleanup() {
        node?.stop()
        engine?.stop()
        node = nil
        engine = nil
        format = nil
        scheduledFrames = 0
        overflowLogged = false
        stateLock.withLock {
            hasLatency = false
            smoothedLatency = 0
        }
    }
}