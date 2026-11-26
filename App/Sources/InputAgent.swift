import Foundation

/// Keeps one SSH session open to guest/ppcinput.c running inside Leopard and
/// streams pointer commands to it, so the guest pointer lands exactly where
/// the host clicked. Moves are capped at one per display frame; the helper
/// also skips moves it can't keep up with.
@MainActor
final class InputAgent {
    private let sshConfig: String
    private let source: String
    private var process: Process?
    private var stdin: FileHandle?
    private var lastMove: (Int, Int)?
    private var pendingMove: (Int, Int)?
    private var lastSent = ContinuousClock.now
    private var flushScheduled = false
    private static let frame = Duration.milliseconds(16)

    init(sshConfig: String, root: URL) {
        self.sshConfig = sshConfig
        source = GuestTools.source("ppcinput", root: root)
    }

    /// Installs the helper if needed and opens the session. Returns false if
    /// the guest isn't reachable yet.
    func start() async -> Bool {
        stop()
        let install = await Shell.run("/usr/bin/ssh", sshArgs + [GuestTools.installCommand("ppcinput")],
                                      input: source)
        guard install.ok else { return false }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        p.arguments = sshArgs + ["-T", "exec ~/bin/ppcinput"]
        p.environment = Shell.environment
        let pipe = Pipe()
        p.standardInput = pipe
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        process = p
        stdin = pipe.fileHandleForWriting
        return true
    }

    func stop() {
        try? stdin?.close()
        process?.terminate()
        process = nil
        stdin = nil
        lastMove = nil
        pendingMove = nil
    }

    func move(x: Int, y: Int) {
        guard lastMove.map({ $0 != (x, y) }) ?? true else { return }
        lastMove = (x, y)
        pendingMove = (x, y)
        let elapsed = ContinuousClock.now - lastSent
        if elapsed >= Self.frame {
            flushMove()
        } else if !flushScheduled {
            flushScheduled = true
            Task {
                try? await Task.sleep(for: Self.frame - elapsed)
                flushScheduled = false
                flushMove()
            }
        }
    }

    /// button: 0 left, 1 right, 2 middle.
    func button(_ button: Int, down: Bool, x: Int, y: Int, clicks: Int) {
        pendingMove = nil
        lastMove = (x, y)
        send("m \(x) \(y)")
        send("\(down ? "d" : "u") \(x) \(y) \(button) \(clicks)")
    }

    func scroll(lines: Int, horizontal: Int) {
        send("w \(lines) \(horizontal)")
    }

    private func flushMove() {
        guard let (x, y) = pendingMove else { return }
        pendingMove = nil
        send("m \(x) \(y)")
    }

    private func send(_ line: String) {
        guard let stdin, process?.isRunning == true else { return }
        lastSent = ContinuousClock.now
        try? stdin.write(contentsOf: Data((line + "\n").utf8))
    }

    private var sshArgs: [String] {
        ["-F", sshConfig, "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "ppc-vm"]
    }
}
