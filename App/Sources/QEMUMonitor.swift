import Foundation

/// Sends a command to QEMU's human monitor on its Unix socket and returns the
/// output once the "(qemu)" prompt comes back, so slow commands such as
/// savevm can be awaited.
enum QEMUMonitor {
    static func run(_ command: String, socket path: String, timeout: Duration = .seconds(10)) async -> String? {
        await Task.detached { runBlocking(command, path: path, timeout: timeout) }.value
    }

    private static func runBlocking(_ command: String, path: String, timeout: Duration) -> String? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return nil }

        let deadline = ContinuousClock.now + timeout
        guard readUntilPrompt(fd, deadline: deadline) != nil else { return nil }  // banner
        let line = Array((command + "\n").utf8)
        guard line.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == line.count else { return nil }
        guard let output = readUntilPrompt(fd, deadline: deadline) else { return nil }
        // Drop the echoed command line and terminal escapes.
        let text = output.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
        return text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst()
            .joined(separator: "\n")
            .replacingOccurrences(of: "(qemu) ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func readUntilPrompt(_ fd: Int32, deadline: ContinuousClock.Instant) -> String? {
        var data = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while ContinuousClock.now < deadline {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let remaining = deadline - ContinuousClock.now
            let ms = Int32(max(1, min(1000, remaining.components.seconds * 1000)))
            guard poll(&pfd, 1, ms) >= 0 else { return nil }
            guard pfd.revents != 0 else { continue }
            let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            guard n > 0 else { return nil }
            data += buffer[0..<n]
            if data.count >= 7, String(decoding: data.suffix(7), as: UTF8.self) == "(qemu) " {
                return String(decoding: data, as: UTF8.self)
            }
        }
        return nil
    }
}
