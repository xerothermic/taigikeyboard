// What the engine cannot know by itself of the letters being composed in Taigi. Foundation only.

import Foundation

/// TL / POJ. The engine weighs what the letters of a composition may have been meant to write: the Taigi they
/// spell, Taigi whose keys were hit beside the ones meant, an English word (`docs/engine/touch.md`). Where the
/// fingers came down for them, and which English word stands right before them in the document, it learns from
/// here. Main thread only.
final class PendingLetters {
    /// What letters being composed go on with in the document, where no word has been picked in front of them.
    enum Front: Equatable {
        /// Nothing: they begin a word.
        case nothing
        /// A letter right before them: `ed` behind `check`.
        case letters
        /// What Backspace left of the English word written last: `o` behind the `hell` of `helli`.
        case restOfLastWord
    }

    private let typedTouches: TypedTouches
    private let textBeforeCaret: () -> String
    private let isEnglishCorrected: () -> Bool
    private let isTaigiCorrected: () -> Bool

    /// The word the last commit ended in, if that was an English one.
    var lastWord: String?
    /// The English word right before the composition, empty when there is none.
    private(set) var wordBefore = ""
    /// What the composition goes on with.
    private(set) var front = Front.nothing

    /// `textBeforeCaret`: that of the document while nothing is composed. `isEnglishCorrected`: whether an English
    /// word may be written in place of letters that are nearly it, `isTaigiCorrected`: another Taigi spelling.
    init(
        typedTouches: TypedTouches,
        textBeforeCaret: @escaping () -> String,
        isEnglishCorrected: @escaping () -> Bool,
        isTaigiCorrected: @escaping () -> Bool,
    ) {
        self.typedTouches = typedTouches
        self.textBeforeCaret = textBeforeCaret
        self.isEnglishCorrected = isEnglishCorrected
        self.isTaigiCorrected = isTaigiCorrected
    }

    /// The English word before the caret while nothing is composed, where spaces alone part the two; else empty.
    var wordBeforeCaret: String {
        guard let lastWord else { return "" }
        let fragment = EnglishWordEdit.fragment(before: textBeforeCaret())
        return fragment.word == lastWord && EnglishWordEdit.takesNextWords(fragment) ? lastWord : ""
    }

    /// A composition begins, and nothing of it is in the document yet.
    func compositionBegins() {
        wordBefore = wordBeforeCaret
        let fragment = EnglishWordEdit.fragment(before: textBeforeCaret())
        front = if fragment.isWordFinished || fragment.word.last?.isASCII != true {
            .nothing
        } else if let lastWord, lastWord != fragment.word, lastWord.hasPrefix(fragment.word) {
            .restOfLastWord
        } else {
            .letters
        }
    }

    /// A word has been picked, and the letters behind it are being composed still: they go on with that one.
    func wordPicked() {
        front = .nothing
    }

    /// The letters being composed were `before` and are `after` now.
    func lettersChanged(from before: String, to after: String) {
        typedTouches.composed(after, after: before)
    }

    /// The `letters` being composed as the engine is to read them. `readings`: what the swipe that wrote the
    /// last of them may mean, empty where none did.
    func pendingWord(
        _ letters: String,
        swiped readings: [RustEngineBridge.TouchReading],
    ) -> RustEngineBridge.PendingWord {
        // A space at either end only keeps words apart (`SwipedTail.separator`).
        let typed = letters.drop { $0 == " " }
        let tail = typed.suffix(typed.reversed().prefix { $0 == " " }.count)
        return RustEngineBridge.PendingWord(
            origin: readings.isEmpty
                ? .typed(
                    typedTouches.word(String(typed.dropLast(tail.count)), before: String(tail)),
                    previousWord: wordBefore,
                )
                : .swiped(readings),
            isEnglishCorrected: isEnglishCorrected(),
            isTaigiCorrected: isTaigiCorrected(),
        )
    }
}
