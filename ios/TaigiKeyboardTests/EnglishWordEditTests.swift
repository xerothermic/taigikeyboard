// Pins the English word before the caret and the edit a suggestion pick makes on it.

@testable import TaigiKeyboard
import XCTest

final class EnglishWordEditTests: XCTestCase {
    private typealias Replacement = EnglishWordEdit.Replacement

    private func fragment(_ text: String) -> EnglishWordEdit.Fragment {
        EnglishWordEdit.fragment(before: text)
    }

    private func replacement(
        _ pick: String,
        madeFor word: String? = nil,
        before: String?,
        after: String? = nil,
    ) -> Replacement? {
        EnglishWordEdit.replacement(pick: pick, expectedWord: word, textBeforeCaret: before, textAfterCaret: after)
    }

    /// What the document reads once the edit is applied, caret marked `|`; unchanged when the
    /// pick is declined.
    private func applied(_ pick: String, madeFor word: String? = nil, before: String, after: String = "") -> String {
        guard let edit = replacement(pick, madeFor: word, before: before, after: after) else {
            return before + "|" + after
        }
        return String(before.dropLast(edit.deleteCount)) + edit.insertText + (edit.appendsSpace ? " " : "") + "|" + after
    }

    // MARK: - Fragment

    func testFragment_wordAtEnd() {
        XCTAssertEqual(fragment("say hel"), .init(word: "hel", tail: ""))
        XCTAssertEqual(fragment("end. Wor"), .init(word: "Wor", tail: ""))
        XCTAssertEqual(fragment("line\nwor"), .init(word: "wor", tail: ""))
        XCTAssertEqual(fragment(""), .init(word: "", tail: ""))
    }

    func testFragment_whitespaceAfterWordIsKeptApart() {
        XCTAssertEqual(fragment("say teh "), .init(word: "teh", tail: " "))
        XCTAssertEqual(fragment("teh\n"), .init(word: "teh", tail: "\n"))
        XCTAssertEqual(fragment("   "), .init(word: "", tail: "   "))
        XCTAssertTrue(fragment("teh ").isWordFinished)
        XCTAssertFalse(fragment("teh").isWordFinished)
    }

    func testFragment_sentencePunctuationAfterWordIsPartOfTheTail() {
        XCTAssertEqual(fragment("hi,"), .init(word: "hi", tail: ","))
        XCTAssertEqual(fragment("say teh, "), .init(word: "teh", tail: ", "))
        XCTAssertEqual(fragment("teh. "), .init(word: "teh", tail: ". "))
        XCTAssertEqual(fragment("hi,the"), .init(word: "the", tail: ""))
    }

    func testFragment_apostropheAndHyphenJoinButDoNotStartAWord() {
        XCTAssertEqual(fragment("I don't").word, "don't")
        XCTAssertEqual(fragment("I don\u{2019}t").word, "don\u{2019}t")
        XCTAssertEqual(fragment("a well-known").word, "well-known")
        XCTAssertEqual(fragment("say 'teh").word, "teh")
        XCTAssertEqual(fragment("a -teh").word, "teh")
    }

    func testFragment_marksAndEmojiAreNotPartOfTheWord() {
        XCTAssertEqual(fragment("(teh").word, "teh")
        XCTAssertEqual(fragment("\"teh").word, "teh")
        XCTAssertEqual(fragment("😀teh").word, "teh")
        XCTAssertEqual(fragment("👨‍👩‍👧teh").word, "teh")
        XCTAssertEqual(fragment("1️⃣teh").word, "teh")
        XCTAssertEqual(fragment("teh)").word, "")
        XCTAssertEqual(fragment("teh😀").word, "")
    }

    /// An English word may follow Hanji without a space; the Hanji is no part of it.
    func testFragment_hanjiIsNotPartOfTheWord() {
        XCTAssertEqual(fragment("我hel").word, "hel")
        XCTAssertEqual(fragment("台語ok").word, "ok")
        XCTAssertEqual(fragment("\u{20895}teh").word, "teh")
        XCTAssertEqual(fragment("我").word, "")
        XCTAssertEqual(fragment("tâi").word, "tâi")
        XCTAssertEqual(applied("hello", madeFor: "hel", before: "我hel"), "我hello |")
    }

    // MARK: - Replacement

    func testReplacement_wordAtEndOfText_isReplacedAndSpaced() {
        XCTAssertEqual(
            replacement("the", before: "say teh"),
            Replacement(deleteCount: 3, insertText: "the", appendsSpace: true),
        )
        XCTAssertEqual(applied("the", before: "say teh"), "say the |")
        XCTAssertEqual(applied("Windows", before: "Win"), "Windows |")
    }

    /// The reported bug: a pick made after Space was inserted as a second word.
    func testReplacement_afterSpace_replacesTheWordBeforeTheSpace() {
        XCTAssertEqual(
            replacement("the", before: "say teh "),
            Replacement(deleteCount: 4, insertText: "the ", appendsSpace: false),
        )
        XCTAssertEqual(applied("the", before: "say teh "), "say the |")
        XCTAssertEqual(applied("the", before: "teh  "), "the  |")
        XCTAssertEqual(applied("the", before: "teh\n"), "the\n|")
    }

    func testReplacement_afterPunctuationAndSpace_replacesTheWordBeforeThem() {
        XCTAssertEqual(
            replacement("the", before: "say teh, "),
            Replacement(deleteCount: 5, insertText: "the, ", appendsSpace: false),
        )
        XCTAssertEqual(applied("the", before: "teh."), "the.|")
        XCTAssertEqual(applied("the", before: "teh?! "), "the?! |")
    }

    // MARK: - Replacement: the word the suggestion was made for

    func testReplacement_sameWordStillAtTheCaret_isReplaced() {
        XCTAssertEqual(applied("the", madeFor: "teh", before: "say teh"), "say the |")
        XCTAssertEqual(applied("the", madeFor: "teh", before: "say teh "), "say the |")
        XCTAssertEqual(applied("the", madeFor: "teh", before: "say teh, "), "say the, |")
    }

    /// The strip is stale: the user typed on or moved the caret. Nothing is written.
    func testReplacement_anotherWordAtTheCaret_isDeclined() {
        XCTAssertNil(replacement("the", madeFor: "teh", before: "say teh w"))
        XCTAssertNil(replacement("the", madeFor: "teh", before: "say teh wor "))
        XCTAssertNil(replacement("the", madeFor: "teh", before: "say tehr"))
        XCTAssertNil(replacement("the", madeFor: "teh", before: "say te"))
        XCTAssertNil(replacement("the", madeFor: "teh", before: "say teh ("))
        XCTAssertNil(replacement("the", madeFor: "teh", before: ""))
        XCTAssertNil(replacement("the", madeFor: "teh", before: nil))
        XCTAssertNil(replacement("the", madeFor: "teh", before: "say Teh"), "another spelling is another word")
        XCTAssertEqual(applied("the", madeFor: "teh", before: "say teh w"), "say teh w|")
    }

    /// Caret inside the word the suggestion was made for, whichever part it was read from.
    func testReplacement_caretInsideTheExpectedWord_isAccepted() {
        XCTAssertNotNil(replacement("Windows", madeFor: "Wi", before: "Wi", after: "n"))
        XCTAssertNotNil(replacement("Windows", madeFor: "Win", before: "Wi", after: "n."))
        XCTAssertNil(replacement("Windows", madeFor: "Win", before: "", after: "Win"))
        XCTAssertNil(replacement("Windows", madeFor: "Win", before: "Wi ", after: "n"))
    }

    func testReplacement_beforePunctuationOrMoreText_addsNoSpace() {
        XCTAssertEqual(applied("the", before: "teh", after: "."), "the|.")
        XCTAssertEqual(applied("the", before: "teh", after: ", so"), "the|, so")
        XCTAssertEqual(applied("the", before: "teh", after: " world"), "the| world")
        XCTAssertEqual(applied("the", before: "teh ", after: "world"), "the |world")
        XCTAssertEqual(applied("the", before: "teh", after: "\nnext"), "the |\nnext")
    }

    func testReplacement_caretInsideWord_replacesThePartBeforeTheCaretUnspaced() {
        XCTAssertEqual(
            replacement("Windows", before: "Wi", after: "n"),
            Replacement(deleteCount: 2, insertText: "Windows", appendsSpace: false),
        )
    }

    func testReplacement_neverDeletesAMarkOrAnEmoji() {
        XCTAssertEqual(applied("the", before: "(teh"), "(the |")
        XCTAssertEqual(applied("the", before: "😀teh"), "😀the |")
        XCTAssertEqual(applied("the", before: "👨‍👩‍👧 teh"), "👨‍👩‍👧 the |")
        XCTAssertEqual(applied("the", before: "🇹🇼teh "), "🇹🇼the |")
        XCTAssertEqual(replacement("the", before: "teh😀")?.deleteCount, 0)
        XCTAssertEqual(replacement("the", before: "teh) ")?.deleteCount, 0)
    }

    func testReplacement_noWord_insertsThePick() {
        XCTAssertEqual(
            replacement("the", before: nil),
            Replacement(deleteCount: 0, insertText: "the", appendsSpace: true),
        )
        XCTAssertEqual(applied("the", before: "(hi) "), "(hi) the |")
    }

    /// The count is in `Character`s, as `deleteBackward()` deletes: an accented
    /// letter written with a combining mark is one.
    func testReplacement_countsCharactersNotCodeUnits() {
        XCTAssertEqual(replacement("café", before: "cafe\u{301}")?.deleteCount, 4)
        XCTAssertEqual(replacement("don't", before: "don\u{2019}t")?.deleteCount, 5)
    }

    // MARK: - Words written unasked

    func testWordFinishedBySpace_isTheWordTheCaretEnds() {
        for text in ["teh", "say teh", "(teh", "\u{201C}teh", "我teh", "say, teh"] {
            XCTAssertEqual(EnglishWordEdit.wordFinishedBySpace(textBeforeCaret: text), "teh", text)
        }
    }

    func testWordFinishedBySpace_noneAfterASpaceAMarkOrAnEmoji() {
        for text in ["", "say teh ", "teh,", "teh😀", "("] {
            XCTAssertNil(EnglishWordEdit.wordFinishedBySpace(textBeforeCaret: text), text)
        }
    }

    /// The letters of an address, a path, a tag or a formula mean themselves.
    func testWordFinishedBySpace_noneInAnAddressAPathOrATag() {
        for text in ["example.tomor", "me@tomor", "#tomor", "/tmp/tomor", "a_tomor", "x=tomor", "~tomor"] {
            XCTAssertNil(EnglishWordEdit.wordFinishedBySpace(textBeforeCaret: text), text)
        }
    }

    func testEndsWord_aSpaceAMarkOrAnEmojiDoes() {
        for text in [" ", "\n", ",", ".", "!", "?", ":", ";", ")", "\"", "\u{201D}", "…", "。", "😀"] {
            XCTAssertTrue(EnglishWordEdit.endsWord(text), text)
        }
    }

    func testEndsWord_notWhatTheWordMayGoOnWith_norAnOpeningMark() {
        for text in ["", "a", "é", "1", "'", "\u{2019}", "-", "@", "/", "_", "#", "(", "[", "\u{201C}"] {
            XCTAssertFalse(EnglishWordEdit.endsWord(text), text)
        }
    }

    /// Only what differs is written anew: the letters in front stay in the document.
    func testEdit_leavesWhatTheTwoWordsBeginWith() {
        XCTAssertEqual(
            EnglishWordEdit.edit(from: "tomor", to: "tomorrow"),
            Replacement(deleteCount: 0, insertText: "row", appendsSpace: false),
        )
        XCTAssertEqual(
            EnglishWordEdit.edit(from: "teh", to: "the"),
            Replacement(deleteCount: 2, insertText: "he", appendsSpace: false),
        )
        XCTAssertEqual(
            EnglishWordEdit.edit(from: "omw", to: "On my way!"),
            Replacement(deleteCount: 3, insertText: "On my way!", appendsSpace: false),
        )
        XCTAssertEqual(
            EnglishWordEdit.edit(from: "the", to: "the"),
            Replacement(deleteCount: 0, insertText: "", appendsSpace: false),
        )
    }

    func testSubstitution_isCompletionWhenTheTypedLettersStand() {
        XCTAssertTrue(EnglishWordEdit.Substitution(typed: "tomor", written: "tomorrow").isCompletion)
        XCTAssertTrue(EnglishWordEdit.Substitution(typed: "engl", written: "English").isCompletion)
        XCTAssertFalse(EnglishWordEdit.Substitution(typed: "teh", written: "the").isCompletion)
        XCTAssertFalse(EnglishWordEdit.Substitution(typed: "i", written: "I").isCompletion)
        XCTAssertFalse(EnglishWordEdit.Substitution(typed: "omw", written: "On my way!").isCompletion)
    }

    func testRevert_bringsBackTheTypedLetters() {
        let correction = EnglishWordEdit.Substitution(typed: "teh", written: "the", ending: ",")
        XCTAssertEqual(
            EnglishWordEdit.revert(correction, textBeforeCaret: "say the,", keepsEnding: true),
            Replacement(deleteCount: 3, insertText: "eh,", appendsSpace: false),
        )
        let completion = EnglishWordEdit.Substitution(typed: "tomor", written: "tomorrow", ending: " ")
        for text in ["see you tomorrow ", "see you tomorrow\u{00A0}"] {
            XCTAssertEqual(
                EnglishWordEdit.revert(completion, textBeforeCaret: text, keepsEnding: false),
                Replacement(deleteCount: 4, insertText: "", appendsSpace: false),
                "a web editor may turn the space at the end into U+00A0",
            )
        }
    }

    /// The text is no longer what the keyboard wrote: Backspace deletes as always.
    func testRevert_declinedWhenTheWordIsNotBeforeTheCaret() {
        let correction = EnglishWordEdit.Substitution(typed: "teh", written: "the")
        for text in [nil, "", "say the", "say the. ", "the b"] {
            XCTAssertNil(EnglishWordEdit.revert(correction, textBeforeCaret: text, keepsEnding: true), text ?? "nil")
        }
    }

    // MARK: - Case

    func testMatchingCase_followsTheTypedWord() {
        XCTAssertEqual(EnglishWordEdit.matchingCase("the", typed: "teh"), "the")
        XCTAssertEqual(EnglishWordEdit.matchingCase("the", typed: "Teh"), "The")
        XCTAssertEqual(EnglishWordEdit.matchingCase("the", typed: "TEH"), "THE")
        XCTAssertEqual(EnglishWordEdit.matchingCase("don't", typed: "Dont"), "Don't")
    }

    func testMatchingCase_keepsTheSuggestionsOwnCapitals() {
        XCTAssertEqual(EnglishWordEdit.matchingCase("I", typed: "i"), "I")
        XCTAssertEqual(EnglishWordEdit.matchingCase("Monday", typed: "monday"), "Monday")
        XCTAssertEqual(EnglishWordEdit.matchingCase("a", typed: "A"), "A")
        XCTAssertEqual(EnglishWordEdit.matchingCase("iPhone", typed: "Ipho"), "iPhone", "nor does it get one more")
    }
}
