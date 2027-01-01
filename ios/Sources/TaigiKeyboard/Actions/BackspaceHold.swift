// A held Backspace: what each repeat of the key and each move of the finger on it deletes, and how
// much of the text one step of whole-word deletion takes. Pure value logic — no KeyboardKit, no
// clock: the action handler feeds it the key's gestures with their times (`ActionHandler+Backspace`).

import Foundation

/// The Backspace key from touch-down to lift.
///
/// Touch-down deletes, the lift does not. From half a second on KeyboardKit repeats the key ten
/// times a second, and `repeatStep(at:takesWords:)` says what each repeat deletes: a character, and
/// once the key has been held for `wordDelay` a whole word.
///
/// A composition loses characters only, and the delete that empties it rests the key for
/// `compositionPause`. What stands before it in the document was finished earlier, and a finger
/// that clears a syllable is still down when the syllable is gone. Staying down through the pause
/// is meant for the document: there the hold starts over, with characters first.
///
/// A finger that slides to the left takes words by its travel instead (`BackspaceSlide`). The first of
/// the two decides the touch: one that has repeated does not slide, and one that slides does not repeat.
/// A slide is for the document only, so a touch that went down on a composition has none.
struct BackspaceHold: Equatable {
    /// What one repeat deletes.
    enum Step: Equatable {
        case nothing
        case character
        case word
    }

    /// How long the key is held before it deletes whole words, in seconds.
    static let wordDelay: TimeInterval = 2

    /// The least time between two words, in seconds: every second repeat takes one.
    static let minimumWordInterval: TimeInterval = 0.15

    /// How long the key rests after it emptied a composition, in seconds. Longer than the 0.5 s
    /// before KeyboardKit's first repeat, so that a finger about to lift has the time to.
    static let compositionPause: TimeInterval = 0.75

    /// A late report is told from a new one among this many edits: a second of repeats.
    private static let rememberedEditCount = 10

    private struct Touch: Equatable {
        /// Touch-down, or the delete that emptied the composition: `wordDelay` counts from it.
        var startTime: TimeInterval
        /// Repeats before this time delete nothing.
        var resumeTime: TimeInterval
        var lastWordTime: TimeInterval?
        var hasRepeated = false
        var slide: BackspaceSlide?
        var isInterrupted = false
        /// What the last edit in the document left before the caret.
        var textLeft: String?
        /// What the latest edits found there, oldest first.
        var textsFound: [String] = []
    }

    /// The finger on the key, or nil while there is none.
    private var touch: Touch?

    /// Whether a finger is on the key.
    var isTouched: Bool {
        touch != nil
    }

    /// The finger went down; the caller deletes.
    mutating func touchDown(at time: TimeInterval) {
        touch = Touch(startTime: time, resumeTime: time)
    }

    /// KeyboardKit repeated the key. A repeat can still arrive after the lift: it deletes nothing.
    /// `takesWords`: the caret is in the document, behind text the host reports.
    mutating func repeatStep(at time: TimeInterval, takesWords: Bool) -> Step {
        guard let current = touch, !current.isInterrupted, current.slide == nil, time >= current.resumeTime
        else { return .nothing }
        let deletesWord = takesWords && time - current.startTime >= Self.wordDelay
        if deletesWord {
            if let lastWordTime = current.lastWordTime, time - lastWordTime < Self.minimumWordInterval {
                return .nothing
            }
            touch?.lastWordTime = time
        }
        touch?.hasRepeated = true
        return deletesWord ? .word : .character
    }

    /// The finger is `travel` points to the left of where it went down, and `drift` points above or below it.
    /// Returns what that writes, if anything. `reported`: the text before the caret as the host has it now.
    /// Where the host has another text than the slide knows, the touch writes nothing more.
    mutating func slide(to travel: Double, drift: Double, reported: () -> String?) -> BackspaceSlide.Edit? {
        guard let current = touch, !current.isInterrupted, !current.hasRepeated else { return nil }
        var slide: BackspaceSlide
        if let started = current.slide {
            slide = started
        } else {
            guard BackspaceSlide.begins(at: travel, drift: drift),
                  let found = current.textsFound.first, let left = current.textLeft
            else { return nil }
            slide = BackspaceSlide(found: found, left: left)
        }
        guard let edit = slide.move(to: travel) else { return nil }
        guard slide.knows(reported()) else {
            touch?.isInterrupted = true
            return nil
        }
        touch?.slide = slide
        return edit
    }

    /// The last delete emptied the composition.
    mutating func compositionEmptied(at time: TimeInterval) {
        touch?.startTime = time
        touch?.resumeTime = time + Self.compositionPause
    }

    /// Another finger went down. Backspace may still be held, but what is typed now is not its to delete.
    mutating func interrupt() {
        touch?.isInterrupted = true
    }

    /// The finger lifted. Whether it had written anything after the touch-down.
    mutating func lift() -> Bool {
        defer { touch = nil }
        return touch.map { $0.hasRepeated || $0.slide != nil } ?? false
    }

    // MARK: - Text

    /// An edit of this touch in the document turned the text before the caret from `before` into `after`.
    mutating func noteEdit(before: String, after: String) {
        touch?.textLeft = after
        touch?.textsFound.append(before)
        if let count = touch?.textsFound.count, count > Self.rememberedEditCount {
            touch?.textsFound.removeFirst()
        }
    }

    /// The text before the caret, given what the host reports. A host reports late: for a moment
    /// it still has the text as an edit of this touch found it, or nothing once the field is empty.
    func textBeforeCaret(reported: String?) -> String? {
        guard let touch, let textLeft = touch.textLeft else { return reported }
        guard let reported, !touch.textsFound.contains(reported) else { return textLeft }
        return reported
    }
}

/// Whole-word deletion: the stretch before the caret that one step takes.
enum BackspaceWord {
    /// Hanji, Kana and emoji stand without spaces between their words: a step takes up to this many.
    static let unspacedCharacterCount = 2

    /// How many characters one step deletes from the end of `text`: the spaces there, the marks
    /// before them, and the word those marks follow. 0 only for an empty text.
    ///
    /// - A word keeps its hyphens and apostrophes: `tâi-gí`, `khì--ah` and `don't` are one each.
    /// - Of Hanji, Kana and emoji a step takes up to `unspacedCharacterCount`; of Bopomofo, a tone
    ///   mark with the letters before it.
    /// - A line break and an attachment are each a step of their own.
    static func length(atEndOf text: String) -> Int {
        var rest = Substring(text)
        drop(.space, from: &rest)
        switch rest.last.map(kind) {
        case .lineBreak, .attachment:
            return max(text.count - rest.count, 1)
        default:
            drop(.mark, from: &rest)
        }
        switch rest.last.map(kind) {
        case .word:
            drop(.word, from: &rest)
        case .bopomofo, .bopomofoTone:
            drop(.bopomofoTone, from: &rest)
            drop(.bopomofo, from: &rest)
        case .unspaced:
            drop(.unspaced, from: &rest, atMost: unspacedCharacterCount)
        default:
            break
        }
        return text.count - rest.count
    }

    /// Whether typing `character` puts it back as it was. An attachment cannot be typed, and a typed line
    /// break can send the message.
    static func canBeWrittenBack(_ character: Character) -> Bool {
        switch kind(of: character) {
        case .lineBreak, .attachment: false
        default: true
        }
    }

    private enum Kind {
        case space
        case lineBreak
        /// An image or a file in rich text.
        case attachment
        case word
        case bopomofo
        case bopomofoTone
        case unspaced
        /// Punctuation, symbols and anything else.
        case mark
    }

    private static func drop(_ kind: Kind, from text: inout Substring, atMost limit: Int = .max) {
        var count = 0
        while count < limit, let last = text.last, self.kind(of: last) == kind {
            text.removeLast()
            count += 1
        }
    }

    private static func kind(of character: Character) -> Kind {
        if character.isNewline {
            return .lineBreak
        }
        if character.isWhitespace {
            return .space
        }
        switch character.unicodeScalars.first?.value ?? 0 {
        case 0xFFFC:
            return .attachment
        case 0x3100 ... 0x312F, 0x31A0 ... 0x31BF:
            // The dot over a final consonant is a tone mark (tone 8).
            return character.unicodeScalars.count > 1 ? .bopomofoTone : .bopomofo
        // ˆ ˇ ˊ ˋ ˙ ˪ ˫, as `engine/phonetics/src/tps.rs` writes them.
        case 0x02C6, 0x02C7, 0x02CA, 0x02CB, 0x02D9, 0x02EA, 0x02EB:
            return .bopomofoTone
        default:
            break
        }
        if EnglishWordEdit.isWordCharacter(character) {
            return .word
        }
        let isEmoji = character.unicodeScalars.contains { scalar in
            scalar.properties.isEmojiPresentation || scalar.value == 0xFE0F
        }
        if isEmoji || character.isEastAsian && (character.isLetter || character.isNumber) {
            return .unspaced
        }
        return .mark
    }
}
