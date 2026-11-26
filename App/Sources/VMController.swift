import AppKit
import Foundation
import Observation

/// Owns the QEMU process started by scripts/run-vm.sh and tracks the guest's
/// state. "Running" means Leopard answers SSH (Mac OS 9, which has no SSH:
/// its screen is up), not merely that QEMU is alive.
@MainActor
@Observable
final class VMController {
    enum State: Equatable {
        case stopped, booting, running, shuttingDown, suspending

        var label: String {
            switch self {
            case .stopped: "Stopped"
            case .booting: "Starting up…"
            case .running: "Running"
            case .shuttingDown: "Shutting down…"
            case .suspending: "Suspending…"
            }
        }
    }

    /// Internal snapshot that Suspend saves into the overlay disk. It's used
    /// once: guest-ready.sh deletes it after resuming, because resuming it
    /// again later would roll the disk back.
    static let suspendSnapshot = "ppcstudio-suspend"

    static let shared = VMController()

    private(set) var state: State = .stopped
    private(set) var errorMessage: String?
    private(set) var bootSeconds: Int?
    /// True once the embedded screen has shown its first frame.
    private(set) var hasScreen = false
    /// A suspended session is saved and Start will resume it.
    private(set) var hasSuspendedSession = false
    /// The current start is a resume rather than a boot.
    private(set) var resuming = false
    /// Mac OS 9 only: the Mac's pointer is captured for the guest.
    private(set) var pointerCaptured = false

    /// Which Mac to run; can only change while stopped.
    var machine = Machine.saved {
        didSet {
            Machine.saved = machine
            errorMessage = nil
            Task { await refreshSuspendedSession() }
        }
    }

    let root: URL
    private var vmDir: URL { root.appending(path: "vm") }
    private var sshConfig: String { vmDir.appending(path: "ssh/config").path }
    /// QEMU's sockets live off the project folder, which may be on an exFAT
    /// drive that can't hold Unix sockets. Same folder as scripts/run-vm.sh.
    static let runDir = "/tmp/ppcstudio"
    private var monitorSocket: String { Self.runDir + "/monitor.sock" }
    private var vncSocket: String { Self.runDir + "/vnc.sock" }
    private var suspendedMarker: String { vmDir.appending(path: machine.suspendedMarkerName).path }
    /// The disk in use (see scripts/vm-disk.sh). Leopard: vm/current.qcow2, or
    /// the image named in vm/disk-location. Mac OS 9: MacOS9.qcow2, or the
    /// image named in vm/os9-disk-location.
    private var diskPath: String {
        if machine == .macOS9 {
            let location = vmDir.appending(path: "os9-disk-location")
            if let path = try? String(contentsOf: location, encoding: .utf8) {
                return path.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return root.appending(path: "MacOS9.qcow2").path
        }
        let location = vmDir.appending(path: "disk-location")
        if let path = try? String(contentsOf: location, encoding: .utf8) {
            return path.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return vmDir.appending(path: "current.qcow2").path
    }

    @ObservationIgnored let screenView = ScreenNSView()
    @ObservationIgnored private var vnc: VNCClient?
    @ObservationIgnored private lazy var input = InputAgent(sshConfig: sshConfig, root: root)
    @ObservationIgnored private lazy var sharedFolder = SharedFolderSync(root: root, sshConfig: sshConfig)

    private var process: Process?
    /// pid of a QEMU we didn't launch ourselves (e.g. started from the shell).
    private var adoptedPID: pid_t?
    private var watchTask: Task<Void, Never>?

    private init() {
        let configured = Bundle.main.object(forInfoDictionaryKey: "PPCProjectRoot") as? String
            ?? ProcessInfo.processInfo.environment["PPC_STUDIO_ROOT"]
            ?? "/Volumes/SIUME/PPCStudio"
        root = URL(fileURLWithPath: configured)
        try? FileManager.default.createDirectory(atPath: Self.runDir, withIntermediateDirectories: true)
        Task {
            await refreshSuspendedSession()
            await adoptRunningVM()
        }
    }

    var isRunning: Bool { state != .stopped }

    // MARK: - Actions

    func start() {
        guard state == .stopped else { return }
        errorMessage = nil
        bootSeconds = nil
        if machine == .mac128K {
            start128K()
            return
        }
        resuming = hasSuspendedSession

        let log = vmDir.appending(path: "qemu.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [root.appending(path: "scripts/run-vm.sh").path]
        try? FileManager.default.removeItem(atPath: vncSocket)
        var env = Shell.environment
        env["EMBED"] = "1"
        env["MACHINE"] = machine.rawValue
        let mode = Self.guestMode()
        env["RES"] = "\(mode.width)x\(mode.height)x32"
        p.environment = env
        if let handle = try? FileHandle(forWritingTo: log) {
            p.standardOutput = handle
            p.standardError = handle
        }
        p.terminationHandler = { proc in
            let status = proc.terminationStatus
            Task { @MainActor in VMController.shared.processExited(status: status) }
        }

        do {
            try p.run()
        } catch {
            errorMessage = "Couldn't launch QEMU: \(error.localizedDescription)"
            return
        }
        process = p
        state = .booting
        watchBoot()
        connectScreen()
    }

    /// Asks the guest to shut down; falls back to killing QEMU if the guest
    /// doesn't respond or takes longer than `timeout`.
    func shutDown(timeout: Duration = .seconds(90)) async {
        guard state == .running || state == .booting else { return }
        if machine == .mac128K { stop128K(); return }
        state = .shuttingDown
        watchTask?.cancel()

        let asked: Bool
        if machine.hasSSH {
            asked = await ssh("osascript -e 'tell application \"System Events\" to shut down'").ok
        } else {
            // OS 9 answers the power key with its Shut Down alert, whose
            // default button is Shut Down.
            asked = await QEMUMonitor.run("sendkey power", socket: monitorSocket) != nil
            try? await Task.sleep(for: .seconds(2))
            _ = await QEMUMonitor.run("sendkey ret", socket: monitorSocket)
        }
        if asked {
            let deadline = ContinuousClock.now + timeout
            while qemuAlive, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .seconds(1))
            }
        }
        if qemuAlive { await forceStop() } else { markStopped() }
    }

    /// Saves the running session into the disk and quits QEMU; the next Start
    /// resumes exactly where it left off. Returns false (and keeps running) if
    /// QEMU couldn't save.
    @discardableResult
    func suspend() async -> Bool {
        guard state == .running, machine.usesQEMU else { return false }
        state = .suspending
        watchTask?.cancel()
        await sharedFolder.syncOnce()
        sharedFolder.stop()
        input.stop()

        _ = await QEMUMonitor.run("stop", socket: monitorSocket)
        let output = await QEMUMonitor.run("savevm \(Self.suspendSnapshot)", socket: monitorSocket,
                                           timeout: .seconds(300))
        guard let output, !output.localizedCaseInsensitiveContains("error") else {
            _ = await QEMUMonitor.run("cont", socket: monitorSocket)
            state = .running
            errorMessage = "Couldn't suspend: \(output ?? "QEMU didn't respond")"
            await startGuestServices()
            return false
        }
        _ = await QEMUMonitor.run("quit", socket: monitorSocket)
        for _ in 0..<20 where qemuAlive { try? await Task.sleep(for: .milliseconds(500)) }
        if qemuAlive, let pid = currentPID { kill(pid, SIGTERM) }
        // run-vm.sh resumes only while this marker exists and the disk is
        // untouched since; it consumes the marker on resume.
        writeSuspendedMarker()
        markStopped()
        return true
    }

    func forceStop() async {
        if machine == .mac128K { stop128K(); return }
        _ = await QEMUMonitor.run("quit", socket: monitorSocket)
        try? await Task.sleep(for: .seconds(1))
        if qemuAlive, let pid = currentPID { kill(pid, SIGTERM) }
        try? await Task.sleep(for: .milliseconds(500))
        if !qemuAlive { markStopped() }
    }

    /// Recreates Leopard's overlay disk, discarding everything since the
    /// clean install.
    func reset() async {
        guard state == .stopped, machine == .leopard else { return }
        let result = await Shell.run("/bin/zsh", [root.appending(path: "scripts/reset-vm.sh").path])
        errorMessage = result.ok ? nil : result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        await refreshSuspendedSession()
    }

    /// Shows the Mac side of the folder synced with Shared on Leopard's desktop.
    func openSharedFolder() {
        try? FileManager.default.createDirectory(at: sharedFolder.hostDir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(sharedFolder.hostDir)
    }

    /// Opens Terminal with an SSH session into the guest. A .command file
    /// avoids needing Automation permission for Terminal.
    func openTerminal() {
        let file = vmDir.appending(path: "Leopard Terminal.command")
        let script = "#!/bin/zsh\nexec ssh -F '\(sshConfig)' ppc-vm\n"
        do {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            NSWorkspace.shared.open(file)
        } catch {
            errorMessage = "Couldn't open Terminal: \(error.localizedDescription)"
        }
    }

    // MARK: - Macintosh 128K

    /// The 128K's files: its ROM (any *.ROM) and up to two floppy images
    /// (*.dsk, *.image, *.img, in name order) in Mac128K/ next to the disks.
    var mac128KFolder: URL { root.appending(path: "Mac128K") }

    private func start128K() {
        let files = (try? FileManager.default.contentsOfDirectory(at: mac128KFolder, includingPropertiesForKeys: nil)) ?? []
        let visible = files.filter { !$0.lastPathComponent.hasPrefix(".") }
        guard let rom = visible.first(where: { $0.pathExtension.lowercased() == "rom" }) else {
            errorMessage = "Put a Macintosh 128K ROM (a .ROM file) in \(mac128KFolder.path)."
            return
        }
        let disks = visible
            .filter { ["dsk", "image", "img"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let mac = Mac128K.shared
        mac.onFrame = { surface in
            self.screenView.show(surface)
            if !self.hasScreen { self.hasScreen = true }
            if self.state == .booting {
                self.state = .running
                self.bootSeconds = 0
            }
        }
        screenView.directInput = true
        do {
            try mac.start(rom: rom, disks: disks)
        } catch {
            screenView.directInput = false
            errorMessage = error.localizedDescription
            return
        }
        state = .booting
    }

    private func stop128K() {
        Mac128K.shared.stop()
        Mac128K.shared.onFrame = nil
        screenView.directInput = false
        screenView.show(nil)
        hasScreen = false
        state = .stopped
    }

    // MARK: - Embedded screen

    /// Attaches to QEMU's VNC socket as soon as it appears, so the boot is
    /// visible too. A VM started without EMBED has no socket and keeps its
    /// own QEMU window.
    private func connectScreen() {
        Task {
            for _ in 0..<60 where isRunning && vnc == nil {
                if FileManager.default.fileExists(atPath: vncSocket) {
                    let client = VNCClient(socketPath: vncSocket, relativePointer: !machine.hasSSH)
                    client.onFrame = { image in
                        self.screenView.show(image)
                        if !self.hasScreen { self.hasScreen = true }
                    }
                    client.onDisconnect = { [weak client] in
                        if self.vnc === client { self.detachScreen() }
                    }
                    if (try? client.connect()) != nil {
                        vnc = client
                        screenView.vnc = client
                        screenView.input = machine.hasSSH ? input : nil
                        screenView.capturesPointer = !machine.hasSSH
                        screenView.onCaptureChange = { self.pointerCaptured = $0 }
                        return
                    }
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func detachScreen() {
        vnc?.disconnect()
        vnc = nil
        screenView.vnc = nil
        screenView.capturesPointer = false
        screenView.show(nil)
        hasScreen = false
    }

    /// Pointer input needs the helper running in the logged-in session.
    private func startInput() async {
        for _ in 0..<10 where state == .running {
            if await input.start() { return }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    // MARK: - State tracking

    private func watchBoot() {
        watchTask?.cancel()
        let started = ContinuousClock.now
        watchTask = Task {
            while !Task.isCancelled, state == .booting {
                let ready = machine.hasSSH ? await ssh("true", connectTimeout: 3).ok : hasScreen
                if ready {
                    if state == .booting {
                        state = .running
                        bootSeconds = Int((ContinuousClock.now - started).components.seconds)
                        await startGuestServices()
                    }
                    break
                }
                try? await Task.sleep(for: .seconds(machine.hasSSH ? 3 : 1))
            }
            // QEMU launched outside the app has no termination handler.
            while !Task.isCancelled, adoptedPID != nil {
                if !qemuAlive { markStopped(); break }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func processExited(status: Int32) {
        let wasStopping = state == .shuttingDown || state == .suspending
        markStopped()
        if !wasStopping, status != 0 {
            errorMessage = "QEMU exited with status \(status). " + logTail()
        }
    }

    private func markStopped() {
        watchTask?.cancel()
        input.stop()
        sharedFolder.stop()
        detachScreen()
        process = nil
        adoptedPID = nil
        state = .stopped
        resuming = false
        Task { await refreshSuspendedSession() }
    }

    private func refreshSuspendedSession() async {
        guard machine.usesQEMU else {
            hasSuspendedSession = false
            return
        }
        let list = await Shell.run("/usr/bin/env", [
            "qemu-img", "snapshot", "-l", "-U", diskPath,
        ])
        let marker = try? String(contentsOfFile: suspendedMarker, encoding: .utf8)
        hasSuspendedSession = list.ok && list.output.contains(Self.suspendSnapshot)
            && marker?.trimmingCharacters(in: .whitespacesAndNewlines) == diskModificationTime()
    }

    /// The disk's modification time in whole seconds, as `stat -f %m` prints it.
    private func diskModificationTime() -> String? {
        guard let date = try? FileManager.default.attributesOfItem(atPath: diskPath)[.modificationDate] as? Date
        else { return nil }
        return String(Int(date.timeIntervalSince1970))
    }

    private func writeSuspendedMarker() {
        guard let mtime = diskModificationTime() else { return }
        try? mtime.write(toFile: suspendedMarker, atomically: true, encoding: .utf8)
    }

    /// Everything that needs the logged-in guest: consuming the suspend
    /// snapshot and fixing the clock (guest-ready.sh), display mode and
    /// Spotlight, pointer input and the shared folder.
    private func startGuestServices() async {
        _ = await Shell.run("/usr/bin/env", [
            "MACHINE=\(machine.rawValue)", "/bin/zsh", root.appending(path: "scripts/guest-ready.sh").path,
        ])
        hasSuspendedSession = false
        guard machine.hasSSH else { return }
        await prepareGuest()
        await startInput()
        if state == .running { sharedFolder.start() }
    }

    private func adoptRunningVM() async {
        let found = await Shell.run("/usr/bin/pgrep", ["-fl", "qemu-system-ppc.*Boot Chime"])
        guard found.ok, let line = found.output.split(separator: "\n").first,
              let pid = pid_t(line.split(separator: " ").first ?? "") else { return }
        machine = line.contains("Mac OS 9") ? .macOS9 : .leopard
        adoptedPID = pid
        state = .booting
        watchBoot()
        connectScreen()
    }

    /// Modes offered by QEMU's qemu_vga.ndrv; the guest can't use any other size.
    private static let guestModes: [(width: Int, height: Int)] = [
        (1920, 1080), (1920, 1440), (1856, 1392), (1792, 1344), (2560, 1080),
    ]

    /// The mode that fills the most of the main screen in full screen.
    static func guestMode() -> (width: Int, height: Int) {
        let screen = NSScreen.main?.frame.size ?? CGSize(width: 16, height: 10)
        let screenRatio = screen.width / screen.height
        func fill(_ m: (width: Int, height: Int)) -> Double {
            let ratio = Double(m.width) / Double(m.height)
            return min(ratio / screenRatio, screenRatio / ratio)
        }
        return guestModes.max { fill($0) < fill($1) } ?? guestModes[0]
    }

    /// Per-boot guest setup. Lives in the overlay disk, so it's redone after a reset.
    /// - Turns off Spotlight indexing (takes effect from the next boot): on an
    ///   emulated G4 mds alone eats most of the CPU.
    /// - Leopard remembers the last mode picked in Displays, ignoring QEMU's -g,
    ///   so the guest's setres tool switches to the mode chosen for this screen.
    /// Retries because the console login may finish after SSH comes up.
    private func prepareGuest() async {
        let mode = Self.guestMode()
        let command = """
            touch /.metadata_never_index; \
            \(GuestTools.installCommand("setres")) && \
            { ~/bin/setres | grep -q '^current \(mode.width)x\(mode.height)$' || ~/bin/setres \(mode.width) \(mode.height); }
            """
        for _ in 0..<10 where state == .running {
            if await ssh(command, input: GuestTools.source("setres", root: root)).ok { return }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private var currentPID: pid_t? { process?.processIdentifier ?? adoptedPID }

    private var qemuAlive: Bool {
        if let process { return process.isRunning }
        if let adoptedPID { return kill(adoptedPID, 0) == 0 }
        return false
    }

    private func ssh(_ command: String, connectTimeout: Int = 10, input: String? = nil) async -> Shell.Result {
        await Shell.run("/usr/bin/ssh", [
            "-F", sshConfig, "-o", "BatchMode=yes", "-o", "ConnectTimeout=\(connectTimeout)",
            "ppc-vm", command,
        ], input: input)
    }

    private func logTail() -> String {
        let text = (try? String(contentsOf: vmDir.appending(path: "qemu.log"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").suffix(3).joined(separator: "\n")
    }
}
