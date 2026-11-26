import AVFoundation

/// Plays a guest's sound: on the iPad, Mac OS 9's Screamer as QEMU streams
/// it over VNC (16-bit stereo, see VNCClient's audio option; QEMU has no
/// audio backend for iPadOS); on both, the Macintosh 128K's 8-bit mono from
/// Mini vMac. Chunks arrive on the emulator's or VNC reader's thread.
final class AudioOutput: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private let lock = NSLock()
    private var queuedFrames = 0
    private var running = false
    /// Sound queued beyond 0.3 s is dropped, so playback can't fall behind
    /// the guest (the guest is paced by emulated time, the speakers by the
    /// host's clock, and they drift).
    private let maxQueuedFrames: Int

    init(sampleRate: Double = Double(VNCClient.audioRate), channels: Int = 2) {
        format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels))!
        maxQueuedFrames = Int(sampleRate * 0.3)
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    func start() {
        lock.withLock {
            guard !running else { return }
            do {
                #if os(iOS)
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try session.setActive(true)
                #endif
                try engine.start()
                player.play()
                running = true
            } catch {
                fputs("Boot Chime: audio output failed: \(error)\n", stderr)
            }
        }
    }

    func stop() {
        lock.withLock {
            guard running else { return }
            player.stop()
            engine.stop()
            queuedFrames = 0
            running = false
        }
    }

    /// Interleaved 16-bit stereo in host byte order (needs channels: 2).
    func play(_ data: Data) {
        let frames = data.count / 4
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            schedule(frames: frames) { left, right in
                for i in 0..<frames {
                    left[i] = Float(samples[2 * i]) / 32768
                    right?[i] = Float(samples[2 * i + 1]) / 32768
                }
            }
        }
    }

    /// 8-bit unsigned mono centred on 0x80 (needs channels: 1).
    func playUnsigned8(_ samples: UnsafeBufferPointer<UInt8>) {
        schedule(frames: samples.count) { left, _ in
            for i in 0..<samples.count {
                left[i] = (Float(samples[i]) - 128) / 128
            }
        }
    }

    private func schedule(frames: Int, fill: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>?) -> Void) {
        guard frames > 0 else { return }
        let accept = lock.withLock { () -> Bool in
            guard running, queuedFrames + frames <= maxQueuedFrames else { return false }
            queuedFrames += frames
            return true
        }
        guard accept, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channels = buffer.floatChannelData else {
            if accept { lock.withLock { queuedFrames -= frames } }
            return
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        fill(channels[0], format.channelCount > 1 ? channels[1] : nil)
        player.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.queuedFrames -= frames }
        }
    }
}
