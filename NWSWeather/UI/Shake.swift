import SwiftUI
import UIKit

/// Invisible view controller that listens for a device shake (it keeps itself first responder, even after sheets come and go).
struct ShakeDetector: UIViewControllerRepresentable {
    var onShake: () -> Void
    func makeUIViewController(context: Context) -> ShakeVC { let v = ShakeVC(); v.onShake = onShake; return v }
    func updateUIViewController(_ vc: ShakeVC, context: Context) { vc.onShake = onShake }

    final class ShakeVC: UIViewController {
        var onShake: () -> Void = {}
        private var timer: Timer?
        override var canBecomeFirstResponder: Bool { true }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            becomeFirstResponder()
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self, !self.isFirstResponder else { return }
                self.becomeFirstResponder()
            }
        }
        override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); timer?.invalidate() }
        override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
            if motion == .motionShake { onShake() }
        }
    }
}
