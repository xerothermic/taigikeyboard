// Pins what the bundled English frequency list offers for a typo: how rare a word is, the words
// a typed beginning leads to, and the words a slip of a finger away.

@testable import TaigiKeyboard
import XCTest

final class EnglishWordFrequenciesTests: XCTestCase {
    /// Counts a factor of ten apart: rarities 0, 0.2, 0.4, 0.6, 0.6, 0.8, 0.8 and 1.
    private let list = EnglishWordFrequencies(countedLines: """
    # a comment
    the\t1000000
    that\t100000
    they\t10000
    ten\t1000
    definitely\t1000
    tech\t100
    keyboard\t100
    keynote\t10
    no count
    zero\t0
    the\t5
    """)

    // MARK: - Reading

    func testInit_skipsCommentsAndLinesThatDoNotParse() {
        XCTAssertFalse(list.isEmpty)
        XCTAssertNil(list.rarity(of: "zero"))
        XCTAssertNil(list.rarity(of: "no count"))
        XCTAssertTrue(EnglishWordFrequencies(countedLines: "# nothing\n").isEmpty)
        XCTAssertTrue(EnglishWordFrequencies.empty.isEmpty)
    }

    func testRarity_runsFromTheMostCommonWordToTheRarest() throws {
        XCTAssertEqual(list.rarity(of: "the"), 0, "a second, lower count of a word is ignored")
        XCTAssertEqual(list.rarity(of: "keynote"), 1)
        XCTAssertEqual(try XCTUnwrap(list.rarity(of: "that")), 0.2, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(list.rarity(of: "ten")), 0.6, accuracy: 1e-9)
        XCTAssertEqual(list.rarity(of: "THE"), 0, "whatever the case")
        XCTAssertNil(list.rarity(of: "taigi"))
    }

    /// A contraction is offered as it is written and found whatever the case; typed without
    /// its apostrophe it is the cheapest slip there is.
    func testContractions_areOfferedAsWrittenForTheWordWithoutItsApostrophe() {
        let contractions = EnglishWordFrequencies(countedLines: "in\t900\nI'm\t500\ndon't\t400\ndone\t300\nim\t1\n")

        XCTAssertEqual(contractions.corrections(for: "im", limit: 1), ["I'm"])
        XCTAssertEqual(contractions.corrections(for: "dont", limit: 2), ["don't", "done"])
        XCTAssertEqual(contractions.completions(of: "do", limit: 2), ["don't", "done"])
        XCTAssertEqual(contractions.completions(of: "i", limit: 2), ["in", "I'm"])
        XCTAssertNotNil(contractions.rarity(of: "I'm"))
        XCTAssertEqual(contractions.rarity(of: "i'm"), contractions.rarity(of: "I'M"))
    }

    /// `its`, `lets` and `id` are words of their own and spell it's, let's and I'd without the
    /// apostrophe: the contractions are found for them as the list writes them.
    func testContractionsOf_theWordSpelledWithoutTheApostrophe() {
        let list = EnglishWordFrequencies(countedLines: "it's\t2400\nits\t500\nI'd\t190\nid\t110\nlet's\t150\nlets\t15\nshe'd\t15\n")

        XCTAssertEqual(list.contractions(of: "its"), ["it's"])
        XCTAssertEqual(list.contractions(of: "lets"), ["let's"])
        XCTAssertEqual(list.contractions(of: "id"), ["I'd"])
        XCTAssertEqual(list.contractions(of: "Its"), ["it's"], "whatever the case typed")
        XCTAssertEqual(list.contractions(of: "it's"), [], "typed with its apostrophe already")
        XCTAssertEqual(list.contractions(of: "it"), [])
        XCTAssertEqual(list.contractions(of: "shed"), ["she'd"])
    }

    // MARK: - Capitalized spelling

    /// A word the list writes with a capital is that spelling when typed in lower case, and is
    /// offered with it; a word typed with a capital of its own keeps the user's case.
    func testCapitalizedSpelling_theListsCapitalForAWordTypedInLowerCase() {
        let names = EnglishWordFrequencies(countedLines: "Monday\t900\nmay\t800\nI'm\t700\nPC\t600\nmonth\t500\n")

        XCTAssertEqual(names.capitalizedSpelling(of: "monday"), "Monday")
        XCTAssertEqual(names.capitalizedSpelling(of: "i'm"), "I'm")
        XCTAssertEqual(names.capitalizedSpelling(of: "pc"), "PC")
        XCTAssertNil(names.capitalizedSpelling(of: "may"), "written in lower case")
        XCTAssertNil(names.capitalizedSpelling(of: "Monday"), "already capitalised")
        XCTAssertNil(names.capitalizedSpelling(of: "MONDAY"), "the user's own capitals")
        XCTAssertNil(names.capitalizedSpelling(of: "tuesday"), "not in the list")
        XCTAssertEqual(names.completions(of: "mon", limit: 2), ["Monday", "month"])
        XCTAssertEqual(names.corrections(for: "mondya", limit: 1), ["Monday"])
        XCTAssertEqual(names.rarity(of: "monday"), 0)
    }

    // MARK: - Completions

    func testCompletions_theWordsThePrefixBeginsMostCommonFirst() {
        XCTAssertEqual(list.completions(of: "th", limit: 2), ["the", "that"])
        XCTAssertEqual(list.completions(of: "the", limit: 3), ["they"], "not the word itself")
        XCTAssertEqual(list.completions(of: "KEY", limit: 3), ["keyboard", "keynote"])
        XCTAssertEqual(list.completions(of: "", limit: 3), [])
        XCTAssertEqual(list.completions(of: "x", limit: 3), [])
    }

    // MARK: - Corrections

    func testCorrections_theWordsASlipAwayLikeliestFirst() {
        XCTAssertEqual(list.corrections(for: "teh", limit: 8), ["the", "ten", "tech"])
        XCTAssertEqual(list.corrections(for: "teh", limit: 1), ["the"])
        XCTAssertEqual(list.corrections(for: "definately", limit: 8), ["definitely"])
    }

    func testCorrections_neverTheTypedWordNorAnythingFarOff() {
        XCTAssertEqual(list.corrections(for: "the", limit: 8), ["they"])
        XCTAssertEqual(list.corrections(for: "taigi", limit: 8), [])
        XCTAssertEqual(list.corrections(for: "t", limit: 8), [], "one letter is a slip of anything")
        XCTAssertEqual(EnglishWordFrequencies.empty.corrections(for: "teh", limit: 8), [])
    }

    // MARK: - Continuations

    /// `keybp` begins no word, but `keybo` does and `p` is next to `o`.
    func testContinuations_theWordsAMistypedBeginningMeant() {
        XCTAssertEqual(list.continuations(ofMistyped: "keybp", limit: 8), ["keyboard"])
        XCTAssertEqual(list.continuations(ofMistyped: "teh", limit: 8), ["they"])
    }

    func testContinuations_notTheWordsTheBeginningSpellsNorOfTwoLetters() {
        XCTAssertEqual(list.continuations(ofMistyped: "keyb", limit: 8), ["keynote"], "keyboard is a completion")
        XCTAssertEqual(list.continuations(ofMistyped: "ke", limit: 8), [])
        XCTAssertEqual(list.continuations(ofMistyped: "definately", limit: 8), [])
    }

    // MARK: - Bundled list

    /// The list is a resource of the app the tests are hosted in, shared with swipe typing.
    func testBundledList_offersTheLikelyWordForACommonTypo() {
        let bundled = EnglishWordFrequencies.read(from: .main)

        XCTAssertFalse(bundled.isEmpty)
        XCTAssertEqual(bundled.rarity(of: "the"), 0)
        XCTAssertEqual(bundled.corrections(for: "definately", limit: 3), ["definitely"])
        XCTAssertEqual(bundled.corrections(for: "teh", limit: 1), ["the"])
        XCTAssertEqual(bundled.continuations(ofMistyped: "keybp", limit: 1), ["keyboard"])
        XCTAssertEqual(bundled.completions(of: "th", limit: 1), ["the"])
        XCTAssertEqual(bundled.corrections(for: "dont", limit: 1), ["don't"])
        XCTAssertEqual(bundled.corrections(for: "im", limit: 1), ["I'm"])
        XCTAssertEqual(bundled.corrections(for: "youre", limit: 1), ["you're"])
        XCTAssertEqual(bundled.contractions(of: "its"), ["it's"])
        XCTAssertEqual(bundled.contractions(of: "lets"), ["let's"])
        XCTAssertEqual(bundled.contractions(of: "id"), ["I'd"])
        XCTAssertEqual(bundled.contractions(of: "well"), ["we'll"])
    }

    /// The source list is all lower case: the build script writes the words that always take a
    /// capital with it, and leaves the ones that are also ordinary words.
    func testBundledList_writesProperNounsWithACapital() {
        let bundled = EnglishWordFrequencies.read(from: .main)

        for word in ["English", "Arizona", "Monday", "January", "America", "London", "John", "I'm"] {
            XCTAssertEqual(bundled.capitalizedSpelling(of: word.lowercased()), word)
        }
        for word in ["may", "march", "august", "china", "polish", "apple", "the", "mark"] {
            XCTAssertNil(bundled.capitalizedSpelling(of: word), word)
        }
    }
}
