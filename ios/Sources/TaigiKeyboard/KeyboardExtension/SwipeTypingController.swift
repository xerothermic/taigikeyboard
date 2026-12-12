// Swipe typing: captures a swipe across the letter keys without breaking taps, long-press
// callouts, the space drag, the split keyboard or one-handed mode, and has it decoded into words.
//
// Flow: `SwipeTypingRecognizer` (touches) → `SwipeTypingTracker` (tap or swipe?) → on a swipe,
// `ActionHandler.beginSwipeTyping()` keeps the start key from being typed and callouts away,
// `SwipeTypingTrailView` draws the path, and on touch-up `SwipeDecoder` matches the path against
// the word list of the input mode and `ActionHandler.endSwipeTyping(_:)` writes the result.

import UIKit

/// Owns the recogniser and the trail for one `KeyboardViewController`, which owns this object;
/// everything it needs from the controller comes through weak-capturing closures.
final class SwipeTypingController: SwipeTypingTouchObserver {
    struct Dependencies {
        /// Whether a swipe may start now (input mode, letter page); the panel state is the surface's.
        let isAllowed: () -> Bool
        /// The word list swipes are decoded with now; nil where the input mode has none.
        let lexiconKind: () -> SwipeLexiconStore.Kind?
        let actionHandler: () -> ActionHandler?
        /// The theme's key-text colour, for the trail.
        let trailColor: () -> UIColor
    }

    private let surface: SwipeTypingSurface
    private let dependencies: Dependencies
    private let recognizer = SwipeTypingRecognizer(target: nil, action: nil)
    private let trailView = SwipeTypingTrailView(frame: .zero)
    private let lexicons = SwipeLexiconStore()
    private weak var hostView: UIView?

    private var tracker = SwipeTypingTracker()
    /// A path is kept up to this many samples: minutes of a finger held down add nothing.
    private static let maxSampleCount = 2000

    /// The tracked touch's path in the surface's coordinates.
    private var samples: [CGPoint] = []
    /// Key frames as they were when the touch went down: what the path is decoded against.
    private var keyFramesAtTouchDown: [String: CGRect] = [:]
    /// `ActionHandler.beginSwipeTyping()` was called and its end is still owed.
    private var isSwipeOpen = false

    init(surface: SwipeTypingSurface, dependencies: Dependencies) {
        self.surface = surface
        self.dependencies = dependencies
        recognizer.observer = self
    }

    /// Starts watching touches on `view` (the controller's root view).
    func install(in view: UIView) {
        hostView = view
        view.addGestureRecognizer(recognizer)
        warmUpLexicon()
    }

    /// Stops watching and removes the trail; an open swipe ends without typing.
    func uninstall() {
        recognizer.view?.removeGestureRecognizer(recognizer)
        trailView.removeFromSuperview()
        tracker.cancel()
        closeSwipe(.nothing)
        // Also when the action handler is already gone: the flag outlives every controller.
        TaigiCallouts.isSwipeTypingActive = false
    }

    // MARK: - SwipeTypingTouchObserver

    func swipeTouchBegan(_ touch: UITouch) {
        // A release still owed to the previous swipe can no longer be told from this touch's own.
        dependencies.actionHandler()?.clearPendingSwipeTypingRelease()
        samples = []
        guard let anchor = surface.anchorView, anchor.window != nil else {
            tracker.cancel()
            return
        }
        let point = touch.location(in: anchor)
        let frames = surface.keyFrames
        let key = SwipeTypingKeys.key(at: point, in: frames)
        let isTracked = tracker.begin(
            key: key,
            // The settings read behind `isAllowed` is skipped for a touch that is on no letter key.
            isAllowed: key != nil && !surface.isPanelOpen && dependencies.isAllowed(),
            at: point,
            time: touch.timestamp,
            startKeyWidth: key.flatMap { frames[$0]?.width } ?? 0,
        )
        guard isTracked else { return }
        keyFramesAtTouchDown = frames
        // A no-op once the list is read; reads the new one after a change of input mode.
        warmUpLexicon()
        appendSample(point)
    }

    func swipeTouchMoved(_ touches: [UITouch]) {
        guard tracker.phase == .pending || tracker.phase == .swiping, let anchor = surface.anchorView else { return }
        for touch in touches {
            track(touch.location(in: anchor), time: touch.timestamp, anchor: anchor)
        }
    }

    func swipeTouchInterrupted() {
        // The swipe is over, but its finger is still down: the start key's release stays swallowed
        // until that finger lifts (`swipeTouchFinished`).
        tracker.cancel()
        trailView.fadeOut()
    }

    func swipeTouchFinished(_ touch: UITouch, cancelled: Bool) {
        if cancelled {
            tracker.cancel()
        } else if let anchor = surface.anchorView {
            track(touch.location(in: anchor), time: touch.timestamp, anchor: anchor)
        }
        let keys = tracker.end() ?? []
        trailView.fadeOut()
        closeSwipe(isSwipeOpen ? decode(passedKeys: keys) : .nothing)
        samples = []
        keyFramesAtTouchDown = [:]
    }

    // MARK: - Private

    /// Feeds one sample to the tracker and extends the trail once the touch is a swipe.
    private func track(_ point: CGPoint, time: TimeInterval, anchor: UIView) {
        let key = SwipeTypingKeys.key(at: point, in: surface.keyFrames)
        let transition = tracker.move(key: key, at: point, time: time)
        guard tracker.phase == .pending || tracker.phase == .swiping else {
            samples = []
            return
        }
        appendSample(point)
        switch transition {
        case .becameSwipe:
            openSwipe(anchor: anchor)
        case .none:
            if tracker.phase == .swiping {
                trailView.add(anchor.convert(point, to: trailView))
            }
        case .cancelled:
            break
        }
    }

    private func appendSample(_ point: CGPoint) {
        guard samples.count < Self.maxSampleCount else { return }
        samples.append(point)
    }

    /// The touch just became a swipe: tell the action handler, and draw the path so far.
    private func openSwipe(anchor: UIView) {
        guard let handler = dependencies.actionHandler() else {
            tracker.cancel()
            return
        }
        handler.beginSwipeTyping()
        isSwipeOpen = true
        // Known limit: the start key's preview bubble (KeyboardKit's input callout) can stay up
        // for the whole swipe. KeyboardKit 11.3.2 ships as a binary and documents no call that
        // resets the input callout from outside (`docs/architecture/ios-swipe-typing.md`).

        guard let hostView else { return }
        // KeyboardKit rebuilds the root view's subviews when it sets the keyboard view up again,
        // so the trail is put back, on top, at the start of every swipe.
        if trailView.superview !== hostView {
            trailView.frame = hostView.bounds
            hostView.addSubview(trailView)
        }
        hostView.bringSubviewToFront(trailView)
        trailView.begin(color: dependencies.trailColor())
        for sample in samples {
            trailView.add(anchor.convert(sample, to: trailView))
        }
    }

    private func closeSwipe(_ result: SwipeTypingResult) {
        guard isSwipeOpen else { return }
        isSwipeOpen = false
        dependencies.actionHandler()?.endSwipeTyping(result)
    }

    /// What the finished swipe writes: the words its path decodes to on the keys as they were
    /// at touch-down (`SwipeDecoder.result`).
    private func decode(passedKeys keys: [String]) -> SwipeTypingResult {
        guard !keys.isEmpty else { return .nothing }
        return SwipeDecoder.result(
            passedKeys: keys,
            path: samples,
            frames: keyFramesAtTouchDown,
            lexicon: dependencies.lexiconKind().flatMap { lexicons.lexicon(for: $0) },
        )
    }

    private func warmUpLexicon() {
        guard let kind = dependencies.lexiconKind() else { return }
        lexicons.warmUp(kind)
    }
}
