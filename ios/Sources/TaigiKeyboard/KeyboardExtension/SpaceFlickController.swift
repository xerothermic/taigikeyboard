// Space-bar flick: watches the touches on the space bar and reports a quick left or right flick.
//
// Flow: `PassiveTouchRecognizer` (touches; it only watches, so KeyboardKit's tap, long press and
// cursor drag see every touch as before) → `SpaceFlickTracker` (tap, drag or flick?) → once the
// touch has moved like a flick, `ActionHandler.beginSpaceFlick()` holds the space bar's own key
// release back → on touch-up `ActionHandler.endSpaceFlick(isFlick:)` drops that release (a flick)
// or types it after all (no flick), and a flick is reported through `Dependencies.onFlick`.

import UIKit

/// Owns the recogniser for one `KeyboardViewController`, which owns this object; everything it
/// needs from the controller comes through weak-capturing closures.
final class SpaceFlickController: PassiveTouchObserver {
    struct Dependencies {
        /// Whether a flick may start now: no panel open, no composition under way, a keyboard page
        /// with a space bar.
        let isAllowed: () -> Bool
        let actionHandler: () -> ActionHandler?
        /// A flick was made: switch the input mode.
        let onFlick: (SpaceFlick.Direction) -> Void
    }

    private let surface: SpaceFlickSurface
    private let dependencies: Dependencies
    private let recognizer = PassiveTouchRecognizer(target: nil, action: nil)

    private var tracker = SpaceFlickTracker()
    /// `ActionHandler.beginSpaceFlick()` was called and its end is still owed.
    private var isFlickOpen = false

    init(surface: SpaceFlickSurface, dependencies: Dependencies) {
        self.surface = surface
        self.dependencies = dependencies
        recognizer.observer = self
    }

    /// Starts watching touches on `view` (the controller's root view).
    func install(in view: UIView) {
        view.addGestureRecognizer(recognizer)
    }

    /// Stops watching; a touch under way is no flick and types nothing by itself.
    func uninstall() {
        recognizer.view?.removeGestureRecognizer(recognizer)
        tracker.cancel()
        isFlickOpen = false
        dependencies.actionHandler()?.cancelSpaceFlick()
    }

    // MARK: - PassiveTouchObserver

    func touchBegan(_ touch: UITouch) {
        let handler = dependencies.actionHandler()
        // A release still owed to the previous flick can no longer be told from this touch's own.
        handler?.clearPendingSpaceFlickRelease()
        if isFlickOpen {
            isFlickOpen = false
            handler?.cancelSpaceFlick()
        }
        guard let anchor = surface.anchorView, anchor.window != nil else {
            tracker.cancel()
            return
        }
        let point = touch.location(in: anchor)
        let isOnSpaceBar = surface.spaceBarFrames.contains { $0.contains(point) }
        tracker.begin(
            isOnSpaceBar: isOnSpaceBar,
            // The composing read behind `isAllowed` is skipped for a touch off the space bar.
            isAllowed: isOnSpaceBar && dependencies.isAllowed(),
            at: point,
            time: touch.timestamp,
        )
    }

    func touchMoved(_ touches: [UITouch]) {
        guard tracker.phase == .pending, let anchor = surface.anchorView else { return }
        for touch in touches {
            let didArm = tracker.move(to: touch.location(in: anchor), time: touch.timestamp)
            if didArm {
                openFlick()
            }
        }
    }

    func touchInterrupted() {
        // A second finger: no flick. The first finger is still down, so its release is yet to come
        // and types its space as always.
        tracker.cancel()
        closeFlick(isFlick: false)
    }

    func touchFinished(_ touch: UITouch, cancelled: Bool) {
        var direction: SpaceFlick.Direction?
        if !cancelled, let anchor = surface.anchorView {
            direction = tracker.end(at: touch.location(in: anchor), time: touch.timestamp)
        } else {
            tracker.cancel()
        }
        if direction != nil, !isFlickOpen {
            // The last sample alone made it a flick: the release may still be on its way.
            openFlick()
        }
        closeFlick(isFlick: direction != nil)
        if let direction {
            dependencies.onFlick(direction)
        }
    }

    // MARK: - Private

    /// The touch has moved like a flick: from now on the space bar's release is held back.
    private func openFlick() {
        guard !isFlickOpen, let handler = dependencies.actionHandler() else { return }
        handler.beginSpaceFlick()
        isFlickOpen = true
    }

    private func closeFlick(isFlick: Bool) {
        guard isFlickOpen else { return }
        isFlickOpen = false
        dependencies.actionHandler()?.endSpaceFlick(isFlick: isFlick)
    }
}
