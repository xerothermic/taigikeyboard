// Tells the action handler whether a finger is on the keyboard. KeyboardKit reports no lift for a touch that
// the system cancels, for Control Center or an alert, nor for one whose key goes from under the finger: the
// key stays pressed for it, and Backspace goes on repeating.

import UIKit
import UIKit.UIGestureRecognizerSubclass

/// A gesture recogniser that only watches. It never recognises, cancels or delays anything, so
/// KeyboardKit's key gestures (tap, long-press callout, space drag) see every touch exactly as
/// without it. Stays in `.possible` while a finger is down and fails when the last one lifts.
/// API: `UIGestureRecognizer` subclassing (`UIGestureRecognizerSubclass`).
final class TouchPresenceRecognizer: UIGestureRecognizer {
    /// Owns this recogniser, and rebuilds its action handler when the keyboard is shown again.
    weak var controller: KeyboardViewController?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_: Set<UITouch>, with _: UIEvent) {
        controller?.actionHandler?.fingerWentDown()
    }

    override func touchesEnded(_: Set<UITouch>, with event: UIEvent) {
        finish(with: event, isCancelled: false)
    }

    override func touchesCancelled(_: Set<UITouch>, with event: UIEvent) {
        finish(with: event, isCancelled: true)
    }

    // Never part of another recogniser's outcome, in either direction.

    override func canPrevent(_: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by _: UIGestureRecognizer) -> Bool {
        false
    }

    /// A finger left. Another one may still be there, or have come in the same event.
    private func finish(with event: UIEvent, isCancelled: Bool) {
        let isTouched = (event.allTouches ?? []).contains { touch in
            [.began, .moved, .stationary].contains(touch.phase)
        }
        guard !isTouched else { return }
        controller?.actionHandler?.lastFingerLeft(isCancelled: isCancelled)
        state = .failed
    }
}
