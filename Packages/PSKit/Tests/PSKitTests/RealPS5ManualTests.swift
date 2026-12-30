import Foundation
import Testing
@testable import PSKit

private final class CountingSink: PSVideoFrameSink, @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    private var _first: PSVideoFrame?
    func receive(_ frame: PSVideoFrame) {
        lock.lock(); _count += 1; if _first == nil { _first = frame }; lock.unlock()
    }
    var count: Int { lock.lock(); defer { lock.unlock() }; return _count }
}

private final class HapticsCountingSink: PSHapticsFrameSink, @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    private var _sizes = Set<Int>()
    private var _maxAbs: Int = 0
    func receive(_ frame: PSHapticsFrame) {
        let samples = frame.data.withUnsafeBytes { raw -> [Int16] in
            Array(raw.bindMemory(to: Int16.self))
        }
        let peak = samples.map { abs(Int($0)) }.max() ?? 0
        lock.lock()
        _count += 1
        _sizes.insert(frame.data.count)
        _maxAbs = max(_maxAbs, peak)
        lock.unlock()
    }
    var count: Int { lock.lock(); defer { lock.unlock() }; return _count }
    var sizes: [Int] { lock.lock(); defer { lock.unlock() }; return _sizes.sorted() }
    var maxAbs: Int { lock.lock(); defer { lock.unlock() }; return _maxAbs }
}

@Test(.disabled(if: ProcessInfo.processInfo.environment["KIPDECK_REAL_PS5"] != "1"))
func realPS5StreamProbe() async throws {
    let url = URL(fileURLWithPath: "/tmp/ps5-console.json")
    let console = try JSONDecoder().decode(PSConsole.self, from: Data(contentsOf: url))
    let session = try PSStreamSession(console: console)
    let sink = CountingSink()
    let haptics = HapticsCountingSink()
    session.setVideoSink(sink)
    session.setHapticsSink(haptics)
    do {
        try await session.start()
        print("REAL_PS5: start returned phase=\(session.phase) stage=\(session.setupStage)")
    } catch {
        print("REAL_PS5: start failed: \(error)")
        await session.stop()
        throw error
    }
    let holdSeconds = Double(ProcessInfo.processInfo.environment["KIPDECK_REAL_PS5_HOLD_SECONDS"] ?? "0") ?? 0
    let iterations = holdSeconds > 0 ? Int(holdSeconds * 10) : 200
    for i in 0..<iterations {
        try await Task.sleep(for: .milliseconds(100))
        if sink.count > 0 || session.phase == .streaming || i % 10 == 0 {
            print("REAL_PS5: t=\(Double(i)/10)s phase=\(session.phase) stage=\(session.setupStage) frames=\(sink.count) haptics=\(haptics.count) sizes=\(haptics.sizes) peak=\(haptics.maxAbs) stats=\(session.statistics)")
        }
        if holdSeconds <= 0 && sink.count > 0 { break }
    }
    await session.stop()
    #expect(sink.count > 0)
}
