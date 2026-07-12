import Foundation

/// Lightweight append-only diagnostic logger. Writes to
/// ~/Library/Logs/ClaudeUsageBar/debug.log so failures in the cookie/keychain
/// path (which are otherwise swallowed) can be inspected after the fact.
enum Diag {
    static var logPath: String {
        let dir = (NSHomeDirectory() as NSString)
            .appendingPathComponent("Library/Logs/ClaudeUsageBar")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return (dir as NSString).appendingPathComponent("debug.log")
    }

    private static let queue = DispatchQueue(label: "claudeusagebar.diag")

    static func log(_ message: String) {
        queue.sync {
            let line = "[\(Self.stamp())] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }
            let path = logPath
            if let handle = FileHandle(forWritingAtPath: path) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: URL(fileURLWithPath: path))
            }
        }
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: Date())
    }
}
