// Draws the English strip and checks its columns and its highlight.

import KeyboardKit
import SwiftUI
@testable import TaigiKeyboard
import XCTest

@MainActor
final class EnglishCandidateRowTests: XCTestCase {
    private static let size = CGSize(width: 392, height: 50)
    /// The middle of a cell is a word, its left edge is not: this far in it has only its background.
    private static let edge = 5

    private func draw(_ cells: [EnglishStrip.Cell?]) throws -> RenderedPixels {
        let suggestions = cells.map { cell in cell.map { EnglishAutocompleteService.suggestion($0, for: "typed") } }
        return try RenderedPixels(
            hosting: EnglishCandidateRow(suggestions: suggestions, onSuggestionTap: { _ in })
                .frame(width: Self.size.width, height: Self.size.height)
                .background(Color.gray)
                .environment(\.colorScheme, .light),
            size: Self.size,
        )
    }

    /// The columns of pixels, from `minX` to `maxX`, in which a word is drawn.
    private func ink(in pixels: RenderedPixels, from minX: Int, to maxX: Int) -> [Int] {
        (minX ..< maxX).filter { x in
            (0 ..< pixels.height).contains { y in
                let (red, green, blue) = pixels.rgb(x: x, y: y)
                return max(red, green, blue) < 70
            }
        }
    }

    private func isSame(_ one: (UInt8, UInt8, UInt8), _ other: (UInt8, UInt8, UInt8)) -> Bool {
        abs(Int(one.0) - Int(other.0)) < 4 && abs(Int(one.1) - Int(other.1)) < 4 && abs(Int(one.2) - Int(other.2)) < 4
    }

    func testHighlight_isOnTheWordThatSpaceWrites() throws {
        let pixels = try draw([
            .init(text: "tomor", role: .typed),
            .init(text: "tomorrow", role: .chosen),
            .init(text: "tumor", role: nil),
        ])
        let column = pixels.width / 3
        let backgrounds = (0 ..< 3).map { pixels.rgb(x: $0 * column + Self.edge, y: pixels.height / 2) }
        XCTAssertTrue(isSame(backgrounds[0], backgrounds[2]), "\(backgrounds)")
        XCTAssertFalse(isSame(backgrounds[0], backgrounds[1]), "\(backgrounds)")
    }

    /// One word stays in its column, and the others are empty.
    func testFewerWords_keepThreeColumns() throws {
        let pixels = try draw([.init(text: "hello", role: nil)])
        let column = pixels.width / 3
        let word = ink(in: pixels, from: 0, to: pixels.width)
        let first = try XCTUnwrap(word.first), last = try XCTUnwrap(word.last)
        XCTAssertLessThan(last, column)
        XCTAssertEqual(Double(first + last) / 2, Double(column) / 2, accuracy: 3, "the word stands in the middle of its column")
    }

    func testEmptyCell_leavesTheOthersInTheirColumns() throws {
        let pixels = try draw([.init(text: "hello", role: nil), nil, .init(text: "hell", role: nil)])
        let column = pixels.width / 3
        let words = (0 ..< 3).map { ink(in: pixels, from: $0 * column + 2, to: ($0 + 1) * column - 2) }
        XCTAssertEqual(words.map(\.isEmpty), [false, true, false])
    }

    /// A long word is drawn smaller and stays clear of the next one.
    func testLongWord_staysInItsColumn() throws {
        let pixels = try draw([
            .init(text: "misunderstandings", role: nil),
            .init(text: "misunderstanding", role: .chosen),
            .init(text: "i", role: nil),
        ])
        let column = pixels.width / 3
        for index in 0 ..< 2 {
            let word = ink(in: pixels, from: index * column, to: (index + 1) * column)
            let first = try XCTUnwrap(word.first), last = try XCTUnwrap(word.last)
            XCTAssertGreaterThan(last - first, column / 2, "the word is there")
            XCTAssertGreaterThan(first, index * column + 2)
            XCTAssertLessThan(last, (index + 1) * column - 3)
        }
    }
}
