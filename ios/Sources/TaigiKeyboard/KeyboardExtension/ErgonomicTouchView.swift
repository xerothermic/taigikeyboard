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
// D + J held together (`ErgonomicShaping`, `ErgonomicShapeGesture`): after `holdDelay` with neither
// lifted nor swiping, the two fingers shape the keys instead of typing: moving both up deepens the
// smile's curve, down flattens it; spreading them apart morphs the keys into the fan split,
// pinching them together goes back and on into the flat keyboard (Normal); D alone dragged left
// morphs the keys into the left-hand arc, J alone dragged right into the right-hand one. A light haptic tick
// marks every change of the shape a lift would keep. On lift the view reports where it ended
// (`ErgonomicTouchHandlers.shapeEnded`).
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
    /// The D + J gesture's live tracker (`ErgonomicShapeTracker`): its source and preview.
    var shapeChanged: (_ tracker: ErgonomicShapeTracker) -> Void = { _ in }
    /// The D + J gesture ended (a finger lifted) where the tracker is.
    var shapeEnded: (_ tracker: ErgonomicShapeTracker) -> Void = { _ in }
}

/// Lays `ErgonomicTouchView` over the ergonomic keys.
struct ErgonomicTouchArea: UIViewRepresentable {
    let placements: [ErgonomicLayout.Placement]
    let actions: [String: KeyboardAction]
    /// The D + J gesture's keys, by key id, to their role (`ErgonomicShaping.triggerKeys`).
    let shapeRoles: [String: String]
    /// The swipe surface while the Swipe Typing setting is on; nil: no swipe starts.
    let swipeSurface: SwipeTypingSurface?
    /// No panel covers the keys.
    let isSwipeEnabled: Bool
    /// The shape the D + J gesture starts from; nil: no gesture.
    var shapeSource: ErgonomicShapeGesture.Source?
    let handlers: ErgonomicTouchHandlers

    func makeUIView(context _: Context) -> ErgonomicTouchView {
        ErgonomicTouchView(frame: .zero)
    }

    func updateUIView(_ view: ErgonomicTouchView, context _: Context) {
        view.update(
            placements: placements,
            actions: actions,
            shapeRoles: shapeRoles,
            swipeSurface: swipeSurface,
            isSwipeEnabled: isSwipeEnabled,
            shapeSource: shapeSource,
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
    /// The D + J gesture's keys (by position, not letter), by key id, to their role.
    private var shapeRoles: [String: String] = [:]
    private weak var swipeSurface: SwipeTypingSurface?
    private var isSwipeEnabled = false
    private var shapeSource: ErgonomicShapeGesture.Source?
    private var handlers: ErgonomicTouchHandlers?

    /// One finger on a key.
    private final class TrackedTouch {
        let placementID: String
        let placement: ErgonomicLayout.Placement
        let action: KeyboardAction
        let downTime: TimeInterval
        /// The finger's latest location.
        var point: CGPoint = .zero
        /// One of the D + J gesture's two fingers: it types nothing.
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

    /// The D + J gesture under way.
    private var shaping: ErgonomicShapeTracker?
    /// Bumped whenever a scheduled D + J hold check is called off.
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
        shapeRoles: [String: String],
        swipeSurface: SwipeTypingSurface?,
        isSwipeEnabled: Bool,
        shapeSource: ErgonomicShapeGesture.Source?,
        handlers: ErgonomicTouchHandlers,
    ) {
        self.shapeSource = shapeSource
        self.placements = placements
        self.actions = actions
        self.shapeRoles = shapeRoles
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
        // Any finger lifting calls off a D + J hold not yet taken over.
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

    // MARK: - D + J shaping

    /// The two fingers on D and J, while they are the only ones down and neither swipes.
    private func shapeHoldPair() -> [TrackedTouch]? {
        guard shapeSource != nil, shaping == nil, !isSwipeOpen, tracked.count == 2 else { return nil }
        let entries = Array(tracked.values)
        let held = Set(entries.compactMap { shapeRoles[$0.placement.keyID] })
        guard held == ErgonomicShaping.keys, entries.allSatisfy({ !$0.isSwiping && $0.tracker.phase != .swiping })
        else { return nil }
        return entries
    }

    /// D and J just went down together: takes over once both are still held after `holdDelay`.
    private func scheduleShapeHold() {
        holdGeneration &+= 1
        guard let pair = shapeHoldPair() else { return }
        let generation = holdGeneration
        let heldSince = pair.map(\.downTime).max() ?? 0
        let wait = max(0, ErgonomicShaping.holdDelay - (ProcessInfo.processInfo.systemUptime - heldSince))
        haptic.prepare()
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, holdGeneration == generation, let pair = shapeHoldPair(),
                  let source = shapeSource
            else { return }
            beginShaping(pair, source: source)
        }
    }

    private func beginShaping(_ pair: [TrackedTouch], source: ErgonomicShapeGesture.Source) {
        for entry in pair {
            entry.isShaping = true
            entry.tracker.cancel()
            entry.stroke = ErgonomicSwipe.Stroke()
            // Let go of the keys without typing them.
            handlers?.release(entry.placementID, entry.action, false)
        }
        guard let fingers = shapeFingers() else { return }
        let tracker = ErgonomicShapeTracker(
            source: source,
            dStart: fingers.d.point,
            jStart: fingers.j.point,
            width: bounds.width,
        )
        shaping = tracker
        handlers?.shapeChanged(tracker)
    }

    /// The shaping fingers on D and on J (`ErgonomicShaping.triggerKeys`).
    private func shapeFingers() -> (d: TrackedTouch, j: TrackedTouch)? {
        let fingers = tracked.values.filter(\.isShaping)
        let keys = ErgonomicShaping.triggerKeys
        guard let d = fingers.first(where: { shapeRoles[$0.placement.keyID] == keys.left }),
              let j = fingers.first(where: { shapeRoles[$0.placement.keyID] == keys.right })
        else { return nil }
        return (d, j)
    }

    private func updateShaping() {
        guard var current = shaping, let fingers = shapeFingers() else { return }
        let change = current.move(d: fingers.d.point, j: fingers.j.point)
        guard change.changed else { return }
        if change.outcomeChanged {
            haptic.impactOccurred()
            haptic.prepare()
        }
        shaping = current
        handlers?.shapeChanged(current)
    }

    /// A shaping finger lifted: the gesture ends where it is; the other finger types nothing.
    private func endShaping() {
        guard let current = shaping else { return }
        shaping = nil
        tracked = tracked.filter { !$0.value.isShaping }
        handlers?.shapeEnded(current)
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
