import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// A capital typed by a slide from Shift that lifts a little beside the key that was meant, against the same capital
/// typed with a tap at the same point.
@MainActor
final class KeySlideTouchPointTests: EnglishTypingTestCase {
    private final class Finger: UITouch {
        var point = CGPoint.zero
        var currentPhase = UITouch.Phase.began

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

    private static let shift = KeyMap.Key(
        action: .shift(.lowercased),
        shape: KeyShape(CGRect(x: 0, y: 2 * DrawnSwipe.keySize.height, width: 50, height: DrawnSwipe.keySize.height)),
    )

    private let surface = KeyTouchSurface()
    private let recognizer = TouchPresenceRecognizer(target: nil, action: nil)

    override func setUp() async throws {
        try await super.setUp()
        recognizer.controller = controller
        recognizer.surface = surface
        surface.anchorView = controller.view
        surface.keys = DrawnSwipe.qwerty
        surface.map.keys = [Self.shift]
            + DrawnSwipe.qwerty.map { KeyMap.Key(action: .character($0.letter), shape: KeyShape($0.frame)) }
    }

    /// Shift, then a tap at `point`, which is on the key `letter`; then `rest` with the finger in the middle of each key.
    private func tapped(_ letter: String, at point: CGPoint, then rest: String) -> String {
        startEnglish()
        controller.state.keyboardContext.keyboardCase = .uppercased
        let key = DrawnSwipe.qwerty.first { $0.letter == letter }!
        handler.typedTouches.fingerCameDown(on: key, at: point, of: DrawnSwipe.qwerty)
        tap(.character(letter))
        typeOnKeys(rest)
        return proxy.fullDocument
    }

    /// The same with a finger that slides from Shift to `point` and lifts there.
    private func slid(to point: CGPoint, then rest: String) -> String {
        startEnglish()
        controller.state.keyboardContext.keyboardCase = .lowercased
        let finger = Finger()
        let event = Touches()
        event.fingers = [finger]
        finger.point = Self.shift.shape.center
        recognizer.touchesBegan([finger], with: event)
        press(.shift(.lowercased))
        finger.point = point
        finger.currentPhase = .moved
        recognizer.touchesMoved([finger], with: event)
        finger.currentPhase = .ended
        recognizer.touchesEnded([finger], with: event)
        // Off the key where it came down KeyboardKit reports no release.
        handler.handle(.end, on: .shift(.lowercased))
        typeOnKeys(rest)
        return proxy.fullDocument
    }

    func testSlideFromShift_liftedBesideTheKeyMeant_isCorrectedAsATapIs() {
        for (meant, letter, rest) in [("My", "n", "y"), ("Do", "f", "o"), ("Now", "b", "ow"), ("Him", "j", "im")] {
            // On the neighbour, 4 pt off its border to the key that was meant.
            let hit = DrawnSwipe.qwerty.first { $0.letter == letter }!.frame
            let isRight = DrawnSwipe.center(of: Character(meant.prefix(1).lowercased())).x > hit.midX
            let point = CGPoint(x: isRight ? hit.maxX - 4 : hit.minX + 4, y: hit.midY)
            XCTAssertEqual(tapped(letter, at: point, then: rest + " "), meant + " ", "tapped")
            XCTAssertEqual(slid(to: point, then: rest + " "), meant + " ", "slid")
        }
    }

    /// Lifted on the key that was meant it stays what it is.
    func testSlideFromShift_liftedOnTheKeyMeant_staysThat() {
        for (letter, rest) in [("m", "y"), ("d", "o"), ("n", "ow"), ("h", "im"), ("i", "t"), ("a", "nd")] {
            XCTAssertEqual(
                slid(to: DrawnSwipe.center(of: Character(letter)), then: rest + " "),
                letter.uppercased() + rest + " ",
            )
        }
    }
}
