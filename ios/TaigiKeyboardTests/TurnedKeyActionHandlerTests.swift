import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Ergonomic layouts (iOS only, not for upstream): the gestures of a turned key.
@MainActor
final class TurnedKeyActionHandlerTests: XCTestCase {
    private final class Spy: KeyboardActionHandler {
        var calls: [String] = []
        var way: (start: CGPoint, end: CGPoint)?

        func canHandle(_ gesture: Keyboard.Gesture, on action: KeyboardAction) -> Bool {
            calls.append("can \(gesture) \(action)")
            return gesture == .press
        }

        func handle(_ action: KeyboardAction) {
            calls.append("\(action)")
        }

        func handle(_ gesture: Keyboard.Gesture, on action: KeyboardAction) {
            calls.append("\(gesture) \(action)")
        }

        func handle(_ suggestion: AutocompleteSuggestion) {
            calls.append("suggestion \(suggestion.text)")
        }

        func handleDrag(on action: KeyboardAction, from startLocation: CGPoint, to currentLocation: CGPoint) {
            calls.append("drag \(action)")
            way = (startLocation, currentLocation)
        }

        func triggerFeedback(for gesture: Keyboard.Gesture, on action: KeyboardAction) {
            calls.append("feedback \(gesture) \(action)")
        }

        func triggerAudioFeedback(_ feedback: KeyboardAudioFeedback) {
            calls.append("audio \(feedback)")
        }

        func triggerHapticFeedback(_ feedback: KeyboardHapticFeedback) {
            calls.append("haptic \(feedback)")
        }
    }

    /// Compares with the handler for a key of 40 by 50 points that is turned by `degrees`, clockwise.
    private func way(from start: CGPoint, to end: CGPoint, turnedBy degrees: CGFloat) throws -> (start: CGPoint, end: CGPoint) {
        let spy = Spy()
        let handler = TurnedKeyActionHandler(spy, angle: degrees * .pi / 180, size: CGSize(width: 40, height: 50))
        handler.handleDrag(on: .backspace, from: start, to: end)
        return try XCTUnwrap(spy.way)
    }

    private func assertEqual(_ point: CGPoint, _ x: CGFloat, _ y: CGFloat, line: UInt = #line) {
        XCTAssertEqual(point.x, x, accuracy: 0.001, line: line)
        XCTAssertEqual(point.y, y, accuracy: 0.001, line: line)
    }

    func testStraightKey_hasTheWayAsItIs() throws {
        let way = try way(from: CGPoint(x: 5, y: 6), to: CGPoint(x: -30, y: 8), turnedBy: 0)
        assertEqual(way.start, 5, 6)
        assertEqual(way.end, -30, 8)
    }

    /// A quarter turn: the upright rectangle around it is 50 by 40. The key's left end is up, its top on the right.
    func testQuarterTurn() throws {
        let way = try way(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 40, y: 50), turnedBy: 90)
        assertEqual(way.start, 50, 0)
        assertEqual(way.end, 0, 40)
    }

    /// On a key turned by 30° the finger that goes 100 points to the right on the screen goes 50 up in the key as well.
    /// The rectangle around it: 40 cos 30° + 50 sin 30° = 59.641 wide, 40 sin 30° + 50 cos 30° = 63.301 high.
    func testSlant_isTakenOutOfTheWay() throws {
        let middle = CGPoint(x: 20, y: 25)
        let end = CGPoint(x: 20 + 86.6025, y: 25 - 50)
        let way = try way(from: middle, to: end, turnedBy: 30)
        assertEqual(way.start, 29.8205, 31.6506)
        assertEqual(way.end, 129.8205, 31.6506)
    }

    func testEverythingElse_comesAsItIs() {
        let spy = Spy()
        let handler = TurnedKeyActionHandler(spy, angle: 0.3, size: CGSize(width: 40, height: 50))
        XCTAssertTrue(handler.canHandle(.press, on: .space))
        XCTAssertFalse(handler.canHandle(.release, on: .space))
        handler.handle(.space)
        handler.handle(.longPress, on: .space)
        handler.handle(AutocompleteSuggestion(text: "word"))
        handler.handleDrag(on: .space, from: .zero, to: .zero)
        handler.triggerFeedback(for: .press, on: .space)
        handler.triggerAudioFeedback(.delete)
        handler.triggerHapticFeedback(.success)
        XCTAssertEqual(spy.calls, [
            "can press space", "can release space", "space", "longPress space", "suggestion word", "drag space",
            "feedback press space", "audio delete", "haptic success",
        ])
    }
}
