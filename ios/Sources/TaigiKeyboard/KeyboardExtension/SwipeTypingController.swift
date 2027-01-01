// Swipe typing: captures a swipe across the letter keys without breaking taps, long-press
// callouts, the space drag, the split keyboard or one-handed mode, and hands it on to be read.
//
// Flow: `SwipeTypingRecognizer` (touches) → `SwipeTypingTracker` (tap or swipe?) → on a swipe,
// `ActionHandler.beginSwipeTyping(end:)` keeps the start key from being typed and callouts away,
// `SwipeTypingTrailView` draws the path, and once the finger lifts or another one goes down
// `ActionHandler.endSwipeTyping(_:)` has the engine read the path and writes the word.

import UIKit

/// Owns the recogniser and the trail for one `KeyboardViewController`, which owns this object;
/// everything it needs from the controller comes through weak-capturing closures.
final class SwipeTypingController: SwipeTypingTouchObserver {
    struct Dependencies {
        /// Whether a swipe may start now (input mode, letter page); the panel state is the surface's.
        let isAllowed: () -> Bool
        /// Whether a long-press callout is open, in which the finger then picks.
        let isCalloutOpen: () -> Bool
        let actionHandler: () -> ActionHandler?
        /// The theme's key-text colour, for the trail.
        let trailColor: () -> UIColor
    }

    private let surface: SwipeTypingSurface
    private let dependencies: Dependencies
    private let recognizer = SwipeTypingRecognizer(target: nil, action: nil)
    private let trailView = SwipeTypingTrailView(frame: .zero)
    private weak var hostView: UIView?

    private var tracker = SwipeTypingTracker()
    /// The newest touch's path in the surface's coordinates, over the keys as they were when it
    /// went down.
    private var path = SwipePath(keys: [])
    private var touchDownTime: TimeInterval = 0
    /// `ActionHandler.beginSwipeTyping(end:)` was called and its end is still owed.
    private var isSwipeOpen = false
    /// The open swipe's end when another finger went down, until the key under that one is known.
    private var overtakenEnd: SwipeTypingEnd?

    init(surface: SwipeTypingSurface, dependencies: Dependencies) {
        self.surface = surface
        self.dependencies = dependencies
        recognizer.observer = self
    }

    /// Starts watching touches on `view` (the controller's root view).
    func install(in view: UIView) {
        hostView = view
        view.addGestureRecognizer(recognizer)
    }

    /// Stops watching and removes the trail; an open swipe ends without typing.
    func uninstall() {
        recognizer.view?.removeGestureRecognizer(recognizer)
        trailView.removeFromSuperview()
        tracker.cancel()
        overtakenEnd = nil
        closeSwipe(.abandoned)
        // Also when the action handler is already gone: the flag outlives every controller.
        TaigiCallouts.isSwipeTypingActive = false
    }

    // MARK: - SwipeTypingTouchObserver

    func swipeTouchBegan(_ touch: UITouch) {
        writeOvertakenSwipe()
        let endBefore = endTouch(at: touch.timestamp)
        if isSwipeOpen {
            // The finger before is swiping: its word goes in ahead of what this one types, unless
            // this one pressed Backspace. Its key says so (`endOpenSwipe(writes:)`) in the same
            // turn of the main thread; a finger on no key has none to say it.
            overtakenEnd = endBefore
            DispatchQueue.main.async { [weak self] in
                self?.writeOvertakenSwipe()
            }
        }
        // A release still owed to an earlier swipe can no longer be told from this touch's own.
        dependencies.actionHandler()?.clearPendingSwipeTypingRelease()
        guard let anchor = surface.anchorView, anchor.window != nil else { return }
        let point = touch.location(in: anchor)
        // The settings read behind `isAllowed` is skipped for a touch that is on no letter key.
        guard let key = SwipePath.key(at: point, of: surface.keys), !surface.isPanelOpen, dependencies.isAllowed() else {
            return
        }
        tracker.begin(on: key, at: point, time: touch.timestamp)
        touchDownTime = touch.timestamp
        path = SwipePath(keys: surface.keys)
        path.add(point, at: 0)
    }

    func swipeTouchMoved(_ touches: [UITouch]) {
        writeOvertakenSwipe()
        guard tracker.phase != .idle, let anchor = surface.anchorView else { return }
        for touch in touches {
            track(touch, in: anchor)
        }
    }

    func swipeTouchFinished(_ touch: UITouch, cancelled: Bool) {
        writeOvertakenSwipe()
        if cancelled {
            tracker.cancel()
        } else if tracker.phase != .idle, let anchor = surface.anchorView {
            track(touch, in: anchor)
        }
        closeSwipe(endTouch(at: touch.timestamp))
    }

    // MARK: - Private

    /// Adds where the touch is now to the path, and to the trail once the touch is a swipe.
    private func track(_ touch: UITouch, in anchor: UIView) {
        let point = touch.location(in: anchor)
        path.add(point, at: touch.timestamp - touchDownTime)
        let isSwipeNow = tracker.move(
            to: path.key(at: point)?.letter,
            at: point,
            time: touch.timestamp,
            isCalloutOpen: dependencies.isCalloutOpen(),
        )
        if isSwipeNow {
            openSwipe(in: anchor)
        } else if tracker.phase == .swiping {
            trailView.add(anchor.convert(point, to: trailView))
        }
    }

    /// The touch just became a swipe: tell the action handler, and draw the path so far.
    private func openSwipe(in anchor: UIView) {
        guard let handler = dependencies.actionHandler() else {
            tracker.cancel()
            return
        }
        handler.beginSwipeTyping { [weak self] writes in
            self?.endOpenSwipe(writes: writes)
        }
        isSwipeOpen = true

        guard let hostView else { return }
        // KeyboardKit rebuilds the root view's subviews when it sets the keyboard view up again,
        // so the trail is put back, on top, at the start of every swipe.
        if trailView.superview !== hostView {
            trailView.frame = hostView.bounds
            hostView.addSubview(trailView)
        }
        hostView.bringSubviewToFront(trailView)
        trailView.begin(color: dependencies.trailColor())
        for sample in path.samples {
            trailView.add(anchor.convert(sample.point, to: trailView))
        }
    }

    /// The touch tracked so far is over: its finger lifted, or another one went down. Returns what
    /// that makes of the swipe it may have been.
    private func endTouch(at time: TimeInterval) -> SwipeTypingEnd {
        switch tracker.end(at: time) {
        case .notSwiped: .abandoned
        case let .brushed(letter): .tap(letter: letter)
        case .swiped: .path(path)
        }
    }

    /// Another finger pressed a key. Whether the recogniser or KeyboardKit sees it first is not
    /// documented, so the swipe may still be the tracked touch. `UITouch.timestamp` and the system
    /// uptime are one clock.
    private func endOpenSwipe(writes: Bool) {
        let end = overtakenEnd ?? endTouch(at: ProcessInfo.processInfo.systemUptime)
        overtakenEnd = nil
        closeSwipe(writes ? end : .abandoned)
    }

    /// The finger that went down during a swipe was on no key: the swipe's word goes in by itself.
    private func writeOvertakenSwipe() {
        guard overtakenEnd != nil else { return }
        endOpenSwipe(writes: true)
    }

    private func closeSwipe(_ end: SwipeTypingEnd) {
        guard isSwipeOpen else { return }
        isSwipeOpen = false
        trailView.fadeOut()
        dependencies.actionHandler()?.endSwipeTyping(end)
    }
}
