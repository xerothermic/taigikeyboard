// A finger that slides left from the Backspace key: it takes a word for every stretch it travels, and
// brings the words back on its way back. Pure value logic — no KeyboardKit: the action handler feeds
// it the finger's travel through the key's own state (`BackspaceHold`).

import Foundation

/// One slide over the text before the caret.
///
/// How many words are gone depends on where the finger is, not on how it got there. Each word has its
/// place on the way, and a finger back at its start has deleted nothing, not even the character of the
/// touch-down. What is gone when the finger lifts stays gone.
///
/// The slide keeps its own account of the text, as hosts report theirs late.
struct BackspaceSlide: Equatable {
    /// What one move of the finger writes. It deletes or inserts, never both: a host may get the writes of
    /// one main-thread turn merged, text first (`HostTextWriter`).
    struct Edit: Equatable {
        let textBefore: String
        let textAfter: String

        /// How many characters go; 0 where words come back.
        var deleteCount: Int {
            max(textBefore.count - textAfter.count, 0)
        }

        /// The words that come back; empty where words go.
        var insertedText: String {
            String(textAfter.dropFirst(textBefore.count))
        }
    }

    /// The travel each word takes, in points.
    static let wordTravel = 22.0

    /// The travel the first word takes on top of that, in points, so that a thumb that slips on the key
    /// takes none: together about a letter key on a phone. A word comes back half a stretch before the
    /// place where it went, so a finger at rest on that place does not flicker.
    static let headStart = 11.0

    /// The text before the caret with 0, 1, 2 … words gone, as far as the finger has come.
    private var texts: [String]
    private let textAfterTouchDown: String
    private var text: String
    private var wordCount = 0

    /// Whether a finger `travel` points to the left of where it went down, and `drift` above or below it,
    /// has started to slide.
    static func begins(at travel: Double, drift: Double) -> Bool {
        travel >= headStart + wordTravel && travel >= drift
    }

    /// `found`: the text before the caret as the touch found it. `left`: as its touch-down left it.
    init(found: String, left: String) {
        let deleted = found.hasPrefix(left) ? found.dropFirst(left.count) : ""
        texts = [!deleted.isEmpty && deleted.allSatisfy(BackspaceWord.canBeWrittenBack) ? found : left]
        textAfterTouchDown = left
        text = left
    }

    /// The finger is `travel` points to the left of where it went down. Returns what that writes, if anything.
    mutating func move(to travel: Double) -> Edit? {
        let wanted = Self.wordCount(at: travel, from: wordCount)
        while texts.count <= wanted, takeNextWord() {}
        let count = min(wanted, texts.count - 1)
        guard count != wordCount else { return nil }
        wordCount = count
        let textBefore = text
        text = texts[count]
        return Edit(textBefore: textBefore, textAfter: text)
    }

    /// Whether `reported`, what the host has before the caret, is a text this touch found or left there. A
    /// host may be some writes behind, may begin its report somewhere else, and in a web page holds the
    /// space at the end as `\u{00A0}`.
    func knows(_ reported: String?) -> Bool {
        let reported = Self.withPlainSpaces(reported ?? "")
        return ([textAfterTouchDown] + texts).map(Self.withPlainSpaces).contains { text in
            text.hasSuffix(reported) || reported.hasSuffix(text)
        }
    }

    /// How many words are gone at `travel` when `current` were before.
    private static func wordCount(at travel: Double, from current: Int) -> Int {
        let taken = Int(max(travel - headStart, 0) / wordTravel)
        let kept = Int(max(travel, 0) / wordTravel)
        return min(max(current, taken), kept)
    }

    /// Works out the text with one more word gone. False where the line starts: what stands before a line
    /// break could not be reached and brought back (`BackspaceWord.canBeWrittenBack`).
    private mutating func takeNextWord() -> Bool {
        var rest = texts[texts.count - 1]
        // The touch-down can have taken a whole step already, such as a word of one letter.
        repeat {
            guard let last = rest.last, BackspaceWord.canBeWrittenBack(last) else { return false }
            rest.removeLast(BackspaceWord.length(atEndOf: rest))
        } while rest.count >= textAfterTouchDown.count
        texts.append(rest)
        return true
    }

    private static func withPlainSpaces(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
    }
}
