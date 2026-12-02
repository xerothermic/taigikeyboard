// English-mode autocomplete service — Apple UITextChecker plus the system's user lexicon, no Taigi dictionary or composing.

import Foundation
import KeyboardKit
import UIKit

/// Provides English completions and spelling corrections: `UITextChecker` supplies the words,
/// `EnglishTypoModel` ranks and lays them out, `EnglishUserLexicon` keeps the user's own words
/// (contact names, text replacements) from being corrected.
class EnglishAutocompleteService: EngineFreeAutocompleteService {
    // MARK: - Properties

    private static let maxSuggestions = 3

    private let checker = UITextChecker()
    private let language: String

    /// Set from the main thread once the system answers, read wherever `autocomplete` runs.
    private let lexiconLock = NSLock()
    private var lexicon = EnglishUserLexicon.empty

    /// Swipe typing: the other words the last swipe could have meant, offered in place of
    /// corrections while the swiped word is still the one before the caret.
    var swipeAlternatives: SwipeAlternativesStore?

    // MARK: - Initialization

    init(language: String = "en_US") {
        self.language = language
    }

    /// The user's own words (`UIInputViewController.requestSupplementaryLexicon`).
    func setUserLexicon(_ lexicon: EnglishUserLexicon) {
        lexiconLock.lock()
        defer { lexiconLock.unlock() }
        self.lexicon = lexicon
    }

    // MARK: - KeyboardKit Protocol Methods

    func autocomplete(text: String, in _: Locale) async throws -> AutocompleteResult {
        let suggestions = getSuggestions(for: text)
        return AutocompleteResult(
            inputText: text,
            suggestions: suggestions,
        )
    }

    // MARK: - Auto-correction

    /// The word Space writes in place of `word`, or nil to leave it (`EnglishTypoModel.autocorrection`).
    /// Answered at once, from the word as it stands when Space is pressed: the strip is built
    /// asynchronously and may still show an earlier prefix.
    func autocorrection(for word: String) -> String? {
        EnglishTypoModel.autocorrection(typed: word, guesses: guesses(for: word, lexicon: currentLexicon()))
    }

    // MARK: - Private Helpers

    /// Suggestions for the word a pick replaces (`EnglishWordEdit`): the one being typed, or the
    /// one just finished when a space or a mark follows it, which then gets corrections only.
    private func getSuggestions(for text: String) -> [AutocompleteSuggestion] {
        let fragment = EnglishWordEdit.fragment(before: text)
        let word = fragment.word
        guard !word.isEmpty else { return [] }

        // A swiped word comes with its space, so it is always a finished word here.
        let swiped = fragment.isWordFinished ? swipeAlternatives?.alternatives(at: word) ?? [] : []
        if !swiped.isEmpty {
            return swiped.map { Self.suggestion($0, for: word) }
        }

        let lexicon = currentLexicon()
        let isWordFinished = fragment.isWordFinished
        let range = NSRange(0 ..< word.utf16.count)

        var names: [String] = []
        var completions: [String] = []
        if !isWordFinished {
            names = lexicon.completions(for: word, limit: Self.maxSuggestions)
            completions = checker.completions(forPartialWordRange: range, in: word, language: language) ?? []
        }

        let spellingGuesses = guesses(for: word, lexicon: lexicon)

        return EnglishTypoModel.suggestions(
            typed: word,
            isWordFinished: isWordFinished,
            expansion: lexicon.expansion(for: word),
            names: names,
            completions: completions,
            guesses: spellingGuesses,
            limit: Self.maxSuggestions,
        ).map { Self.suggestion($0, for: word) }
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

    /// Spelling guesses for `word`, empty when it is spelled right. The user's own words and
    /// spellings (`isCorrectable`) are never corrected; a word the user taught the system is not
    /// reported misspelled in the first place.
    private func guesses(for word: String, lexicon: EnglishUserLexicon) -> [String] {
        guard EnglishTypoModel.isCorrectable(word), !lexicon.contains(word) else { return [] }
        let range = NSRange(0 ..< word.utf16.count)
        let misspelledRange = checker.rangeOfMisspelledWord(
            in: word,
            range: range,
            startingAt: 0,
            wrap: false,
            language: language,
        )
        guard misspelledRange.location != NSNotFound else { return [] }
        return checker.guesses(forWordRange: misspelledRange, in: word, language: language) ?? []
    }

    private func currentLexicon() -> EnglishUserLexicon {
        lexiconLock.lock()
        defer { lexiconLock.unlock() }
        return lexicon
    }
}
