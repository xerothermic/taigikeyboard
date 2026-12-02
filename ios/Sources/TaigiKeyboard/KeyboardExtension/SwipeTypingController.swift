// Swipe typing, phase 0 (device spike): proves a swipe can be captured across the keys without
// breaking taps, long-press callouts, the space drag, the split keyboard or one-handed mode.
// There is no decoder yet — a swipe types the letter keys it passed through.
//
// Flow: `SwipeTypingRecognizer` (touches) → `SwipeTypingTracker` (tap or swipe?) → on a swipe,
// `ActionHandler.beginSwipeTyping()` keeps the start key from being typed and callouts away,
// `SwipeTypingTrailView` draws the path, and on touch-up `ActionHandler.endSwipeTyping(typing:)`
// types the letters through the normal character path.

import UIKit

/// Owns the recogniser and the trail for one `KeyboardViewController`, which owns this object;
/// everything it needs from the controller comes through weak-capturing closures.
final class SwipeTypingController: SwipeTypingTouchObserver {
    struct Dependencies {
        /// Whether a swipe may start now (input mode, letter page); the panel state is the surface's.
        let isAllowed: () -> Bool
        let actionHandler: () -> ActionHandler?
        /// The theme's key-text colour, for the trail.
        let trailColor: () -> UIColor
        /// Where recordings go; nil when the container is not writable (no Full Access).
        let recordingDirectory: () -> URL?
    }

    private let surface: SwipeTypingSurface
    private let dependencies: Dependencies
    private let recognizer = SwipeTypingRecognizer(target: nil, action: nil)
    private let trailView = SwipeTypingTrailView(frame: .zero)
    private weak var hostView: UIView?

    private var tracker = SwipeTypingTracker()
    /// Samples of the tracked touch in the surface's coordinates: `[x, y, seconds since touch-down]`.
    private var samples: [[Double]] = []
    private var touchDownTime: TimeInterval = 0
    /// Key frames as they were when the touch went down, for the recording.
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
    }

    /// Stops watching and removes the trail; an open swipe ends without typing.
    func uninstall() {
        recognizer.view?.removeGestureRecognizer(recognizer)
        trailView.removeFromSuperview()
        tracker.cancel()
        closeSwipe(typing: [])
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
        touchDownTime = touch.timestamp
        keyFramesAtTouchDown = frames
        appendSample(point, time: touch.timestamp)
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
        if !keys.isEmpty {
            record(keys)
        }
        closeSwipe(typing: keys)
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
        appendSample(point, time: time)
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

    private func appendSample(_ point: CGPoint, time: TimeInterval) {
        guard samples.count < SwipeTypingRecorder.maxPointsPerRecording else { return }
        samples.append([Double(point.x), Double(point.y), time - touchDownTime])
    }

    /// The touch just became a swipe: tell the action handler, and draw the path so far.
    private func openSwipe(anchor: UIView) {
        guard let handler = dependencies.actionHandler() else {
            tracker.cancel()
            return
        }
        handler.beginSwipeTyping()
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
        for sample in samples where sample.count >= 2 {
            trailView.add(anchor.convert(CGPoint(x: sample[0], y: sample[1]), to: trailView))
        }
    }

    private func closeSwipe(typing keys: [String]) {
        guard isSwipeOpen else { return }
        isSwipeOpen = false
        dependencies.actionHandler()?.endSwipeTyping(typing: keys)
    }

    private func record(_ keys: [String]) {
        guard SwipeTypingRecorder.isEnabled else { return }
        let recordedKeys = keyFramesAtTouchDown
            .sorted { $0.key < $1.key }
            .map { entry in
                SwipeTypingRecording.Key(
                    key: entry.key,
                    x: Double(entry.value.minX),
                    y: Double(entry.value.minY),
                    width: Double(entry.value.width),
                    height: Double(entry.value.height),
                )
            }
        SwipeTypingRecorder.record(
            SwipeTypingRecording(keys: recordedKeys, points: samples, result: keys.joined()),
            in: dependencies.recordingDirectory(),
        )
    }
}
