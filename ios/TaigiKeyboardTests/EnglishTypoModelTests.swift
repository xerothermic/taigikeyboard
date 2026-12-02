// Pins the keyboard-aware ranking of English spelling guesses and the layout of the English strip.

@testable import TaigiKeyboard
import XCTest

final class EnglishTypoModelTests: XCTestCase {
    private func cost(_ typed: String, _ candidate: String) -> Double {
        EnglishTypoModel.cost(typed: typed, candidate: candidate)
    }

    private func strip(
        _ typed: String,
        finished: Bool = false,
        expansion: String? = nil,
        names: [String] = [],
        completions: [String] = [],
        guesses: [String] = [],
    ) -> [String] {
        EnglishTypoModel.suggestions(
            typed: typed,
            isWordFinished: finished,
            expansion: expansion,
            names: names,
            completions: completions,
            guesses: guesses,
        )
    }

    // MARK: - Keys

    func testNeighbouringKeys_sideBySideAndDiagonal() {
        XCTAssertTrue(EnglishTypoModel.areNeighbouringKeys("e", "r"))
        XCTAssertTrue(EnglishTypoModel.areNeighbouringKeys("r", "e"))
        XCTAssertTrue(EnglishTypoModel.areNeighbouringKeys("a", "q"))
        XCTAssertTrue(EnglishTypoModel.areNeighbouringKeys("s", "z"))
        XCTAssertTrue(EnglishTypoModel.areNeighbouringKeys("h", "n"))
        XCTAssertFalse(EnglishTypoModel.areNeighbouringKeys("e", "t"))
        XCTAssertFalse(EnglishTypoModel.areNeighbouringKeys("q", "z"))
        XCTAssertTrue(EnglishTypoModel.areNeighbouringKeys("p", "l"))
        XCTAssertFalse(EnglishTypoModel.areNeighbouringKeys("p", "k"))
        XCTAssertFalse(EnglishTypoModel.areNeighbouringKeys("e", "e"))
        XCTAssertFalse(EnglishTypoModel.areNeighbouringKeys("e", "'"))
    }

    // MARK: - Cost

    func testCost_oneSlipOfAFingerIsHalfAnEdit() {
        XCTAssertEqual(cost("the", "the"), 0)
        XCTAssertEqual(cost("The", "the"), 0)
        XCTAssertEqual(cost("teh", "the"), 0.5, "swapped pair")
        XCTAssertEqual(cost("thr", "the"), 0.5, "neighbouring key")
        XCTAssertEqual(cost("thhe", "the"), 0.5, "letter typed twice")
        XCTAssertEqual(cost("hapy", "happy"), 0.5, "one of a double letter missing")
    }

    func testCost_otherEditsCostAWholeOne() {
        XCTAssertEqual(cost("thp", "the"), 1, "p is nowhere near e")
        XCTAssertEqual(cost("te", "the"), 1, "a missing letter")
        XCTAssertEqual(cost("thxe", "the"), 1, "an extra letter")
        XCTAssertEqual(cost("", "ab"), 2)
        XCTAssertEqual(cost("ab", ""), 2)
    }

    func testCost_apostropheAndSpaceAreCheapToMiss() {
        XCTAssertEqual(cost("dont", "don't"), 0.1, accuracy: 1e-9)
        XCTAssertEqual(cost("dont", "don\u{2019}t"), 0.1, accuracy: 1e-9)
        XCTAssertEqual(cost("don't", "don\u{2019}t"), 0)
        XCTAssertEqual(cost("alot", "a lot"), 0.6, accuracy: 1e-9)
    }

    // MARK: - Ranking

    func testRank_fingerSlipsBeatTheCheckersOrder() {
        let ranked = EnglishTypoModel.rank(["tech", "tea", "the", "ten"], typed: "teh")

        XCTAssertEqual(ranked.map(\.word), ["the", "ten", "tech", "tea"])
        XCTAssertEqual(ranked.map(\.cost), [0.5, 0.5, 1, 1])
    }

    func testRank_equalCostsKeepTheCheckersOrder() {
        XCTAssertEqual(EnglishTypoModel.rank(["tip", "typ"], typed: "tup").map(\.word), ["tip", "typ"])
        XCTAssertEqual(EnglishTypoModel.rank(["typ", "tip"], typed: "tup").map(\.word), ["typ", "tip"])
    }

    // MARK: - Auto-correction

    private func autocorrection(_ typed: String, _ guesses: [String]) -> String? {
        EnglishTypoModel.autocorrection(typed: typed, guesses: guesses)
    }

    func testAutocorrection_anObviousSlipIsCorrected() {
        XCTAssertEqual(autocorrection("teh", ["tech", "the", "tea"]), "the")
        XCTAssertEqual(autocorrection("dont", ["don't", "done", "font"]), "don't")
        XCTAssertEqual(autocorrection("recieve", ["relieve", "receive"]), "receive")
        XCTAssertEqual(autocorrection("i", []), "I")
    }

    func testAutocorrection_takesTheTypedCase() {
        XCTAssertEqual(autocorrection("Teh", ["the"]), "The")
        XCTAssertEqual(autocorrection("TEH", ["the"]), "THE")
        XCTAssertEqual(autocorrection("im", ["I'm", "in"]), "I'm")
    }

    /// Two guesses one slip away: only the checker's own first choice is applied.
    func testAutocorrection_aTieGoesToTheCheckersFirstChoiceOrToNoOne() {
        XCTAssertEqual(autocorrection("teh", ["the", "ten"]), "the")
        XCTAssertNil(autocorrection("teh", ["tech", "ten", "the"]), "ten and the tie, tech leads the checker")
        XCTAssertEqual(autocorrection("tup", ["tip", "typ", "top"]), "tip")
        XCTAssertNil(autocorrection("tup", ["top", "typ", "tip"]))
    }

    func testAutocorrection_anythingLessObviousIsLeftAsTyped() {
        XCTAssertNil(autocorrection("hello", []), "spelled right: no guesses")
        XCTAssertNil(autocorrection("thp", ["the", "top"]), "a whole edit away")
        XCTAssertNil(autocorrection("alot", ["a lot", "allot"]), "splitting a word is offered, not applied")
        XCTAssertNil(autocorrection("hel", ["hell", "hello"]), "a guess that continues the word is a completion")
        XCTAssertNil(autocorrection("I", []))
        XCTAssertNil(autocorrection("The", ["the"]), "nothing to change")
    }

    // MARK: - Correctable words

    func testIsCorrectable_plainWords() {
        XCTAssertTrue(EnglishTypoModel.isCorrectable("teh"))
        XCTAssertTrue(EnglishTypoModel.isCorrectable("Teh"))
        XCTAssertTrue(EnglishTypoModel.isCorrectable("TEH"))
        XCTAssertTrue(EnglishTypoModel.isCorrectable("dont"))
        XCTAssertTrue(EnglishTypoModel.isCorrectable("don't"))
    }

    func testIsCorrectable_theUsersOwnSpellingsAreLeftAlone() {
        XCTAssertFalse(EnglishTypoModel.isCorrectable("a"), "one letter")
        XCTAssertFalse(EnglishTypoModel.isCorrectable("iPhone"), "inner capital")
        XCTAssertFalse(EnglishTypoModel.isCorrectable("camelCase"))
        XCTAssertFalse(EnglishTypoModel.isCorrectable("h2o"), "digit")
        XCTAssertFalse(EnglishTypoModel.isCorrectable("well-knwon"), "hyphen")
        XCTAssertFalse(EnglishTypoModel.isCorrectable("tâi"), "romanized Taigi")
        XCTAssertFalse(EnglishTypoModel.isCorrectable("gí"))
        XCTAssertFalse(EnglishTypoModel.isCorrectable(""))
    }

    // MARK: - Strip

    func testSuggestions_whileTyping_completionsLead() {
        XCTAssertEqual(
            strip("hel", completions: ["hello", "help", "held", "helmet"], guesses: ["he'll", "hell", "help"]),
            ["hello", "help", "held"],
        )
    }

    /// A guess that only continues the typed word is a completion, not a correction: `hell` for
    /// `hel` does not jump the queue however cheap it is.
    func testSuggestions_whileTyping_aOneSlipCorrectionGoesFirst() {
        XCTAssertEqual(
            strip("teh", completions: ["tehran"], guesses: ["tech", "the", "ten"]),
            ["the", "tehran", "ten"],
        )
        XCTAssertEqual(strip("hel", completions: ["hello"], guesses: ["hell", "gel"]), ["gel", "hello", "hell"])
    }

    func testSuggestions_whileTyping_noCompletions_guessesByCost() {
        XCTAssertEqual(
            strip("recieve", guesses: ["relieve", "receive", "reprieve", "recite"]),
            ["receive", "relieve", "reprieve"],
        )
    }

    func testSuggestions_afterTheWord_correctionsOnly() {
        XCTAssertEqual(
            strip("teh", finished: true, completions: ["tehran"], guesses: ["tech", "the", "tehran"]),
            ["the", "tech"],
        )
        XCTAssertEqual(strip("hello", finished: true, completions: ["hellos"]), [])
    }

    func testSuggestions_takeTheTypedCase() {
        XCTAssertEqual(strip("Teh", guesses: ["the"]), ["The"])
        XCTAssertEqual(strip("TEH", guesses: ["the"]), ["THE"])
        XCTAssertEqual(strip("Hel", completions: ["hello", "Helen"]), ["Hello", "Helen"])
    }

    func testSuggestions_theUsersOwnEntriesComeAsStored() {
        XCTAssertEqual(
            strip("omw", expansion: "On my way!", completions: ["omwards"]),
            ["On my way!", "omwards"],
        )
        XCTAssertEqual(
            strip("PA", names: ["Patrick"], completions: ["pat", "pal"]),
            ["Patrick", "PAT", "PAL"],
        )
    }

    func testSuggestions_neverRepeatAWordOrTheTypedOne() {
        XCTAssertEqual(strip("the", completions: ["the", "then", "then", "they"]), ["then", "they"])
        XCTAssertEqual(strip("i"), ["I"])
        XCTAssertEqual(strip("i", finished: true), ["I"])
        XCTAssertEqual(strip("I"), [])
    }
}
