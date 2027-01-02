// Touches on the keys: a gesture recogniser that only watches. It never recognises, cancels or
// delays anything, so KeyboardKit's key gestures (tap, long-press callout, space drag) see every
// touch exactly as without it.

import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Receives the touches on the keyboard: where each one goes down, and how it goes on.
protocol KeyTouchObserver: AnyObject {
    /// A finger went down.
    func keyTouchBegan(_ touch: UITouch)
    /// It moved; `samples` are the coalesced samples in order, which are touches of their own.
    func keyTouchMoved(_ touch: UITouch, samples: [UITouch])
    /// Fingers lifted in the same moment, or the system cancelled them.
    func keyTouchesFinished(_ touches: [UITouch], cancelled: Bool)
}

/// Stays in `.possible` for the whole touch and fails when the last finger lifts.
/// API: `UIGestureRecognizer` subclassing (`UIGestureRecognizerSubclass`), `UIEvent.coalescedTouches(for:)`.
final class KeyTouchRecognizer: UIGestureRecognizer {
    weak var observer: KeyTouchObserver?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent) {
        for touch in inOrder(touches) {
            observer?.keyTouchBegan(touch)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in inOrder(touches) {
            observer?.keyTouchMoved(touch, samples: event.coalescedTouches(for: touch) ?? [touch])
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, with: event, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, with: event, cancelled: true)
    }

    // Never part of another recogniser's outcome, in either direction.

    override func canPrevent(_: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by _: UIGestureRecognizer) -> Bool {
        false
    }

    private func finish(_ touches: Set<UITouch>, with event: UIEvent, cancelled: Bool) {
        observer?.keyTouchesFinished(inOrder(touches), cancelled: cancelled)
        let isAnyFingerDown = (event.allTouches ?? []).contains { $0.phase != .ended && $0.phase != .cancelled }
        if !isAnyFingerDown {
            state = .failed
        }
    }

    private func inOrder(_ touches: Set<UITouch>) -> [UITouch] {
        touches.sorted { $0.timestamp < $1.timestamp }
    }
}
