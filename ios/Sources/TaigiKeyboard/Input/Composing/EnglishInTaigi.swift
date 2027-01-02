// English Words in Taigi: what the engine cannot know by itself of letters being composed that may be an
// English word. Foundation only.

import Foundation

/// TL / POJ. The engine weighs the letters of a composition as Taigi against the English word they may be
/// (`docs/engine/touch.md` § English among Taigi). Where the fingers came down for them, and which English
/// word stands right before them in the document, it learns from here. Main thread only.
final class EnglishInTaigi {
    /// What letters being composed go on with in the document.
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
    private let isCorrecting: () -> Bool

    /// The word the last commit ended in, if that was an English one.
    var lastWord: String?
    /// The English word right before the composition, empty when there is none.
    private(set) var wordBefore = ""
    /// What the composition goes on with.
    private(set) var front = Front.nothing

    /// `textBeforeCaret`: that of the document while nothing is composed. `isCorrecting`: whether a word may
    /// be written in place of letters that are nearly it.
    init(
        typedTouches: TypedTouches,
        textBeforeCaret: @escaping () -> String,
        isCorrecting: @escaping () -> Bool,
    ) {
        self.typedTouches = typedTouches
        self.textBeforeCaret = textBeforeCaret
        self.isCorrecting = isCorrecting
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

    /// The letters being composed were `before` and are `after` now.
    func lettersChanged(from before: String, to after: String) {
        typedTouches.composed(after, after: before)
    }

    /// The `letters` being composed as the engine is to read them in English. `readings`: what the swipe that
    /// wrote the last of them may mean, empty where none did.
    func pendingWord(
        _ letters: String,
        swiped readings: [RustEngineBridge.TouchReading],
    ) -> RustEngineBridge.PendingWord {
        RustEngineBridge.PendingWord(
            origin: readings.isEmpty
                ? .typed(typedTouches.word(letters), previousWord: wordBefore)
                : .swiped(readings),
            isCorrected: isCorrecting(),
        )
    }
}
