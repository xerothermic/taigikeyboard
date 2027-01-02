// Ergonomic layouts (iOS only, not for upstream): the gestures and the callouts of a turned key.

import CoreGraphics
import KeyboardKit

/// Hands the gestures of one turned key on, with the finger's way as it is on the screen, and shows the key's callouts.
///
/// KeyboardKit reports that way in the key's own coordinates, which are turned with the key. What it stands for is not:
/// the cells of a callout stand in an upright row, and words go, and the caret moves, with a finger that slides across
/// the screen.
///
/// KeyboardKit's own callouts would suit no turned key. They would stand on the upright rectangle around the key and its
/// touch area, much larger than the key, from where a long row of cells leaves the screen, and a finger that goes level
/// along that row would seem to go down, which closes it. So KeyboardKit is given no callout context for the key, and its
/// callouts are shown from here, at the gestures at which it shows them itself (9.9, `Keyboard.ButtonGestures`).
@MainActor
final class TurnedKeyActionHandler: KeyboardActionHandler {
    /// Where the key is, in the coordinates of the callouts.
    struct Place {
        /// In radians, clockwise, about `middle`.
        let angle: CGFloat
        /// The middle of the touch area.
        let middle: CGPoint
        let touchArea: CGSize
        /// What the callouts take the key for: an upright rectangle of its size on its middle, but not too narrow.
        let frame: CGRect

        /// The cells of a callout are as wide as the cap of the key, `frame` without the gap around it. Those of the
        /// narrow keys of an arc that ends where a thumb does (`ErgonomicLayout.arcReach`) would be hard to tell apart
        /// under a finger.
        static let leastWidth: CGFloat = 32

        /// `key`: the key without its turn.
        init(angle: CGFloat, middle: CGPoint, touchArea: CGSize, key: CGRect) {
            self.angle = angle
            self.middle = middle
            self.touchArea = touchArea
            frame = key.insetBy(dx: min(0, (key.width - Self.leastWidth) / 2), dy: 0)
        }
    }

    /// The finger on the key. The view keeps it: the handler is made anew whenever the key is drawn.
    final class Touch {
        /// Where it moved last, in the key's coordinates.
        fileprivate var point: CGPoint?
    }

    /// For KeyboardKit's `releaseOutsideTolerance`: every lift is a release, however far from the key. A callout is picked
    /// from wherever the finger is, and up to where the key itself is typed is decided here (`isFingerNear`).
    static let releaseTolerance: Double = 1000

    private let handler: any KeyboardActionHandler
    private let place: Place
    private let touch: Touch
    private let keyboardContext: KeyboardContext
    private let calloutContext: KeyboardCalloutContext?

    init(
        _ handler: any KeyboardActionHandler,
        place: Place,
        touch: Touch,
        keyboardContext: KeyboardContext,
        calloutContext: KeyboardCalloutContext?,
    ) {
        self.handler = handler
        self.place = place
        self.touch = touch
        self.keyboardContext = keyboardContext
        self.calloutContext = calloutContext
    }

    func handle(_ gesture: Keyboard.Gesture, on action: KeyboardAction) {
        switch gesture {
        case .press:
            touch.point = nil
            handler.handle(gesture, on: action)
            // A callout has one place, whosever it is: an open row of cells keeps it.
            if calloutContext?.secondaryActions.isEmpty == true {
                calloutContext?.updateInputAction(action, in: geometry)
            }
        case .longPress:
            openCells(of: action)
            handler.handle(gesture, on: action)
        case .release:
            // The lift of any finger picks.
            if calloutContext?.handleSelectedSecondaryAction() == true {
                return
            }
            if isFingerNear {
                handler.handle(gesture, on: action)
            }
        case .end:
            calloutContext?.resetInputActionWithDelay()
            calloutContext?.resetSecondaryActions()
            handler.handle(gesture, on: action)
        default:
            handler.handle(gesture, on: action)
        }
    }

    func handleDrag(on action: KeyboardAction, from startLocation: CGPoint, to currentLocation: CGPoint) {
        touch.point = currentLocation
        handler.handleDrag(on: action, from: upright(startLocation), to: upright(currentLocation))
    }

    /// Where `point` of the key's coordinates is on the screen, from the corner of the key's `frame`.
    private func upright(_ point: CGPoint) -> CGPoint {
        let (cosine, sine) = (cos(place.angle), sin(place.angle))
        let (x, y) = (point.x - place.touchArea.width / 2, point.y - place.touchArea.height / 2)
        return CGPoint(
            x: place.middle.x + x * cosine - y * sine - place.frame.minX,
            y: place.middle.y + x * sine + y * cosine - place.frame.minY,
        )
    }

    /// Whether the finger is on the key or no farther beside it than the key is large, where KeyboardKit still takes a
    /// lift for the key's.
    private var isFingerNear: Bool {
        guard let point = touch.point else { return true }
        let area = CGRect(origin: .zero, size: place.touchArea)
        return area.insetBy(dx: -area.width, dy: -area.height).contains(point)
    }

    // MARK: - Callouts

    private var geometry: GestureButtonGeometry {
        GestureButtonGeometry(size: place.frame.size, frame: place.frame)
    }

    /// The row of cells that a long press of `action` opens, if it has one.
    private func openCells(of action: KeyboardAction) {
        let params = KeyboardCalloutActions.BuilderParams(action: action, context: keyboardContext)
        guard let calloutContext, let cells = TaigiCallouts.taigiCalloutActions(params), !cells.isEmpty else { return }
        calloutContext.updateSecondaryActions(cells, for: action, in: geometry)
        calloutContext.resetInputAction()
    }

    // MARK: - As they come

    func canHandle(_ gesture: Keyboard.Gesture, on action: KeyboardAction) -> Bool {
        handler.canHandle(gesture, on: action)
    }

    func handle(_ action: KeyboardAction) {
        handler.handle(action)
    }

    func handle(_ suggestion: AutocompleteSuggestion) {
        handler.handle(suggestion)
    }

    func triggerFeedback(for gesture: Keyboard.Gesture, on action: KeyboardAction) {
        handler.triggerFeedback(for: gesture, on: action)
    }

    func triggerAudioFeedback(_ feedback: KeyboardAudioFeedback) {
        handler.triggerAudioFeedback(feedback)
    }

    func triggerHapticFeedback(_ feedback: KeyboardHapticFeedback) {
        handler.triggerHapticFeedback(feedback)
    }
}
