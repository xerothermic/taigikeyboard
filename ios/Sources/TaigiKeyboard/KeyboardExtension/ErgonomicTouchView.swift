// Ergonomic layout EXPERIMENT (iOS only, not for upstream): every touch on the bent keys
// `ErgonomicKeyboardView` draws. A UIKit view with multi-touch, laid over the keys, so each finger
// is followed on its own: a finger that lifts on its key is a tap (the view sends the key's
// gestures as before); one that drags across letter keys is a swipe (`SwipeTypingTracker`,
// one per finger, decides which, with the normal keyboard's thresholds). Keys are hit-tested on
// their turned frames (`ErgonomicSwipe.placement(at:in:)`), not the upright grid.
//
// The strokes of one word: a swipe stays open while any finger is still swiping, and for
// `ErgonomicSwipe.graceInterval` after the last one lifts, so the fan split's other thumb can join
// in at the same time or right after. Then every stroke's key entries are merged by time and the
// whole is decoded as one word by the normal keyboard's controller and decoder
// (`SwipeTypingController.endErgonomicSwipe`). A tap that ends while a swipe is open is typed
// right after the swiped word.
//
// F + H held together (`ErgonomicShaping`): after `holdDelay` with neither lifted nor swiping, the
// two fingers shape the keys instead of typing: spreading them apart bows the smile deeper and on
// into the fan split, bringing them together goes back. A light haptic tick marks crossing into
// the fan and back. On lift the view reports where it ended (`ErgonomicTouchHandlers.shapeEnded`).
//
// API: `UIView.isMultipleTouchEnabled`, `touchesBegan/Moved/Ended/Cancelled(_:with:)`,
// `UIEvent.coalescedTouches(for:)` (also used by `SwipeTypingRecognizer`), `UIViewRepresentable`.

import KeyboardKit
import SwiftUI
import UIKit

/// What the touch view tells `ErgonomicKeyboardView`.
struct ErgonomicTouchHandlers {
    /// A finger went down on a key.
    var press: (_ placementID: String, _ action: KeyboardAction) -> Void
    /// The finger lifted; `isInside` whether it lifted on (or near) its key, so the key types.
    /// With `isInside` false only the gesture's end is sent.
    var release: (_ placementID: String, _ action: KeyboardAction, _ isInside: Bool) -> Void
    /// The finger that went down on this key became a swipe: the key is no longer pressed.
    var swipeStarted: (_ placementID: String) -> Void
    /// The F + H gesture's live progress (`ErgonomicShaping`).
    var shapeChanged: (_ progress: CGFloat) -> Void = { _ in }
    /// The F + H gesture ended (a finger lifted) at this progress.
    var shapeEnded: (_ progress: CGFloat) -> Void = { _ in }
}

/// Lays `ErgonomicTouchView` over the ergonomic keys.
struct ErgonomicTouchArea: UIViewRepresentable {
    let placements: [ErgonomicLayout.Placement]
    let actions: [String: KeyboardAction]
    /// The swipe surface while the Swipe Typing setting is on; nil: no swipe starts.
    let swipeSurface: SwipeTypingSurface?
    /// No panel covers the keys.
    let isSwipeEnabled: Bool
    /// Where the F + H gesture starts (`ErgonomicShaping.startProgress`); nil: no gesture.
    var shapeStart: CGFloat?
    let handlers: ErgonomicTouchHandlers

    func makeUIView(context _: Context) -> ErgonomicTouchView {
        ErgonomicTouchView(frame: .zero)
    }

    func updateUIView(_ view: ErgonomicTouchView, context _: Context) {
        view.update(
            placements: placements,
            actions: actions,
            swipeSurface: swipeSurface,
            isSwipeEnabled: isSwipeEnabled,
            shapeStart: shapeStart,
            handlers: handlers,
        )
    }

    static func dismantleUIView(_ view: ErgonomicTouchView, coordinator _: ()) {
        view.cancelAll()
    }
}

final class ErgonomicTouchView: UIView {
    private var placements: [ErgonomicLayout.Placement] = []
    private var actions: [String: KeyboardAction] = [:]
    /// Swipe letter of every letter key, by key id.
    private var letters: [String: String] = [:]
    private weak var swipeSurface: SwipeTypingSurface?
    private var isSwipeEnabled = false
    private var shapeStart: CGFloat?
    private var handlers: ErgonomicTouchHandlers?

    /// One finger on a key.
    private final class TrackedTouch {
        let placementID: String
        let placement: ErgonomicLayout.Placement
        let action: KeyboardAction
        let downTime: TimeInterval
        /// The finger's latest location.
        var point: CGPoint = .zero
        /// One of the F + H gesture's two fingers: it types nothing.
        var isShaping = false
        var tracker = SwipeTypingTracker()
        var stroke = ErgonomicSwipe.Stroke()
        /// Its stroke number in the open swipe once it became one (the trail's stroke).
        var strokeNumber: Int?

        init(placement: ErgonomicLayout.Placement, action: KeyboardAction, downTime: TimeInterval) {
            placementID = placement.id
            self.placement = placement
            self.action = action
            self.downTime = downTime
        }

        var isSwiping: Bool {
            tracker.phase == .swiping && strokeNumber != nil
        }
    }

    private var tracked: [ObjectIdentifier: TrackedTouch] = [:]

    // The open swipe (one word), from its first finger becoming a swipe until it is decoded.
    private var isSwipeOpen = false
    private var finishedStrokes: [ErgonomicSwipe.Stroke] = []
    /// The letter keys' frames for the decoder, as they were when the swipe opened.
    private var swipeFrames: [String: CGRect] = [:]
    private var nextStrokeNumber = 0
    /// Uptime the last stroke of the open swipe lifted.
    private var lastStrokeEnd: TimeInterval = 0
    /// Bumped whenever a scheduled check is called off: a check scheduled under an older value
    /// does nothing.
    private var checkGeneration = 0
    /// Taps that ended while the swipe was open: typed after the swiped word.
    private var deferredReleases: [() -> Void] = []

    /// The F + H gesture under way: the fingers' horizontal distance and the progress it started
    /// from, and the progress now.
    private struct Shaping {
        var startDistance: CGFloat
        var startProgress: CGFloat
        var progress: CGFloat
    }

    private var shaping: Shaping?
    /// Bumped whenever a scheduled F + H hold check is called off.
    private var holdGeneration = 0
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        backgroundColor = .clear
        isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(
        placements: [ErgonomicLayout.Placement],
        actions: [String: KeyboardAction],
        swipeSurface: SwipeTypingSurface?,
        isSwipeEnabled: Bool,
        shapeStart: CGFloat?,
        handlers: ErgonomicTouchHandlers,
    ) {
        self.shapeStart = shapeStart
        self.placements = placements
        self.actions = actions
        self.swipeSurface = swipeSurface
        self.isSwipeEnabled = isSwipeEnabled
        self.handlers = handlers
        var letters: [String: String] = [:]
        for (id, action) in actions {
            if case let .character(character) = action, let letter = SwipeTypingKeys.letter(forCharacter: character) {
                letters[id] = letter
            }
        }
        self.letters = letters
    }

    /// The view is going away: an open swipe ends without writing, pressed keys are let go.
    func cancelAll() {
        let touches = Array(tracked.values)
        tracked = [:]
        holdGeneration &+= 1
        shaping = nil
        for touch in touches where !touch.isShaping {
            handlers?.release(touch.placementID, touch.action, false)
        }
        finishSwipe(cancelled: true)
    }

    private var controller: SwipeTypingController? {
        isSwipeEnabled ? swipeSurface?.controller : nil
    }

    private var hasSwipingTouch: Bool {
        tracked.values.contains { $0.isSwiping }
    }

    // MARK: - Touches

    override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: self)
            guard let placement = ErgonomicSwipe.placement(at: point, in: placements),
                  let action = actions[placement.keyID]
            else { continue }
            let letter = letters[placement.keyID]
            let swipeController = letter == nil ? nil : self.controller
            let canSwipe = swipeController?.isErgonomicSwipeAllowed == true
            if isSwipeOpen, !canSwipe, !hasSwipingTouch {
                // Any other key after a swipe: the swiped word is written first.
                finishSwipe(cancelled: false)
            }
            let entry = TrackedTouch(placement: placement, action: action, downTime: touch.timestamp)
            entry.point = point
            if canSwipe, let letter {
                swipeController?.ergonomicTouchBegan()
                entry.tracker.begin(
                    key: letter,
                    isAllowed: true,
                    at: point,
                    time: touch.timestamp,
                    startKeyWidth: placement.size.width,
                )
                entry.stroke.add(point, time: touch.timestamp)
                entry.stroke.enter(letter, at: point, time: touch.timestamp)
            }
            tracked[ObjectIdentifier(touch)] = entry
            handlers?.press(placement.id, action)
        }
        scheduleShapeHold()
        // A finger that may still join the open swipe holds its end back.
        if isSwipeOpen {
            checkSwipeEnd()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let entry = tracked[ObjectIdentifier(touch)] else { continue }
            entry.point = touch.location(in: self)
            if entry.isShaping {
                updateShaping()
                continue
            }
            let samples = event?.coalescedTouches(for: touch) ?? [touch]
            for sample in samples {
                move(entry, to: sample.location(in: self), time: sample.timestamp)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with _: UIEvent?) {
        for touch in touches {
            end(touch, cancelled: false)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with _: UIEvent?) {
        for touch in touches {
            end(touch, cancelled: true)
        }
    }

    private func move(_ entry: TrackedTouch, to point: CGPoint, time: TimeInterval) {
        let phase = entry.tracker.phase
        guard phase == .pending || phase == .swiping else { return }
        // Strictly inside a turned key: the gaps between keys and the fan's middle are no key.
        let key = ErgonomicSwipe.placement(at: point, in: placements, tolerance: 0).flatMap { letters[$0.keyID] }
        let transition = entry.tracker.move(key: key, at: point, time: time)
        switch entry.tracker.phase {
        case .pending:
            entry.stroke.add(point, time: time)
        case .swiping:
            entry.stroke.add(point, time: time)
            if let key {
                entry.stroke.enter(key, at: point, time: time)
            }
            if transition == .becameSwipe {
                startStroke(entry)
            } else if let number = entry.strokeNumber {
                controller?.addErgonomicTrailPoint(point, stroke: number, in: self)
            }
        case .idle, .cancelled:
            // A long press: the finger types its key on release, as a tap.
            entry.stroke = ErgonomicSwipe.Stroke()
            if transition == .cancelled, isSwipeOpen {
                checkSwipeEnd()
            }
        }
    }

    /// `entry`'s finger just became a swipe: it opens the word's swipe or joins the open one.
    private func startStroke(_ entry: TrackedTouch) {
        guard let controller, isSwipeOpen || controller.beginErgonomicSwipe() else {
            entry.tracker.cancel()
            entry.stroke = ErgonomicSwipe.Stroke()
            return
        }
        if !isSwipeOpen {
            isSwipeOpen = true
            finishedStrokes = []
            nextStrokeNumber = 0
            swipeFrames = ErgonomicSwipe.decoderFrames(of: placements, letters: letters)
        }
        checkGeneration &+= 1
        let number = nextStrokeNumber
        nextStrokeNumber += 1
        entry.strokeNumber = number
        handlers?.swipeStarted(entry.placementID)
        for point in entry.stroke.points {
            controller.addErgonomicTrailPoint(point, stroke: number, in: self)
        }
    }

    private func end(_ touch: UITouch, cancelled: Bool) {
        guard let entry = tracked.removeValue(forKey: ObjectIdentifier(touch)) else { return }
        // Any finger lifting calls off an F + H hold not yet taken over.
        holdGeneration &+= 1
        if entry.isShaping {
            endShaping()
            return
        }
        let point = touch.location(in: self)
        if entry.isSwiping {
            if !cancelled {
                move(entry, to: point, time: touch.timestamp)
                finishedStrokes.append(entry.stroke)
            }
            entry.tracker.cancel()
            lastStrokeEnd = touch.timestamp
            // The start key types nothing: only the gesture's end.
            handlers?.release(entry.placementID, entry.action, false)
            checkSwipeEnd()
            return
        }
        let isInside = !cancelled
            && ErgonomicSwipe.distance(from: point, to: entry.placement) <= ErgonomicKeyboardView.releaseTolerance
        let release: () -> Void = { [weak self] in
            self?.handlers?.release(entry.placementID, entry.action, isInside)
        }
        if isSwipeOpen {
            deferredReleases.append(release)
            checkSwipeEnd()
        } else {
            release()
        }
    }

    // MARK: - F + H shaping

    /// The two fingers on F and H, while they are the only ones down and neither swipes.
    private func shapeHoldPair() -> [TrackedTouch]? {
        guard shapeStart != nil, shaping == nil, !isSwipeOpen, tracked.count == 2 else { return nil }
        let entries = Array(tracked.values)
        let held = Set(entries.compactMap { letters[$0.placement.keyID] })
        guard held == ErgonomicShaping.keys, entries.allSatisfy({ !$0.isSwiping && $0.tracker.phase != .swiping })
        else { return nil }
        return entries
    }

    /// F and H just went down together: takes over once both are still held after `holdDelay`.
    private func scheduleShapeHold() {
        holdGeneration &+= 1
        guard let pair = shapeHoldPair() else { return }
        let generation = holdGeneration
        let heldSince = pair.map(\.downTime).max() ?? 0
        let wait = max(0, ErgonomicShaping.holdDelay - (ProcessInfo.processInfo.systemUptime - heldSince))
        haptic.prepare()
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, holdGeneration == generation, let pair = shapeHoldPair(),
                  let start = shapeStart
            else { return }
            beginShaping(pair, start: start)
        }
    }

    private func beginShaping(_ pair: [TrackedTouch], start: CGFloat) {
        for entry in pair {
            entry.isShaping = true
            entry.tracker.cancel()
            entry.stroke = ErgonomicSwipe.Stroke()
            // Let go of the keys without typing them.
            handlers?.release(entry.placementID, entry.action, false)
        }
        shaping = Shaping(
            startDistance: abs(pair[0].point.x - pair[1].point.x),
            startProgress: start,
            progress: start,
        )
        handlers?.shapeChanged(start)
    }

    private func updateShaping() {
        guard var current = shaping else { return }
        let fingers = tracked.values.filter(\.isShaping)
        guard fingers.count == 2 else { return }
        let distance = abs(fingers[0].point.x - fingers[1].point.x)
        let progress = ErgonomicShaping.progress(
            start: current.startProgress,
            distanceChange: distance - current.startDistance,
            width: bounds.width,
        )
        guard progress != current.progress else { return }
        if ErgonomicShaping.isFan(progress: progress) != ErgonomicShaping.isFan(progress: current.progress) {
            haptic.impactOccurred()
            haptic.prepare()
        }
        current.progress = progress
        shaping = current
        handlers?.shapeChanged(progress)
    }

    /// A shaping finger lifted: the gesture ends where it is; the other finger types nothing.
    private func endShaping() {
        guard let current = shaping else { return }
        shaping = nil
        tracked = tracked.filter { !$0.value.isShaping }
        handlers?.shapeEnded(current.progress)
    }

    // MARK: - Ending the swipe

    /// Ends the open swipe once no finger is swiping, no finger that went down on a letter key
    /// may still become a swipe, and the grace interval since the last stroke lifted is over;
    /// otherwise checks again when that may have changed.
    private func checkSwipeEnd() {
        checkGeneration &+= 1
        guard isSwipeOpen else {
            flushDeferredReleases()
            return
        }
        // A swiping finger's own end checks again.
        guard !hasSwipingTouch else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let pendingWait = tracked.values
            .filter { $0.tracker.phase == .pending }
            .map { SwipeTypingTracker.longPressDelay - (now - $0.downTime) }
            .max() ?? 0
        let graceWait = ErgonomicSwipe.graceInterval - (now - lastStrokeEnd)
        let wait = max(pendingWait, graceWait)
        guard wait > 0 else {
            finishSwipe(cancelled: false)
            return
        }
        let generation = checkGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, checkGeneration == generation else { return }
            checkSwipeEnd()
        }
    }

    /// Decodes and writes the open swipe (nothing with `cancelled`), then types the taps that
    /// ended meanwhile.
    private func finishSwipe(cancelled: Bool) {
        checkGeneration &+= 1
        if isSwipeOpen {
            isSwipeOpen = false
            var strokes = finishedStrokes
            finishedStrokes = []
            // Fingers still swiping (only when the view goes away) end with the swipe.
            for entry in tracked.values where entry.isSwiping {
                strokes.append(entry.stroke)
                entry.tracker.cancel()
                entry.strokeNumber = nil
            }
            let keys = ErgonomicSwipe.mergedKeys(strokes)
            let path = ErgonomicSwipe.combinedPath(strokes)
            // Not `controller`: a swipe opened before the setting changed still has to be closed.
            swipeSurface?.controller?.endErgonomicSwipe(
                passedKeys: keys,
                path: path,
                frames: swipeFrames,
                cancelled: cancelled || strokes.isEmpty,
            )
            swipeFrames = [:]
        }
        flushDeferredReleases()
    }

    private func flushDeferredReleases() {
        let releases = deferredReleases
        deferredReleases = []
        for release in releases {
            release()
        }
    }
}
