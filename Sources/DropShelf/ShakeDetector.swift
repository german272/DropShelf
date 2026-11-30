import AppKit

/// Detects a horizontal "shake" of the cursor while the user is dragging something
/// in another app. No Accessibility permission is needed: we only watch global
/// mouse-down events and then poll the cursor position while the button is held.
final class ShakeDetector {
    enum Sensitivity: Int, CaseIterable {
        case low = 0, normal = 1, high = 2

        var title: String {
            switch self {
            case .low: return "Низкая"
            case .normal: return "Обычная"
            case .high: return "Высокая"
            }
        }

        /// (minimum stroke length in points, reversals needed, time window in seconds)
        fileprivate var params: (minStroke: CGFloat, reversals: Int, window: TimeInterval) {
            switch self {
            case .low: return (60, 4, 0.8)
            case .normal: return (40, 3, 0.7)
            case .high: return (25, 2, 0.6)
            }
        }
    }

    var isEnabled = true
    var sensitivity: Sensitivity = .normal
    /// Called on the main thread with the cursor location (screen coordinates).
    var onShake: ((NSPoint) -> Void)?
    /// Called when the mouse button is released after a shake fired.
    var onDragEndedAfterShake: (() -> Void)?

    private var monitor: Any?
    private var timer: Timer?
    private var dragChangeCount = 0
    private var dragActive = false
    private var fired = false
    private var direction = 0
    private var anchorX: CGFloat = 0
    private var extremeX: CGFloat = 0
    private var reversals: [TimeInterval] = []

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            self?.mouseDown()
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        stopPolling()
    }

    private func mouseDown() {
        guard isEnabled else { return }
        dragChangeCount = NSPasteboard(name: .drag).changeCount
        dragActive = false
        fired = false
        direction = 0
        reversals.removeAll()
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        if NSEvent.pressedMouseButtons & 1 == 0 {
            stopPolling()
            if fired { onDragEndedAfterShake?() }
            return
        }
        guard !fired else { return }

        let x = NSEvent.mouseLocation.x
        if !dragActive {
            // A new drag session replaces the drag pasteboard contents.
            guard NSPasteboard(name: .drag).changeCount != dragChangeCount else { return }
            dragActive = true
            anchorX = x
            extremeX = x
            return
        }

        let p = sensitivity.params
        let now = ProcessInfo.processInfo.systemUptime

        switch direction {
        case 0:
            if abs(x - anchorX) >= p.minStroke {
                direction = x > anchorX ? 1 : -1
                extremeX = x
            }
        case 1:
            if x > extremeX { extremeX = x }
            else if extremeX - x >= p.minStroke { reversals.append(now); direction = -1; extremeX = x }
        default:
            if x < extremeX { extremeX = x }
            else if x - extremeX >= p.minStroke { reversals.append(now); direction = 1; extremeX = x }
        }

        reversals.removeAll { now - $0 > p.window }
        if reversals.count >= p.reversals {
            fired = true
            onShake?(NSEvent.mouseLocation)
        }
    }
}

