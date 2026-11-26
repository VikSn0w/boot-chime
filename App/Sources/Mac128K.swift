import Foundation
import IOSurface
#if canImport(VMac)
import VMac  // Mac app; the iPad app gets PPCVMac.h through its bridging header
#endif

/// Runs the Macintosh 128K: Mini vMac's core (vmac/, in this process, on a
/// thread of its own) with the ROM and floppy images the app passes. Turns
/// its 1-bit 512 x 342 frames into an IOSurface for the screen views and
/// plays its 8-bit sound. Shared by the Mac and iPad apps.
final class Mac128K: @unchecked Sendable {
    static let shared = Mac128K()
    static let width = Int(PPC_VMAC_WIDTH), height = Int(PPC_VMAC_HEIGHT)

    /// Called on the main thread with the surface when the screen changed;
    /// calls are coalesced like VNCClient's.
    var onFrame: (@MainActor (IOSurface) -> Void)?

    private let surface: IOSurface
    private let audio = AudioOutput(sampleRate: Double(PPC_VMAC_SOUND_RATE), channels: 1)
    private let lock = NSLock()
    private var framePending = false
    private(set) var isOn = false

    private init() {
        surface = IOSurface(properties: [
            .width: Self.width, .height: Self.height, .bytesPerElement: 4,
            .pixelFormat: 0x4247_5241,  // 'BGRA', like VNCClient's
        ])!
    }

    enum StartError: LocalizedError {
        case failed(String)
        var errorDescription: String? { if case .failed(let message) = self { message } else { nil } }
    }

    /// Switches the 128K on with the ROM and up to two floppy images.
    func start(rom: URL, disks: [URL]) throws {
        var error = [CChar](repeating: 0, count: 256)
        let paths = disks.prefix(2).map { strdup($0.path) }
        defer { paths.forEach { free($0) } }
        var argv = paths.map { UnsafePointer<CChar>($0) }
        audio.start()
        let rc = argv.withUnsafeMutableBufferPointer { buffer in
            ppc_vmac_start(rom.path, buffer.baseAddress, Int32(paths.count),
                           { bits, _ in Mac128K.shared.frame(bits) },
                           { samples, count, _ in Mac128K.shared.sound(samples, count) },
                           { _ in },
                           nil, &error, Int32(error.count))
        }
        guard rc == 0 else {
            audio.stop()
            throw StartError.failed(String(decoding: error.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        isOn = true
    }

    /// Like the power switch: there's no shutdown on a 128K. Its disk
    /// writes are already on disk.
    func stop() {
        guard isOn else { return }
        ppc_vmac_stop()
        audio.stop()
        isOn = false
    }

    func setPaused(_ paused: Bool) { ppc_vmac_set_paused(paused) }
    /// A classic Mac virtual key code, the same as AppKit's keyCode.
    func key(_ code: Int, down: Bool) { ppc_vmac_key(Int32(code), down) }
    func mouse(x: Int, y: Int) { ppc_vmac_mouse(Int32(x), Int32(y)) }
    func button(down: Bool) { ppc_vmac_button(down) }
    func insertDisk(_ url: URL) { ppc_vmac_insert_disk(url.path) }

    // MARK: - From the emulator's thread

    private func frame(_ bits: UnsafePointer<UInt8>?) {
        guard let bits else { return }
        surface.lock(options: [], seed: nil)
        let base = surface.baseAddress.assumingMemoryBound(to: UInt32.self)
        let stride = surface.bytesPerRow / 4
        for y in 0..<Self.height {
            let row = base + y * stride
            let src = bits + y * (Self.width / 8)
            for byte in 0..<(Self.width / 8) {
                let b = src[byte]
                for bit in 0..<8 {
                    row[byte * 8 + bit] = (b & (0x80 >> bit)) != 0 ? 0xFF00_0000 : 0xFFFF_FFFF
                }
            }
        }
        surface.unlock(options: [], seed: nil)
        let notify = lock.withLock { () -> Bool in
            if framePending { return false }
            framePending = true
            return true
        }
        guard notify else { return }
        DispatchQueue.main.async {
            self.lock.withLock { self.framePending = false }
            MainActor.assumeIsolated { self.onFrame?(self.surface) }
        }
    }

    private func sound(_ samples: UnsafePointer<UInt8>?, _ count: Int32) {
        guard let samples else { return }
        audio.playUnsigned8(UnsafeBufferPointer(start: samples, count: Int(count)))
    }
}
