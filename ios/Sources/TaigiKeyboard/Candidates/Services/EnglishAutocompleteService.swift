// English-mode autocomplete service — Apple UITextChecker only, no Taigi dictionary or composing.

import Foundation
import KeyboardKit
import UIKit

/// Provides English completions and spelling suggestions through Apple's `UITextChecker`.
class EnglishAutocompleteService: EngineFreeAutocompleteService {
    // MARK: - Properties

    private let checker = UITextChecker()
    private let language: String

    // MARK: - Initialization

    init(language: String = "en_US") {
        self.language = language
    }

    // MARK: - KeyboardKit Protocol Methods

    func autocomplete(text: String, in _: Locale) async throws -> AutocompleteResult {
        let suggestions = getSuggestions(for: text)
        return AutocompleteResult(
            inputText: text,
            suggestions: suggestions,
        )
    }

    // MARK: - Private Helpers

    // Completions first; spelling guesses only when there are none. Three suggestions max either way.
    // The word is the one a pick replaces (`EnglishWordEdit`), shown in the case it was typed in.
    private func getSuggestions(for text: String) -> [AutocompleteSuggestion] {
        let currentWord = EnglishWordEdit.fragment(before: text).word
        guard !currentWord.isEmpty else { return [] }

        var words: [String] = []

        let range = NSRange(0 ..< currentWord.utf16.count)
        if let completions = checker.completions(
            forPartialWordRange: range,
            in: currentWord,
            language: language,
        ) {
            words = completions
        }

        if words.isEmpty {
            let misspelledRange = checker.rangeOfMisspelledWord(
                in: currentWord,
                range: range,
                startingAt: 0,
                wrap: false,
                language: language,
            )

            if misspelledRange.location != NSNotFound {
                if let guesses = checker.guesses(
                    forWordRange: misspelledRange,
                    in: currentWord,
                    language: language,
                ) {
                    words = guesses
                }
            }
        }

        return words.prefix(3).map { word in
            Self.suggestion(EnglishWordEdit.matchingCase(word, typed: currentWord), for: currentWord)
        }
    }

    /// A suggestion that names the word it was made for, so that a tap replaces that word and
    /// no other (`ActionHandler.writeEnglishPick`).
    static func suggestion(_ text: String, for word: String) -> AutocompleteSuggestion {
        AutocompleteSuggestion(
            text: text,
            title: text,
            subtitle: nil,
            additionalInfo: [EnglishWordEdit.wordInfoKey: word],
        )
    }
}
