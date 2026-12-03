// A gesture recogniser that only watches. It never recognises, cancels or delays anything, so
// KeyboardKit's key gestures (tap, long-press callout, space drag) see every touch exactly as
// without it.

import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Receives the one touch `PassiveTouchRecognizer` follows.
protocol PassiveTouchObserver: AnyObject {
    /// The only finger on the keyboard went down.
    func touchBegan(_ touch: UITouch)
    /// It moved; `touches` are the coalesced samples in order.
    func touchMoved(_ touches: [UITouch])
    /// Another finger went down while it is still on the keyboard.
    func touchInterrupted()
    /// It lifted, or the system cancelled it.
    func touchFinished(_ touch: UITouch, cancelled: Bool)
}

/// Stays in `.possible` for the whole touch and fails when the last finger lifts.
/// API: `UIGestureRecognizer` subclassing (`UIGestureRecognizerSubclass`), `UIEvent.coalescedTouches(for:)`.
final class PassiveTouchRecognizer: UIGestureRecognizer {
    weak var observer: PassiveTouchObserver?

    /// The first finger down while no other was; nil for every later finger of a multi-touch.
    private var trackedTouch: UITouch?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if trackedTouch == nil, touches.count == 1, Self.activeTouchCount(in: event) == 1, let touch = touches.first {
            trackedTouch = touch
            observer?.touchBegan(touch)
        } else if trackedTouch != nil {
            observer?.touchInterrupted()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        observer?.touchMoved(event.coalescedTouches(for: touch) ?? [touch])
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
            observer?.touchFinished(touch, cancelled: cancelled)
        }
        if Self.activeTouchCount(in: event) == 0 {
            state = .failed
        }
    }

    /// Fingers still on the keyboard, the ones of the current callback included while they begin
    /// or move, excluded once they end.
    private static func activeTouchCount(in event: UIEvent) -> Int {
        (event.allTouches ?? []).filter { $0.phase != .ended && $0.phase != .cancelled }.count
    }
}
