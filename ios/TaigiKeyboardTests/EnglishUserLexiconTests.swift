// Pins what the English strip takes from the system's supplementary lexicon.

@testable import TaigiKeyboard
import XCTest

final class EnglishUserLexiconTests: XCTestCase {
    private let lexicon = EnglishUserLexicon(entries: [
        .init(userInput: "omw", documentText: "On my way!"),
        .init(userInput: "gregory", documentText: "Gregory"),
        .init(userInput: "Bîng Lîm-Ông", documentText: "Bîng Lîm-Ông"),
        .init(userInput: "jose", documentText: "José"),
        .init(userInput: "omw", documentText: "Second entry loses"),
        .init(userInput: "", documentText: "ignored"),
    ])

    /// Names read as they are typed, but for capitals and accents; a shortcut does not.
    func testNames_areTheEntriesThatReadAsTyped() {
        XCTAssertEqual(lexicon.names, ["Gregory", "Bîng Lîm-Ông", "José"])
        XCTAssertEqual(EnglishUserLexicon.empty.names, [])
    }

    func testReplacement_ofAWholeShortcutWhateverItsCase() {
        XCTAssertEqual(lexicon.replacement(for: "omw"), "On my way!")
        XCTAssertEqual(lexicon.replacement(for: "OMW"), "On my way!")
        for other in ["om", "omws", "gregory", "Gregory", "teh", ""] {
            XCTAssertNil(lexicon.replacement(for: other), other)
        }
    }

    func testSpelling_ofEveryWordOfTheEntries() {
        XCTAssertEqual(lexicon.spelling(of: "gregory"), "Gregory")
        XCTAssertEqual(lexicon.spelling(of: "bîng"), "Bîng")
        XCTAssertEqual(lexicon.spelling(of: "LÎM-ÔNG"), "Lîm-Ông")
        XCTAssertEqual(lexicon.spelling(of: "way"), "way", "a word of a replacement is the user's own too")
        XCTAssertNil(lexicon.spelling(of: "omw"), "the shortcut itself is no word")
        XCTAssertNil(lexicon.spelling(of: "ignored"))
    }
}
