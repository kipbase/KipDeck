import Foundation

/// Port of Chiaki's frameprocessor.c: stores source/FEC units of a video frame,
/// reconstructs missing source units with Cauchy FEC, and emits the Annex B payload.
final class PSFrameProcessor {
    enum FlushResult {
        case success
        case fecSuccess
        case fecFailed
        case failed
    }

    private var frameBuffer: [UInt8] = []
    private var unitSizes: [Int] = []
    private var bufSizePerUnit = 0
    private var bufStridePerUnit = 0
    private(set) var unitsSourceExpected = 0
    private(set) var unitsFECExpected = 0
    private(set) var unitsSourceReceived = 0
    private(set) var unitsFECReceived = 0

    var flushPossible: Bool {
        unitsSourceReceived + unitsFECReceived >= unitsSourceExpected
    }

    func reportPacketStats(into stats: PSPacketStats) {
        let received = unitsSourceReceived + unitsFECReceived
        let expected = unitsSourceExpected + unitsFECExpected
        stats.pushGeneration(received: received, lost: max(0, expected - received))
    }

    func allocateFrame(for packet: PSTakionAVPacket) -> Bool {
        let total = Int(packet.unitsInFrameTotal)
        let fec = Int(packet.unitsInFrameFEC)
        guard total >= fec else { return false }
        unitsSourceExpected = max(0, total - fec)
        unitsFECExpected = max(1, fec)
        unitsSourceReceived = 0
        unitsFECReceived = 0

        let packetData = [UInt8](packet.data)
        bufSizePerUnit = packetData.count
        if packet.isVideo && Int(packet.unitIndex) < unitsSourceExpected {
            guard packetData.count >= 2 else { return false }
            let padding = (Int(packetData[0]) << 8) | Int(packetData[1])
            bufSizePerUnit += padding
        }
        guard bufSizePerUnit > 0 else { return false }
        bufStridePerUnit = ((bufSizePerUnit + 0xf) / 0x10) * 0x10

        let slotsRequired = unitsSourceExpected + unitsFECExpected
        guard slotsRequired <= 512 else { return false }
        unitSizes = [Int](repeating: 0, count: slotsRequired)
        let totalBytes = slotsRequired * bufStridePerUnit
        if frameBuffer.count < totalBytes {
            frameBuffer = [UInt8](repeating: 0, count: totalBytes)
        } else {
            frameBuffer.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    memset(base, 0, totalBytes)
                }
            }
        }
        return true
    }

    func putUnit(_ packet: PSTakionAVPacket) -> Bool {
        let index = Int(packet.unitIndex)
        let total = Int(packet.unitsInFrameTotal)
        guard index < total, index < unitSizes.count else { return false }
        let data = [UInt8](packet.data)
        guard !data.isEmpty, data.count <= bufSizePerUnit else { return false }
        guard unitSizes[index] == 0 else { return false }

        unitSizes[index] = data.count
        let offset = index * bufStridePerUnit
        frameBuffer.replaceSubrange(offset..<(offset + data.count), with: data)
        if index < unitsSourceExpected {
            unitsSourceReceived += 1
        } else {
            unitsFECReceived += 1
        }
        return true
    }

    private func decodeFEC() -> Bool {
        let total = unitsSourceExpected + unitsFECExpected
        guard total > 0, unitSizes.count >= total else { return false }
        var erasures: [Int] = []
        for index in 0..<total where unitSizes[index] == 0 {
            erasures.append(index)
        }
        guard erasures.count <= unitsFECExpected else { return false }
        let success = PSFEC.decode(
            frameBuffer: &frameBuffer,
            unitSize: bufSizePerUnit,
            stride: bufStridePerUnit,
            k: unitsSourceExpected,
            m: unitsFECExpected,
            erasures: erasures
        )
        guard success else { return false }

        for index in erasures where index < unitsSourceExpected {
            let offset = index * bufStridePerUnit
            guard offset + 1 < frameBuffer.count else { continue }
            let padding = (Int(frameBuffer[offset]) << 8) | Int(frameBuffer[offset + 1])
            guard padding < bufSizePerUnit else { continue }
            unitSizes[index] = bufSizePerUnit - padding
        }
        return true
    }

    func flush() -> (result: FlushResult, data: Data) {
        guard unitsSourceExpected > 0, !unitSizes.isEmpty else {
            return (.failed, Data())
        }

        var result: FlushResult = .success
        if unitsSourceReceived < unitsSourceExpected {
            result = decodeFEC() ? .fecSuccess : .fecFailed
        }

        var output = [UInt8]()
        output.reserveCapacity(unitsSourceExpected * max(0, bufSizePerUnit - 2))
        for index in 0..<unitsSourceExpected {
            let size = unitSizes[index]
            guard size >= 2 else { continue }
            let sourceOffset = index * bufStridePerUnit
            let partSize = size - 2
            guard sourceOffset + 2 + partSize <= frameBuffer.count else { continue }
            output.append(contentsOf: frameBuffer[(sourceOffset + 2)..<(sourceOffset + 2 + partSize)])
        }
        return (result, Data(output))
    }
}
