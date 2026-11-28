import SwiftUI
import UIKit

/// Press-and-hold, then drag, to read a chart. It is a plain UIKit long-press recogniser that
///  * never takes part in a swipe: moving before the hold completes fails it, so the page scrolls as usual, and
///  * once the hold has begun, switches off the enclosing scroll views until the finger lifts, so dragging along the
///    chart doesn't also scroll the page.
struct HoldToInspect: UIViewRepresentable {
    var onChange: (CGFloat) -> Void
    var onEnd: () -> Void

    func makeUIView(context: Context) -> UIView {
        let v = UIView(); v.backgroundColor = .clear
        let g = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        g.minimumPressDuration = 0.25; g.allowableMovement = 10
        g.delegate = context.coordinator
        v.addGestureRecognizer(g)
        return v
    }
    func updateUIView(_ v: UIView, context: Context) { context.coordinator.parent = self }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HoldToInspect
        private var locked: [UIScrollView] = []
        init(_ p: HoldToInspect) { parent = p }

        @objc func handle(_ g: UILongPressGestureRecognizer) {
            let x = g.location(in: g.view).x
            switch g.state {
            case .began: lock(g.view); parent.onChange(x)
            case .changed: parent.onChange(x)
            default: unlock(); parent.onEnd()
            }
        }
        private func lock(_ v: UIView?) {
            var p = v?.superview
            while let q = p { if let s = q as? UIScrollView, s.isScrollEnabled { s.isScrollEnabled = false; locked.append(s) }; p = q.superview }
        }
        private func unlock() { locked.forEach { $0.isScrollEnabled = true }; locked = [] }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
