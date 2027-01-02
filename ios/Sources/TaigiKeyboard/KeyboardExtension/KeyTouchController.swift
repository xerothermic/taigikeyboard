// Touches on the letter keys: notes where each one goes down, for the word typed by them to be
// read by (`TypedTouches`), and captures swipes across the keys without breaking taps, long-press
// callouts, the space drag, the split keyboard or one-handed mode, and hands them on to be read.
//
// A swipe: `KeyTouchRecognizer` (touches) → `SwipeTouches` (which fingers write a word together, by a tap or a
// swipe?) → on a swipe, `ActionHandler.beginSwipeTyping(end:)` keeps the start key from being typed and callouts away,
// `SwipeTypingTrailView` draws the path, and once the finger lifts or another one goes down
// `ActionHandler.endSwipeTyping(_:)` has the engine read the path and writes the word. On a keyboard in two halves the
// other thumb may go on with the word meanwhile (`ActionHandler+BothThumbs`).

import UIKit

/// Owns the recogniser and the trails for one `KeyboardViewController`, which owns this object;
/// everything it needs from the controller comes through weak-capturing closures.
final class KeyTouchController: KeyTouchObserver {
    struct Dependencies {
        /// Whether a swipe may start now (the setting, input mode, letter page); the panel state is
        /// the surface's.
        let isSwipeAllowed: () -> Bool
        /// Whether a long-press callout is open, in which the finger then picks.
        let isCalloutOpen: () -> Bool
        let actionHandler: () -> ActionHandler?
        /// The theme's key-text colour, for the trail.
        let trailColor: () -> UIColor
    }

    private let surface: KeyTouchSurface
    private let dependencies: Dependencies
    private let recognizer = KeyTouchRecognizer(target: nil, action: nil)
    /// The trail of the finger that swipes, and on a keyboard in two halves the one on the right half.
    private let trailView = SwipeTypingTrailView(frame: .zero)
    private let rightTrailView = SwipeTypingTrailView(frame: .zero)
    private weak var hostView: UIView?

    /// `ActionHandler.beginSwipeTyping(end:)` was called and its end is still owed.
    private var isSwipeOpen = false
    /// The finger that went down last.
    private var newestFinger: SwipeTouches.Finger?

    init(surface: KeyTouchSurface, dependencies: Dependencies) {
        self.surface = surface
        self.dependencies = dependencies
        recognizer.observer = self
    }

    /// Starts watching touches on `view` (the controller's root view).
    func install(in view: UIView) {
        hostView = view
        view.addGestureRecognizer(recognizer)
    }

    /// Stops watching and removes the trails; an open swipe ends without typing.
    func uninstall() {
        recognizer.view?.removeGestureRecognizer(recognizer)
        trailView.removeFromSuperview()
        rightTrailView.removeFromSuperview()
        forgetTouch()
        // Also when the action handler is already gone: the flag outlives every controller.
        TaigiCallouts.isSwipeTypingActive = false
    }

    /// The fingers that are down mean something else: they write nothing and draw nothing.
    func forgetTouch() {
        dependencies.actionHandler()?.swipeTouches.forget()
        closeSwipe(.abandoned)
    }

    // MARK: - KeyTouchObserver

    func keyTouchBegan(_ touch: UITouch) {
        guard let handler = dependencies.actionHandler() else { return }
        handler.endOvertakenSwipe()
        newestFinger = ObjectIdentifier(touch)
        // A release still owed to an earlier swipe can no longer be told from this touch's own.
        handler.clearPendingSwipeTypingRelease()
        land(touch, for: handler)
        if isSwipeOpen, !handler.swipeTouches.isDrawing {
            // This finger put an end to the swipe: its word goes in ahead of what this one types, unless
            // this one pressed Backspace. Its key says so (`endOpenSwipe(writes:)`) in the same
            // turn of the main thread; a finger on no key has none to say it.
            DispatchQueue.main.async { [weak handler] in
                handler?.endOvertakenSwipe()
            }
        }
    }

    func keyTouchMoved(_ touch: UITouch, samples: [UITouch]) {
        guard let handler = dependencies.actionHandler(), let anchor = surface.anchorView else { return }
        let finger = ObjectIdentifier(touch)
        if finger == newestFinger {
            handler.endOvertakenSwipe()
        }
        for sample in samples {
            track(finger, at: sample, in: anchor, for: handler)
        }
        if isSwipeOpen, let touch = handler.swipeTouches.touch(of: finger), touch.isSwipe {
            handler.swipeReader.follow(touch.path, since: touch.landed)
        }
    }

    func keyTouchesFinished(_ touches: [UITouch], cancelled: Bool) {
        guard let handler = dependencies.actionHandler() else { return }
        let fingers = touches.map(ObjectIdentifier.init)
        if let newestFinger, fingers.contains(newestFinger) {
            handler.endOvertakenSwipe()
        }
        let followed = fingers.compactMap { handler.swipeTouches.touch(of: $0) }
        guard !cancelled else {
            if !followed.isEmpty {
                forgetTouch()
            }
            return
        }
        if let anchor = surface.anchorView {
            for (finger, touch) in zip(fingers, touches) {
                track(finger, at: touch, in: anchor, for: handler)
            }
        }
        handler.swipeTouches.lift(zip(fingers, touches).map { (finger: $0, time: $1.timestamp) })
        guard isSwipeOpen, !followed.isEmpty else { return }
        guard handler.swipeTouches.halves != nil else {
            closeSwipe(handler.swipeTouches.ending)
            return
        }
        followed.forEach { trail(on: $0.half).fadeOut() }
        writeTouchesInNextTurn()
    }

    // MARK: - Private

    /// `touch` has come down: on a key that types a character, or on none.
    private func land(_ touch: UITouch, for handler: ActionHandler) {
        guard let anchor = surface.anchorView, anchor.window != nil, !surface.isPanelOpen,
              let touched = surface.touchedPlace(at: touch.location(in: anchor))
        else {
            handler.swipeTouches.leave(at: touch.timestamp)
            return
        }
        handler.typedTouches.fingerCameDown(on: touched.key, at: touched.point, of: surface.keys)
        guard dependencies.isSwipeAllowed() else {
            handler.swipeTouches.leave(at: touch.timestamp)
            return
        }
        // Taigi has none of them.
        let missingLetters = handler.settings.isEnglishAmongTaigi
            ? SwipeTypingKeys.letters(missingFrom: surface.keys, marks: surface.otherKeys) : []
        handler.swipeTouches.land(
            ObjectIdentifier(touch),
            on: touched.key,
            width: touched.drawnWidth,
            at: touch.location(in: anchor),
            time: touch.timestamp,
            path: SwipePath(keys: surface.keys, missingLetters: missingLetters, bend: surface.bend),
            halves: handler.readsBothThumbs
                ? KeyboardHalves(of: surface.keys, missingLetters: missingLetters, bend: surface.bend) : nil,
        )
    }

    /// Adds where the finger is now to its path, and to its trail once its touch is a swipe.
    private func track(_ finger: SwipeTouches.Finger, at touch: UITouch, in anchor: UIView, for handler: ActionHandler) {
        let point = touch.location(in: anchor)
        let isSwipeNow = handler.swipeTouches.move(
            finger,
            to: point,
            time: touch.timestamp,
            isCalloutOpen: dependencies.isCalloutOpen(),
        )
        if isSwipeNow {
            openSwipe(of: finger, in: anchor, for: handler)
        } else if let touch = handler.swipeTouches.touch(of: finger), touch.isSwipe {
            let trail = trail(on: touch.half)
            trail.add(anchor.convert(point, to: trail))
        }
    }

    /// The finger's touch just became a swipe: tell the action handler, and draw the path so far.
    private func openSwipe(of finger: SwipeTouches.Finger, in anchor: UIView, for handler: ActionHandler) {
        handler.takeBackLetters(of: finger)
        handler.beginSwipeTyping(with: finger, isNewest: finger == newestFinger) { [weak self] writes in
            self?.endOpenSwipe(writes: writes)
        }
        isSwipeOpen = true

        guard let hostView, let touch = handler.swipeTouches.touch(of: finger) else { return }
        let trail = trail(on: touch.half)
        // KeyboardKit rebuilds the root view's subviews when it sets the keyboard view up again,
        // so the trail is put back, on top, at the start of every swipe.
        if trail.superview !== hostView {
            trail.frame = hostView.bounds
            hostView.addSubview(trail)
        }
        hostView.bringSubviewToFront(trail)
        trail.begin(color: dependencies.trailColor())
        for sample in touch.path.samples {
            trail.add(anchor.convert(sample.point, to: trail))
        }
    }

    private func trail(on half: KeyboardHalves.Half?) -> SwipeTypingTrailView {
        half == .right ? rightTrailView : trailView
    }

    /// Another finger pressed a key that puts an end to the swipe. Whether the recogniser or KeyboardKit sees it first
    /// is not documented, so the swipe may still be under way. `UITouch.timestamp` and the system uptime are one clock.
    private func endOpenSwipe(writes: Bool) {
        guard let handler = dependencies.actionHandler() else { return }
        handler.swipeTouches.end(at: handler.uptime())
        closeSwipe(writes ? handler.swipeTouches.ending : .abandoned)
    }

    /// A finger has lifted on a keyboard in two halves. Where the main thread is late, this turn of it has more to tell
    /// of the other thumb, which may have gone on with the word; and what this turn has written can only give way to the
    /// word in the next one.
    private func writeTouchesInNextTurn() {
        DispatchQueue.main.async { [weak self] in
            guard let self, isSwipeOpen, let handler = dependencies.actionHandler() else { return }
            // This turn has taken back what the word's first touch typed.
            guard !handler.hasWrittenInThisTurn else {
                writeTouchesInNextTurn()
                return
            }
            if handler.swipeTouches.isDrawing {
                handler.writeTouchesBeforeSwipe()
            } else {
                closeSwipe(handler.swipeTouches.ending)
            }
        }
    }

    private func closeSwipe(_ end: SwipeTypingEnd) {
        guard isSwipeOpen else { return }
        isSwipeOpen = false
        trailView.fadeOut()
        rightTrailView.fadeOut()
        dependencies.actionHandler()?.endSwipeTyping(end)
    }
}
