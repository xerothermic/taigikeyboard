import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Taps of which KeyboardKit reports nothing, or late: each key is typed once, in the order the fingers came down.
@MainActor
final class UnheardTapsTests: KeyGestureTestCase {
    private final class Finger: UITouch {
        let point: CGPoint
        var currentPhase = UITouch.Phase.began

        init(at point: CGPoint) {
            self.point = point
            super.init()
        }

        override var phase: UITouch.Phase {
            currentPhase
        }

        override func location(in _: UIView?) -> CGPoint {
            point
        }
    }

    private final class Touches: UIEvent {
        var fingers: Set<UITouch> = []

        override var allTouches: Set<UITouch>? {
            fingers
        }
    }

    private static let letters = "asdfghjkl"
    private static let keySize = CGSize(width: 40, height: 50)
    private static let space = KeyMap.Key(
        action: .space,
        shape: KeyShape(CGRect(x: 0, y: keySize.height, width: 200, height: keySize.height)),
    )
    private static let backspace = KeyMap.Key(
        action: .backspace,
        shape: KeyShape(CGRect(x: 200, y: keySize.height, width: 80, height: keySize.height)),
    )

    private let surface = KeyTouchSurface()
    private let recognizer = TouchPresenceRecognizer(target: nil, action: nil)
    private let event = Touches()

    private var context: KeyboardContext {
        controller.state.keyboardContext
    }

    override func setUp() async throws {
        try await super.setUp()
        recognizer.controller = controller
        recognizer.surface = surface
        surface.anchorView = controller.view
        surface.map.keys = Self.letters.enumerated().map { column, letter in
            let origin = CGPoint(x: CGFloat(column) * Self.keySize.width, y: 0)
            return KeyMap.Key(
                action: .character(String(letter)),
                shape: KeyShape(CGRect(origin: origin, size: Self.keySize)),
            )
        } + [Self.space, Self.backspace]
        startEnglish()
    }

    override func tearDown() async throws {
        context.keyboardType = .alphabetic
        try await super.tearDown()
    }

    // MARK: - Fingers

    private func down(_ key: KeyboardAction) -> Finger {
        let shape = surface.map.keys.first { $0.action == key }!.shape
        let finger = Finger(at: shape.center)
        event.fingers.insert(finger)
        recognizer.touchesBegan([finger], with: event)
        return finger
    }

    private func up(_ finger: Finger, isCancelled: Bool = false) {
        finger.currentPhase = isCancelled ? .cancelled : .ended
        if isCancelled {
            recognizer.touchesCancelled([finger], with: event)
        } else {
            recognizer.touchesEnded([finger], with: event)
        }
        event.fingers.remove(finger)
    }

    /// A tap that only UIKit knows of.
    private func tapUnheard(_ key: KeyboardAction) {
        let finger = down(key)
        time += 0.03
        up(finger)
    }

    /// KeyboardKit has had its time.
    private func waitOut(_ duration: TimeInterval = 0.06) {
        time += duration
        handler.typeMissedTaps()
    }

    // MARK: - No press at all

    func testTapWithoutAPress_isTyped() {
        tap(.character("s"))
        tapUnheard(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "s", "KeyboardKit may still report it")
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "sa")
        waitOut(1)
        XCTAssertEqual(proxy.fullDocument, "sa", "once")
    }

    func testTapsWithoutAPress_goAheadOfTheNextKey() {
        tapUnheard(.character("a"))
        time += 0.01
        tapUnheard(.character("s"))
        time += 0.01
        let finger = down(.character("d"))
        press(.character("d"))
        XCTAssertEqual(proxy.fullDocument, "as")
        up(finger)
        lift(.character("d"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "asd")
    }

    /// Backspace takes back the letter the tap meant, not the one before it.
    func testTapWithoutAPress_thenBackspace_leavesWhatWasThere() {
        tap(.character("s"))
        tapUnheard(.character("a"))
        time += 0.01
        let finger = down(.backspace)
        press(.backspace)
        up(finger)
        lift(.backspace)
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "s")
    }

    func testSpaceWithoutAPress_isTyped() {
        tap(.character("a"))
        tapUnheard(.space)
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "a ")
    }

    // MARK: - A late press

    func testLatePress_typesNothingMore() {
        tapUnheard(.character("a"))
        waitOut()
        press(.character("a"))
        lift(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "a")
        // The next tap on the key is another one.
        let finger = down(.character("a"))
        press(.character("a"))
        up(finger)
        lift(.character("a"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "aa")
    }

    /// The press comes after the lift, and in time.
    func testPressBehindTheLift_isTheTap() {
        tapUnheard(.character("a"))
        time += 0.02
        press(.character("a"))
        lift(.character("a"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "a")
    }

    /// All of it is there at once when the keyboard answers again.
    func testPressesBehindAllTheLifts_keepTheirOrder() {
        "asd".forEach { tapUnheard(.character(String($0))) }
        for letter in "asd" {
            press(.character(String(letter)))
            lift(.character(String(letter)))
        }
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "asd")
    }

    // MARK: - No tap

    func testCancelledTouch_typesNothing() {
        up(down(.character("a")), isCancelled: true)
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "")
    }

    /// The letters are drawn under the emoji as well.
    func testTapOnAnEmoji_typesNoLetter() {
        context.keyboardType = .emojis
        tapUnheard(.character("a"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testTapUnderAPanel_typesNoLetter() {
        surface.isPanelOpen = true
        tapUnheard(.character("a"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "")
    }

    /// Above the keys, where the strip is, and nearer to them than `BentKeys.reach`.
    func testTapBesideTheKeys_typesNoLetter() {
        let finger = Finger(at: CGPoint(x: 20, y: -2))
        event.fingers.insert(finger)
        recognizer.touchesBegan([finger], with: event)
        XCTAssertNotNil(surface.map.key(at: finger.point))
        up(finger)
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testSwipeWithoutAPress_typesNoLetter() {
        let finger = down(.character("a"))
        handler.beginSwipeTyping { _ in }
        up(finger)
        handler.endSwipeTyping(.abandoned)
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "")
    }

    /// A second finger on a key that is held already.
    func testSecondFingerOnAKey_typesNothingByItself() {
        let finger = down(.character("a"))
        press(.character("a"))
        tapUnheard(.character("a"))
        waitOut()
        up(finger)
        lift(.character("a"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "a")
    }

    // MARK: - At random

    /// Taps one after another, each reported by KeyboardKit in one of its ways. Whatever the way, the text is that of
    /// the keys.
    func testTapsReportedInAnyWay_areTypedOnceAndInOrder() {
        var generator = Seeded(state: 7)
        for round in 0 ..< 300 {
            time += 10
            startEnglish()
            var expected = ""
            for _ in 0 ..< 12 {
                let letter = Self.letters.randomElement(using: &generator)!
                let key = KeyboardAction.character(String(letter))
                expected.append(letter)
                let way = Int.random(in: 0 ..< 5, using: &generator)
                if way == 0 {
                    press(key)
                    time += 0.01
                }
                let finger = down(key)
                if way == 1 {
                    time += 0.03
                    press(key)
                }
                time += Double.random(in: 0.02 ... 0.1, using: &generator)
                up(finger)
                if way == 2 {
                    time += 0.03
                    press(key)
                }
                if way == 3 {
                    waitOut()
                    press(key)
                }
                if way != 4 {
                    lift(key)
                }
                time += Double.random(in: 0.01 ... 0.1, using: &generator)
                if Bool.random(using: &generator) {
                    handler.typeMissedTaps()
                }
            }
            waitOut()
            guard proxy.fullDocument == expected else {
                return XCTFail("round \(round): \(proxy.fullDocument) is not \(expected)")
            }
        }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
