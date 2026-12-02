// Pins the host writes of an English-mode suggestion tap (issue #826): the pick
// replaces the word before the caret, also once a space follows it, and which
// fields take auto-correction on Space. The edits themselves are pinned in
// `EnglishWordEditTests`.

@testable import TaigiKeyboard
import UIKit
import XCTest

@MainActor
final class ActionHandlerEnglishPickTests: XCTestCase {
    func testWriteEnglishPick_replacesTypedWord() {
        let proxy = proxy(before: "Win")

        let takesSpace = ActionHandler.writeEnglishPick("Windows", madeFor: nil, to: proxy)

        XCTAssertEqual(proxy.calls, [.deleteBackward, .deleteBackward, .deleteBackward, .insert("Windows")])
        XCTAssertTrue(takesSpace)
    }

    func testWriteEnglishPick_replacesOnlyLastWord() {
        let proxy = proxy(before: "hello Win")

        ActionHandler.writeEnglishPick("Windows", madeFor: nil, to: proxy)

        XCTAssertEqual(proxy.calls, [.deleteBackward, .deleteBackward, .deleteBackward, .insert("Windows")])
    }

    /// Space leaves the word's strip on screen; a tap then corrects that word
    /// and keeps the one space, instead of writing a second word after it.
    func testWriteEnglishPick_afterSpace_replacesWordAndKeepsSpace() {
        let proxy = proxy(before: "say teh ")

        let takesSpace = ActionHandler.writeEnglishPick("the", madeFor: "teh", to: proxy)

        XCTAssertEqual(
            proxy.calls,
            [.deleteBackward, .deleteBackward, .deleteBackward, .deleteBackward, .insert("the ")],
        )
        XCTAssertFalse(takesSpace, "the typed space is kept; a second one is not added")
    }

    /// The user typed on while the old strip was still up: its pick writes nothing.
    func testWriteEnglishPick_wordHasChanged_writesNothing() {
        let proxy = proxy(before: "say teh wor")

        let takesSpace = ActionHandler.writeEnglishPick("the", madeFor: "teh", to: proxy)

        XCTAssertEqual(proxy.calls, [])
        XCTAssertFalse(takesSpace)
    }

    /// Caret mid-word: only the part before the caret is replaced, and no
    /// space splits the word.
    func testWriteEnglishPick_caretMidWord_keepsTextAfterCaret() {
        let proxy = proxy(before: "Wi", after: "n")

        let takesSpace = ActionHandler.writeEnglishPick("Windows", madeFor: nil, to: proxy)

        XCTAssertEqual(proxy.calls, [.deleteBackward, .deleteBackward, .insert("Windows")])
        XCTAssertFalse(takesSpace)
    }

    /// A host that reports no context still gets the pick.
    func testWriteEnglishPick_noContext_inserts() {
        let proxy = proxy(before: nil)

        ActionHandler.writeEnglishPick("Windows", madeFor: nil, to: proxy)

        XCTAssertEqual(proxy.calls, [.insert("Windows")])
    }

    // MARK: - Space after the keyboard's own space

    private func spaceTakesOwnAutoSpace(
        armed: Bool = true,
        followsSpacePress: Bool = false,
        before: String? = "hello ",
        hasSelection: Bool = false,
    ) -> Bool {
        ActionHandler.spaceTakesOwnAutoSpace(
            isOwnSpaceArmed: armed,
            followsSpacePress: followsSpacePress,
            textBeforeCaret: before,
            hasSelection: hasSelection,
        )
    }

    /// A swiped or picked word comes with its space: Space right after it adds no second one.
    func testSpaceTakesOwnAutoSpace_afterASwipedOrPickedWord() {
        XCTAssertTrue(spaceTakesOwnAutoSpace())
        XCTAssertTrue(spaceTakesOwnAutoSpace(before: "hello, "), "the space a punctuation swap put back")
    }

    func testSpaceTakesOwnAutoSpace_notForASpaceTheUserTyped() {
        XCTAssertFalse(spaceTakesOwnAutoSpace(armed: false))
    }

    /// The press after the one taken up is a double space: it writes the period.
    func testSpaceTakesOwnAutoSpace_onlyTheFirstPress() {
        XCTAssertFalse(spaceTakesOwnAutoSpace(followsSpacePress: true))
    }

    func testSpaceTakesOwnAutoSpace_notWhenTheSpaceIsGoneOrTextIsSelected() {
        XCTAssertFalse(spaceTakesOwnAutoSpace(before: "hello"))
        XCTAssertFalse(spaceTakesOwnAutoSpace(before: "hello\n"))
        XCTAssertFalse(spaceTakesOwnAutoSpace(before: nil))
        XCTAssertFalse(spaceTakesOwnAutoSpace(hasSelection: true))
    }

    // MARK: - Auto-correction gate

    func testAllowsEnglishAutocorrection_inOrdinaryTextFields() {
        XCTAssertTrue(ActionHandler.allowsEnglishAutocorrection(autocorrectionType: nil, keyboardType: nil))
        XCTAssertTrue(ActionHandler.allowsEnglishAutocorrection(autocorrectionType: .default, keyboardType: .default))
        XCTAssertTrue(ActionHandler.allowsEnglishAutocorrection(autocorrectionType: .yes, keyboardType: .webSearch))
    }

    func testAllowsEnglishAutocorrection_notWhereTheFieldTurnsItOffOrTakesAnAddress() {
        XCTAssertFalse(ActionHandler.allowsEnglishAutocorrection(autocorrectionType: .no, keyboardType: .default))
        XCTAssertFalse(ActionHandler.allowsEnglishAutocorrection(autocorrectionType: .default, keyboardType: .URL))
        XCTAssertFalse(ActionHandler.allowsEnglishAutocorrection(autocorrectionType: .yes, keyboardType: .emailAddress))
        XCTAssertFalse(ActionHandler.allowsEnglishAutocorrection(autocorrectionType: nil, keyboardType: .numberPad))
    }

    private func proxy(before: String?, after: String? = nil) -> RecordingTextDocumentProxy {
        let proxy = RecordingTextDocumentProxy()
        proxy.textBeforeCaret = before
        proxy.textAfterCaret = after
        return proxy
    }
}
