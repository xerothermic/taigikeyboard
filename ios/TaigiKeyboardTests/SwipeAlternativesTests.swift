import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Pins what happens to the words of a decoded swipe: which are kept as alternatives and for
/// how long (`SwipeAlternatives`), what a Backspace right after the swipe takes back
/// (`SwipedText`), how an English word is written and swapped (`SwipeTypingText`), which word
/// list an input mode swipes from (`SwipeLexiconStore.Kind`), and where the alternatives sit in
/// the English and Taigi candidate strips.
///
/// The bundled-list tests read the lists `make ios-lexicons` generates (`docs/BUILDING.md` § 4).
final class SwipeAlternativesTests: XCTestCase {
    // MARK: - SwipeAlternatives

    func testSwipeAlternatives_init_keepsTheWordAndTheNextBest() {
        let alternatives = SwipeAlternatives(words: ["tai", "tao", "thai"], anchor: "tai")

        XCTAssertEqual(alternatives?.word, "tai")
        XCTAssertEqual(alternatives?.alternatives, ["tao", "thai"])
        XCTAssertEqual(alternatives?.anchor, "tai")
    }

    func testSwipeAlternatives_init_isNilForOneWordOrNone() {
        XCTAssertNil(SwipeAlternatives(words: ["tai"], anchor: "tai"))
        XCTAssertNil(SwipeAlternatives(words: [], anchor: ""))
    }

    func testSwipeAlternatives_init_capsTheAlternatives() {
        let words = ["a1", "a2", "a3", "a4", "a5", "a6", "a7"]

        let alternatives = SwipeAlternatives(words: words, anchor: "a1")

        XCTAssertEqual(alternatives?.alternatives.count, SwipeAlternatives.maxCount)
        XCTAssertEqual(alternatives?.alternatives.first, "a2")
    }

    func testSwipeAlternatives_alternativesAt_onlyWhileTheTextIsTheAnchor() {
        let alternatives = SwipeAlternatives(words: ["tai", "tao"], anchor: "guatai")

        XCTAssertEqual(alternatives?.alternatives(at: "guatai"), ["tao"])
        XCTAssertEqual(alternatives?.alternatives(at: "guatais"), [])
        XCTAssertEqual(alternatives?.alternatives(at: "tai"), [])
    }

    func testSwipeAlternatives_picking_swapsTheWordAndThePick() {
        let alternatives = SwipeAlternatives(words: ["tai", "tao", "thai"], anchor: "tai")

        let picked = alternatives?.picking("thai", anchor: "thai")

        XCTAssertEqual(picked?.word, "thai")
        XCTAssertEqual(picked?.alternatives, ["tao", "tai"])
        XCTAssertEqual(picked?.anchor, "thai")
    }

    func testSwipeAlternatives_picking_isNilForAWordThatWasNotOffered() {
        let alternatives = SwipeAlternatives(words: ["tai", "tao"], anchor: "tai")

        XCTAssertNil(alternatives?.picking("the", anchor: "the"))
        XCTAssertNil(alternatives?.picking("tai", anchor: "tai"))
    }

    // MARK: - SwipeAlternativesStore

    func testSwipeAlternativesStore_offersTheCurrentAlternativesAtTheirAnchor() {
        let store = SwipeAlternativesStore()
        XCTAssertEqual(store.alternatives(at: "tai"), [])

        store.current = SwipeAlternatives(words: ["tai", "tao"], anchor: "tai")
        XCTAssertEqual(store.alternatives(at: "tai"), ["tao"])
        XCTAssertEqual(store.alternatives(at: "ta"), [])

        store.current = nil
        XCTAssertEqual(store.alternatives(at: "tai"), [])
    }

    // MARK: - English strip

    /// `the best` swiped: the strip leads with `best`, not with `breast` as if correcting it,
    /// and keeps the cell count of a swipe's alternatives. Every cell names its word, so a tap
    /// replaces the swiped word (`ActionHandler.pickEnglishSwipeAlternative`).
    func testEnglishSwipeStrip_theSwipedWordLeadsItsAlternatives() {
        let swipe = SwipeAlternatives(words: ["best", "breast", "beat", "beast", "vest"], anchor: "best")
        let alternatives = swipe?.alternatives(at: "best") ?? []

        let strip = EnglishAutocompleteService.swipeStrip(word: "best", alternatives: alternatives)

        XCTAssertEqual(strip.map(\.text), ["best", "breast", "beat", "beast"])
        XCTAssertEqual(strip.count, SwipeAlternatives.maxCount)
        XCTAssertEqual(strip.map { $0.additionalInfo[SwipeAlternatives.infoKey] }, ["best", "breast", "beat", "beast"])
    }

    /// The word kept is never offered twice.
    func testEnglishSwipeStrip_neverRepeatsTheWord() {
        XCTAssertEqual(
            EnglishAutocompleteService.swipeStrip(word: "beat", alternatives: ["best", "beat"]).map(\.text),
            ["beat", "best"],
        )
    }

    // MARK: - SwipedText

    /// `hello ` + swipe → `hello world ` + Backspace → `hello `: the word and its own space.
    func testSwipedText_document_takesBackTheWordAndTheSpacesTheSwipeWrote() {
        let afterASpace = SwipedText.document("world ")
        XCTAssertEqual(afterASpace.documentDeleteCount(textBeforeCaret: "hello world "), 6)
        XCTAssertEqual(
            afterASpace.documentDeleteCount(textBeforeCaret: "hello world\u{00A0}"), 6,
            "a web editor may turn the space at the end into U+00A0",
        )

        // `hello` + swipe → `hello world `: the space the swipe put before the word goes too.
        let afterAWord = SwipedText.document(" world ")
        XCTAssertEqual(afterAWord.documentDeleteCount(textBeforeCaret: "hello world "), 7)

        // `(` + swipe + `)`: no space was written, none is deleted.
        let closed = SwipedText.document("it's")
        XCTAssertEqual(closed.documentDeleteCount(textBeforeCaret: "(it's"), 4)
    }

    /// A caret that moved, or text that changed, leaves Backspace to delete one character.
    func testSwipedText_document_takesNothingBackOnceTheTextMovedOn() {
        let swiped = SwipedText.document("world ")

        XCTAssertNil(swiped.documentDeleteCount(textBeforeCaret: "hello world"))
        XCTAssertNil(swiped.documentDeleteCount(textBeforeCaret: "hello world. "))
        XCTAssertNil(swiped.documentDeleteCount(textBeforeCaret: "hello "))
        XCTAssertNil(swiped.documentDeleteCount(textBeforeCaret: ""))
        XCTAssertNil(swiped.documentDeleteCount(textBeforeCaret: nil))
        XCTAssertNil(swiped.preeditDeleteCount(rawInput: "world "))
    }

    /// Taigi: the swiped letters leave the pre-edit, letters typed before them stay.
    func testSwipedText_preedit_takesBackTheSwipedLettersOnly() {
        XCTAssertEqual(SwipedText.typed(before: "", after: "taigi"), .preedit(rawInput: "taigi", letterCount: 5))
        XCTAssertEqual(SwipedText.typed(before: "", after: "taigi")?.preeditDeleteCount(rawInput: "taigi"), 5)
        XCTAssertEqual(SwipedText.typed(before: "gua", after: "guatai")?.preeditDeleteCount(rawInput: "guatai"), 3)
    }

    func testSwipedText_preedit_takesNothingBackOnceThePreeditMovedOn() {
        let swiped = SwipedText.typed(before: "gua", after: "guatai")

        XCTAssertNil(swiped?.preeditDeleteCount(rawInput: "guatais"))
        XCTAssertNil(swiped?.preeditDeleteCount(rawInput: "guata"))
        XCTAssertNil(swiped?.preeditDeleteCount(rawInput: ""))
        XCTAssertNil(swiped?.documentDeleteCount(textBeforeCaret: "guatai"))
    }

    /// A swipe that typed nothing, or a pre-edit the engine rewrote, is not taken back.
    func testSwipedText_preedit_isNilWhenTheSwipeOnlyAddedNothing() {
        XCTAssertNil(SwipedText.typed(before: "tai", after: "tai"))
        XCTAssertNil(SwipedText.typed(before: "tai", after: ""))
        XCTAssertNil(SwipedText.typed(before: "tai", after: "thaigi"))
    }

    // MARK: - SwipeTypingText

    func testSwipeTypingText_cased_followsTheKeyboardCase() {
        XCTAssertEqual(SwipeTypingText.cased("hello", as: .lowercased), "hello")
        XCTAssertEqual(SwipeTypingText.cased("hello", as: .uppercased), "Hello")
        XCTAssertEqual(SwipeTypingText.cased("hello", as: .capsLocked), "HELLO")
    }

    func testSwipeTypingText_cased_writesAContractionUnderEveryCase() {
        XCTAssertEqual(SwipeTypingText.cased("it's", as: .uppercased), "It's")
        XCTAssertEqual(SwipeTypingText.cased("I'm", as: .lowercased), "I'm")
        XCTAssertEqual(SwipeTypingText.cased("I'm", as: .uppercased), "I'm")
        XCTAssertEqual(SwipeTypingText.cased("don't", as: .capsLocked), "DON'T")
    }

    func testSwipeTypingText_cased_keepsAWordsOwnCapitalsAndMarks() {
        XCTAssertEqual(SwipeTypingText.cased("I", as: .lowercased), "I")
        XCTAssertEqual(SwipeTypingText.cased("don't", as: .uppercased), "Don't")
        XCTAssertEqual(SwipeTypingText.cased("", as: .uppercased), "")
    }

    func testSwipeTypingText_needsLeadingSpace_afterAWordOrAClosingMark() {
        XCTAssertTrue(SwipeTypingText.needsLeadingSpace(textBeforeCaret: "hello"))
        XCTAssertTrue(SwipeTypingText.needsLeadingSpace(textBeforeCaret: "hello."))
        XCTAssertTrue(SwipeTypingText.needsLeadingSpace(textBeforeCaret: "(hello)"))
    }

    func testSwipeTypingText_needsLeadingSpace_notAtTheStartAfterASpaceOrAnOpeningMark() {
        XCTAssertFalse(SwipeTypingText.needsLeadingSpace(textBeforeCaret: nil))
        XCTAssertFalse(SwipeTypingText.needsLeadingSpace(textBeforeCaret: ""))
        XCTAssertFalse(SwipeTypingText.needsLeadingSpace(textBeforeCaret: "hello "))
        XCTAssertFalse(SwipeTypingText.needsLeadingSpace(textBeforeCaret: "hello\n"))
        XCTAssertFalse(SwipeTypingText.needsLeadingSpace(textBeforeCaret: "say ("))
        XCTAssertFalse(SwipeTypingText.needsLeadingSpace(textBeforeCaret: "say \u{201C}"))
        XCTAssertFalse(SwipeTypingText.needsLeadingSpace(textBeforeCaret: "well-"))
        XCTAssertFalse(SwipeTypingText.needsLeadingSpace(textBeforeCaret: "@"))
    }

    /// Hanji and full-width marks are written without spaces; the Han-Lo spacing setting alone
    /// puts one there.
    func testSwipeTypingText_needsLeadingSpace_leavesHanjiToTheSpacingSetting() {
        for before in ["我", "「", "，", "。", "（", "ㄅ", "\u{20895}"] {
            XCTAssertFalse(SwipeTypingText.needsLeadingSpace(textBeforeCaret: before), before)
        }
        XCTAssertTrue(SwipeTypingText.needsLeadingSpace(textBeforeCaret: "tâi"))
    }

    func testSwipeTypingText_needsTrailingSpace_atTheEndOfTheTextALineOrBeforeAWord() {
        XCTAssertTrue(SwipeTypingText.needsTrailingSpace(textAfterCaret: nil))
        XCTAssertTrue(SwipeTypingText.needsTrailingSpace(textAfterCaret: ""))
        XCTAssertTrue(SwipeTypingText.needsTrailingSpace(textAfterCaret: "\nnext line"))
        XCTAssertTrue(SwipeTypingText.needsTrailingSpace(textAfterCaret: "next"))
    }

    /// `hello| world` + a swipe is `hello there world`, not `hello there  world`.
    func testSwipeTypingText_needsTrailingSpace_notBeforeASpaceOrAnAttachingMark() {
        XCTAssertFalse(SwipeTypingText.needsTrailingSpace(textAfterCaret: " world"))
        XCTAssertFalse(SwipeTypingText.needsTrailingSpace(textAfterCaret: ", world"))
        XCTAssertFalse(SwipeTypingText.needsTrailingSpace(textAfterCaret: "."))
        XCTAssertFalse(SwipeTypingText.needsTrailingSpace(textAfterCaret: ")"))
        XCTAssertFalse(SwipeTypingText.needsTrailingSpace(textAfterCaret: "\u{201D} he said"))
        XCTAssertFalse(SwipeTypingText.needsTrailingSpace(textAfterCaret: "，"))
        XCTAssertFalse(SwipeTypingText.needsTrailingSpace(textAfterCaret: "}"))
    }

    /// `hello world ` + a tap on `word`: the word and the keyboard's space after it go, six
    /// deletes, and the space is written again after the pick.
    func testSwipeTypingText_swap_countsTheWordAndItsTrailingSpace() {
        let spaced = SwipeTypingText.swap(of: "world", textBeforeCaret: "hello world ")
        XCTAssertEqual(spaced?.deleteCount, 6)
        XCTAssertEqual(spaced?.hasTrailingSpace, true)

        let bare = SwipeTypingText.swap(of: "it's", textBeforeCaret: "(it's")
        XCTAssertEqual(bare?.deleteCount, 4)
        XCTAssertEqual(bare?.hasTrailingSpace, false)

        XCTAssertEqual(SwipeTypingText.swap(of: "Hello", textBeforeCaret: "Hello ")?.deleteCount, 6)
        XCTAssertEqual(SwipeTypingText.swap(of: "Hello", textBeforeCaret: "Hello\u{00A0}")?.hasTrailingSpace, true)
    }

    /// A stale strip writes nothing: the caret moved, the text changed, or the word is only
    /// the tail of another.
    func testSwipeTypingText_swap_isNilOnceTheTextMovedOn() {
        XCTAssertNil(SwipeTypingText.swap(of: "world", textBeforeCaret: "hello world. "))
        XCTAssertNil(SwipeTypingText.swap(of: "world", textBeforeCaret: "hello world  "))
        XCTAssertNil(SwipeTypingText.swap(of: "world", textBeforeCaret: "hello "))
        XCTAssertNil(SwipeTypingText.swap(of: "cat", textBeforeCaret: "bobcat "))
        XCTAssertNil(SwipeTypingText.swap(of: "world", textBeforeCaret: ""))
        XCTAssertNil(SwipeTypingText.swap(of: "world", textBeforeCaret: nil))
        XCTAssertNil(SwipeTypingText.swap(of: "", textBeforeCaret: "hello "))
    }

    // MARK: - SwipeLexiconStore

    func testSwipeLexiconStoreKind_followsTheInputMode() {
        XCTAssertEqual(SwipeLexiconStore.Kind(inputMode: .tl), .taigiTL)
        XCTAssertEqual(SwipeLexiconStore.Kind(inputMode: .poj), .taigiPOJ)
        XCTAssertEqual(SwipeLexiconStore.Kind(inputMode: .english), .english)
        XCTAssertNil(SwipeLexiconStore.Kind(inputMode: .tps))
    }

    func testSwipeLexiconStore_missingList_isNil() {
        let store = SwipeLexiconStore(bundle: Bundle(for: SwipeAlternativesTests.self))

        XCTAssertNil(store.lexicon(for: .english))
    }

    /// The lists are resources of the app the tests are hosted in: a list that stops being
    /// bundled would silently turn swipes back into the letters of the keys passed.
    func testSwipeLexiconStore_readsEveryBundledList() {
        let store = SwipeLexiconStore()

        for kind in SwipeLexiconStore.Kind.allCases {
            let lexicon = store.lexicon(for: kind)
            XCTAssertNotNil(lexicon, kind.rawValue)
            XCTAssertGreaterThan(lexicon?.count ?? 0, 5000, kind.rawValue)
        }
    }

    /// The English list writes its contractions with the apostrophe and swipes them without
    /// it; the source frequency list holds none, so a list built without them writes `dont`
    /// as some other word and `its` for `it's`.
    func testSwipeLexiconStore_englishListHoldsTheContractions() throws {
        let lexicon = try XCTUnwrap(SwipeLexiconStore().lexicon(for: .english))
        let words = Array(lexicon.wordsByFirstKey.joined())
        let priors = Dictionary(words.map { ($0.text, $0.logPrior) }, uniquingKeysWith: { max($0, $1) })

        for text in ["don't", "it's", "let's", "I'm", "I'll", "I'd", "I've", "you're", "can't", "won't",
                     "isn't", "doesn't", "didn't", "that's", "what's", "they're", "we've", "we're", "we'll"]
        {
            XCTAssertNotNil(priors[text], text)
        }
        XCTAssertNil(priors["i'm"], "I is written as a capital")
        XCTAssertEqual(words.first { $0.text == "don't" }?.keys, SwipeWord(text: "dont", logPrior: 0)?.keys)

        // The word a swipe writes when two share their keys; the other is offered next to it.
        let likelier = [("it's", "its"), ("let's", "lets"), ("I'll", "ill"), ("I'd", "id"), ("can't", "cant"),
                        ("won't", "wont"), ("were", "we're"), ("well", "we'll"), ("hell", "he'll"),
                        ("shell", "she'll")]
        for (written, offered) in likelier {
            let first = try XCTUnwrap(priors[written], written)
            let second = try XCTUnwrap(priors[offered], offered)
            XCTAssertGreaterThan(first, second, "\(written) over \(offered)")
        }
    }

    /// A swipe writes a proper noun with its capital, mid-sentence too (the keyboard in lower
    /// case); words that are also ordinary words stay in lower case.
    func testSwipeLexiconStore_englishListWritesProperNounsWithACapital() throws {
        let lexicon = try XCTUnwrap(SwipeLexiconStore().lexicon(for: .english))
        let texts = Set(lexicon.wordsByFirstKey.joined().map(\.text))

        for text in ["English", "Arizona", "Monday", "January", "America", "London", "John"] {
            XCTAssertTrue(texts.contains(text), text)
            XCTAssertFalse(texts.contains(text.lowercased()), text)
            XCTAssertEqual(SwipeTypingText.cased(text, as: .lowercased), text)
        }
        for text in ["may", "march", "apple", "the"] {
            XCTAssertTrue(texts.contains(text), text)
        }
        XCTAssertEqual(SwipeWord(text: "Arizona", logPrior: 0)?.keys, SwipeWord(text: "arizona", logPrior: 0)?.keys)
    }

    // MARK: - Taigi candidate strip

    private static func cell(_ text: String, info: [String: String] = [:]) -> AutocompleteSuggestion {
        AutocompleteSuggestion(text: text, title: text, subtitle: nil, additionalInfo: info)
    }

    func testInsertingSwipeAlternatives_goesAfterTheTopCandidate() {
        let engine = [Self.cell("台"), Self.cell("代")]

        let strip = TaigiAutocompleteService.inserting(swipeAlternatives: ["tao", "thai"], into: engine)

        XCTAssertEqual(strip.map(\.text), ["台", "tao", "thai", "代"])
        XCTAssertEqual(strip[1].additionalInfo[SwipeAlternatives.infoKey], "tao")
        XCTAssertNil(strip[0].additionalInfo[SwipeAlternatives.infoKey])
    }

    func testInsertingSwipeAlternatives_goesAfterBothCellsOfASplitTopCandidate() {
        let engine = [
            Self.cell("台", info: [CandidateCellScript.infoKey: CandidateCellScript.hanji]),
            Self.cell("tâi", info: [CandidateCellScript.infoKey: CandidateCellScript.roman]),
            Self.cell("代", info: [CandidateCellScript.infoKey: CandidateCellScript.hanji]),
        ]

        let strip = TaigiAutocompleteService.inserting(swipeAlternatives: ["tao"], into: engine)

        XCTAssertEqual(strip.map(\.text), ["台", "tâi", "tao", "代"])
    }

    func testInsertingSwipeAlternatives_withNoEngineCandidate_isTheAlternatives() {
        let strip = TaigiAutocompleteService.inserting(swipeAlternatives: ["tao"], into: [])

        XCTAssertEqual(strip.map(\.text), ["tao"])
    }

    func testInsertingSwipeAlternatives_withNone_leavesTheStripAlone() {
        let engine = [Self.cell("台"), Self.cell("代")]

        let strip = TaigiAutocompleteService.inserting(swipeAlternatives: [], into: engine)

        XCTAssertEqual(strip.map(\.text), ["台", "代"])
    }
}
