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
        private var keyboardUp = false
        private var observers: [NSObjectProtocol] = []
        override var canBecomeFirstResponder: Bool { true }
        /// True while any text field / search field is being edited.
        private static func textInputIsActive() -> Bool {
            func find(_ v: UIView) -> Bool { if v.isFirstResponder, v is UITextInput { return true }; return v.subviews.contains(where: find) }
            return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).contains(where: find)
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            let nc = NotificationCenter.default
            observers = [
                nc.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in self?.keyboardUp = true },
                nc.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] _ in self?.keyboardUp = false; self?.becomeFirstResponder() }
            ]
            becomeFirstResponder()
            // Reclaim first responder (a sheet can take it) — but never while the keyboard is up, or we would steal focus from a text field.
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self, !self.keyboardUp, !self.isFirstResponder, !Self.textInputIsActive() else { return }
                self.becomeFirstResponder()
            }
        }
        override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); timer?.invalidate(); observers.forEach(NotificationCenter.default.removeObserver); observers = [] }
        override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
            if motion == .motionShake { onShake() }
        }
    }
}
