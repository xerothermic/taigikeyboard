// Swipe typing: a gesture recogniser that only watches. It never recognises, cancels or
// delays anything, so KeyboardKit's key gestures (tap, long-press callout, space drag) see every
// touch exactly as without it.

import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Receives the touch a swipe may come from: always the newest one. Two thumbs take turns, so
/// what an older finger still does after the next one went down is no part of any swipe.
protocol SwipeTypingTouchObserver: AnyObject {
    /// A finger went down. An older one still on the keyboard is reported no further.
    func swipeTouchBegan(_ touch: UITouch)
    /// It moved; `touches` are the coalesced samples in order.
    func swipeTouchMoved(_ touches: [UITouch])
    /// It lifted, or the system cancelled it.
    func swipeTouchFinished(_ touch: UITouch, cancelled: Bool)
}

/// Stays in `.possible` for the whole touch and fails when the last finger lifts.
/// API: `UIGestureRecognizer` subclassing (`UIGestureRecognizerSubclass`), `UIEvent.coalescedTouches(for:)`.
final class SwipeTypingRecognizer: UIGestureRecognizer {
    weak var observer: SwipeTypingTouchObserver?

    /// The newest finger; nil once it lifted, also while an older one is still down.
    private var trackedTouch: UITouch?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            trackedTouch = touch
            observer?.swipeTouchBegan(touch)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        observer?.swipeTouchMoved(event.coalescedTouches(for: touch) ?? [touch])
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, with: event, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, with: event, cancelled: true)
    }

    override func reset() {
        super.reset()
        trackedTouch = nil
    }

    // Never part of another recogniser's outcome, in either direction.

    override func canPrevent(_: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by _: UIGestureRecognizer) -> Bool {
        false
    }

    private func finish(_ touches: Set<UITouch>, with event: UIEvent, cancelled: Bool) {
        if let touch = trackedTouch, touches.contains(touch) {
            trackedTouch = nil
            observer?.swipeTouchFinished(touch, cancelled: cancelled)
        }
        let isAnyFingerDown = (event.allTouches ?? []).contains { $0.phase != .ended && $0.phase != .cancelled }
        if !isAnyFingerDown {
            state = .failed
        }
    }
}
