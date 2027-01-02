import CoreGraphics
import KeyboardKit
import SwiftUI
@testable import TaigiKeyboard
import XCTest

/// Ergonomic layouts (iOS only, not for upstream): the gestures and the callouts of a turned key. Its points are worked
/// out by hand: turned clockwise by `a`, what is (x, y) from the middle of the key is (x cos a − y sin a, x sin a + y cos a)
/// from there on the screen.
@MainActor
final class TurnedKeyActionHandlerTests: KeyGestureTestCase {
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

    /// The key that the callouts are told of, 40 by 50 points, with its touch area on the same middle unless it reaches
    /// farther on one side.
    private func place(
        turnedBy degrees: CGFloat,
        at x: CGFloat = 80,
        touchArea: CGSize = CGSize(width: 40, height: 50),
        middle: CGPoint? = nil,
    ) -> TurnedKeyActionHandler.Place {
        let frame = CGRect(x: x, y: 175, width: 40, height: 50)
        return TurnedKeyActionHandler.Place(
            angle: degrees * .pi / 180,
            middle: middle ?? CGPoint(x: frame.midX, y: frame.midY),
            touchArea: touchArea,
            key: frame,
        )
    }

    private func turned(
        _ place: TurnedKeyActionHandler.Place,
        handing next: any KeyboardActionHandler,
    ) -> TurnedKeyActionHandler {
        TurnedKeyActionHandler(
            next,
            place: place,
            touch: TurnedKeyActionHandler.Touch(),
            keyboardContext: controller.state.keyboardContext,
            calloutContext: callout,
        )
    }

    private var callout: KeyboardCalloutContext {
        controller.state.calloutContext
    }

    private var picked: String? {
        guard case let .character(character) = callout.selectedSecondaryAction else { return nil }
        return character
    }

    override func setUp() async throws {
        try await super.setUp()
        startEnglish()
    }

    // MARK: - The finger's way

    private func way(
        from start: CGPoint,
        to end: CGPoint,
        on place: TurnedKeyActionHandler.Place,
    ) throws -> (start: CGPoint, end: CGPoint) {
        let spy = Spy()
        turned(place, handing: spy).handleDrag(on: .backspace, from: start, to: end)
        return try XCTUnwrap(spy.way)
    }

    private func assertEqual(_ point: CGPoint, _ x: CGFloat, _ y: CGFloat, line: UInt = #line) {
        XCTAssertEqual(point.x, x, accuracy: 0.001, line: line)
        XCTAssertEqual(point.y, y, accuracy: 0.001, line: line)
    }

    func testStraightKey_hasTheWayAsItIs() throws {
        let way = try way(from: CGPoint(x: 5, y: 6), to: CGPoint(x: -30, y: 8), on: place(turnedBy: 0))
        assertEqual(way.start, 5, 6)
        assertEqual(way.end, -30, 8)
    }

    /// The key's left end is up, its top on the right.
    func testQuarterTurn() throws {
        let way = try way(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 40, y: 50), on: place(turnedBy: 90))
        assertEqual(way.start, 45, 5)
        assertEqual(way.end, -5, 45)
    }

    /// On a key turned by 30° the finger that goes 100 points to the right on the screen goes 50 up in the key as well.
    func testSlant_isTakenOutOfTheWay() throws {
        let middle = CGPoint(x: 20, y: 25)
        let end = CGPoint(x: 20 + 86.6025, y: 25 - 50)
        let way = try way(from: middle, to: end, on: place(turnedBy: 30))
        assertEqual(way.start, 20, 25)
        assertEqual(way.end, 120, 25)
    }

    /// Four points farther to the left and twelve farther down.
    func testTouchAreaThatReachesFarther_isCountedFromTheKey() throws {
        let place = place(turnedBy: 0, touchArea: CGSize(width: 44, height: 62), middle: CGPoint(x: 98, y: 206))
        let way = try way(from: .zero, to: CGPoint(x: 4, y: 62), on: place)
        assertEqual(way.start, -4, 0)
        assertEqual(way.end, 0, 62)
    }

    // MARK: - Gestures

    func testGestures_comeAsTheyAre() {
        let spy = Spy()
        let key = turned(place(turnedBy: 17), handing: spy)
        XCTAssertTrue(key.canHandle(.press, on: .space))
        XCTAssertFalse(key.canHandle(.release, on: .space))
        for gesture in [Keyboard.Gesture.press, .longPress, .repeatPress, .doubleTap, .release, .end] {
            key.handle(gesture, on: .space)
        }
        key.handle(.space)
        key.handle(AutocompleteSuggestion(text: "word"))
        key.handleDrag(on: .space, from: .zero, to: .zero)
        key.triggerFeedback(for: .press, on: .space)
        key.triggerAudioFeedback(.delete)
        key.triggerHapticFeedback(.success)
        XCTAssertEqual(spy.calls, [
            "can press space", "can release space", "press space", "longPress space", "repeatPress space",
            "doubleTap space", "release space", "end space", "space", "suggestion word", "drag space",
            "feedback press space", "audio delete", "haptic success",
        ])
    }

    /// Up to its own size beside the key a lift is the key's, as KeyboardKit has it.
    func testLift_countsUpToTheKeysSizeBesideIt() {
        for (end, isRelease) in [
            (CGPoint(x: -39, y: 25), true), (CGPoint(x: -41, y: 25), false), (CGPoint(x: 79, y: 99), true),
            (CGPoint(x: 81, y: 99), false), (CGPoint(x: 20, y: -51), false),
        ] {
            let spy = Spy()
            let key = turned(place(turnedBy: 17), handing: spy)
            key.handle(.press, on: .character("h"))
            key.handleDrag(on: .character("h"), from: CGPoint(x: 20, y: 25), to: end)
            key.handle(.release, on: .character("h"))
            key.handle(.end, on: .character("h"))
            XCTAssertEqual(spy.calls.contains("release character(\"h\")"), isRelease, "\(end): \(spy.calls)")
            XCTAssertEqual(spy.calls.last, "end character(\"h\")")
        }
    }

    // MARK: - Callouts

    private let e = KeyboardAction.character("e")

    /// A way on the screen in the coordinates of a key that is turned by `degrees`.
    private func inKey(_ dx: CGFloat, _ dy: CGFloat, turnedBy degrees: CGFloat) -> CGPoint {
        let (cosine, sine) = (cos(degrees * .pi / 180), sin(degrees * .pi / 180))
        return CGPoint(x: 20 + dx * cosine + dy * sine, y: 25 - dx * sine + dy * cosine)
    }

    private func longPress(_ key: TurnedKeyActionHandler, on action: KeyboardAction) {
        key.handle(.press, on: action)
        time += 0.5
        key.handle(.longPress, on: action)
    }

    func testPress_showsTheLetterOnTheKeyItself() {
        let place = place(turnedBy: -20)
        turned(place, handing: handler).handle(.press, on: e)
        XCTAssertEqual(callout.inputAction, e)
        XCTAssertEqual(callout.buttonFrame, place.frame)
    }

    func testLongPress_opensTheAccentsOnTheKeyItself() {
        let place = place(turnedBy: -20)
        longPress(turned(place, handing: handler), on: e)
        XCTAssertEqual(callout.secondaryActions, ["e", "é", "è", "ê", "ë", "ē", "ė", "ę"].map { .character($0) })
        XCTAssertEqual(callout.buttonFrame, place.frame)
        XCTAssertNil(callout.inputAction)
    }

    func testLongPress_ofALetterWithoutAccents_leavesItsPopUp() {
        let h = KeyboardAction.character("h")
        longPress(turned(place(turnedBy: -20), handing: handler), on: h)
        XCTAssertEqual(callout.secondaryActions, [])
        XCTAssertEqual(callout.inputAction, h)
    }

    /// Seen from the key, the finger that goes along the row goes up or down as well, by a third of the way.
    func testLevelSlide_goesAlongTheAccentsToTheLast() throws {
        let inset = KeyboardLayoutConfiguration.standard(for: controller.state.keyboardContext).buttonInsets.leading
        let cell = 40 - 2 * inset
        for degrees in [-20, 20] as [CGFloat] {
            for (x, way) in [(80, cell), (360, -cell)] as [(CGFloat, CGFloat)] {
                startEnglish()
                let key = turned(place(turnedBy: degrees, at: x), handing: handler)
                longPress(key, on: e)
                for (index, accent) in ["e", "é", "è", "ê", "ë", "ē", "ė", "ę"].enumerated() {
                    let point = inKey(way * CGFloat(index), 0, turnedBy: degrees)
                    key.handleDrag(on: e, from: CGPoint(x: 20, y: 25), to: point)
                    XCTAssertEqual(picked, accent, "\(degrees)° at \(x)")
                }
                key.handle(.release, on: e)
                key.handle(.end, on: e)
                XCTAssertEqual(proxy.fullDocument, "ę", "\(degrees)° at \(x): picked however far from the key")
                XCTAssertEqual(callout.secondaryActions, [])
            }
        }
    }

    /// A key of an arc that ends where a thumb does.
    func testNarrowKey_hasCellsOfAWidthAFingerCanTellApart() {
        let key = CGRect(x: 100, y: 175, width: 24, height: 40)
        let place = TurnedKeyActionHandler.Place(
            angle: 0,
            middle: CGPoint(x: key.midX, y: key.midY),
            touchArea: key.size,
            key: key,
        )
        XCTAssertEqual(place.frame, CGRect(x: 96, y: 175, width: 32, height: 40))
        XCTAssertEqual(self.place(turnedBy: 0).frame, CGRect(x: 80, y: 175, width: 40, height: 50), "wide enough")

        let handler = turned(place, handing: handler)
        handler.handle(.press, on: .character("a"))
        XCTAssertEqual(callout.buttonFrame, key, "the pop-up grows out of the key itself")
        handler.handle(.longPress, on: .character("a"))
        XCTAssertEqual(callout.buttonFrame, place.frame)
        handler.handle(.end, on: .character("a"))
    }

    func testSlideDown_closesTheAccents() {
        for degrees in [-20, 20] as [CGFloat] {
            startEnglish()
            let key = turned(place(turnedBy: degrees), handing: handler)
            longPress(key, on: e)
            key.handleDrag(on: e, from: CGPoint(x: 20, y: 25), to: inKey(0, 49, turnedBy: degrees))
            XCTAssertNotEqual(callout.secondaryActions, [])
            key.handleDrag(on: e, from: CGPoint(x: 20, y: 25), to: inKey(0, 51, turnedBy: degrees))
            XCTAssertEqual(callout.secondaryActions, [])
        }
    }

    /// KeyboardKit has one place for all callouts, and would move the open one to the next key that is touched.
    func testAnotherFinger_leavesTheAccentsWhereTheyAre() {
        let place = place(turnedBy: -20)
        longPress(turned(place, handing: handler), on: e)
        turned(self.place(turnedBy: 10, at: 300), handing: handler).handle(.press, on: .character("h"))
        XCTAssertEqual(callout.buttonFrame, place.frame)
        XCTAssertNil(callout.inputAction)
        XCTAssertEqual(picked, "e")
    }
}
