// English mode, pure: the word a suggestion belongs to and the host edit that writes a pick over it.

import Foundation

/// What the keyboard may do unasked to an English word when a space or a mark ends it.
struct EnglishAutoEdits: OptionSet {
    let rawValue: Int

    /// An obvious typo gives way to the word that was meant (Auto-Correction).
    static let corrections = EnglishAutoEdits(rawValue: 1 << 0)
    /// The beginning of a word is finished (Space Picks First Candidate).
    static let completions = EnglishAutoEdits(rawValue: 1 << 1)
    static let all: EnglishAutoEdits = [.corrections, .completions]
}

/// The English word in front of the caret and the edit a suggestion tap makes on it. The strip
/// (`EnglishAutocompleteService`) and the tap (`ActionHandler.englishPickEdit`) read the same
/// rule, so a pick always replaces the word its suggestion was made for.
enum EnglishWordEdit {
    /// `AutocompleteSuggestion.additionalInfo` key: the word the suggestion was made for.
    static let wordInfoKey = "englishWord"
    /// `AutocompleteSuggestion.additionalInfo` key of a next word (`EnglishNextWords`): the word
    /// it was offered after. Such a suggestion carries no `wordInfoKey`.
    static let previousWordInfoKey = "englishPreviousWord"

    /// The word before the caret and what was typed after it.
    struct Fragment: Equatable {
        /// Letters, digits, apostrophes and hyphens, starting at a letter or digit. Empty when
        /// the text ends in anything else (`(`, a closing bracket, an emoji).
        let word: String
        /// Sentence punctuation (`.,!?;:`) and whitespace between `word` and the caret: the word
        /// is finished but still the one the strip corrects (`teh ` and `teh, ` still offer `the`).
        let tail: String

        /// A space or a mark follows the word: it gets corrections, no completions.
        var isWordFinished: Bool {
            !tail.isEmpty
        }
    }

    /// The host edit of one pick: `deleteCount` backward deletes, then `insertText`, then a
    /// space of the keyboard's own when `appendsSpace`.
    struct Replacement: Equatable {
        let deleteCount: Int
        let insertText: String
        let appendsSpace: Bool
    }

    /// An opening quote or bracket, an emoji or a closing bracket is never part of the word or
    /// its tail, so a pick cannot delete it. Android's `EnglishAutocompleteService.extractCurrentWord`
    /// reads a looser rule (everything after the last whitespace or `.,!?;:`).
    static func fragment(before text: String) -> Fragment {
        let tail = text.reversed().prefix(while: isTailCharacter)
        let body = text.dropLast(tail.count)
        let run = body.reversed().prefix(while: isWordCharacter)
        let word = run.reversed().drop(while: isJoiner)
        return Fragment(word: String(word), tail: String(tail.reversed()))
    }

    /// The edit that writes `pick` over the word before the caret, or nil when that word is no
    /// longer `expectedWord`, the one the suggestion was made for: the strip is stale (the user
    /// typed on, or moved the caret) and the pick must write nothing.
    ///
    /// - The word and the tail typed after it are deleted and the tail written back, so a pick
    ///   made after Space corrects the word instead of adding a second one (`teh ` + `the` →
    ///   `the `, `teh, ` → `the, `; a line break stays a line break).
    /// - The deleted range holds word characters, `.,!?;:` and whitespace only, counted in
    ///   `Character`s as `deleteBackward()` deletes them; an emoji is never in it.
    /// - Caret inside a word: only the part before the caret can be replaced (the proxy cannot
    ///   delete forward), and no space is added that would split the word.
    /// - The trailing space is added only where it starts nothing new: at the end of the text or
    ///   of a line. Before punctuation, a space or more text (`teh| world`, `teh|.`) none is.
    /// - `expectedWord` nil (a suggestion that names no word) skips the check.
    static func replacement(
        pick: String,
        expectedWord: String?,
        textBeforeCaret: String?,
        textAfterCaret: String?,
    ) -> Replacement? {
        let fragment = Self.fragment(before: textBeforeCaret ?? "")
        let after = textAfterCaret ?? ""
        if let expectedWord, !isWord(expectedWord, at: fragment, textAfterCaret: after) {
            return nil
        }
        let endsLine = after.first.map(\.isNewline) ?? true
        guard !fragment.word.isEmpty else {
            // No word to replace (a host that reports no context): the pick is inserted.
            return Replacement(deleteCount: 0, insertText: pick, appendsSpace: endsLine)
        }
        return Replacement(
            deleteCount: fragment.word.count + fragment.tail.count,
            insertText: pick + fragment.tail,
            appendsSpace: fragment.tail.isEmpty && endsLine,
        )
    }

    /// Whether `expected` is still the word at the caret: the word before it, or, with the caret
    /// inside a word, that word whole (the suggestion may have been made for either).
    private static func isWord(_ expected: String, at fragment: Fragment, textAfterCaret: String) -> Bool {
        if expected == fragment.word {
            return true
        }
        guard !fragment.word.isEmpty, fragment.tail.isEmpty else { return false }
        return expected == fragment.word + textAfterCaret.prefix(while: isWordCharacter)
    }

    // MARK: - Next words

    /// Whether the strip offers the words that follow `fragment.word`: a space (or a few)
    /// follows it and nothing else. After a mark (`best, `, `end. `) or a line break it offers none.
    static func takesNextWords(_ fragment: Fragment) -> Bool {
        !fragment.word.isEmpty && !fragment.tail.isEmpty
            && fragment.tail.allSatisfy { HostTextWriter.isSpaceOrOwnNbsp($0) }
    }

    /// The edit that writes the next word `pick` after the space that follows `previousWord`,
    /// or nil when the text before the caret no longer ends in that word and its space (the
    /// strip is stale). Nothing is deleted; the trailing space follows the rule of a pick
    /// (`replacement`): only at the end of the text or of a line.
    static func nextWordInsertion(
        pick: String,
        previousWord: String,
        textBeforeCaret: String?,
        textAfterCaret: String?,
    ) -> Replacement? {
        let fragment = Self.fragment(before: textBeforeCaret ?? "")
        guard fragment.word == previousWord, takesNextWords(fragment) else { return nil }
        let endsLine = (textAfterCaret ?? "").first.map(\.isNewline) ?? true
        return Replacement(deleteCount: 0, insertText: pick, appendsSpace: endsLine)
    }

    // MARK: - Words written unasked

    /// A word the keyboard wrote by itself in place of a typed one, when a space or a mark was typed
    /// behind it: a correction (`teh` → `the`), the rest of a word (`tomor` → `tomorrow`) or the user's
    /// text replacement (`omw` → `On my way!`).
    struct Substitution: Equatable {
        let typed: String
        let written: String
        /// The space or the mark behind it.
        var ending = " "

        /// The typed letters stand as they are and the word goes on after them.
        var isCompletion: Bool {
            written.count > typed.count && written.lowercased().hasPrefix(typed.lowercased())
        }

        /// Whether `text`, the text before the caret, still ends in what was written. The host may have
        /// turned the space at its end into U+00A0.
        func ends(_ text: String) -> Bool {
            HostTextWriter.hasSuffixOrOwnTrailingNbsp(text, written + ending)
        }
    }

    /// The word that a space or a mark typed at the end of `textBeforeCaret` would finish; nil behind a
    /// space or a mark, and for part of an address, a path, a tag or a formula (`example.com`, `@name`),
    /// whose letters mean themselves.
    static func wordFinishedBySpace(textBeforeCaret: String) -> String? {
        let fragment = Self.fragment(before: textBeforeCaret)
        guard !fragment.word.isEmpty, fragment.tail.isEmpty else { return nil }
        if let before = textBeforeCaret.dropLast(fragment.word.count).last, before == "." || isLink(before) {
            return nil
        }
        return fragment.word
    }

    /// Whether `text`, typed behind a word, finishes it: a space, a mark, an emoji; not one more letter,
    /// nor what goes on with an address, a path or a formula, nor an opening bracket.
    static func endsWord(_ text: String) -> Bool {
        guard let first = text.first else { return false }
        return !isWordCharacter(first) && !isLink(first) && !"([{<*^|\u{201C}\u{2018}".contains(first)
    }

    /// The edit that writes `word` in place of `typed` at the end of the text. What the two begin with
    /// stays where it is.
    static func edit(from typed: String, to word: String) -> Replacement {
        let common = zip(typed, word).prefix { $0 == $1 }.count
        return Replacement(
            deleteCount: typed.count - common,
            insertText: String(word.dropFirst(common)),
            appendsSpace: false,
        )
    }

    /// The edit that brings the typed letters back right after `substitution`, in place of the word and
    /// what ended it. With `keepsEnding` the ending is written back behind them. Nil when the text before
    /// the caret is no longer that word.
    static func revert(
        _ substitution: Substitution,
        textBeforeCaret: String?,
        keepsEnding: Bool,
    ) -> Replacement? {
        guard let textBeforeCaret, substitution.ends(textBeforeCaret) else { return nil }
        return edit(
            from: substitution.written + substitution.ending,
            to: substitution.typed + (keepsEnding ? substitution.ending : ""),
        )
    }

    // MARK: - Case

    /// `suggestion` in the case the word was typed in: `Teh` → `The`, `TEH` → `THE`. A
    /// suggestion's own capitals are kept (`i` → `I`, `monday` → `Monday`).
    static func matchingCase(_ suggestion: String, typed: String) -> String {
        let letters = typed.filter(\.isLetter)
        guard let first = letters.first, first.isUppercase else { return suggestion }
        if letters.count > 1, letters.allSatisfy(\.isUppercase) {
            return suggestion.uppercased()
        }
        return capitalized(suggestion)
    }

    /// `word` as it begins a sentence: with a capital, unless it has capitals of its own (`I'm`, `iPhone`).
    static func capitalized(_ word: String) -> String {
        guard let head = word.first, !word.contains(where: \.isUppercase) else { return word }
        return head.uppercased() + word.dropFirst()
    }

    /// A letter or digit (with its combining marks), an apostrophe or a hyphen. An emoji built
    /// on a digit (a keycap) is not one, nor is Hanji, which an English word may follow without
    /// a space (`我hel` offers `hello`).
    static func isWordCharacter(_ character: Character) -> Bool {
        if isJoiner(character) {
            return true
        }
        guard character.isLetter || character.isNumber, !character.isEastAsian else { return false }
        return !character.unicodeScalars.contains { scalar in
            scalar.properties.isVariationSelector || scalar.properties.generalCategory == .enclosingMark
        }
    }

    /// What may stand between a finished word and the caret.
    private static func isTailCharacter(_ character: Character) -> Bool {
        character.isWhitespace || ".,!?;:".contains(character)
    }

    /// Joins words into something that is none: an address, a path, a tag, a formula.
    private static func isLink(_ character: Character) -> Bool {
        "@#/\\_=&%$+~".contains(character)
    }

    /// Joins the letters of one word (`don't`, `well-known`) but does not start one.
    private static func isJoiner(_ character: Character) -> Bool {
        character == "'" || character == "\u{2019}" || character == "-"
    }
}
