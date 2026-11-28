import CoreMotion
import UIKit

/// Reads the phone's tilt from the motion sensors and reports which way gravity pulls along the screen's horizontal axis.
/// -1 means the left edge is low, +1 means the right edge is low; +/-1 is reached at about 35 degrees of tilt.
@MainActor final class TiltSensor {
    private let motion = CMMotionManager()
    private var running = false

    func start(_ onChange: @escaping @MainActor (Double) -> Void) {
        guard !running, motion.isDeviceMotionAvailable else { return }
        running = true
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { m, _ in
            guard let g = m?.gravity else { return }
            let side: Double
            switch Self.orientation() {
            case .portraitUpsideDown: side = -g.x
            case .landscapeLeft: side = g.y
            case .landscapeRight: side = -g.y
            default: side = g.x
            }
            MainActor.assumeIsolated { onChange(max(-1, min(1, side / 0.58))) }
        }
    }

    func stop() { motion.stopDeviceMotionUpdates(); running = false }

    private static func orientation() -> UIInterfaceOrientation {
        MainActor.assumeIsolated { (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.effectiveGeometry.interfaceOrientation ?? .portrait }
    }
}
