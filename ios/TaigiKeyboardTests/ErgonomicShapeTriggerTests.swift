import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Ergonomic layouts: two fingers that shape the keys, from the touch to the text and the shape: the recogniser, its
/// trigger, `ActionHandler` and the session the keyboard is drawn by. Fed as UIKit and KeyboardKit feed them.
@MainActor
final class ErgonomicShapeTriggerTests: KeyGestureTestCase {
    private final class Finger: UITouch {
        var point: CGPoint

        init(at point: CGPoint) {
            self.point = point
            super.init()
        }

        override func location(in _: UIView?) -> CGPoint {
            point
        }
    }

    private let d = KeyboardAction.character("d")
    private let j = KeyboardAction.character("j")
    private let dPoint = CGPoint(x: 120, y: 130)
    private let jPoint = CGPoint(x: 280, y: 130)
    private var window: UIWindow!
    private var trigger: ErgonomicShapeTrigger!
    private var recognizer: ErgonomicShapeRecognizer!
    private var session: ErgonomicShapeSession!
    private var ticks = 0
    private var ends: [ErgonomicShapeGesture.Outcome?] = []

    override func setUp() async throws {
        try await super.setUp()
        startEnglish()
        handler.shapingPair.keys = [d, j]
        session = ErgonomicShapeSession()
        session.settle(in: .straight)
        ticks = 0
        ends = []
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        trigger = ErgonomicShapeTrigger(dependencies: ErgonomicShapeTrigger.Dependencies(
            isPairHeld: { [unowned self] in session.canTakeHold && handler.isShapingPairHeld },
            source: { [unowned self] in session.source },
            begin: { [unowned self] in handler.beginShaping() },
            follow: { [unowned self] in session.follow($0) },
            tick: { [unowned self] in ticks += 1 },
            end: { [unowned self] in
                ends.append($0)
                session.letGo(settlingIn: .straight)
            },
        ))
        trigger.install(in: window)
        recognizer = try XCTUnwrap(window.gestureRecognizers?.compactMap { $0 as? ErgonomicShapeRecognizer }.first)
    }

    override func tearDown() async throws {
        trigger?.uninstall()
        trigger = nil
        recognizer = nil
        session = nil
        window = nil
        try await super.tearDown()
    }

    // MARK: - Fingers

    private func down(at point: CGPoint, on action: KeyboardAction) -> Finger {
        let finger = Finger(at: point)
        recognizer.touchesBegan([finger], with: UIEvent())
        press(action)
        return finger
    }

    private func move(_ fingers: [Finger], by dx: CGFloat, _ dy: CGFloat) {
        for finger in fingers {
            finger.point.x += dx
            finger.point.y += dy
        }
        recognizer.touchesMoved(Set(fingers), with: UIEvent())
    }

    private func up(_ finger: Finger, from action: KeyboardAction) {
        recognizer.touchesEnded([finger], with: UIEvent())
        lift(action)
    }

    /// Lets the fingers rest for as long as it takes.
    private func rest() {
        RunLoop.main.run(until: Date().addingTimeInterval(ErgonomicShaping.holdDelay + 0.05))
    }

    // MARK: - Held

    func testHeldTogether_keysFollowTheFingersAndTypeNothing() {
        let fingers = [down(at: dPoint, on: d), down(at: jPoint, on: j)]
        XCTAssertEqual(session.phase, .still)
        rest()
        XCTAssertEqual(session.phase, .held)
        XCTAssertEqual(session.drawing.badge, "Normal")

        move(fingers, by: 0, -80)
        XCTAssertEqual(session.drawing.badge, "Smile")
        XCTAssertEqual(ticks, 1)
        move(fingers, by: 0, -2)
        XCTAssertEqual(ticks, 1, "a tick for another shape, not for every move")

        up(fingers[0], from: d)
        XCTAssertEqual(session.phase, .held)
        XCTAssertTrue(ends.isEmpty)
        up(fingers[1], from: j)
        XCTAssertEqual(ends.map { $0?.choice }, [.smile])
        XCTAssertNotEqual(session.phase, .held)
        XCTAssertEqual(proxy.fullDocument, "")

        type("dj")
        XCTAssertEqual(proxy.fullDocument, "dj")
    }

    /// The system took the touches away, for Control Center say: KeyboardKit reports no lift for them.
    func testHeldTogether_takenAwayByTheSystem_keepsNothing() {
        let fingers = [down(at: dPoint, on: d), down(at: jPoint, on: j)]
        rest()
        move(fingers, by: 0, -80)
        recognizer.touchesCancelled(Set(fingers), with: UIEvent())
        handler.lastFingerLeft(isCancelled: true)
        XCTAssertEqual(ends, [nil])
        XCTAssertNotEqual(session.phase, .held)
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testHeldTogether_keyboardGoes_keepsNothing() {
        let fingers = [down(at: dPoint, on: d), down(at: jPoint, on: j)]
        rest()
        move(fingers, by: 0, -80)
        trigger.uninstall()
        XCTAssertEqual(ends, [nil])
    }

    // MARK: - Typed

    private func assertTyped(_ text: String, _ message: String, line: UInt = #line) {
        XCTAssertEqual(proxy.fullDocument, text, message, line: line)
        XCTAssertEqual(session.phase, .still, message, line: line)
        XCTAssertTrue(ends.isEmpty, message, line: line)
    }

    func testTypedQuickly_isText() {
        let fingers = [down(at: dPoint, on: d), down(at: jPoint, on: j)]
        up(fingers[0], from: d)
        up(fingers[1], from: j)
        rest()
        assertTyped("dj", "nobody rests on the keys")
    }

    func testOtherKeysHeldTogether_areText() {
        let k = KeyboardAction.character("k")
        let fingers = [down(at: dPoint, on: d), down(at: jPoint, on: k)]
        rest()
        move(fingers, by: 0, -80)
        up(fingers[0], from: d)
        up(fingers[1], from: k)
        assertTyped("dk", "one of them is not on J")
    }

    func testSecondFingerMovesOnAtOnce_isNoShape() {
        let fingers = [down(at: dPoint, on: d), down(at: jPoint, on: j)]
        move([fingers[1]], by: -40, 0)
        rest()
        up(fingers[0], from: d)
        up(fingers[1], from: j)
        assertTyped("dj", "the finger on J came to swipe")
    }

    func testThirdFinger_isNoShape() {
        let a = KeyboardAction.character("a")
        let fingers = [down(at: dPoint, on: d), down(at: jPoint, on: j), down(at: CGPoint(x: 30, y: 130), on: a)]
        rest()
        zip(fingers, [d, j, a]).forEach { up($0, from: $1) }
        assertTyped("dja", "three fingers type")
    }

    /// The emoji keyboard, a split or a docked keyboard: nowhere the keys could bend from.
    func testKeysThatCannotBend_areNotHeld() {
        session.settle(in: nil)
        let fingers = [down(at: dPoint, on: d), down(at: jPoint, on: j)]
        rest()
        up(fingers[0], from: d)
        up(fingers[1], from: j)
        assertTyped("dj", "the keys belong nowhere")
    }
}
