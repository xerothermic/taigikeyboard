// Pins the cells of the English strip (`EnglishStrip`).

import KeyboardKit
@testable import TaigiKeyboard
import XCTest

final class EnglishStripTests: XCTestCase {
    private func cells(
        _ typed: String,
        pending: String? = nil,
        readings: [(String, Double)],
    ) -> [EnglishStrip.Cell] {
        EnglishStrip.cells(
            for: typed,
            pending: pending,
            readings: readings.map { RustEngineBridge.TouchReading(word: $0.0, probability: $0.1) },
        )
    }

    /// The letters as typed, the word that Space writes, and the next best one.
    func testCells_withAWordToWrite() {
        XCTAssertEqual(
            cells("tomor", pending: "tomorrow", readings: [("tomorrow", 0.9), ("tomor", 0.03), ("tumor", 0.02), ("tomboy", 0.01)]),
            [
                .init(text: "tomor", role: .typed),
                .init(text: "tomorrow", role: .chosen),
                .init(text: "tumor", role: nil),
            ],
        )
    }

    /// Space leaves the letters: no cell stands for them, and none is highlighted.
    func testCells_withoutOne_areTheOtherWords() {
        XCTAssertEqual(
            cells("hel", readings: [("help", 0.5), ("hel", 0.2), ("hello", 0.1), ("held", 0.1), ("hell", 0.1)]),
            [.init(text: "help", role: nil), .init(text: "hello", role: nil), .init(text: "held", role: nil)],
        )
        XCTAssertEqual(cells("best", readings: [("best", 1)]), [])
    }

    func testCells_leaveOutWhatIsNoHelp() {
        XCTAssertEqual(cells("teh", pending: "the", readings: [("the", 0.99), ("tech", 0.004)]).map(\.text), ["teh", "the"])
    }

    func testCells_takeTheCaseOfTheTypedLetters_andNameAWordOnce() {
        XCTAssertEqual(
            cells("Tomor", pending: "Tomorrow", readings: [("tomorrow", 0.9), ("Tomorrow", 0.05), ("tumor", 0.02)]).map(\.text),
            ["Tomor", "Tomorrow", "Tumor"],
        )
        XCTAssertEqual(cells("TEH", readings: [("the", 0.9), ("monday", 0.1)]).map(\.text), ["THE", "MONDAY"])
    }

    /// The user's text replacement is what Space writes, and the letters' readings are offered beside it.
    func testCells_withAShortcut() {
        XCTAssertEqual(
            cells("omw", pending: "On my way!", readings: [("omw", 0.5), ("one", 0.1)]).map(\.text),
            ["omw", "On my way!", "one"],
        )
    }

    // MARK: - Suggestions

    /// The letters stand in quotes, and a tap writes them without.
    func testSuggestion_quotesTheTypedLetters() {
        for role in [EnglishStrip.Role.typed, .replaced] {
            let suggestion = EnglishAutocompleteService.suggestion(.init(text: "tomor", role: role), for: "tomor")
            XCTAssertEqual(suggestion.title, "\u{201C}tomor\u{201D}")
            XCTAssertEqual(suggestion.text, "tomor")
            XCTAssertEqual(EnglishStrip.role(of: suggestion), role)
        }
    }

    func testSuggestion_namesTheWordItIsFor() {
        let chosen = EnglishAutocompleteService.suggestion(.init(text: "tomorrow", role: .chosen), for: "tomor")
        XCTAssertEqual(chosen.title, "tomorrow")
        XCTAssertEqual(chosen.additionalInfo[EnglishWordEdit.wordInfoKey], "tomor")
        XCTAssertEqual(EnglishStrip.role(of: chosen), .chosen)
        let other = EnglishAutocompleteService.suggestion(.init(text: "tumor", role: nil), for: "tomor")
        XCTAssertNil(EnglishStrip.role(of: other))
    }
}
