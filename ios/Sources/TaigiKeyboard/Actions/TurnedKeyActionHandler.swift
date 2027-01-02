// Ergonomic layouts (iOS only, not for upstream): the gestures of a turned key.

import CoreGraphics
import KeyboardKit

/// Hands the gestures of one turned key on, with the finger's way as it is on the screen.
///
/// KeyboardKit reports that way in the key's own coordinates, which are turned with the key. What it stands for is not:
/// the cells of a callout stand in an upright row, and words go, and the caret moves, with a finger that slides across
/// the screen.
@MainActor
final class TurnedKeyActionHandler: KeyboardActionHandler {
    private let handler: any KeyboardActionHandler
    private let angle: CGFloat
    private let size: CGSize

    /// `angle` in radians, clockwise, about the middle of the key's touch area, which is of `size`.
    init(_ handler: any KeyboardActionHandler, angle: CGFloat, size: CGSize) {
        self.handler = handler
        self.angle = angle
        self.size = size
    }

    /// Where `point` of the key is, from the corner of the upright rectangle around it.
    func upright(_ point: CGPoint) -> CGPoint {
        let (cosine, sine) = (cos(angle), sin(angle))
        let (x, y) = (point.x - size.width / 2, point.y - size.height / 2)
        return CGPoint(
            x: (size.width * abs(cosine) + size.height * abs(sine)) / 2 + x * cosine - y * sine,
            y: (size.width * abs(sine) + size.height * abs(cosine)) / 2 + x * sine + y * cosine,
        )
    }

    func handleDrag(on action: KeyboardAction, from startLocation: CGPoint, to currentLocation: CGPoint) {
        handler.handleDrag(on: action, from: upright(startLocation), to: upright(currentLocation))
    }

    // MARK: - As they come

    func canHandle(_ gesture: Keyboard.Gesture, on action: KeyboardAction) -> Bool {
        handler.canHandle(gesture, on: action)
    }

    func handle(_ action: KeyboardAction) {
        handler.handle(action)
    }

    func handle(_ gesture: Keyboard.Gesture, on action: KeyboardAction) {
        handler.handle(gesture, on: action)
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
