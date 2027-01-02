// English-mode autocomplete service — the engine's tap reader, the system's spell checker and user lexicon; no Taigi dictionary or composing.

import Foundation
import KeyboardKit
import UIKit

/// What the English strip shows, and what Space writes in place of a typed word.
///
/// The engine reads the word before the caret by where the fingers came down, the word before it and how
/// common each word is (`RustEngineBridge.readTaps`, `docs/engine/touch.md`). `UITextChecker` and
/// `EnglishUserLexicon` only say whether a word that the bundled list does not have is one all the same.
/// After a finished word and its space, `EnglishNextWords` offers the words likely to come next, when the
/// setting is on.
class EnglishAutocompleteService: EngineFreeAutocompleteService {
    // MARK: - Properties

    /// How many readings the engine is asked for: a few cells' worth may be the typed word itself, or the
    /// same word as another once cased.
    private static let readingLimit = EnglishStrip.cellCount + 3
    /// The bundled list has every shorter word; what the checker lets pass of one or two letters is mostly
    /// none.
    private static let shortestCheckedWord = 3

    private let checker = UITextChecker()
    private let language: String
    private let settings: EngineSettingsProvider

    private var lexicon = EnglishUserLexicon.empty
    private var nextWordStartsCapitalized = false

    /// The last word read: Space asks again for the one the strip has just shown.
    private var lastRead: (question: Question, reading: Reading)?

    private struct Question: Equatable {
        let word: TypedTouches.Word
        let previousWord: String
        let isFinished: Bool
        let mayFinish: Bool
    }

    private struct Reading {
        static let none = Reading(answer: .none, knownAs: nil)

        let answer: RustEngineBridge.TapReadings
        /// How the system or the user writes the word, where the engine does not know it.
        let knownAs: String?
    }

    /// Whether the strip offers the words likely to follow a finished word (`EnglishNextWords`);
    /// a live read of the setting (`KeyboardEnvironment.isEnglishNextWordEnabled`).
    var isNextWordEnabled: () -> Bool = { false }

    /// How the word was typed and what Space may do to it. Without one no touch is known and nothing is
    /// written unasked.
    weak var typing: (any EnglishTypingStateProvider)?

    /// Swipe typing: the other words the last swipe could have meant, offered in place of
    /// completions while the swiped word is still the one before the caret (`swipeStrip`).
    var swipeAlternatives: SwipeAlternativesStore?

    // MARK: - Initialization

    init(language: String = "en_US", settings: EngineSettingsProvider = SharedSettings.shared) {
        self.language = language
        self.settings = settings
        // Read off the main thread, so the first strip does not wait for it.
        DispatchQueue.global(qos: .userInitiated).async {
            _ = EnglishNextWords.bundled
        }
    }

    /// The user's own words (`UIInputViewController.requestSupplementaryLexicon`).
    func setUserLexicon(_ lexicon: EnglishUserLexicon) {
        self.lexicon = lexicon
        lastRead = nil
        TouchReadingData.setOwnWords(lexicon.names)
    }

    /// Whether the next letter starts a capitalised word, as auto-capitalisation decides it:
    /// the next words are offered in that case.
    func setNextWordStartsCapitalized(_ startsCapitalized: Bool) {
        nextWordStartsCapitalized = startsCapitalized
    }

    // MARK: - KeyboardKit Protocol Methods

    func autocomplete(text: String, in _: Locale) async throws -> AutocompleteResult {
        AutocompleteResult(inputText: text, suggestions: suggestions(for: text))
    }

    // MARK: - What Space writes

    /// The word that a space, or a mark, typed behind `textBeforeCaret` writes in place of the one there;
    /// nil to leave it. The strip highlights the same word, but Space does not wait for the strip: it is
    /// built a moment after each key and may still show an earlier prefix.
    func substitution(
        atEndOf textBeforeCaret: String,
        allowing edits: EnglishAutoEdits,
    ) -> EnglishWordEdit.Substitution? {
        guard !edits.isEmpty else { return nil }
        let fragment = EnglishWordEdit.fragment(before: textBeforeCaret)
        let readings = reading(of: fragment, in: textBeforeCaret, allowing: edits).answer
        return wordForSpace(after: fragment, readings: readings, allowing: edits)
            .map { EnglishWordEdit.Substitution(typed: fragment.word, written: $0) }
    }

    /// A shortcut's text goes in as the system has it. A word is cased as it was typed, and without
    /// corrections allowed it must go on from the typed letters.
    private func wordForSpace(
        after fragment: EnglishWordEdit.Fragment,
        readings: RustEngineBridge.TapReadings,
        allowing edits: EnglishAutoEdits,
    ) -> String? {
        guard !edits.isEmpty, !fragment.word.isEmpty, !fragment.isWordFinished else { return nil }
        if let text = lexicon.replacement(for: fragment.word) {
            return text
        }
        guard let meant = readings.correction else { return nil }
        let word = EnglishWordEdit.matchingCase(meant, typed: fragment.word)
        let isAllowed = edits.contains(.corrections)
            || EnglishWordEdit.Substitution(typed: fragment.word, written: word).isCompletion
        return isAllowed && word != fragment.word ? word : nil
    }

    // MARK: - Reading the word

    /// What the engine makes of the word of `fragment`, which ends `text`; nothing until its words are
    /// loaded. The checker is asked only about a word the bundled list does not have.
    private func reading(
        of fragment: EnglishWordEdit.Fragment,
        in text: String,
        allowing edits: EnglishAutoEdits,
    ) -> Reading {
        guard !fragment.word.isEmpty, TouchReadingData.isEnglishReady else { return .none }
        let word = typing?.typedTouches.word(fragment.word, before: fragment.tail) ?? .untouched(fragment.word)
        let textBefore = String(text.dropLast(fragment.word.count + fragment.tail.count))
        let question = Question(
            word: word,
            previousWord: SwipeTypingText.previousWord(textBeforeCaret: textBefore),
            isFinished: fragment.isWordFinished,
            mayFinish: edits.contains(.completions),
        )
        if let lastRead, lastRead.question == question {
            return lastRead.reading
        }
        var reading = Reading(answer: read(question, knownAs: nil), knownAs: nil)
        if !reading.answer.isWord, let spelling = knownSpelling(of: fragment.word) {
            reading = Reading(answer: read(question, knownAs: spelling), knownAs: spelling)
        }
        lastRead = (question, reading)
        return reading
    }

    private func read(_ question: Question, knownAs: String?) -> RustEngineBridge.TapReadings {
        RustEngineBridge.readTaps(
            question.word,
            previousWord: question.previousWord,
            isFinished: question.isFinished,
            mayFinish: question.mayFinish,
            knownAs: knownAs,
            limit: Self.readingLimit,
            settings: settings.current,
        )
    }

    /// How the system or the user writes the word that ends `textBeforeCaret`, or the shortcut of a text
    /// replacement: the keyboard need not learn it. Nil for a word that the engine knows, and for one that
    /// nobody does.
    func knownSpelling(atEndOf textBeforeCaret: String) -> String? {
        let fragment = EnglishWordEdit.fragment(before: textBeforeCaret)
        if lexicon.replacement(for: fragment.word) != nil {
            return fragment.word
        }
        let edits = typing?.allowedEnglishEdits(atEndOf: textBeforeCaret) ?? []
        return reading(of: fragment, in: textBeforeCaret, allowing: edits).knownAs
    }

    /// How the user or the system writes `word`: as an entry of the user's lexicon has it, as it was typed,
    /// or with a capital (`kaohsiung` → `Kaohsiung`); nil when neither knows it. A word the user taught the
    /// system is none the checker reports.
    private func knownSpelling(of word: String) -> String? {
        if let spelling = lexicon.spelling(of: word) {
            return spelling
        }
        guard word.count >= Self.shortestCheckedWord, !word.contains(where: \.isNumber) else { return nil }
        if isSpelledRight(word) {
            return word
        }
        let capitalized = word.prefix(1).uppercased() + word.dropFirst()
        return capitalized != word && isSpelledRight(capitalized) ? capitalized : nil
    }

    private func isSpelledRight(_ word: String) -> Bool {
        checker.rangeOfMisspelledWord(
            in: word,
            range: NSRange(0 ..< word.utf16.count),
            startingAt: 0,
            wrap: false,
            language: language,
        ).location == NSNotFound
    }

    // MARK: - The strip

    /// The strip for the word a pick replaces (`EnglishWordEdit`): the one being typed, or the one just
    /// finished when a space or a mark follows it, which gets other words only when it is none as it stands,
    /// and else the next words.
    private func suggestions(for text: String) -> [AutocompleteSuggestion] {
        let fragment = EnglishWordEdit.fragment(before: text)
        guard !fragment.word.isEmpty else { return [] }

        if let swiped = swipeAlternatives?.current, swiped.isEnd(of: fragment.word) {
            return Self.swipeStrip(swiped, nextWords: nextWordSuggestions(after: fragment))
        }
        if let substitution = typing?.englishSubstitution, substitution.ends(text) {
            let typed = EnglishStrip.Cell(text: substitution.typed, role: .replaced)
            let nextWords = nextWordSuggestions(after: fragment).prefix(EnglishStrip.cellCount - 1)
            return [Self.suggestion(typed, for: fragment.word)] + nextWords
        }

        let edits = typing?.allowedEnglishEdits(atEndOf: text) ?? []
        let readings = reading(of: fragment, in: text, allowing: edits).answer
        if fragment.isWordFinished, readings.isWord {
            return nextWordSuggestions(after: fragment)
        }
        return EnglishStrip.cells(
            for: fragment.word,
            pending: wordForSpace(after: fragment, readings: readings, allowing: edits),
            readings: readings.words,
        ).map { Self.suggestion($0, for: fragment.word) }
    }

    private func nextWordSuggestions(after fragment: EnglishWordEdit.Fragment) -> [AutocompleteSuggestion] {
        Self.nextWordStrip(
            after: fragment,
            isEnabled: isNextWordEnabled(),
            startsCapitalized: nextWordStartsCapitalized,
            nextWords: .bundled,
        ).map { Self.nextWordSuggestion($0, after: fragment.word) }
    }

    /// The strip after a finished word and its space (`EnglishWordEdit.takesNextWords`): the
    /// words likeliest to follow it, in as many cells as the strip has, cased as auto-capitalisation
    /// wants the next word. Empty with the setting off, after a mark or a line break, and for a
    /// word the list does not hold.
    static func nextWordStrip(
        after fragment: EnglishWordEdit.Fragment,
        isEnabled: Bool,
        startsCapitalized: Bool,
        nextWords: EnglishNextWords,
    ) -> [String] {
        guard isEnabled, EnglishWordEdit.takesNextWords(fragment) else { return [] }
        let words = nextWords.next(after: fragment.word, limit: EnglishStrip.cellCount)
        return EnglishNextWords.cased(words, startsCapitalized: startsCapitalized)
    }

    /// A next word, which names the word it was offered after: a tap writes it after that word
    /// and its space, and only while they still stand before the caret (`ActionHandler.englishPickEdit`).
    static func nextWordSuggestion(_ text: String, after word: String) -> AutocompleteSuggestion {
        AutocompleteSuggestion(
            text: text,
            title: text,
            subtitle: nil,
            additionalInfo: [EnglishWordEdit.previousWordInfoKey: word],
        )
    }

    /// A suggestion that names the word it was made for, so that a tap replaces that word and
    /// no other (`ActionHandler.englishPickEdit`).
    static func suggestion(_ cell: EnglishStrip.Cell, for word: String) -> AutocompleteSuggestion {
        var info = [EnglishWordEdit.wordInfoKey: word]
        info[EnglishStrip.roleInfoKey] = cell.role?.rawValue
        let isQuoted = cell.role == .typed || cell.role == .replaced
        return AutocompleteSuggestion(
            text: cell.text,
            title: isQuoted ? "\u{201C}\(cell.text)\u{201D}" : cell.text,
            subtitle: nil,
            additionalInfo: info,
        )
    }

    /// The strip while a swiped word is still the one before the caret: the word itself first,
    /// highlighted, so the strip shows which word was kept (the system keyboard does the same), then the
    /// other words the swipe could have meant, likeliest first, and in the cells these leave the
    /// next words (`nextWordStrip`): a swipe read with certainty leaves most of them. A cell of the
    /// swipe names its word under `SwipeAlternatives.infoKey`, so a tap replaces the swiped word
    /// (`ActionHandler.pickEnglishSwipeAlternative`). There are as many cells as while the finger was on its
    /// way (`SwipePreview`), so that no word moves at the lift.
    static func swipeStrip(
        _ swiped: SwipeAlternatives,
        nextWords: [AutocompleteSuggestion],
    ) -> [AutocompleteSuggestion] {
        let words = ([swiped.word] + swiped.alternatives).prefix(EnglishStrip.cellCount)
        let others = nextWords.filter { !words.contains($0.text) }.prefix(EnglishStrip.cellCount - words.count)
        return words.enumerated().map { index, word in
            var info = [SwipeAlternatives.infoKey: word]
            info[EnglishStrip.roleInfoKey] = index == 0 ? EnglishStrip.Role.chosen.rawValue : nil
            return AutocompleteSuggestion(text: word, title: word, subtitle: nil, additionalInfo: info)
        } + others
    }
}
