import UIKit
import Network

final class NativeTouchController: NSObject {
    static let shared = NativeTouchController()

    private var listener: NWListener?
    private var activeConnection: NWConnection?
    private var activeIDs: [ObjectIdentifier: UInt8] = [:]
    private var nextID: UInt8 = 0

    override init() {
        super.init()
        startUDPServer()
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
            if error == nil { self?.drainIncoming(on: conn) }
        }
    }

    func handleTouches(_ touches: Set<UITouch>, in view: UIView, contentRect: CGRect? = nil) {
        guard let conn = activeConnection else { return }
        let targetRect = contentRect ?? view.bounds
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
            let nx = max(0.0, min(1.0, (loc.x - targetRect.minX) / targetRect.width))
            let ny = max(0.0, min(1.0, (loc.y - targetRect.minY) / targetRect.height))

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
 
