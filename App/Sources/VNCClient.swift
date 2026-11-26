import Foundation
import IOSurface

/// Minimal RFB 3.8 client for QEMU's VNC server on a local Unix socket.
/// Handles raw/CopyRect framebuffer updates, desktop resizes and QEMU's
/// extended key events (raw scancodes, so the guest applies its own layout).
/// On the Mac pointer input doesn't go through VNC (see InputAgent); the iPad
/// app sets relativePointer and sends captured-mouse deltas instead.
///
/// Pixels are written straight into an IOSurface that the screen layer shows
/// directly, so frames need no copy and no CPU colour conversion.
final class VNCClient: @unchecked Sendable {
    /// Called on the main thread when the surface has new pixels. Calls are
    /// coalesced: one pending notification covers any number of updates.
    var onFrame: (@MainActor (IOSurface) -> Void)?
    /// Called on the main thread when the connection ends.
    var onDisconnect: (@MainActor () -> Void)?
    /// With audio on: called on the reader thread with each chunk of the
    /// guest's sound, 16-bit signed stereo at audioRate, host byte order.
    var onAudio: (@Sendable (Data) -> Void)?
    static let audioRate = 44_100

    private let path: String
    private var fd: Int32 = -1
    private let writeLock = NSLock()
    private let frameLock = NSLock()
    private var surface: IOSurface?
    private var rowBuffer = [UInt8]()
    private var framePending = false
    private(set) var width = 0
    private(set) var height = 0
    private var closed = false
    /// Asks QEMU for relative pointer events (its pointer-type-change
    /// extension), so mouse deltas reach the guest's own USB mouse unchanged
    /// and the guest applies its own acceleration, as on a real Mac.
    private let relativePointer: Bool
    /// Asks QEMU to stream the guest's sound over the connection (its audio
    /// extension; needs -vnc ...,audiodev=...). The iPad has no other way to
    /// get sound out of QEMU.
    private let audio: Bool

    init(socketPath: String, relativePointer: Bool = false, audio: Bool = false) {
        path = socketPath
        self.relativePointer = relativePointer
        self.audio = audio
    }

    // MARK: - Connection

    func connect() throws {
        let sock = socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else { throw VNCError.socket(errno) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard path.utf8.count < capacity else { close(sock); throw VNCError.pathTooLong }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(sock, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { close(sock); throw VNCError.socket(errno) }
        fd = sock

        let thread = Thread { [self] in run() }
        thread.name = "VNCClient"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func disconnect() {
        guard !closed else { return }
        closed = true
        if fd >= 0 { shutdown(fd, SHUT_RDWR) }
    }

    private func run() {
        do {
            try handshake()
            try requestUpdate(incremental: false)
            while !closed { try readServerMessage() }
        } catch {
            // Connection closed or protocol error; either way we're done.
        }
        if fd >= 0 { close(fd) }
        fd = -1
        DispatchQueue.main.async { [onDisconnect] in
            MainActor.assumeIsolated { onDisconnect?() }
        }
    }

    private func handshake() throws {
        let version = try read(12)
        guard version.starts(with: Array("RFB 003.".utf8)) else { throw VNCError.protocolError("version") }
        try send(Array("RFB 003.008\n".utf8))

        let count = Int(try read(1)[0])
        guard count > 0 else { throw VNCError.protocolError("server refused connection") }
        guard try read(count).contains(1) else { throw VNCError.protocolError("needs authentication") }
        try send([1])
        guard try readU32() == 0 else { throw VNCError.protocolError("security handshake failed") }

        try send([1])  // shared session
        let w = Int(try readU16()), h = Int(try readU16())
        _ = try read(16)  // server pixel format; we set our own below
        _ = try read(Int(try readU32()))  // desktop name
        resize(width: w, height: h)

        // 32bpp little-endian 0x00RRGGBB, i.e. BGRX in memory.
        var format: [UInt8] = [0, 0, 0, 0, 32, 24, 0, 1]
        format += be16(255) + be16(255) + be16(255) + [16, 8, 0, 0, 0, 0]
        try send(format)

        // Raw, CopyRect, DesktopSize, QEMU extended key event, and optionally
        // QEMU pointer type change.
        let encodings: [Int32] = [1, 0, -223, -258] + (relativePointer ? [-257] : []) + (audio ? [-259] : [])
        var message: [UInt8] = [2, 0] + be16(UInt16(encodings.count))
        for e in encodings { message += be32(UInt32(bitPattern: e)) }
        try send(message)

        if audio {
            // QEMU client message, audio: set format (S16, 2 channels, rate), enable.
            try send([255, 1] + be16(2) + [3, 2] + be32(UInt32(Self.audioRate)))
            try send([255, 1] + be16(0))
        }
    }

    // MARK: - Server messages

    private func readServerMessage() throws {
        switch try read(1)[0] {
        case 0:
            _ = try read(1)
            let rects = Int(try readU16())
            for _ in 0..<rects { try readRect() }
            publishFrame()
            try requestUpdate(incremental: true)
        case 1:  // colour map entries; unused in true-colour mode
            _ = try read(3)
            _ = try read(Int(try readU16()) * 6)
        case 2:  // bell
            break
        case 3:  // server cut text
            _ = try read(3)
            _ = try read(Int(try readU32()))
        case 255:  // QEMU extension; only audio is requested
            guard try read(1)[0] == 1 else { throw VNCError.protocolError("unknown QEMU message") }
            if try readU16() == 2 {  // 0 end, 1 begin, 2 data
                let size = Int(try readU32())
                let samples = Data(try read(size))
                onAudio?(samples)
            }
        default:
            throw VNCError.protocolError("unknown message")
        }
    }

    private func readRect() throws {
        let x = Int(try readU16()), y = Int(try readU16())
        let w = Int(try readU16()), h = Int(try readU16())
        let encoding = Int32(bitPattern: try readU32())

        switch encoding {
        case 0:
            let rowBytes = w * 4
            if rowBuffer.count < rowBytes { rowBuffer = [UInt8](repeating: 0, count: rowBytes) }
            let target = frameLock.withLock { y + h <= height && x + w <= width ? surface : nil }
            target?.lock(options: [], seed: nil)
            defer { target?.unlock(options: [], seed: nil) }
            for row in 0..<h {
                try readInto(&rowBuffer, count: rowBytes)
                guard let target else { continue }
                let dest = target.baseAddress + (y + row) * target.bytesPerRow + x * 4
                rowBuffer.withUnsafeBytes { _ = memcpy(dest, $0.baseAddress!, rowBytes) }
            }
        case 1:
            let sx = Int(try readU16()), sy = Int(try readU16())
            frameLock.withLock { copyRect(from: (sx, sy), to: (x, y), size: (w, h)) }
        case -223:
            resize(width: w, height: h)
        case -258, -257, -259:
            break  // server acknowledges extended key events / pointer mode / audio (UTM's QEMU)
        default:
            throw VNCError.protocolError("unexpected encoding \(encoding)")
        }
    }

    /// Called with frameLock held.
    private func copyRect(from src: (Int, Int), to dst: (Int, Int), size: (Int, Int)) {
        guard let surface, src.0 + size.0 <= width, dst.0 + size.0 <= width,
              src.1 + size.1 <= height, dst.1 + size.1 <= height else { return }
        let rowBytes = size.0 * 4
        let rows = dst.1 > src.1 ? Array((0..<size.1).reversed()) : Array(0..<size.1)
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        let base = surface.baseAddress, stride = surface.bytesPerRow
        for row in rows {
            memmove(base + (dst.1 + row) * stride + dst.0 * 4,
                    base + (src.1 + row) * stride + src.0 * 4, rowBytes)
        }
    }

    private func resize(width w: Int, height h: Int) {
        // BGRA matches the pixel format requested in the handshake.
        let created = IOSurface(properties: [
            .width: w, .height: h, .bytesPerElement: 4,
            .pixelFormat: 0x4247_5241,  // 'BGRA'
        ])
        if let created {
            created.lock(options: [], seed: nil)
            memset(created.baseAddress, 0, created.allocationSize)
            created.unlock(options: [], seed: nil)
        }
        frameLock.withLock {
            width = w
            height = h
            surface = created
        }
    }

    private func publishFrame() {
        let target: IOSurface? = frameLock.withLock {
            guard !framePending, let surface else { return nil }
            framePending = true
            return surface
        }
        guard let target else { return }
        DispatchQueue.main.async { [self] in
            frameLock.withLock { framePending = false }
            MainActor.assumeIsolated { onFrame?(target) }
        }
    }

    // MARK: - Client messages

    private func requestUpdate(incremental: Bool) throws {
        let (w, h) = frameLock.withLock { (width, height) }
        try send([3, incremental ? 1 : 0] + be16(0) + be16(0) + be16(UInt16(w)) + be16(UInt16(h)))
    }

    /// Sends a key press or release as a QEMU scancode ("qnum").
    func sendKey(qnum: UInt32, down: Bool) {
        try? send([255, 0] + be16(down ? 1 : 0) + be32(0) + be32(qnum))
    }

    /// Sends relative pointer motion (needs relativePointer) with the current
    /// button mask: bit 0 left, 1 middle, 2 right, 3/4 wheel up/down.
    func sendPointer(dx: Int, dy: Int, buttons: UInt8) {
        let x = UInt16(clamping: 0x7FFF + max(-0x7FFF, min(0x7FFF, dx)))
        let y = UInt16(clamping: 0x7FFF + max(-0x7FFF, min(0x7FFF, dy)))
        try? send([5, buttons] + be16(x) + be16(y))
    }

    // MARK: - I/O

    private func send(_ bytes: [UInt8]) throws {
        try writeLock.withLock {
            guard fd >= 0 else { throw VNCError.closed }
            var offset = 0
            while offset < bytes.count {
                let n = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
                guard n > 0 else { throw VNCError.closed }
                offset += n
            }
        }
    }

    private func read(_ count: Int) throws -> [UInt8] {
        var data = [UInt8](repeating: 0, count: count)
        try readInto(&data, count: count)
        return data
    }

    private func readInto(_ buffer: inout [UInt8], count: Int) throws {
        var offset = 0
        while offset < count {
            let n = buffer[offset..<count].withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            guard n > 0 else { throw VNCError.closed }
            offset += n
        }
    }

    private func readU16() throws -> UInt16 {
        let b = try read(2)
        return UInt16(b[0]) << 8 | UInt16(b[1])
    }

    private func readU32() throws -> UInt32 {
        let b = try read(4)
        return b.reduce(0) { $0 << 8 | UInt32($1) }
    }

    private func be16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
    private func be32(_ v: UInt32) -> [UInt8] { [24, 16, 8, 0].map { UInt8(v >> $0 & 0xFF) } }
}

enum VNCError: Error {
    case socket(Int32), pathTooLong, closed, protocolError(String)
}
