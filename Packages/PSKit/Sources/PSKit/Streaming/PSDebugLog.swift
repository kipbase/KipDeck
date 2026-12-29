import Foundation

/// Lightweight diagnostic log for real-console PS5 bring-up. Appends to /tmp so
/// failures can be inspected without attaching a debugger.
enum PSDebugLog {
    private static let lock = NSLock()
    private static let path = "/tmp/kipdeck-ps-debug.log"

    static func log(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let line = "[\(Date())] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: path) {
            if let handle = try? FileHandle(forWritingTo: URL(fileURLWithPath: path)) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            }
        } else {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }

    static func hex(_ data: Data) -> String {
        data.prefix(96).map { String(format: "%02x", $0) }.joined()
    }
}
