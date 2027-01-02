// Draws the strip with and without the words of a swipe under way.

import KeyboardKit
import SwiftUI
@testable import TaigiKeyboard
import XCTest

@MainActor
final class SwipePreviewOverlayTests: XCTestCase {
    private static let size = CGSize(width: 392, height: CandidateTheme.standard.rowHeight)

    /// The strip with `words` of its own while a swipe may mean `swiped`.
    private func draw(_ words: [String], in inputMode: InputMode, swiping swiped: [String] = []) throws -> RenderedPixels {
        let preview = SwipePreview()
        preview.show(swiped, probability: 1)
        return try RenderedPixels(
            hosting: CandidateSuggestionsRow(
                suggestions: words.map { AutocompleteSuggestion(text: $0, title: $0) },
                selectedCandidateIndex: -1,
                onSuggestionTap: { _ in },
                isHanjiFirst: false,
                candidateDisplayMode: .sideBySide,
                isTPSLayout: false,
                currentInputMode: inputMode,
            )
            .frame(width: Self.size.width, height: Self.size.height)
            .background(Color.gray)
            .environment(\.colorScheme, .light)
            .environment(preview)
            .environmentObject(CandidateExpandState())
            .environment(DisplayLanguageStore(language: .english)),
            size: Self.size,
        )
    }

    func testWordsOfASwipe_standInPlaceOfTheStripsOwn() throws {
        let words = ["tâi", "tāi", "tái", "tài"]
        for inputMode in [InputMode.english, .tl] {
            let own = try draw(words, in: inputMode)
            try own.keep(as: "strip-\(inputMode)-own")
            let swiping = try draw(words, in: inputMode, swiping: ["taigi", "tai"])
            try swiping.keep(as: "strip-\(inputMode)-swiping")
            XCTAssertNotNil(swiping.changes(since: own), "\(inputMode)")
            let emptyStrip = try draw([], in: inputMode, swiping: ["taigi", "tai"])
            try emptyStrip.keep(as: "strip-\(inputMode)-swiping-alone")
            XCTAssertNil(swiping.changes(since: emptyStrip), "nothing of its own shows, \(inputMode)")
        }
    }
}
