import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Each key asks for the candidates of the strip once: a request is a fetch on the main thread, in
/// the way of the next key.
@MainActor
final class ActionHandlerCandidateRequestTests: KeyGestureTestCase {
    /// The engine asks with every step of the composition; the key's release does not ask again.
    func testCandidateRequest_whileComposing_isOnePerKey() {
        type("ta2")
        XCTAssertEqual(controller.autocompleteRequests, ["t", "ta", "ta2"])

        controller.autocompleteRequests = []
        tap(.backspace)
        XCTAssertEqual(controller.autocompleteRequests, ["ta"])
    }

    func testCandidateRequest_overlappingKeys_isOnePerKey() {
        press(.character("t"))
        press(.character("a"))
        lift(.character("a"))
        lift(.character("t"))
        XCTAssertEqual(controller.autocompleteRequests, ["t", "ta"])
    }

    func testCandidateRequest_heldBackspaceInAComposition_isOnePerLetter() {
        type("lang")
        controller.autocompleteRequests = []
        let start = time
        press(.backspace)
        hold(.backspace, since: start, until: start + 0.65)
        lift(.backspace)
        XCTAssertEqual(controller.autocompleteRequests, ["lan", "la", "l"])
    }

    /// Nothing but the key itself asks in the document.
    func testCandidateRequest_inEnglish_isOnePerKey() {
        startEnglish()
        controller.autocompleteRequests = []
        for (count, key) in [KeyboardAction.character("h"), .character("i"), .space, .backspace].enumerated() {
            tap(key)
            XCTAssertEqual(controller.autocompleteRequests.count, count + 1, "\(key)")
        }
    }
}
