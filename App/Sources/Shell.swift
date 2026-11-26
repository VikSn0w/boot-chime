import Foundation

/// Minimal async wrapper around Process for short-lived helper commands.
enum Shell {
    struct Result {
        var status: Int32
        var output: String
        var ok: Bool { status == 0 }
    }

    /// GUI apps don't inherit the shell PATH. The QEMU bundled in the app
    /// comes first; Homebrew's is a fallback for running from a plain build.
    static let environment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        let bundled = Bundle.main.resourceURL?.appending(path: "qemu/bin").path ?? ""
        env["PATH"] = "\(bundled):/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        return env
    }()

    static func run(_ executable: String, _ arguments: [String], input: String? = nil) async -> Result {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = environment

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            let stdin = Pipe()
            process.standardInput = stdin

            process.terminationHandler = { p in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: Result(
                    status: p.terminationStatus,
                    output: String(decoding: data, as: UTF8.self)
                ))
            }
            do {
                try process.run()
                if let input { stdin.fileHandleForWriting.write(Data(input.utf8)) }
                try? stdin.fileHandleForWriting.close()
            } catch {
                continuation.resume(returning: Result(status: -1, output: error.localizedDescription))
            }
        }
    }
}
