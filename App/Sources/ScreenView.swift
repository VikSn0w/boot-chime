import AppKit
import SwiftUI

/// Shows the guest framebuffer, letterboxed to keep its aspect ratio, and
/// forwards input: keys go to VNC as scancodes, pointer events to InputAgent
/// (Leopard). Mac OS 9 has no such helper: a click captures the Mac's pointer,
/// whose motion then goes to the guest's mouse over VNC until Control-Option
/// releases it.
final class ScreenNSView: NSView {
    var vnc: VNCClient?
    var input: InputAgent?
    /// Captured-pointer mode, for guests without InputAgent.
    var capturesPointer = false {
        didSet { if !capturesPointer { releasePointer() } }
    }
    var onCaptureChange: ((Bool) -> Void)?
    /// The Macintosh 128K: keys and the absolute pointer go straight to
    /// Mac128K (no VNC), and its 1-bit pixels are scaled without smoothing.
    var directInput = false {
        didSet { layer?.magnificationFilter = directInput ? .nearest : .linear }
    }
    private var captured = false
    private var buttons: UInt8 = 0  // VNC: 1 left, 2 middle, 4 right
    private var pendingMotion = CGPoint.zero
    private static let capturedSpeed: CGFloat = 0.5
    private var framebufferSize = CGSize.zero
    private var keyMonitor: Any?
    private var pressedKeys = Set<UInt16>()
    private var scrollRemainder: CGFloat = 0
    private static let contentsChanged = NSSelectorFromString("setContentsChanged")
    private static let hiddenCursor = NSCursor(image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspect
        layer?.magnificationFilter = .linear
        layer?.minificationFilter = .trilinear
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Shows the VNC surface. The same surface is reused for every frame, so a
    /// repeat call only tells Core Animation its pixels changed.
    func show(_ surface: IOSurface?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let surface, let layer, (layer.contents as AnyObject?) === surface,
           layer.responds(to: Self.contentsChanged) {
            // -[CALayer setContentsChanged] isn't exposed to Swift.
            layer.perform(Self.contentsChanged)
        } else {
            layer?.contents = nil
            layer?.contents = surface
        }
        CATransaction.commit()
        framebufferSize = surface.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
    }

    // MARK: - Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
            owner: self))
    }

    override func cursorUpdate(with event: NSEvent) {
        // The guest draws its own pointer into the framebuffer.
        (framebufferSize == .zero || (capturesPointer && !captured) ? NSCursor.arrow : Self.hiddenCursor).set()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseMoved(with event: NSEvent) { move(event) }
    override func mouseDragged(with event: NSEvent) { move(event) }
    override func rightMouseDragged(with event: NSEvent) { move(event) }
    override func otherMouseDragged(with event: NSEvent) { move(event) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if directInput {
            if let p = guestPoint(event) { Mac128K.shared.mouse(x: p.x, y: p.y) }
            Mac128K.shared.button(down: true)
            return
        }
        if capturesPointer && !captured {
            capturePointer()
            return
        }
        click(event, button: 0, down: true)
    }
    override func mouseUp(with event: NSEvent) {
        if directInput {
            Mac128K.shared.button(down: false)
            return
        }
        click(event, button: 0, down: false)
    }
    override func rightMouseDown(with event: NSEvent) { click(event, button: 1, down: true) }
    override func rightMouseUp(with event: NSEvent) { click(event, button: 1, down: false) }
    override func otherMouseDown(with event: NSEvent) { click(event, button: 2, down: true) }
    override func otherMouseUp(with event: NSEvent) { click(event, button: 2, down: false) }

    override func scrollWheel(with event: NSEvent) {
        guard !capturesPointer else { return }  // no wheel in captured mode yet
        // Trackpads report pixels; Leopard expects whole lines.
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 12 : event.scrollingDeltaY
        scrollRemainder += delta
        let lines = Int(scrollRemainder)
        guard lines != 0 else { return }
        scrollRemainder -= CGFloat(lines)
        input?.scroll(lines: lines, horizontal: 0)
    }

    private func move(_ event: NSEvent) {
        if directInput {
            if let p = guestPoint(event) { Mac128K.shared.mouse(x: p.x, y: p.y) }
            return
        }
        if capturesPointer {
            guard captured else { return }
            // macOS has already accelerated these deltas and OS 9 accelerates
            // again, so scale them down, keeping the fractions so slow moves
            // aren't lost to rounding.
            pendingMotion.x += event.deltaX * Self.capturedSpeed
            pendingMotion.y += event.deltaY * Self.capturedSpeed
            let dx = Int(pendingMotion.x), dy = Int(pendingMotion.y)
            guard dx != 0 || dy != 0 else { return }
            pendingMotion.x -= CGFloat(dx)
            pendingMotion.y -= CGFloat(dy)
            vnc?.sendPointer(dx: dx, dy: dy, buttons: buttons)
            return
        }
        guard let p = guestPoint(event) else { return }
        input?.move(x: p.x, y: p.y)
    }

    private func click(_ event: NSEvent, button: Int, down: Bool) {
        if capturesPointer {
            guard captured else { return }
            let bit: UInt8 = [1, 4, 2][button]  // left, right, middle
            if down { buttons |= bit } else { buttons &= ~bit }
            vnc?.sendPointer(dx: 0, dy: 0, buttons: buttons)
            return
        }
        guard let p = guestPoint(event) else { return }
        input?.button(button, down: down, x: p.x, y: p.y, clicks: event.clickCount)
    }

    /// Hides the Mac's pointer and keeps it in place; its motion goes to the
    /// guest as relative mouse movement.
    private func capturePointer() {
        guard !captured, vnc != nil else { return }
        captured = true
        NSCursor.hide()
        CGAssociateMouseAndMouseCursorPosition(0)
        onCaptureChange?(true)
    }

    private func releasePointer() {
        guard captured else { return }
        captured = false
        if buttons != 0 {
            buttons = 0
            vnc?.sendPointer(dx: 0, dy: 0, buttons: 0)
        }
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
        onCaptureChange?(false)
    }

    /// Converts a window location to framebuffer pixels, undoing the letterbox.
    private func guestPoint(_ event: NSEvent) -> (x: Int, y: Int)? {
        guard framebufferSize.width > 0 else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        let scale = min(bounds.width / framebufferSize.width, bounds.height / framebufferSize.height)
        let shown = CGSize(width: framebufferSize.width * scale, height: framebufferSize.height * scale)
        let origin = CGPoint(x: (bounds.width - shown.width) / 2, y: (bounds.height - shown.height) / 2)
        let x = (p.x - origin.x) / scale
        let y = (shown.height - (p.y - origin.y)) / scale
        return (Int(min(max(x, 0), framebufferSize.width - 1)),
                Int(min(max(y, 0), framebufferSize.height - 1)))
    }

    // MARK: - Keyboard

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        installKeyMonitor()
        return true
    }

    override func resignFirstResponder() -> Bool {
        releaseKeys()
        removeKeyMonitor()
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { removeKeyMonitor(); return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowResignedKey), name: NSWindow.didResignKeyNotification, object: window)
        window.makeFirstResponder(self)
    }

    @objc private func windowResignedKey() {
        releaseKeys()
        releasePointer()
    }

    /// A local monitor sees every key event before the menu bar does, including
    /// Command combinations and their key-ups, which normal keyDown/keyUp miss.
    /// Everything goes to the guest except Control-Command-F (host full screen).
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self, event.window === self.window, self.window?.firstResponder === self,
                  self.vnc != nil || self.directInput else { return event }
            if event.type == .keyDown,
               event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.control, .command],
               event.charactersIgnoringModifiers?.lowercased() == "f" {
                return event
            }
            // Control-Option gives the pointer back to the Mac.
            if event.type == .flagsChanged, self.captured,
               event.modifierFlags.intersection(.deviceIndependentFlagsMask).isSuperset(of: [.control, .option]) {
                self.releasePointer()
            }
            self.handle(event)
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func handle(_ event: NSEvent) {
        let code = event.keyCode
        switch event.type {
        case .keyDown:
            // The guest generates its own auto-repeat while the key is held.
            guard !event.isARepeat else { return }
            send(code, down: true)
        case .keyUp:
            send(code, down: false)
        case .flagsChanged:
            if code == KeyMap.capsLock {
                send(code, down: true)
                send(code, down: false)
            } else if let mask = KeyMap.modifierMask[code] {
                send(code, down: event.modifierFlags.rawValue & mask != 0)
            }
        default:
            break
        }
    }

    private func send(_ code: UInt16, down: Bool) {
        if directInput {
            // The 128K takes classic Mac key codes, which are AppKit's.
            if down { pressedKeys.insert(code) } else { pressedKeys.remove(code) }
            Mac128K.shared.key(Int(code), down: down)
            return
        }
        guard let qnum = KeyMap.qnum[code] else { return }
        if down { pressedKeys.insert(code) } else { pressedKeys.remove(code) }
        vnc?.sendKey(qnum: qnum, down: down)
    }

    /// Prevents stuck keys in the guest when focus leaves mid-press.
    private func releaseKeys() {
        for code in pressedKeys { send(code, down: false) }
    }
}

/// Hosts the shared ScreenNSView; VMController pushes frames into it directly
/// so SwiftUI doesn't re-render for every frame.
struct ScreenView: NSViewRepresentable {
    let vm: VMController

    func makeNSView(context: Context) -> ScreenNSView { vm.screenView }
    func updateNSView(_ view: ScreenNSView, context: Context) {}
}
