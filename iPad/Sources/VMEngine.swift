import Foundation
import IOSurface
import Observation
import UIKit

/// Runs Leopard or Mac OS 9: QEMU (a library in the app, on its own thread)
/// boots the disk the user picked for that machine, usually on the SSD, and
/// serves its screen on a local VNC socket. For Mac OS 9 the same connection
/// carries its sound (Screamer), which AudioOutput plays.
@MainActor @Observable
final class VMEngine {
    static let shared = VMEngine()

    enum State: Equatable {
        case idle          // waiting for JIT and a disk
        case booting
        case running
        case paused        // app in the background
        case stopped(String?)  // QEMU finished; an error message if it failed
    }

    private(set) var state = State.idle
    private(set) var jitEnabled = ppc_jit_enabled()
    private(set) var diskName: String?
    var startedAt: Date?

    /// Which Mac to run; each remembers its own disk. Changes only while idle.
    var machine = Machine.saved {
        didSet {
            Machine.saved = machine
            diskURL = Self.resolveBookmark(for: machine)
            diskName = diskURL?.lastPathComponent
        }
    }
    @ObservationIgnored private let audio = AudioOutput()

    /// Called with each new frame; the screen view shows the surface.
    var onFrame: ((IOSurface) -> Void)?
    private(set) var vnc: VNCClient?

    // Settings, kept across launches.
    var memoryMB: Int {
        get { UserDefaults.standard.object(forKey: "memoryMB") as? Int ?? 2048 }
        set { UserDefaults.standard.set(newValue, forKey: "memoryMB") }
    }
    /// One of qemu_vga.ndrv's modes. 1920x1440 fills the iPad Air's 4:3-ish screen best.
    var resolution: String {
        get { UserDefaults.standard.string(forKey: "resolution").flatMap { Self.resolutions.contains($0) ? $0 : nil } ?? Self.resolutions[0] }
        set { UserDefaults.standard.set(newValue, forKey: "resolution") }
    }
    /// The sizes Leopard offers in Displays with qemu_vga.ndrv (checked
    /// with setres). Leopard switches to the size last chosen in Displays
    /// after the Apple logo, so a size outside this list only lasts until
    /// then. Sorted by how much of this iPad's screen they fill.
    static let resolutions: [String] = {
        let modes = ["1440x1050", "1920x1440", "1856x1392", "1792x1344", "1024x768",
                     "1920x1080", "1360x768", "1280x768", "2560x1080"]
        let native = UIScreen.main.nativeBounds.size
        let screen = Double(max(native.width, native.height) / min(native.width, native.height))
        func fill(_ mode: String) -> Double {
            let wh = mode.split(separator: "x").compactMap { Double($0) }
            let ratio = wh[0] / wh[1]
            return min(ratio / screen, screen / ratio)
        }
        return modes.sorted { fill($0) > fill($1) }
    }()

    private var diskURL: URL?
    private let runDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private var vncSocket: String { runDir.appendingPathComponent("v.sock").path }
    private var monitorSocket: String { runDir.appendingPathComponent("m.sock").path }
    static let logURL = URL.documentsDirectory.appendingPathComponent("qemu.log")

    private init() {
        diskURL = Self.resolveBookmark(for: machine)
        diskName = diskURL?.lastPathComponent
        // For testing: launch with -autoStart YES
        if UserDefaults.standard.bool(forKey: "autoStart") {
            Task { self.start() }
        }
        // StikDebug can attach while the app is already open.
        Task { [weak self] in
            while let self, !self.jitEnabled {
                try? await Task.sleep(for: .seconds(1))
                self.jitEnabled = ppc_jit_enabled()
            }
        }
    }

    // MARK: - Disk

    /// Remembers a disk picked in the Files app, e.g. on the SSD, for the
    /// current machine.
    func chooseDisk(_ url: URL) throws {
        // The 128K's ROM picked with either button lands where it belongs.
        if machine == .mac128K, Self.isMac128KROM(url) {
            try chooseROM(url)
            return
        }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey(machine))
        diskURL = url
        diskName = url.lastPathComponent
    }

    private static func bookmarkKey(_ machine: Machine) -> String {
        machine == .leopard ? "diskBookmark" : "diskBookmark-\(machine.rawValue)"
    }

    private static func resolveBookmark(for machine: Machine) -> URL? {
        // For testing: launch with -diskPath /path/to/disk.qcow2
        if machine == .leopard, let path = UserDefaults.standard.string(forKey: "diskPath") {
            return URL(fileURLWithPath: path)
        }
        let key = bookmarkKey(machine)
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: key)
        }
        return url
    }

    var hasDisk: Bool { diskURL != nil }

    // MARK: - Macintosh 128K

    /// The 128K's ROM, picked in the Files app (the disk is optional for it:
    /// without one it shows the floppy with the question mark).
    private(set) var romName: String? = VMEngine.resolve(key: "romBookmark")?.lastPathComponent
    var hasROM: Bool { romName != nil }
    /// Can start: the 128K needs only its ROM; the G4s need JIT and a disk.
    var canStart: Bool { machine == .mac128K ? hasROM : jitEnabled && hasDisk }

    func chooseROM(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(bookmark, forKey: "romBookmark")
        romName = url.lastPathComponent
        // A ROM picked as the floppy by mistake: take it out of the drive.
        if machine == .mac128K, diskURL?.standardizedFileURL == url.standardizedFileURL {
            UserDefaults.standard.removeObject(forKey: Self.bookmarkKey(.mac128K))
            diskURL = nil
            diskName = nil
        }
    }

    /// A 64 KB file starting with the Macintosh 128K's or 512K's ROM
    /// checksum (Mini vMac's 128K accepts both).
    static func isMac128KROM(_ url: URL) -> Bool {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard (try? handle.seekToEnd()) == 65536 else { return false }
        try? handle.seek(toOffset: 0)
        guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return false }
        let checksum = head.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return checksum == 0x28BA_61CE || checksum == 0x28BA_4E50
    }

    private static func resolve(key: String) -> URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    @ObservationIgnored private var mac128KFiles: [URL] = []

    private func start128K() {
        guard let rom = Self.resolve(key: "romBookmark") else { return }
        let disk = diskURL ?? Self.resolveBookmark(for: .mac128K)
        let files = [rom] + (disk.map { [$0] } ?? [])
        for file in files { _ = file.startAccessingSecurityScopedResource() }
        mac128KFiles = files
        let mac = Mac128K.shared
        mac.onFrame = { surface in
            if self.state == .booting { self.state = .running }
            self.onFrame?(surface)
        }
        do {
            try mac.start(rom: rom, disks: disk.map { [$0] } ?? [])
        } catch {
            stop128K()
            state = .stopped(error.localizedDescription)
            return
        }
        state = .booting
        startedAt = .now
    }

    /// Puts another floppy (e.g. one with programs) into the 128K's free
    /// drive while it runs. Eject it from the Finder (File › Eject).
    func insertFloppy(_ url: URL) {
        guard machine == .mac128K, state != .idle else { return }
        _ = url.startAccessingSecurityScopedResource()
        mac128KFiles.append(url)
        Mac128K.shared.insertDisk(url)
    }

    /// The power switch; back to the setup screen, ready to switch on again.
    private func stop128K() {
        Mac128K.shared.stop()
        Mac128K.shared.onFrame = nil
        for file in mac128KFiles { file.stopAccessingSecurityScopedResource() }
        mac128KFiles = []
        state = .idle
    }

    // MARK: - JIT

    private(set) var jitRequestError: String?

    /// Asks StikDebug to launch Boot Chime under its debugger with the
    /// script for UTM-style apps (bundled: jit/stikdebug-legacy.js). Since
    /// iPadOS 27, even M1 iPads only run generated code in memory a debugger
    /// prepared; the script does that for the region QEMULoader.c sets up as
    /// the app launches, then detaches. StikDebug relaunches this app.
    func requestJIT() {
        // Inside LiveContainer, StikDebug is a guest app with no URL scheme
        // of its own; LiveContainer's "Launch with JIT" calls it instead.
        if getenv("LC_HOME_PATH") != nil {
            jitRequestError = "Boot Chime is running inside LiveContainer. Quit it, then in LiveContainer long-press Boot Chime › Settings: turn on Launch with JIT and pick PPC Studio JIT script.js as the JIT script."
            return
        }
        var components = URLComponents()
        components.scheme = "stikjit"
        components.host = "enable-jit"
        components.queryItems = [URLQueryItem(name: "bundle-id", value: Bundle.main.bundleIdentifier)]
        if let script = Bundle.main.url(forResource: "stikdebug-legacy", withExtension: "js").flatMap({ try? Data(contentsOf: $0) }) {
            let base64URL = script.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            components.queryItems?.append(URLQueryItem(name: "script-data", value: base64URL))
        }
        UIApplication.shared.open(components.url!) { opened in
            Task { @MainActor in
                self.jitRequestError = opened ? nil
                    : "StikDebug isn't installed. Install it with SideStore, give it a pairing file, then tap Enable JIT again."
            }
        }
    }

    // MARK: - Running

    func start() {
        guard state == .idle else { return }
        if machine == .mac128K {
            start128K()
            return
        }
        guard jitEnabled else { return }
        guard let diskURL = diskURL ?? Self.resolveBookmark(for: machine) else { return }
        // Access to the SSD lasts for the whole session.
        _ = diskURL.startAccessingSecurityScopedResource()
        guard FileManager.default.isReadableFile(atPath: diskURL.path) else {
            state = .stopped("Can't open \(diskURL.lastPathComponent). Is the SSD connected? Pick the disk again if it moved.")
            return
        }
        try? FileManager.default.removeItem(atPath: vncSocket)
        try? FileManager.default.removeItem(atPath: monitorSocket)

        // QEMU reports problems on stderr; keep them for the error screen.
        freopen(Self.logURL.path, "w", stderr)
        setvbuf(stderr, nil, _IONBF, 0)
        fputs("Boot Chime: JIT region \(String(validatingCString: ppc_jit_region_status()) ?? "?")\n", stderr)

        let firmware = Bundle.main.url(forResource: "qemu", withExtension: nil)!.path
        // Mac OS 9 can't use more than 1.5 GB.
        let memory = machine == .macOS9 ? min(memoryMB, 1536) : memoryMB
        var args = [
            "qemu-system-ppc",
            "-L", firmware,
            "-M", "mac99,via=pmu",
            "-cpu", "g4",
            "-m", "\(memory)",
            // split-wx maps the JIT's code twice (writable and executable).
            // The region itself is prepared at launch; see QEMULoader.c.
            "-accel", "tcg,tb-size=256,split-wx=on",
            "-g", "\(resolution)x32",
            "-prom-env", "auto-boot?=true",
            "-prom-env", "vga-ndrv?=true",
            "-boot", "c",
            // No file locking: the exFAT SSD and iPadOS's file providers don't
            // reliably support it, and only this app opens the disk here.
            "-drive", "file=\(diskURL.path),format=qcow2,media=disk,if=ide,index=0,file.locking=off",
            "-netdev", "user,id=net0",
            "-device", "sungem,netdev=net0",
            "-monitor", "unix:\(monitorSocket),server,nowait",
            "-display", "none",
            "-vnc", "unix:\(vncSocket)" + (machine == .macOS9 ? ",audiodev=snd0" : ""),
            "-name", machine == .macOS9 ? "Boot Chime (Mac OS 9)" : "Boot Chime",
        ]
        if machine == .macOS9 {
            // Screamer's sound goes to a silent backend; VNC captures it and
            // streams it to the app (connectScreen, AudioOutput). UTM's QEMU
            // paces Screamer by emulated time, so it plays smoothly.
            args += ["-audiodev", "none,id=snd0", "-global", "screamer.audiodev=snd0"]
        }
        let dylib = Bundle.main.privateFrameworksURL!
            .appendingPathComponent("qemu-ppc-softmmu.framework/qemu-ppc-softmmu").path
        var error = [CChar](repeating: 0, count: 512)
        let cArgs = args.map { strdup($0) }
        defer { cArgs.forEach { free($0) } }
        var argv = cArgs.map { UnsafePointer<CChar>($0) }
        let rc = argv.withUnsafeMutableBufferPointer { buffer in
            ppc_qemu_start(dylib, Int32(args.count), buffer.baseAddress, qemuThreadDidExit, &error, Int32(error.count))
        }
        guard rc == 0 else {
            state = .stopped(String(decoding: error.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
            return
        }
        state = .booting
        startedAt = .now
        connectScreen()
    }

    private func connectScreen() {
        Task {
            for _ in 0..<200 where state == .booting {
                if FileManager.default.fileExists(atPath: vncSocket) {
                    let withSound = machine == .macOS9
                    let client = VNCClient(socketPath: vncSocket, relativePointer: true, audio: withSound)
                    if withSound {
                        let audio = self.audio
                        audio.start()
                        client.onAudio = { audio.play($0) }
                    }
                    client.onFrame = { surface in
                        if self.state == .booting { self.state = .running }
                        self.onFrame?(surface)
                    }
                    if (try? client.connect()) != nil {
                        vnc = client
                        return
                    }
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    fileprivate func qemuExited(status: Int32) {
        audio.stop()
        vnc?.disconnect()
        vnc = nil
        diskURL?.stopAccessingSecurityScopedResource()
        if status == 0 {
            state = .stopped(nil)
        } else {
            let log = (try? String(contentsOf: Self.logURL, encoding: .utf8)) ?? ""
            let lastLines = log.split(separator: "\n").suffix(6).joined(separator: "\n")
            state = .stopped(lastLines.isEmpty ? "QEMU stopped with status \(status)." : lastLines)
        }
    }

    // MARK: - Background

    /// iPadOS suspends the app soon after it leaves the screen and may then
    /// end it. Pausing the VM first flushes everything to the disk, so the
    /// disk stays consistent even if the app is ended.
    func enterBackground() {
        guard state == .running || state == .booting else { return }
        state = .paused
        if machine == .mac128K {
            Mac128K.shared.setPaused(true)
            return
        }
        Task { _ = await QEMUMonitor.run("stop", socket: monitorSocket, timeout: .seconds(5)) }
    }

    func enterForeground() {
        jitEnabled = ppc_jit_enabled()
        guard state == .paused else { return }
        state = .running
        if machine == .mac128K {
            Mac128K.shared.setPaused(false)
            return
        }
        Task { _ = await QEMUMonitor.run("cont", socket: monitorSocket) }
    }

    /// Like pulling the plug. The guest should be shut down from its own menu.
    func forceStop() {
        if machine == .mac128K {
            stop128K()
            return
        }
        Task { _ = await QEMUMonitor.run("quit", socket: monitorSocket) }
    }
}

/// Called on QEMU's own thread when it finishes, including when QEMU calls
/// exit() after an error. Being a global function keeps it off the main
/// actor; a closure written inside VMEngine would be treated as main-actor
/// code, and Swift traps when it then runs on another thread.
private func qemuThreadDidExit(_ status: Int32) {
    DispatchQueue.main.async {
        MainActor.assumeIsolated { VMEngine.shared.qemuExited(status: status) }
    }
}
