import UIKit
import Network

@objc final class NativeTouchAutoLoader: NSObject {
    @objc static func loadBridge() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            NativeTouchController.shared.installOverlay()
        }
    }
}

final class NativeTouchController: NSObject {
    static let shared = NativeTouchController()

    private let prefKey = "iDream_NativeTouchEnabled"
    private var listener: NWListener?
    private var activeConnection: NWConnection? {
        didSet {
            DispatchQueue.main.async {
                self.syncOverlayInteraction()
            }
        }
    }

    // Persist user toggle state across app restarts and VM reboots
    var isNativeTouchEnabled: Bool {
        get {
            // Default to true on first launch if never set, or read saved preference
            if UserDefaults.standard.object(forKey: prefKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: prefKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: prefKey)
            DispatchQueue.main.async {
                self.syncOverlayInteraction()
                TouchFloatingHUD.shared.updateState(isNative: newValue)
            }
        }
    }

    private var activeIDs: [ObjectIdentifier: UInt8] = [:]
    private var nextID: UInt8 = 0
    private var overlayView: TouchPassthroughOverlay?

    override init() {
        super.init()
        startUDPServer()
    }

    private func syncOverlayInteraction() {
        // Intercept touches only when BOTH user switch is ON and guest agent is actively connected
        let shouldIntercept = isNativeTouchEnabled && (activeConnection != nil)
        overlayView?.isUserInteractionEnabled = shouldIntercept
    }

    func installOverlay() {
        guard overlayView == nil else { return }
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }) else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.installOverlay()
            }
            return
        }

        let overlay = TouchPassthroughOverlay(frame: window.bounds)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.isMultipleTouchEnabled = true
        window.addSubview(overlay)
        self.overlayView = overlay
        syncOverlayInteraction()

        TouchFloatingHUD.shared.install(in: window)
        TouchFloatingHUD.shared.updateState(isNative: isNativeTouchEnabled)
    }

    private func startUDPServer() {
        listener?.cancel()
        guard let listener = try? NWListener(using: .udp, on: 19876) else { return }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] conn in
            self?.activeConnection?.cancel()
            self?.activeConnection = conn
            conn.start(queue: .global(qos: .userInteractive))
            self?.drainIncoming(on: conn)
        }
        listener.start(queue: .global(qos: .userInteractive))
    }

    private func drainIncoming(on conn: NWConnection) {
        conn.receiveMessage { [weak self] _, _, _, error in
            if error == nil {
                self?.drainIncoming(on: conn)
            } else {
                if self?.activeConnection === conn {
                    self?.activeConnection = nil
                }
            }
        }
    }

    func handleTouches(_ touches: Set<UITouch>, in view: UIView) {
        guard isNativeTouchEnabled, let conn = activeConnection else { return }
        let targetRect = view.bounds
        guard targetRect.width > 0, targetRect.height > 0 else { return }

        var buffer = Data(count: 32)
        buffer[0] = 0x01

        var count = 0
        var endedIDs: [ObjectIdentifier] = []

        for touch in touches {
            if count >= 5 { break }
            let objID = ObjectIdentifier(touch)
            let cid = assignID(for: objID)

            let loc = touch.location(in: view)
            let nx = max(0.0, min(1.0, loc.x / targetRect.width))
            let ny = max(0.0, min(1.0, loc.y / targetRect.height))

            let hx = UInt16((nx * 32767.0).rounded()).littleEndian
            let hy = UInt16((ny * 32767.0).rounded()).littleEndian

            let flags: UInt8
            switch touch.phase {
            case .began, .moved, .stationary:
                flags = 0x03
            case .ended, .cancelled:
                flags = 0x00
                endedIDs.append(objID)
            @unknown default:
                flags = 0x00
            }

            let offset = 1 + (count * 6)
            buffer[offset] = flags
            buffer[offset + 1] = cid
            withUnsafeBytes(of: hx) { buffer.replaceSubrange((offset + 2)..<(offset + 4), with: $0) }
            withUnsafeBytes(of: hy) { buffer.replaceSubrange((offset + 4)..<(offset + 6), with: $0) }
            count += 1
        }

        if count > 0 {
            buffer[31] = UInt8(count)
            conn.send(content: buffer, completion: .contentProcessed { _ in })
        }

        for id in endedIDs { activeIDs.removeValue(forKey: id) }

        if activeIDs.isEmpty && !endedIDs.isEmpty {
            var emptyBuffer = Data(count: 32)
            emptyBuffer[0] = 0x01
            emptyBuffer[31] = 0x00
            conn.send(content: emptyBuffer, completion: .contentProcessed { _ in })
        }
    }

    private func assignID(for id: ObjectIdentifier) -> UInt8 {
        if let existing = activeIDs[id] { return existing }
        for _ in 0..<128 {
            let candidate = nextID
            nextID = (nextID + 1) & 0x7F
            if !activeIDs.values.contains(candidate) {
                activeIDs[id] = candidate
                return candidate
            }
        }
        return 0
    }
}

private final class TouchPassthroughOverlay: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let all = event?.allTouches { NativeTouchController.shared.handleTouches(all, in: self) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let all = event?.allTouches { NativeTouchController.shared.handleTouches(all, in: self) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let all = event?.allTouches { NativeTouchController.shared.handleTouches(all, in: self) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let all = event?.allTouches { NativeTouchController.shared.handleTouches(all, in: self) }
    }
}

// Draggable floating HUD button to toggle between Trackpad and Native Touch
final class TouchFloatingHUD: UIButton {
    static let shared = TouchFloatingHUD()

    private init() {
        super.init(frame: CGRect(x: 20, y: 60, width: 118, height: 32))
        layer.cornerRadius = 16
        layer.borderWidth = 1
        layer.borderColor = UIColor.white.withAlphaComponent(0.3).cgColor
        titleLabel?.font = .systemFont(ofSize: 12, weight: .bold)
        updateState(isNative: NativeTouchController.shared.isNativeTouchEnabled)

        addTarget(self, action: #selector(toggleMode), for: .touchUpInside)
        let drag = UIPanGestureRecognizer(target: self, action: #selector(handleDrag(_:)))
        addGestureRecognizer(drag)
    }

    required init?(coder: NSCoder) { fatalError() }

    func install(in window: UIWindow) {
        if superview == nil {
            window.addSubview(self)
        }
        window.bringSubviewToFront(self)
    }

    func updateState(isNative: Bool) {
        if isNative {
            setTitle("👆 Native Touch", for: .normal)
            backgroundColor = UIColor.systemBlue.withAlphaComponent(0.8)
        } else {
            setTitle("🖱️ Trackpad", for: .normal)
            backgroundColor = UIColor.black.withAlphaComponent(0.55)
        }
        superview?.bringSubviewToFront(self)
    }

    @objc private func toggleMode() {
        NativeTouchController.shared.isNativeTouchEnabled.toggle()
    }

    @objc private func handleDrag(_ gesture: UIPanGestureRecognizer) {
        guard let parent = superview else { return }
        let translation = gesture.translation(in: parent)
        center = CGPoint(x: center.x + translation.x, y: center.y + translation.y)
        gesture.setTranslation(.zero, in: parent)
    }
}
