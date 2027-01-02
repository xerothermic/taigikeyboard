import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Without auto-capitals only Shift makes one (`KeyboardViewController.takeBackUnaskedCapitals`).
@MainActor
final class KeyboardCaseTests: KeyGestureTestCase {
    private var context: KeyboardContext {
        controller.state.keyboardContext
    }

    /// Gives what waits in the main queue its turn.
    private func waitForTheMainQueue() async throws {
        try await Task.sleep(for: .milliseconds(100))
    }

    /// KeyboardKit sets them in the context, past every function that can be overridden.
    func testCapitalsNobodyAskedFor_areTakenBack() async throws {
        for _ in 0 ..< 2 {
            context.keyboardCase = .uppercased
            try await waitForTheMainQueue()
            XCTAssertEqual(context.keyboardCase, .lowercased)
        }
    }

    func testCapitalOfShift_stays() async throws {
        tap(.shift(.lowercased))
        XCTAssertEqual(context.keyboardCase, .uppercased)
        try await waitForTheMainQueue()
        XCTAssertEqual(context.keyboardCase, .uppercased)
        time += 1
        tap(.shift(.uppercased))
        XCTAssertEqual(context.keyboardCase, .lowercased)
    }

    /// As a key of the GoodTaigi grid is, which follows its own touches.
    func testCapitalOfAShiftKeyRunByCode_stays() async throws {
        handler.handle(.shift(.lowercased))
        XCTAssertEqual(context.keyboardCase, .uppercased)
        try await waitForTheMainQueue()
        XCTAssertEqual(context.keyboardCase, .uppercased)
    }

    func testTwoTapsOfShift_lockTheCapitals() {
        for (pause, expected) in [(0.49, Keyboard.KeyboardCase.capsLocked), (0.51, .lowercased)] {
            context.keyboardCase = .lowercased
            tap(.shift(.lowercased))
            XCTAssertEqual(context.keyboardCase, .uppercased)
            time += pause
            tap(.shift(.uppercased))
            XCTAssertEqual(context.keyboardCase, expected, "\(pause) s apart")
            time += 1
        }
    }

    func testTapOfShiftAfterCapsLock_endsIt() {
        tap(.shift(.lowercased))
        tap(.shift(.uppercased))
        XCTAssertEqual(context.keyboardCase, .capsLocked)
        tap(.shift(.capsLocked))
        XCTAssertEqual(context.keyboardCase, .lowercased)
    }

    /// Each of them is for the one letter after it.
    func testTwoTapsOfShift_withALetterBetween_lockNothing() {
        for _ in 0 ..< 2 {
            tap(.shift(.lowercased))
            XCTAssertEqual(context.keyboardCase, .uppercased)
            tap(.character("a"))
            context.keyboardCase = .lowercased
        }
    }

    func testCapsLock_stays() async throws {
        context.keyboardCase = .capsLocked
        try await waitForTheMainQueue()
        XCTAssertEqual(context.keyboardCase, .capsLocked)
    }

    /// KeyboardKit turns back to the letters with a capital.
    func testLettersAfterAnotherPage_areSmall_andShiftWorks() async throws {
        tap(.character("a"))
        for page in [Keyboard.KeyboardType.numeric, .alphabetic] {
            tap(.keyboardType(page))
            context.keyboardType = page
            try await waitForTheMainQueue()
        }
        XCTAssertEqual(context.keyboardCase, .lowercased)
        tap(.shift(.lowercased))
        try await waitForTheMainQueue()
        XCTAssertEqual(context.keyboardCase, .uppercased)
    }

    func testCapitals_withAutoCapitalsOn_stay() async throws {
        context.settings.isAutocapitalizationEnabled = true
        context.keyboardCase = .uppercased
        try await waitForTheMainQueue()
        XCTAssertEqual(context.keyboardCase, .uppercased)
    }
}
