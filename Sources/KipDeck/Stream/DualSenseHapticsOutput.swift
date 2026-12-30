import AudioToolbox
import CoreAudio
import Foundation
import PSKit

/// Plays PS5 raw haptics PCM on a wired DualSense controller's USB audio
/// interface (the same route Chiaki uses on macOS).
///
/// The DualSense exposes a 4-channel output device through CoreAudio: channels 2
/// and 3 drive the left and right haptic actuators. macOS only exposes this audio
/// interface for a wired controller (Bluetooth haptics are not available through
/// CoreAudio). If the device is missing, `receive(_:)` returns false so callers
/// can fall back to regular controller rumble.
final class DualSenseHapticsPlayer: @unchecked Sendable {
    private let stateLock = NSLock()
    private let ringLock = NSLock()
    private let queue = DispatchQueue(label: "com.kipbase.KipDeck.ps-haptics-output", qos: .userInteractive)

    private var enabled = true
    private var active = false
    private var opening = false
    private var lastAttempt: CFTimeInterval = 0
    private var audioUnit: AudioUnit?
    private var loggedUnavailable = false

    private var resampler = PSDualSenseHapticsResampler()
    private let capacityFrames = 4_800 // 100 ms at 48 kHz
    private let maximumQueuedFrames = 2_880 // 60 ms, matching Chiaki's cap
    private var ring = [Int16](repeating: 0, count: 4_800 * 4)
    private var headFrame = 0
    private var queuedFrames = 0

    init() {
        ring = [Int16](repeating: 0, count: capacityFrames * 4)
    }

    deinit {
        if let unit = audioUnit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
        }
    }

    var isEnabled: Bool {
        stateLock.withLock { enabled }
    }

    func setEnabled(_ value: Bool) {
        stateLock.withLock { enabled = value }
        if !value {
            ringLock.withLock { clearRingLocked() }
        }
    }

    /// Feeds one raw PS5 haptics frame (stereo Int16 LE, 3000 Hz).
    /// Returns true when raw haptics output consumed it.
    func receive(_ data: Data) -> Bool {
        let (isEnabled, isActive) = stateLock.withLock { (enabled, active) }
        guard isEnabled else { return false }
        guard isActive else {
            scheduleOpenIfNeeded()
            return false
        }
        appendRawHaptics(data)
        return true
    }

    func stop() {
        stateLock.withLock {
            active = false
            opening = false
            lastAttempt = 0
        }
        queue.async { [weak self] in
            self?.closeAudioUnit()
            self?.ringLock.withLock {
                self?.clearRingLocked()
                self?.resampler.reset()
            }
            self?.stateLock.withLock {
                self?.loggedUnavailable = false
            }
        }
    }

    private func scheduleOpenIfNeeded() {
        let now = ProcessInfo.processInfo.systemUptime
        let shouldOpen = stateLock.withLock { () -> Bool in
            guard !active, !opening else { return false }
            if now - lastAttempt < 2 { return false }
            lastAttempt = now
            opening = true
            return true
        }
        guard shouldOpen else { return }
        queue.async { [weak self] in
            self?.openAudioUnit()
        }
    }

    private func logOnce(_ message: String) {
        let shouldLog = stateLock.withLock { () -> Bool in
            defer { loggedUnavailable = true }
            return !loggedUnavailable
        }
        if shouldLog {
            print("[KipDeck] \(message)")
        }
    }

    private func openAudioUnit() {
        defer {
            stateLock.withLock { opening = false }
        }
        guard let device = AudioOutputDevices.dualSenseOutputDevice() else {
            logOnce("DualSense USB audio device not found; using rumble fallback for PS5 haptics")
            return
        }

        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &description) else { return }
        var created: AudioUnit?
        guard AudioComponentInstanceNew(component, &created) == noErr, let unit = created else {
            logOnce("Could not create DualSense haptics output unit")
            return
        }

        var deviceID = device.id
        var status = AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else {
            logOnce("Could not bind DualSense haptics audio device (status \(status))")
            AudioComponentInstanceDispose(unit)
            return
        }

        var format = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 4,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        status = AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            0,
            &format,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        )
        guard status == noErr else {
            logOnce("DualSense haptics needs a quadrophonic output device; configure it in Audio MIDI Setup (status \(status))")
            AudioComponentInstanceDispose(unit)
            return
        }

        var callback = AURenderCallbackStruct(
            inputProc: Self.renderCallback,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        status = AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input,
            0,
            &callback,
            UInt32(MemoryLayout<AURenderCallbackStruct>.size)
        )
        guard status == noErr else {
            logOnce("Could not install DualSense haptics render callback (status \(status))")
            AudioComponentInstanceDispose(unit)
            return
        }

        status = AudioUnitInitialize(unit)
        guard status == noErr else {
            logOnce("Could not initialize DualSense haptics output unit (status \(status))")
            AudioComponentInstanceDispose(unit)
            return
        }
        status = AudioOutputUnitStart(unit)
        guard status == noErr else {
            logOnce("Could not start DualSense haptics output unit (status \(status))")
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            return
        }

        stateLock.withLock {
            audioUnit = unit
            active = true
            loggedUnavailable = false
        }
        print("[KipDeck] DualSense raw haptics output started on \(device.name)")
    }

    private func closeAudioUnit() {
        let unit = stateLock.withLock { () -> AudioUnit? in
            let current = audioUnit
            audioUnit = nil
            active = false
            return current
        }
        guard let unit else { return }
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }

    private func appendRawHaptics(_ data: Data) {
        ringLock.lock()
        let pcm = resampler.process(stereoPCM: data)
        ringLock.unlock()
        appendQuadPCM(pcm)
    }

    private func appendQuadPCM(_ pcm: Data) {
        let sampleCount = pcm.count / MemoryLayout<Int16>.size
        let frames = sampleCount / 4
        guard frames > 0 else { return }

        let samples: [Int16] = pcm.withUnsafeBytes { raw in
            (0..<(frames * 4)).map { index in
                Int16(littleEndian: raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))
            }
        }

        ringLock.lock()
        for frame in 0..<frames {
            if queuedFrames == capacityFrames {
                headFrame = (headFrame + 1) % capacityFrames
                queuedFrames -= 1
            }
            let tail = (headFrame + queuedFrames) % capacityFrames
            let destination = tail * 4
            let source = frame * 4
            ring[destination] = samples[source]
            ring[destination + 1] = samples[source + 1]
            ring[destination + 2] = samples[source + 2]
            ring[destination + 3] = samples[source + 3]
            queuedFrames += 1
        }
        if queuedFrames > maximumQueuedFrames {
            let drop = queuedFrames - maximumQueuedFrames
            headFrame = (headFrame + drop) % capacityFrames
            queuedFrames -= drop
        }
        ringLock.unlock()
    }

    private func clearRingLocked() {
        headFrame = 0
        queuedFrames = 0
    }

    private static let renderCallback: AURenderCallback = {
        inRefCon, ioActionFlags, _, _, inNumberFrames, ioData in
        let player = Unmanaged<DualSenseHapticsPlayer>.fromOpaque(inRefCon).takeUnretainedValue()
        return player.render(frameCount: Int(inNumberFrames), actionFlags: ioActionFlags, ioData: ioData)
    }

    private func render(
        frameCount: Int,
        actionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        ioData: UnsafeMutablePointer<AudioBufferList>?
    ) -> OSStatus {
        guard frameCount > 0, let ioData else { return noErr }
        let buffers = UnsafeMutableAudioBufferListPointer(ioData)
        guard let buffer = buffers.first, let raw = buffer.mData else { return noErr }
        let output = raw.bindMemory(to: Int16.self, capacity: frameCount * 4)

        ringLock.lock()
        let available = min(frameCount, queuedFrames)
        if available > 0 {
            for frame in 0..<available {
                let source = ((headFrame + frame) % capacityFrames) * 4
                let destination = frame * 4
                output[destination] = ring[source]
                output[destination + 1] = ring[source + 1]
                output[destination + 2] = ring[source + 2]
                output[destination + 3] = ring[source + 3]
            }
            headFrame = (headFrame + available) % capacityFrames
            queuedFrames -= available
        }
        ringLock.unlock()

        if available < frameCount {
            for frame in available..<frameCount {
                let destination = frame * 4
                output[destination] = 0
                output[destination + 1] = 0
                output[destination + 2] = 0
                output[destination + 3] = 0
            }
            if available == 0 {
                actionFlags.pointee.insert(.unitRenderAction_OutputIsSilence)
            }
        }
        return noErr
    }
}