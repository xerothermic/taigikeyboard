import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Pins what happens to the words of a decoded swipe (phase 2): which are kept as alternatives and
/// for how long (`SwipeAlternatives`), how an English word is written (`SwipeTypingText`), which
/// word list an input mode swipes from (`SwipeLexiconStore.Kind`), and where the alternatives sit
/// in the Taigi candidate strip (`TaigiAutocompleteService.inserting`).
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

    // MARK: - SwipeTypingText

    func testSwipeTypingText_cased_followsTheKeyboardCase() {
        XCTAssertEqual(SwipeTypingText.cased("hello", as: .lowercased), "hello")
        XCTAssertEqual(SwipeTypingText.cased("hello", as: .uppercased), "Hello")
        XCTAssertEqual(SwipeTypingText.cased("hello", as: .capsLocked), "HELLO")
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
