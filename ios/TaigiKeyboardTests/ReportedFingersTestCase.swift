import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Fingers on a row of letters with a space bar below, as UIKit tells our recogniser of them (`down`, `up`). What
/// KeyboardKit reports of them, and when, is for the test to say (`press`, `lift`).
@MainActor
class ReportedFingersTestCase: KeyGestureTestCase {
    final class Finger: UITouch {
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

    final class Touches: UIEvent {
        var fingers: Set<UITouch> = []

        override var allTouches: Set<UITouch>? {
            fingers
        }
    }

    static let letters = "asdfghjkl"
    static let keySize = CGSize(width: 40, height: 50)
    static let space = KeyMap.Key(
        action: .space,
        shape: KeyShape(CGRect(x: 0, y: keySize.height, width: 200, height: keySize.height)),
    )
    static let backspace = KeyMap.Key(
        action: .backspace,
        shape: KeyShape(CGRect(x: 200, y: keySize.height, width: 80, height: keySize.height)),
    )

    let surface = KeyTouchSurface()
    let recognizer = TouchPresenceRecognizer(target: nil, action: nil)
    let event = Touches()

    var context: KeyboardContext {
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
        context.isSpacebarDragGestureActive = false
        try await super.tearDown()
    }

    // MARK: - Fingers

    func down(_ key: KeyboardAction) -> Finger {
        down(at: surface.map.keys.first { $0.action == key }!.shape.center)
    }

    func down(at point: CGPoint) -> Finger {
        down([point])[0]
    }

    /// Several fingers in one event.
    func down(_ points: [CGPoint]) -> [Finger] {
        let fingers = points.map(Finger.init)
        event.fingers.formUnion(fingers)
        recognizer.touchesBegan(Set(fingers), with: event)
        return fingers
    }

    func up(_ finger: Finger, isCancelled: Bool = false) {
        finger.currentPhase = isCancelled ? .cancelled : .ended
        if isCancelled {
            recognizer.touchesCancelled([finger], with: event)
        } else {
            recognizer.touchesEnded([finger], with: event)
        }
        event.fingers.remove(finger)
    }

    /// A tap that only UIKit knows of.
    func tapUnheard(_ key: KeyboardAction) {
        let finger = down(key)
        time += 0.03
        up(finger)
    }

    /// KeyboardKit has had its time.
    func waitOut(_ duration: TimeInterval = 0.06) {
        time += duration
        handler.typeMissedTaps()
    }
}
