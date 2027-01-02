// Swipe typing: the other words a swipe over the English keys could have meant, how a swiped English
// word is written, and what a Backspace right after a swipe takes back. Pure value logic — Foundation
// only.

import Foundation

/// The words an English swipe decoded to besides the one it wrote, offered in the candidate strip until
/// the text moves on. (What a Taigi swipe may mean as well goes to the engine: `SwipedTail`.)
struct SwipeAlternatives: Equatable {
    /// `AutocompleteSuggestion.additionalInfo` key of a cell of the swipe: the word a tap puts in the
    /// document in place of the swiped one.
    static let infoKey = "swipeAlternative"
    /// The best word and up to this many more are kept.
    static let maxCount = 4

    /// The word the swipe wrote, in the document.
    let word: String
    /// The next best words, best first.
    let alternatives: [String]

    /// The alternatives of a swipe that may mean `words`, best first; nil when that is one word
    /// only.
    init?(words: [String]) {
        guard let word = words.first, words.count > 1 else { return nil }
        self.init(word: word, alternatives: Array(words.dropFirst().prefix(Self.maxCount)))
    }

    private init(word: String, alternatives: [String]) {
        self.word = word
        self.alternatives = alternatives
    }

    /// Whether `word`, the one before the caret, is the swiped one still, on its own or joined to
    /// what stood there (`known` in `well-known`).
    func isEnd(of word: String) -> Bool {
        guard word.hasSuffix(self.word) else { return false }
        return word.dropLast(self.word.count).last.map { !$0.isLetter && !$0.isNumber } ?? true
    }

    /// The state after `pick` took the word's place: the word is now offered where the pick was, so
    /// a wrong tap can be taken back. Nil when `pick` is not one of the alternatives.
    func picking(_ pick: String) -> SwipeAlternatives? {
        guard let index = alternatives.firstIndex(of: pick) else { return nil }
        var others = alternatives
        others[index] = word
        return SwipeAlternatives(word: pick, alternatives: others)
    }
}

/// Holds the alternatives of the last English swipe. Written by `ActionHandler` on the main thread,
/// read by `EnglishAutocompleteService` wherever `autocomplete` runs.
final class SwipeAlternativesStore {
    private let lock = NSLock()
    private var stored: SwipeAlternatives?

    var current: SwipeAlternatives? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            stored = newValue
        }
    }
}

/// What the swipe that just ended wrote, kept for the one Backspace that may come right after
/// it: that Backspace takes the whole swipe back, as the system keyboard does, where any later
/// one deletes a character. Both cases are checked against the text as it stands at the
/// Backspace, so a caret that moved in between takes nothing back.
enum SwipedText: Equatable {
    /// English: everything the swipe put in the document, in order: the space before the word
    /// when it wrote one, the word, the keyboard's own space after it when it wrote one.
    case document(String)
    /// Taigi: the pre-edit as the swipe left it and how many of its last characters the swipe
    /// typed, the space in front of its word among them. What was there before the swipe stays.
    case preedit(rawInput: String, letterCount: Int)

    /// The pre-edit of a Taigi swipe that turned `before` into `after`; nil when it typed
    /// nothing, or the pre-edit is not `before` with letters added (the engine rewrote it).
    static func typed(before: String, after: String) -> SwipedText? {
        guard after.count > before.count, after.hasPrefix(before) else { return nil }
        return .preedit(rawInput: after, letterCount: after.count - before.count)
    }

    /// The text of a word that has taken the place of `swiped`, the word of the same touches before there were more of
    /// them: the space that one wrote in front of itself counts on, if it still stands there.
    func replacing(_ swiped: SwipedText) -> SwipedText {
        switch (self, swiped) {
        case let (.document(written), .document(before)):
            before.first == " " ? .document(" " + written) : self
        case let (.preedit(rawInput, letterCount), .preedit(before, countBefore))
            where before.suffix(countBefore).first == " " && rawInput.dropLast(letterCount).last == " ":
            .preedit(rawInput: rawInput, letterCount: letterCount + 1)
        default:
            self
        }
    }

    /// How many backward deletes take an English swipe out of the document, or nil when the
    /// text before the caret no longer ends in what the swipe wrote. A host may have turned the
    /// space at its end into U+00A0.
    func documentDeleteCount(textBeforeCaret: String?) -> Int? {
        guard case let .document(written) = self, !written.isEmpty,
              let text = textBeforeCaret, HostTextWriter.hasSuffixOrOwnTrailingNbsp(text, written)
        else { return nil }
        return written.count
    }

    /// How many backward deletes take a Taigi swipe out of the pre-edit `rawInput`, or nil when
    /// the pre-edit is no longer what the swipe left.
    func preeditDeleteCount(rawInput: String) -> Int? {
        guard case let .preedit(anchor, letterCount) = self, rawInput == anchor else { return nil }
        return letterCount
    }
}

/// How a swiped English word goes into the document.
enum SwipeTypingText {
    /// `word` under the keyboard's case: Shift (or auto-capitalisation) capitalises it, Caps
    /// Lock writes it in capitals. A word's own capitals are kept.
    static func cased(_ word: String, as letterCase: RustEngineBridge.CaseTransformLetterCase) -> String {
        switch letterCase {
        case .lowercased:
            word
        case .uppercased:
            EnglishWordEdit.capitalized(word)
        case .capsLocked:
            word.uppercased()
        }
    }

    /// Whether a swiped word needs a space written before it: it would otherwise run into the
    /// text before the caret. Not at the start of the text, after whitespace, or after a mark
    /// a word attaches to (an opening bracket or quote, a hyphen, a slash, `@`, `#`). After
    /// Hanji or a full-width mark that is the Han-Lo spacing setting's to say
    /// (`ActionHandler.spacedBehindHanji`).
    static func needsLeadingSpace(textBeforeCaret: String?) -> Bool {
        guard let last = textBeforeCaret?.last, !last.isWhitespace, !last.isEastAsian else { return false }
        return !"([{<\"'\u{201C}\u{2018}-/@#".contains(last)
    }

    /// The word a swipe written now comes after, which makes some words likelier than others; empty
    /// where none does: at the start of a text, after a mark, and where the swiped word joins on to
    /// the text before the caret (`well-`).
    static func previousWord(textBeforeCaret: String?) -> String {
        let fragment = EnglishWordEdit.fragment(before: textBeforeCaret ?? "")
        let isApart = fragment.tail.isEmpty
            ? needsLeadingSpace(textBeforeCaret: textBeforeCaret)
            : EnglishWordEdit.takesNextWords(fragment)
        return isApart ? fragment.word : ""
    }

    /// Whether a swiped word gets the keyboard's own space after it: not when the text after
    /// the caret already begins with a space, or with a mark that attaches to the word
    /// (`word| next` stays one space apart, `(word|)` stays closed).
    static func needsTrailingSpace(textAfterCaret: String?) -> Bool {
        guard let next = textAfterCaret?.first else { return true }
        if next.isNewline {
            return true
        }
        return !next.isWhitespace && !"}>〉》\"'\u{201D}\u{2019}".contains(next)
            && !RustEngineBridge.isAttachingPunctuation(String(next))
    }

    /// What swapping the swiped `word` for one of its alternatives deletes: the word and the
    /// one space after it when it has one, counted in backward deletes. Nil when the text
    /// before the caret no longer ends in the word, or the word is only the tail of a longer
    /// one (`cat` in `bobcat`).
    static func swap(of word: String, textBeforeCaret: String?) -> (deleteCount: Int, hasTrailingSpace: Bool)? {
        guard !word.isEmpty, var text = textBeforeCaret else { return nil }
        let hasTrailingSpace = HostTextWriter.isSpaceOrOwnNbsp(text.last)
        if hasTrailingSpace {
            text.removeLast()
        }
        guard text.hasSuffix(word) else { return nil }
        if let before = text.dropLast(word.count).last, before.isLetter || before.isNumber {
            return nil
        }
        return (word.count + (hasTrailingSpace ? 1 : 0), hasTrailingSpace)
    }
}
