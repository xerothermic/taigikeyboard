import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// The touch watcher of the keyboard: it is there with the keyboard, and tells the action handler when no
/// finger is on it any more.
@MainActor
final class TouchPresenceRecognizerTests: KeyGestureTestCase {
    private final class StubTouch: UITouch {
        var currentPhase = UITouch.Phase.began

        override var phase: UITouch.Phase {
            currentPhase
        }
    }

    private final class StubEvent: UIEvent {
        var touches: Set<UITouch> = []

        override var allTouches: Set<UITouch>? {
            touches
        }
    }

    private var recognizers: [TouchPresenceRecognizer] {
        (controller.view.gestureRecognizers ?? []).compactMap { $0 as? TouchPresenceRecognizer }
    }

    /// Holds Backspace until it deletes words, and reports `touch` as it ends. Returns whether it deletes on.
    private func deletesOn(after end: (TouchPresenceRecognizer, StubTouch, StubEvent) -> Void) throws -> Bool {
        let recognizer = try XCTUnwrap(recognizers.first)
        let touch = StubTouch()
        let event = StubEvent()
        event.touches = [touch]
        startEnglish(with: "one two three four five six")
        let start = time
        recognizer.touchesBegan([touch], with: event)
        press(.backspace)
        hold(.backspace, since: start, until: start + 1)
        let text = proxy.fullDocument
        end(recognizer, touch, event)
        hold(.backspace, since: start, until: start + 3)
        return proxy.fullDocument != text
    }

    func testTouchPresence_lastFingerGone_endsTheHold() throws {
        XCTAssertFalse(try deletesOn { recognizer, touch, event in
            touch.currentPhase = .cancelled
            recognizer.touchesCancelled([touch], with: event)
        })
        XCTAssertFalse(try deletesOn { recognizer, touch, event in
            touch.currentPhase = .ended
            recognizer.touchesEnded([touch], with: event)
        })
    }

    func testTouchPresence_anotherFingerLeft_holdGoesOn() throws {
        XCTAssertTrue(try deletesOn { recognizer, touch, event in
            let other = StubTouch()
            event.touches = [touch, other]
            touch.currentPhase = .stationary
            recognizer.touchesBegan([other], with: event)
            other.currentPhase = .ended
            recognizer.touchesEnded([other], with: event)
        })
    }

    /// It only watches, and is there once whenever the keyboard is.
    func testTouchPresence_keyboardShownAgain_watchesOnce() throws {
        let recognizer = try XCTUnwrap(recognizers.first)
        XCTAssertFalse(recognizer.cancelsTouchesInView)
        XCTAssertFalse(recognizer.delaysTouchesBegan)
        XCTAssertFalse(recognizer.delaysTouchesEnded)
        XCTAssertFalse(recognizer.canPrevent(UITapGestureRecognizer()))
        XCTAssertFalse(recognizer.canBePrevented(by: UITapGestureRecognizer()))
        XCTAssertEqual(recognizers.count, 1)

        controller.viewWillDisappear(false)
        XCTAssertEqual(recognizers.count, 0)
        controller.viewWillAppear(false)
        XCTAssertEqual(recognizers.count, 1)
    }
}
