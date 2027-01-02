// Tells the action handler whether a finger is on the keyboard, on which key each one came down, and which key one has
// slid to that came down on Shift or a page key. KeyboardKit reports no lift for a touch that the system cancels, for Control Center or an alert, nor
// for one whose key goes from under the finger: the key stays pressed for it, and Backspace goes on repeating. A finger
// that leaves its key stays with that key for KeyboardKit.

import UIKit
import UIKit.UIGestureRecognizerSubclass

/// A gesture recogniser that only watches. It never recognises, cancels or delays anything, so
/// KeyboardKit's key gestures (tap, long-press callout, space drag) see every touch exactly as
/// without it. Stays in `.possible` while a finger is down and fails when the last one lifts.
/// API: `UIGestureRecognizer` subclassing (`UIGestureRecognizerSubclass`).
final class TouchPresenceRecognizer: UIGestureRecognizer {
    /// Owns this recogniser, and rebuilds its action handler when the keyboard is shown again.
    weak var controller: KeyboardViewController?

    /// Where the keys are.
    var surface: KeyTouchSurface?

    /// The finger that came down last on a key that a slide starts on (`KeySlide`), and that key.
    private var slide: (touch: UITouch, start: KeyMap.Key)?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent) {
        controller?.actionHandler?.fingerWentDown()
        guard let surface, !surface.isPanelOpen else { return }
        for touch in touches {
            let point = touch.location(in: surface.anchorView)
            guard let key = surface.map.key(at: point) else { continue }
            if KeySlide.starts(on: key.action) {
                slide = (touch, key)
            }
            // Beside the keys KeyboardKit may have none for it.
            if key.shape.distance(to: point) <= 0 {
                controller?.actionHandler?.finger(ObjectIdentifier(touch), cameDownOn: key.action)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with _: UIEvent) {
        followSlide(of: touches, isLifted: false)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        followSlide(of: touches, isLifted: true)
        finish(touches, with: event, isCancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if let slide, touches.contains(slide.touch) {
            self.slide = nil
            controller?.actionHandler?.cancelKeySlide()
        }
        finish(touches, with: event, isCancelled: true)
    }

    override func reset() {
        super.reset()
        slide = nil
    }

    // Never part of another recogniser's outcome, in either direction.

    override func canPrevent(_: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by _: UIGestureRecognizer) -> Bool {
        false
    }

    private func followSlide(of touches: Set<UITouch>, isLifted: Bool) {
        guard let surface, let (touch, start) = slide, touches.contains(touch) else { return }
        let point = touch.location(in: surface.anchorView)
        // A letter it has slid to was touched where the finger lifts.
        if isLifted, let touched = surface.touchedPlace(at: point) {
            controller?.actionHandler?.typedTouches.fingerCameDown(on: touched.key, at: touched.point, of: surface.keys)
        }
        controller?.actionHandler?.followKeySlide(
            from: start,
            to: point,
            on: surface.map,
            isLifted: isLifted,
        )
        if isLifted {
            slide = nil
        }
    }

    /// Fingers left. Another one may still be there, or have come in the same event.
    private func finish(_ touches: Set<UITouch>, with event: UIEvent, isCancelled: Bool) {
        for touch in touches {
            controller?.actionHandler?.fingerLeft(ObjectIdentifier(touch), isCancelled: isCancelled)
        }
        let isTouched = (event.allTouches ?? []).contains { touch in
            [.began, .moved, .stationary].contains(touch.phase)
        }
        guard !isTouched else { return }
        controller?.actionHandler?.lastFingerLeft(isCancelled: isCancelled)
        state = .failed
    }
}
