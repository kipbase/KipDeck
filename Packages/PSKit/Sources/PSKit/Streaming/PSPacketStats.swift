import Foundation

/// Accumulates video packet receive/loss counts between congestion reports,
/// mirroring Chiaki's packetstats + congestioncontrol behavior.
final class PSPacketStats: @unchecked Sendable {
    private let lock = NSLock()
    private var generationReceived: UInt64 = 0
    private var generationLost: UInt64 = 0

    func pushGeneration(received: Int, lost: Int) {
        guard received > 0 || lost > 0 else { return }
        lock.withLock {
            generationReceived &+= UInt64(max(0, received))
            generationLost &+= UInt64(max(0, lost))
        }
    }

    func take() -> (received: UInt64, lost: UInt64) {
        lock.withLock {
            let result = (generationReceived, generationLost)
            generationReceived = 0
            generationLost = 0
            return result
        }
    }
}
