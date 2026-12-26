#if canImport(UIKit)
import SwiftUI
import UIKit

/// Touches that a scroll view of SwiftUI does not tell apart: pinching sideways or upwards, and holding before moving,
/// which must neither delay scrolling nor scroll.
struct ScrollGestures: UIViewRepresentable {
    enum Pinch {
        /// The middle of the fingers, from the corner of what is in sight.
        case began(isVertical: Bool, center: CGPoint)
        /// Since it began.
        case changed(scale: CGFloat, center: CGPoint)
        case ended
    }

    enum Hold {
        case moved(from: CGPoint, to: CGPoint)
        case ended(from: CGPoint, to: CGPoint)
        case cancelled
    }

    /// Whether holding does something at a place.
    var canHold: (CGPoint) -> Bool
    var pinch: (Pinch) -> Void
    var hold: (Hold) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.gestures = self }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.attach(to: nil) }

    private final class Anchor: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var parent = superview
            while let view = parent, !(view is UIScrollView) { parent = view.superview }
            coordinator?.attach(to: window == nil ? nil : parent as? UIScrollView)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var gestures: ScrollGestures
        weak var view: UIView?
        private weak var scrollView: UIScrollView?
        private lazy var pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
        private lazy var hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        private var holdStart = CGPoint.zero

        init(_ gestures: ScrollGestures) {
            self.gestures = gestures
            super.init()
            pinch.delegate = self
            hold.delegate = self
            hold.minimumPressDuration = 0.35
        }

        func attach(to scrollView: UIScrollView?) {
            guard scrollView !== self.scrollView else { return }
            for recognizer in [pinch, hold] as [UIGestureRecognizer] {
                self.scrollView?.removeGestureRecognizer(recognizer)
                scrollView?.addGestureRecognizer(recognizer)
            }
            self.scrollView = scrollView
        }

        @objc private func pinched() {
            switch pinch.state {
            case .began:
                guard pinch.numberOfTouches >= 2 else { return }
                let a = pinch.location(ofTouch: 0, in: view), b = pinch.location(ofTouch: 1, in: view)
                // Most pinches are slanted, and time is what is zoomed most.
                gestures.pinch(.began(isVertical: abs(a.y - b.y) > 1.7 * abs(a.x - b.x), center: center))
                pinch.scale = 1
                // From here on the pinch scrolls too. This ends the touch for the scroll view.
                scrollView?.panGestureRecognizer.isEnabled = false
                scrollView?.panGestureRecognizer.isEnabled = true
            // One finger that is left would make the middle jump.
            case .changed: if pinch.numberOfTouches >= 2 { gestures.pinch(.changed(scale: pinch.scale, center: center)) }
            case .ended, .cancelled, .failed: gestures.pinch(.ended)
            default: break
            }
        }

        private var center: CGPoint {
            let point = pinch.location(in: scrollView), corner = scrollView?.bounds.origin ?? .zero
            return CGPoint(x: point.x - corner.x, y: point.y - corner.y)
        }

        @objc private func held() {
            let point = hold.location(in: view)
            switch hold.state {
            case .began:
                holdStart = point
                gestures.hold(.moved(from: point, to: point))
            case .changed: gestures.hold(.moved(from: holdStart, to: point))
            case .ended: gestures.hold(.ended(from: holdStart, to: point))
            case .cancelled, .failed: gestures.hold(.cancelled)
            default: break
            }
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            recognizer !== hold || gestures.canHold(touch.location(in: view))
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            recognizer === pinch && other !== hold
        }
    }
}
#endif
