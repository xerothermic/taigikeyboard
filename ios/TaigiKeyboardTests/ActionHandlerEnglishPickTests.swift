// Pins the edit of an English-mode suggestion tap (issue #826): the pick
// replaces the word before the caret, also once a space follows it, and which
// fields take auto-correction on Space. The rules of the edit are pinned in
// `EnglishWordEditTests`, what the handler writes with it in
// `ActionHandlerGestureAutoSpaceTests`.

@testable import TaigiKeyboard
import UIKit
import XCTest

@MainActor
final class ActionHandlerEnglishPickTests: XCTestCase {
    private func edit(
        _ pick: String,
        madeFor word: String? = nil,
        nextAfter previousWord: String? = nil,
        before: String?,
        after textAfterCaret: String? = nil,
        hasSelection: Bool = false,
    ) -> EnglishWordEdit.Replacement? {
        ActionHandler.englishPickEdit(
            pick,
            madeFor: word,
            after: previousWord,
            textBeforeCaret: before,
            textAfterCaret: textAfterCaret,
            hasSelection: hasSelection,
        )
    }

    private func replacement(_ deleteCount: Int, _ insertText: String, space: Bool) -> EnglishWordEdit.Replacement {
        EnglishWordEdit.Replacement(deleteCount: deleteCount, insertText: insertText, appendsSpace: space)
    }

    func testEnglishPickEdit_replacesTheTypedWordOnly() {
        XCTAssertEqual(edit("Windows", before: "Win"), replacement(3, "Windows", space: true))
        XCTAssertEqual(edit("Windows", before: "hello Win"), replacement(3, "Windows", space: true))
    }

    /// Space leaves the word's strip on screen; a tap then corrects that word
    /// and keeps the one space, instead of writing a second word after it.
    func testEnglishPickEdit_afterSpace_replacesWordAndKeepsSpace() {
        XCTAssertEqual(edit("the", madeFor: "teh", before: "say teh "), replacement(4, "the ", space: false))
    }

    /// The user typed on while the old strip was still up: its pick writes nothing.
    func testEnglishPickEdit_wordHasChanged_isNil() {
        XCTAssertNil(edit("the", madeFor: "teh", before: "say teh wor"))
    }

    /// Caret mid-word: only the part before the caret is replaced, and no
    /// space splits the word.
    func testEnglishPickEdit_caretMidWord_keepsTextAfterCaret() {
        XCTAssertEqual(edit("Windows", before: "Wi", after: "n"), replacement(2, "Windows", space: false))
    }

    /// A next word is written after the word and its space, which stay as they are.
    func testEnglishPickEdit_nextWord_goesAfterTheSpace() {
        XCTAssertEqual(
            edit("way", nextAfter: "best", before: "This is the best "),
            replacement(0, "way", space: true),
        )
        XCTAssertNil(edit("way", nextAfter: "best", before: "This is the best w"), "the user typed on")
    }

    /// The first thing written replaces the selection: a backward delete would take the
    /// selection, and the next ones the word before it.
    func testEnglishPickEdit_selection_isReplacedAndNothingElse() {
        XCTAssertEqual(
            edit("Windows", madeFor: "Win", before: "hello Win", hasSelection: true),
            replacement(0, "Windows", space: false),
        )
    }

    /// A host that reports no context still gets the pick.
    func testEnglishPickEdit_noContext_inserts() {
        XCTAssertEqual(edit("Windows", before: nil), replacement(0, "Windows", space: true))
    }

    // MARK: - Auto-capitalisation

    private func startsCapitalized(_ before: String?, _ type: UITextAutocapitalizationType? = .sentences) -> Bool {
        ActionHandler.englishStartsCapitalized(textBeforeCaret: before, autocapitalizationType: type)
    }

    func testEnglishStartsCapitalized_atTheStartOfTheTextOrALine() {
        XCTAssertTrue(startsCapitalized(nil))
        XCTAssertTrue(startsCapitalized(""))
        XCTAssertTrue(startsCapitalized("   "))
        XCTAssertTrue(startsCapitalized("hello\n"))
        XCTAssertTrue(startsCapitalized("hello\n  "))
        XCTAssertTrue(startsCapitalized(nil, nil), "a field that names no capitalisation takes sentences")
    }

    /// Also after the period a double space wrote (`word. `), which no key typed.
    func testEnglishStartsCapitalized_afterTheEndOfASentenceAndASpace() {
        XCTAssertTrue(startsCapitalized("It leaves as is. "))
        XCTAssertTrue(startsCapitalized("Really? "))
        XCTAssertTrue(startsCapitalized("No!  "))
        XCTAssertTrue(startsCapitalized("He said \u{201C}no.\u{201D} "))
        XCTAssertTrue(startsCapitalized("(See below.) "))
    }

    func testEnglishStartsCapitalized_notInsideASentence() {
        XCTAssertFalse(startsCapitalized("hello "))
        XCTAssertFalse(startsCapitalized("hello, "))
        XCTAssertFalse(startsCapitalized("hello."), "no space yet: `e.g.`, a URL")
        XCTAssertFalse(startsCapitalized("H"), "Shift is spent after one letter")
        XCTAssertFalse(startsCapitalized("It leaves as is. I"))
        XCTAssertFalse(startsCapitalized("(hello) "))
    }

    func testEnglishStartsCapitalized_followsTheFieldsCapitalisation() {
        XCTAssertFalse(startsCapitalized("", UITextAutocapitalizationType.none))
        XCTAssertFalse(startsCapitalized("Hello. ", UITextAutocapitalizationType.none))
        XCTAssertTrue(startsCapitalized("hello ", .words))
        XCTAssertTrue(startsCapitalized("", .words))
        XCTAssertFalse(startsCapitalized("hello", .words))
        XCTAssertTrue(startsCapitalized("HELLO", .allCharacters))
    }

    // MARK: - Case after Backspace

    private func textAfterBackspace(
        reported: String?,
        deleting count: Int,
        from before: String,
        inserting inserted: String = "",
    ) -> String? {
        ActionHandler.englishTextBeforeCaret(
            reported: reported,
            after: ActionHandler.EnglishBackspaceEdit(deleting: count, from: before, inserting: inserted),
        )
    }

    /// A plain Backspace: the last letter of the text goes, so the field is empty again.
    func testCaseAfterBackspace_lastLetterDeleted_capitalises() {
        XCTAssertTrue(startsCapitalized(textAfterBackspace(reported: nil, deleting: 1, from: "H")))
        XCTAssertTrue(startsCapitalized(textAfterBackspace(reported: "Hi. a", deleting: 1, from: "Hi. a")))
        XCTAssertFalse(startsCapitalized(textAfterBackspace(reported: "Hi. ", deleting: 1, from: "Hi. ")))
    }

    /// An auto-correction taken back writes the typed word and its space in place of the
    /// correction.
    func testCaseAfterBackspace_autocorrectionTakenBack() {
        let text = textAfterBackspace(reported: nil, deleting: 4, from: "say the ", inserting: "teh ")
        XCTAssertEqual(text, "say teh ")
        XCTAssertFalse(startsCapitalized(text))
    }

    /// A host that has caught up with the Backspace is believed; without a Backspace the
    /// report is all there is.
    func testCaseAfterBackspace_freshReportWins() {
        XCTAssertEqual(textAfterBackspace(reported: "Done. ", deleting: 1, from: "Done. a"), "Done. ")
        XCTAssertEqual(ActionHandler.englishTextBeforeCaret(reported: "hello ", after: nil), "hello ")
        XCTAssertNil(ActionHandler.englishTextBeforeCaret(reported: nil, after: nil))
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

    func testAllowsEnglishAutocorrection_notForWhatOneSignsInWith() {
        func allows(_ contentType: UITextContentType?) -> Bool {
            ActionHandler.allowsEnglishAutocorrection(
                autocorrectionType: .default, keyboardType: .default, contentType: contentType,
            )
        }
        for contentType in [UITextContentType.username, .password, .newPassword, .oneTimeCode, .emailAddress, .URL] {
            XCTAssertFalse(allows(contentType), contentType.rawValue)
        }
        XCTAssertTrue(allows(nil))
        XCTAssertTrue(allows(.jobTitle))
    }
}
