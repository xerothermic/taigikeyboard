// Ergonomic layouts (iOS only, not for upstream): two fingers that come to rest on the keys in D's and J's places
// take hold of the keys and shape them as they move (`ErgonomicShapeGesture`), on the normal keyboard and in every
// shape. The gesture recogniser only watches, like `KeyTouchRecognizer`; that the fingers are on those two keys, and
// that neither has typed yet, the action handler knows (`ActionHandler.isShapingPairHeld`).

import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Owns the recogniser for one `KeyboardViewController`, which owns this object; everything it needs from the
/// controller comes through weak-capturing closures.
final class ErgonomicShapeTrigger {
    struct Dependencies {
        /// D and J are both down and neither has typed.
        let isPairHeld: () -> Bool
        /// How the keys are now.
        let source: () -> ErgonomicShapeGesture.Source
        /// The two fingers take hold of the keys: they type nothing any more.
        let begin: () -> Void
        /// They have the keys like this.
        let follow: (ErgonomicShapeTracker) -> Void
        /// Another shape is kept now if they let go.
        let tick: () -> Void
        /// They let go; nil when the system took them away, which keeps nothing.
        let end: (ErgonomicShapeGesture.Outcome?) -> Void
    }

    private let dependencies: Dependencies
    private let recognizer = ErgonomicShapeRecognizer(target: nil, action: nil)
    private var hold = ErgonomicShapeHold<ObjectIdentifier>()
    private var wait: DispatchWorkItem?

    init(dependencies: Dependencies) {
        self.dependencies = dependencies
        recognizer.trigger = self
    }

    /// Starts watching touches on `view` (the controller's root view).
    func install(in view: UIView) {
        view.addGestureRecognizer(recognizer)
    }

    /// Stops watching; fingers that hold the keys keep nothing.
    func uninstall() {
        recognizer.view?.removeGestureRecognizer(recognizer)
        forgetFingers()
    }

    // MARK: - Touches (from the recogniser)

    fileprivate func fingersCameDown(_ touches: Set<UITouch>) {
        for touch in touches {
            hold.cameDown(ObjectIdentifier(touch), at: touch.location(in: recognizer.view))
        }
        wait?.cancel()
        guard hold.isResting else { return }
        let wait = DispatchWorkItem { [weak self] in
            self?.takeHold()
        }
        self.wait = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + ErgonomicShaping.holdDelay, execute: wait)
    }

    fileprivate func fingersMoved(_ touches: Set<UITouch>) {
        let points = touches.map { (ObjectIdentifier($0), $0.location(in: recognizer.view)) }
        let change = hold.moved(to: Dictionary(points) { $1 })
        guard change.keys, let tracker = hold.tracker else { return }
        dependencies.follow(tracker)
        if change.outcome {
            dependencies.tick()
        }
    }

    fileprivate func fingersLeft(_ touches: Set<UITouch>, isCancelled: Bool) {
        for touch in touches {
            switch hold.left(ObjectIdentifier(touch), isCancelled: isCancelled) {
            case let .keeps(outcome): dependencies.end(outcome)
            case .cancelled: dependencies.end(nil)
            case nil: break
            }
        }
    }

    fileprivate func forgetFingers() {
        wait?.cancel()
        let wereHolding = hold.tracker != nil
        hold = ErgonomicShapeHold()
        if wereHolding {
            dependencies.end(nil)
        }
    }

    // MARK: - Private

    /// The two fingers have rested long enough.
    private func takeHold() {
        guard hold.isResting, dependencies.isPairHeld(), let view = recognizer.view else { return }
        hold.takeHold(from: dependencies.source(), width: view.bounds.width)
        guard let tracker = hold.tracker else { return }
        dependencies.begin()
        dependencies.follow(tracker)
    }
}

/// Sees every finger on the keyboard. It never recognises, cancels or delays anything, stays in `.possible` while a
/// finger is down and fails when the last one lifts.
/// API: `UIGestureRecognizer` subclassing (`UIGestureRecognizerSubclass`).
final class ErgonomicShapeRecognizer: UIGestureRecognizer {
    weak var trigger: ErgonomicShapeTrigger?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent) {
        trigger?.fingersCameDown(touches)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with _: UIEvent) {
        trigger?.fingersMoved(touches)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, with: event, isCancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, with: event, isCancelled: true)
    }

    override func reset() {
        super.reset()
        trigger?.forgetFingers()
    }

    // Never part of another recogniser's outcome, in either direction.

    override func canPrevent(_: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by _: UIGestureRecognizer) -> Bool {
        false
    }

    private func finish(_ touches: Set<UITouch>, with event: UIEvent, isCancelled: Bool) {
        trigger?.fingersLeft(touches, isCancelled: isCancelled)
        let isAnyFingerDown = (event.allTouches ?? []).contains { $0.phase != .ended && $0.phase != .cancelled }
        if !isAnyFingerDown {
            state = .failed
        }
    }
}
