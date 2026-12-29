import Darwin
import Foundation

/// Quick TCP reachability probe used to wait for a PS5's Remote Play port after wake-up.
public enum PSStreamProbe {
    public static func isStreamingPortOpen(
        host: String,
        port: UInt16 = 9295,
        timeoutMilliseconds: Int = 800
    ) -> Bool {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let addresses = try? PSSocket.resolve(host: trimmed, port: port, sockType: SOCK_STREAM) else {
            return false
        }
        for address in addresses {
            if let fd = try? PSSocket.connectTCP(address: address, timeoutMilliseconds: timeoutMilliseconds) {
                Darwin.close(fd)
                return true
            }
        }
        return false
    }
}
