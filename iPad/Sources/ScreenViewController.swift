import GameController
import IOSurface
import SwiftUI
import UIKit

/// Shows Leopard's screen, letterboxed, and feeds it the keyboard and mouse.
///
/// With a USB/Bluetooth mouse the pointer is captured (iPadOS pointer lock),
/// and raw mouse deltas go to the guest's USB mouse, so Leopard moves its own
/// pointer with its own acceleration, like a real Mac. Without a mouse, one
/// finger drags the pointer and a tap clicks.
final class ScreenViewController: UIViewController, UIGestureRecognizerDelegate {
    var onToggleControls: (() -> Void)?

    private let screenLayer = CALayer()
    private var buttons: UInt8 = 0
    private var pending = (dx: 0.0, dy: 0.0)
    private var pressed = Set<Int>()
    private static let contentsChanged = NSSelectorFromString("setContentsChanged")

    private var vnc: VNCClient? { VMEngine.shared.vnc }
    /// The Macintosh 128K: input goes to Mac128K (Mini vMac) instead of
    /// VNC, with the pointer as an absolute position kept here.
    private var is128K: Bool { VMEngine.shared.machine == .mac128K }
    private var pointer = (x: Double(Mac128K.width) / 2, y: Double(Mac128K.height) / 2)

    /// The one on screen; the root controller defers pointer lock to it.
    nonisolated(unsafe) static weak var current: ScreenViewController?

    override func viewDidLoad() {
        super.viewDidLoad()
        Self.current = self
        view.backgroundColor = .black
        screenLayer.contentsGravity = .resizeAspect
        screenLayer.magnificationFilter = .linear
        screenLayer.minificationFilter = .trilinear
        view.layer.addSublayer(screenLayer)

        VMEngine.shared.onFrame = { [weak self] surface in self?.show(surface) }

        // Touch fallback, and a way back to the controls.
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        pan.allowedTouchTypes = Self.fingerAndPencil
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.allowedTouchTypes = Self.fingerAndPencil
        tap.delegate = self
        view.addGestureRecognizer(tap)
        // Touch and hold, then drag: the button stays down while the finger
        // moves (classic Mac menus only stay open while it's held; also for
        // dragging icons and windows). A quick drag just moves the pointer.
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        hold.allowedTouchTypes = Self.fingerAndPencil
        hold.delegate = self
        hold.minimumPressDuration = 0.35
        view.addGestureRecognizer(hold)
        // Apple Pencil on the 128K: it points exactly where it touches, and
        // touching down presses the button (drawing in MacPaint). On the G4s
        // it acts like a finger (the gestures above).
        let pencil = UILongPressGestureRecognizer(target: self, action: #selector(penciled))
        pencil.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        pencil.minimumPressDuration = 0
        pencil.allowableMovement = .greatestFiniteMagnitude
        pencil.delegate = self
        pencilGesture = pencil
        view.addGestureRecognizer(pencil)
        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(toggleControls))
        twoFingerTap.numberOfTouchesRequired = 2
        view.addGestureRecognizer(twoFingerTap)
        tap.require(toFail: twoFingerTap)

        NotificationCenter.default.addObserver(self, selector: #selector(mouseConnected), name: .GCMouseDidConnect, object: nil)
        GCMouse.mice().forEach(attach)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        screenLayer.frame = view.bounds
        CATransaction.commit()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        updatePointerLock()
    }

    /// False while the app's controls are shown, so the pointer can reach them.
    var captureMouse = true {
        didSet { if captureMouse != oldValue { updatePointerLock() } }
    }

    private func updatePointerLock() {
        view.window?.rootViewController?.setNeedsUpdateOfPrefersPointerLocked()
        if captureMouse { becomeFirstResponder() }
    }

    override var prefersPointerLocked: Bool { captureMouse }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
    override var canBecomeFirstResponder: Bool { true }

    /// The same surface is reused for every frame, so a repeat call only tells
    /// Core Animation its pixels changed.
    private func show(_ surface: IOSurface) {
        // The 128K's 1-bit pixels stay sharp when scaled up.
        let filter: CALayerContentsFilter = is128K ? .nearest : .linear
        if screenLayer.magnificationFilter != filter { screenLayer.magnificationFilter = filter }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if (screenLayer.contents as AnyObject?) === surface, screenLayer.responds(to: Self.contentsChanged) {
            screenLayer.perform(Self.contentsChanged)
        } else {
            screenLayer.contents = surface
        }
        CATransaction.commit()
    }

    // MARK: - Mouse

    @objc private func mouseConnected(_ note: Notification) {
        (note.object as? GCMouse).map(attach)
    }

    private func attach(_ mouse: GCMouse) {
        guard let input = mouse.mouseInput else { return }
        input.mouseMovedHandler = { [weak self] _, dx, dy in
            // GameController's y axis points up; the guest's points down.
            guard let self, self.captureMouse else { return }
            self.move(dx: Double(dx), dy: Double(-dy))
        }
        input.leftButton.pressedChangedHandler = { [weak self] _, _, down in
            guard let self, self.captureMouse || !down else { return }
            self.setButton(0, down)
        }
        input.rightButton?.pressedChangedHandler = { [weak self] _, _, down in self?.setButton(2, down) }
        input.middleButton?.pressedChangedHandler = { [weak self] _, _, down in self?.setButton(1, down) }
        input.scroll.yAxis.valueChangedHandler = { [weak self] _, value in
            guard let self, value != 0 else { return }
            self.wheel(up: value > 0)
        }
    }

    private func move(dx: Double, dy: Double) {
        if is128K {
            pointer.x = min(max(pointer.x + dx, 0), Double(Mac128K.width - 1))
            pointer.y = min(max(pointer.y + dy, 0), Double(Mac128K.height - 1))
            Mac128K.shared.mouse(x: Int(pointer.x), y: Int(pointer.y))
            return
        }
        pending.dx += dx
        pending.dy += dy
        let ix = Int(pending.dx.rounded(.towardZero)), iy = Int(pending.dy.rounded(.towardZero))
        guard ix != 0 || iy != 0 else { return }
        pending.dx -= Double(ix)
        pending.dy -= Double(iy)
        vnc?.sendPointer(dx: ix, dy: iy, buttons: buttons)
    }

    private func setButton(_ bit: UInt8, _ down: Bool) {
        if down { buttons |= 1 << bit } else { buttons &= ~(1 << bit) }
        if is128K {
            // One button on a 128K: any of them clicks.
            Mac128K.shared.button(down: buttons != 0)
            return
        }
        vnc?.sendPointer(dx: 0, dy: 0, buttons: buttons)
    }

    private func wheel(up: Bool) {
        guard !is128K else { return }
        let bit: UInt8 = up ? 1 << 3 : 1 << 4
        vnc?.sendPointer(dx: 0, dy: 0, buttons: buttons | bit)
        vnc?.sendPointer(dx: 0, dy: 0, buttons: buttons)
    }

    // MARK: - Touch

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        let t = pan.translation(in: view)
        pan.setTranslation(.zero, in: view)
        // Finger points to screen pixels, roughly: scale up to the guest's size.
        let scale = guestScale
        move(dx: t.x * scale, dy: t.y * scale)
    }

    private var holdLocation = CGPoint.zero
    private weak var pencilGesture: UIGestureRecognizer?
    private static let fingerAndPencil = [UITouch.TouchType.direct, .pencil].map { NSNumber(value: $0.rawValue) }

    /// Pencil touches go to the absolute-pointer gesture on the 128K, to
    /// the finger gestures otherwise.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard touch.type == .pencil else { return gesture !== pencilGesture }
        return (gesture === pencilGesture) == is128K
    }

    @objc private func penciled(_ pencil: UILongPressGestureRecognizer) {
        guard let point = guestPoint(pencil.location(in: view)) else { return }
        pointer = (Double(point.x), Double(point.y))
        Mac128K.shared.mouse(x: point.x, y: point.y)
        switch pencil.state {
        case .began: setButton(0, true)
        case .changed: break
        default: setButton(0, false)
        }
    }

    /// A point in the view on the 128K's 512 x 342 screen, undoing the
    /// letterbox (the screen layer keeps its aspect ratio).
    private func guestPoint(_ p: CGPoint) -> (x: Int, y: Int)? {
        let w = Double(Mac128K.width), h = Double(Mac128K.height)
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(bounds.width / w, bounds.height / h)
        let ox = (bounds.width - w * scale) / 2, oy = (bounds.height - h * scale) / 2
        let x = min(max((p.x - ox) / scale, 0), w - 1)
        let y = min(max((p.y - oy) / scale, 0), h - 1)
        return (Int(x), Int(y))
    }

    @objc private func held(_ hold: UILongPressGestureRecognizer) {
        let location = hold.location(in: view)
        switch hold.state {
        case .began:
            holdLocation = location
            setButton(0, true)
        case .changed:
            let scale = guestScale
            move(dx: (location.x - holdLocation.x) * scale, dy: (location.y - holdLocation.y) * scale)
            holdLocation = location
        default:
            setButton(0, false)
        }
    }

    @objc private func tapped() {
        setButton(0, true)
        setButton(0, false)
    }

    @objc private func toggleControls() { onToggleControls?() }

    private var guestScale: Double {
        guard view.bounds.width > 0 else { return 1 }
        if is128K { return Double(Mac128K.width) / view.bounds.width }
        guard let vnc, vnc.width > 0 else { return 1 }
        return Double(vnc.width) / view.bounds.width
    }

    private func sendKey(_ usage: Int, down: Bool) -> Bool {
        if is128K {
            guard let key = HIDKeyMap.macKey(usage) else { return false }
            Mac128K.shared.key(key, down: down)
            return true
        }
        guard let qnum = HIDKeyMap.qnum(usage) else { return false }
        vnc?.sendKey(qnum: qnum, down: down)
        return true
    }

    // MARK: - Keyboard

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            guard let key = press.key, sendKey(key.keyCode.rawValue, down: true) else {
                unhandled.insert(press)
                continue
            }
            pressed.insert(key.keyCode.rawValue)
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        release(presses, with: event, cancelled: false)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        release(presses, with: event, cancelled: true)
    }

    private func release(_ presses: Set<UIPress>, with event: UIPressesEvent?, cancelled: Bool) {
        var unhandled = Set<UIPress>()
        for press in presses {
            guard let key = press.key, sendKey(key.keyCode.rawValue, down: false) else {
                unhandled.insert(press)
                continue
            }
            pressed.remove(key.keyCode.rawValue)
        }
        guard !unhandled.isEmpty else { return }
        if cancelled { super.pressesCancelled(unhandled, with: event) } else { super.pressesEnded(unhandled, with: event) }
    }

    /// Lets go of every key and button, e.g. when the app loses focus, so
    /// nothing stays stuck down in the guest.
    func releaseAll() {
        for usage in pressed { _ = sendKey(usage, down: false) }
        pressed.removeAll()
        if buttons != 0 {
            buttons = 0
            if is128K { Mac128K.shared.button(down: false) } else { vnc?.sendPointer(dx: 0, dy: 0, buttons: 0) }
        }
    }
}

struct ScreenView: UIViewControllerRepresentable {
    var captureMouse: Bool
    var onToggleControls: () -> Void

    func makeUIViewController(context: Context) -> ScreenViewController {
        let controller = ScreenViewController()
        controller.onToggleControls = onToggleControls
        controller.captureMouse = captureMouse
        return controller
    }

    func updateUIViewController(_ controller: ScreenViewController, context: Context) {
        controller.onToggleControls = onToggleControls
        controller.captureMouse = captureMouse
    }
}
