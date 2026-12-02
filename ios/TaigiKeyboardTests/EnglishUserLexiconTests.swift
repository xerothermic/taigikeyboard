// Pins what the English strip takes from the system's supplementary lexicon.

@testable import TaigiKeyboard
import XCTest

final class EnglishUserLexiconTests: XCTestCase {
    private let lexicon = EnglishUserLexicon(entries: [
        .init(userInput: "omw", documentText: "On my way!"),
        .init(userInput: "patrick", documentText: "Patrick"),
        .init(userInput: "Siân Tân-Ông", documentText: "Siân Tân-Ông"),
        .init(userInput: "patricia", documentText: "Patricia"),
        .init(userInput: "omw", documentText: "Second entry loses"),
        .init(userInput: "", documentText: "ignored"),
    ])

    func testContains_shortcutsNamesAndTheirWords_whateverTheCase() {
        XCTAssertTrue(lexicon.contains("omw"))
        XCTAssertTrue(lexicon.contains("OMW"))
        XCTAssertTrue(lexicon.contains("Patrick"))
        XCTAssertTrue(lexicon.contains("siân"))
        XCTAssertTrue(lexicon.contains("tân-ông"))
        XCTAssertTrue(lexicon.contains("way"), "a word of a replacement is the user's own too")
        XCTAssertFalse(lexicon.contains("teh"))
        XCTAssertFalse(lexicon.contains("ignored"))
        XCTAssertFalse(EnglishUserLexicon.empty.contains("omw"))
    }

    func testExpansion_wholeWordOnly_andNotWhenItReadsAsTyped() {
        XCTAssertEqual(lexicon.expansion(for: "omw"), "On my way!")
        XCTAssertEqual(lexicon.expansion(for: "Omw"), "On my way!")
        XCTAssertEqual(lexicon.expansion(for: "patrick"), "Patrick")
        XCTAssertNil(lexicon.expansion(for: "Patrick"))
        XCTAssertNil(lexicon.expansion(for: "om"))
        XCTAssertNil(lexicon.expansion(for: "teh"))
    }

    func testCompletions_entriesThePrefixBegins_inTheSystemsOrder() {
        XCTAssertEqual(lexicon.completions(for: "pat", limit: 3), ["Patrick", "Patricia"])
        XCTAssertEqual(lexicon.completions(for: "PAT", limit: 1), ["Patrick"])
        XCTAssertEqual(lexicon.completions(for: "om", limit: 3), ["On my way!", "Second entry loses"])
        XCTAssertEqual(lexicon.completions(for: "patrick", limit: 3), [], "a finished entry is an expansion")
        XCTAssertEqual(lexicon.completions(for: "p", limit: 3), [], "one letter would list every contact")
        XCTAssertEqual(lexicon.completions(for: "zz", limit: 3), [])
    }
}
