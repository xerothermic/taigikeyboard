// Ergonomic layout EXPERIMENT (iOS only, not for upstream): the F + H gesture started on the
// normal keyboard (the experiment off). The normal keyboard stays KeyboardKit's own — long-press
// accents, the space bar's cursor drag and flick, swipe typing — which the ergonomic view has
// not all of, so it is not replaced. Instead a gesture recogniser that only watches (like
// `SwipeTypingRecognizer`) sees F and H held together for `ErgonomicShaping.holdDelay`, both
// still, on the whole (not split, not docked) letter page with no panel open. Then:
// - `ActionHandler.beginSwipeTyping()` keeps both keys from typing (KeyboardKit still sends their
//   releases) and their long-press callouts away, until both fingers have lifted;
// - the keyboard view draws the ergonomic keys flat over the hidden KeyboardKit keys
//   (`ErgonomicShapeSession.isActive`) and the two fingers shape them exactly as on the
//   ergonomic keys (`ErgonomicShapeTracker`): spread for the smile and the fan, F alone left /
//   H alone right for the arcs;
// - on lift the result is stored (`TaigiKeyboardView.storeShape`); Normal stores nothing and the
//   KeyboardKit keys come back once the flat keys have settled.
//
// API: `UIGestureRecognizer` subclassing (`UIGestureRecognizerSubclass`), `ObservableObject`,
// `UIImpactFeedbackGenerator`, `UIAccessibility.isReduceMotionEnabled`.

import Combine
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// What the keyboard view and the trigger share. The view holds this object (never the
/// controller), writes the frames and the eligibility, and observes only `isActive`; the live
/// gesture is in `live`, which only the ergonomic keys observe.
final class ErgonomicShapeSession: ObservableObject {
    /// Coordinate space `keyFrames` are in: the bounds of `anchorView`.
    static let coordinateSpaceName = "ergonomicShapeTrigger"

    /// The touch areas of the F and H keys, by letter ("f", "h"); empty off the letter page.
    var keyFrames: [String: CGRect] = [:]
    /// The normal keyboard's whole letter page is shown with no panel over it: a gesture may start.
    var isEligible = false
    /// A view that fills the area `keyFrames` are measured in.
    weak var anchorView: UIView?

    /// The ergonomic keys are drawn over the hidden KeyboardKit keys for a gesture.
    @Published fileprivate(set) var isActive = false
    let live = ErgonomicShapeLive()
}

/// The gesture under way, for the ergonomic keys drawn during it.
final class ErgonomicShapeLive: ObservableObject {
    @Published fileprivate(set) var source: ErgonomicShapeGesture.Source = .shaped(0)
    @Published fileprivate(set) var preview = ErgonomicShapeGesture.Preview(progress: 0)
    /// The fingers are still down: the badge shows.
    @Published fileprivate(set) var isShaping = false

    var external: ErgonomicKeyboardView.ExternalShaping {
        ErgonomicKeyboardView.ExternalShaping(source: source, preview: preview, isShaping: isShaping)
    }
}

/// Owns the recogniser for one `KeyboardViewController`, which owns this object and is held
/// weakly here.
final class ErgonomicShapeTrigger {
    private weak var controller: KeyboardViewController?
    private let session: ErgonomicShapeSession
    private let recognizer = ErgonomicShapeTriggerRecognizer(target: nil, action: nil)
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    /// One finger on the keyboard.
    private struct Finger {
        /// "f" or "h" when it went down on that key.
        var letter: String?
        var start: CGPoint
        var point: CGPoint
        var downTime: TimeInterval
    }

    private var fingers: [ObjectIdentifier: Finger] = [:]
    /// The gesture's two fingers (F, H) while it runs, then those of them still down.
    private var shapingFingers: Set<ObjectIdentifier> = []
    private var tracker: ErgonomicShapeTracker?
    /// `ActionHandler.beginSwipeTyping()` was called and its end is still owed.
    private var isSuppressing = false
    /// Bumped whenever a scheduled hold check is called off.
    private var holdGeneration = 0

    /// How far a held finger may move before the hold is no longer one.
    static let holdSlop: CGFloat = 12
    /// After the last of the two fingers lifted: KeyboardKit's releases for them arrive in the
    /// same touch-up, in no guaranteed order with this recogniser's.
    static let releaseGrace: TimeInterval = 0.1

    init(controller: KeyboardViewController, session: ErgonomicShapeSession) {
        self.controller = controller
        self.session = session
        recognizer.trigger = self
    }

    /// Starts watching touches on `view` (the controller's root view).
    func install(in view: UIView) {
        view.addGestureRecognizer(recognizer)
    }

    /// Stops watching; a gesture under way ends without storing anything.
    func uninstall() {
        recognizer.view?.removeGestureRecognizer(recognizer)
        holdGeneration &+= 1
        fingers = [:]
        shapingFingers = []
        tracker = nil
        session.live.isShaping = false
        session.isActive = false
        if isSuppressing {
            isSuppressing = false
            controller?.actionHandler?.endSwipeTyping(.nothing)
        }
    }

    // MARK: - Touches (from the recogniser)

    fileprivate func touchesBegan(_ touches: Set<UITouch>) {
        let anchor = session.anchorView
        for touch in touches {
            var letter: String?
            var point = CGPoint.zero
            if let anchor, anchor.window != nil {
                point = touch.location(in: anchor)
                letter = session.keyFrames.first { $0.value.contains(point) }?.key
            }
            fingers[ObjectIdentifier(touch)] = Finger(letter: letter, start: point, point: point, downTime: touch.timestamp)
        }
        scheduleHold()
    }

    fileprivate func touchesMoved(_ touches: Set<UITouch>) {
        guard let anchor = session.anchorView else { return }
        var movedShapingFinger = false
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard var finger = fingers[id] else { continue }
            finger.point = touch.location(in: anchor)
            fingers[id] = finger
            if shapingFingers.contains(id) {
                movedShapingFinger = true
            } else if tracker == nil, hypot(finger.point.x - finger.start.x, finger.point.y - finger.start.y) > Self.holdSlop {
                // A moving finger is no hold.
                holdGeneration &+= 1
            }
        }
        if movedShapingFinger {
            updateShaping()
        }
    }

    fileprivate func touchesEnded(_ touches: Set<UITouch>) {
        holdGeneration &+= 1
        var liftedShapingFinger = false
        for touch in touches {
            let id = ObjectIdentifier(touch)
            fingers.removeValue(forKey: id)
            if shapingFingers.remove(id) != nil {
                liftedShapingFinger = true
            }
        }
        if liftedShapingFinger, tracker != nil {
            endShaping()
        }
        if isSuppressing, shapingFingers.isEmpty {
            isSuppressing = false
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.releaseGrace) { [weak self] in
                self?.controller?.actionHandler?.endSwipeTyping(.nothing)
            }
        }
    }

    // MARK: - The gesture

    /// The F and H fingers, while they are the only two down and the page allows a gesture.
    private func holdPair() -> (f: ObjectIdentifier, h: ObjectIdentifier)? {
        guard tracker == nil, !isSuppressing, session.isEligible, fingers.count == 2 else { return nil }
        guard let f = fingers.first(where: { $0.value.letter == "f" })?.key,
              let h = fingers.first(where: { $0.value.letter == "h" })?.key
        else { return nil }
        return (f, h)
    }

    private func scheduleHold() {
        holdGeneration &+= 1
        guard holdPair() != nil else { return }
        let generation = holdGeneration
        let heldSince = fingers.values.map(\.downTime).max() ?? 0
        let wait = max(0, ErgonomicShaping.holdDelay - (ProcessInfo.processInfo.systemUptime - heldSince))
        haptic.prepare()
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, holdGeneration == generation, let pair = holdPair() else { return }
            beginShaping(f: pair.f, h: pair.h)
        }
    }

    private func beginShaping(f: ObjectIdentifier, h: ObjectIdentifier) {
        guard let handler = controller?.actionHandler, let fFinger = fingers[f], let hFinger = fingers[h],
              let anchor = session.anchorView
        else { return }
        // Neither key types when its finger lifts, and no callout opens meanwhile.
        handler.beginSwipeTyping()
        isSuppressing = true
        shapingFingers = [f, h]
        let source = ErgonomicShapeGesture.Source.shaped(0)
        let tracker = ErgonomicShapeTracker(
            source: source,
            fStart: fFinger.point.x,
            hStart: hFinger.point.x,
            width: anchor.bounds.width,
        )
        self.tracker = tracker
        session.live.source = source
        session.live.preview = tracker.preview
        session.live.isShaping = true
        session.isActive = true
    }

    private func updateShaping() {
        guard var current = tracker, shapingFingers.count == 2 else { return }
        let ids = Array(shapingFingers)
        guard let f = ids.compactMap({ fingers[$0] }).first(where: { $0.letter == "f" }),
              let h = ids.compactMap({ fingers[$0] }).first(where: { $0.letter == "h" })
        else { return }
        let change = current.move(fX: f.point.x, hX: h.point.x)
        guard change.changed else { return }
        if change.outcomeChanged {
            haptic.impactOccurred()
            haptic.prepare()
        }
        tracker = current
        session.live.preview = current.preview
    }

    /// One of the two fingers lifted: the keys settle, the result is stored, and the KeyboardKit
    /// keys come back after the spring (or the stored shape's keys take over).
    private func endShaping() {
        guard let current = tracker else { return }
        tracker = nil
        let outcome = current.outcome
        let settled = current.settled
        session.live.isShaping = false
        if UIAccessibility.isReduceMotionEnabled {
            session.live.preview = settled
        } else {
            withAnimation(.spring(
                response: ErgonomicKeyboardView.springResponse,
                dampingFraction: ErgonomicKeyboardView.springDamping,
            )) {
                session.live.preview = settled
            }
        }
        if outcome.choice != .normal {
            // The stored shape's keys start where these settle, without bending from flat again.
            ErgonomicKeyboardView.markShown()
            TaigiKeyboardView.storeShape(outcome, shownShape: nil)
            controller?.refreshSplitKeyboardIfNeeded()
        }
        let session = session
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(650)) {
            // Only if no new gesture has started meanwhile.
            if !session.live.isShaping {
                session.isActive = false
            }
        }
    }
}

/// Watches every finger on the keyboard and hands them to `ErgonomicShapeTrigger`. It never
/// recognises, cancels or delays anything, so KeyboardKit's key gestures see every touch exactly
/// as without it; it fails when the last finger lifts.
private final class ErgonomicShapeTriggerRecognizer: UIGestureRecognizer {
    weak var trigger: ErgonomicShapeTrigger?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent) {
        trigger?.touchesBegan(touches)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with _: UIEvent) {
        trigger?.touchesMoved(touches)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, with: event)
    }

    // Never part of another recogniser's outcome, in either direction.

    override func canPrevent(_: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by _: UIGestureRecognizer) -> Bool {
        false
    }

    private func finish(_ touches: Set<UITouch>, with event: UIEvent) {
        trigger?.touchesEnded(touches)
        let active = (event.allTouches ?? []).filter { $0.phase != .ended && $0.phase != .cancelled }
        if active.isEmpty {
            state = .failed
        }
    }
}

// MARK: - The F and H keys' frames

/// The F and H keys' frames in `ErgonomicShapeSession.coordinateSpaceName`.
struct ErgonomicShapeKeyFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Publishes one key's frame; `letter` nil (not F or H) adds nothing.
struct ErgonomicShapeKeyFrameReporter: ViewModifier {
    let letter: String?

    func body(content: Content) -> some View {
        if let letter {
            content.background(GeometryReader { proxy in
                Color.clear.preference(
                    key: ErgonomicShapeKeyFrames.self,
                    value: [letter: proxy.frame(in: .named(ErgonomicShapeSession.coordinateSpaceName))],
                )
            })
        } else {
            content
        }
    }
}

/// Applied to the key area: defines the coordinate space, mounts the anchor view and copies the
/// F and H frames and the eligibility into the session.
struct ErgonomicShapeSessionHost: ViewModifier {
    let session: ErgonomicShapeSession
    let isEligible: Bool

    func body(content: Content) -> some View {
        content
            .background(ErgonomicShapeAnchor(session: session))
            .coordinateSpace(name: ErgonomicShapeSession.coordinateSpaceName)
            .onPreferenceChange(ErgonomicShapeKeyFrames.self) { [session] frames in
                session.keyFrames = frames
            }
            .onChange(of: isEligible, initial: true) { _, eligible in
                session.isEligible = eligible
            }
    }
}

/// An empty, non-interactive UIKit view the size of the key area.
private struct ErgonomicShapeAnchor: UIViewRepresentable {
    let session: ErgonomicShapeSession

    func makeUIView(context _: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context _: Context) {
        session.anchorView = uiView
    }
}

/// Observes the live gesture, so only the ergonomic keys re-render with it.
struct ErgonomicLiveShaping<Content: View>: View {
    @ObservedObject var live: ErgonomicShapeLive
    let content: (ErgonomicKeyboardView.ExternalShaping) -> Content

    var body: some View {
        content(live.external)
    }
}
