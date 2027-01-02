// ActionHandler extension: the English words the user finishes, for the keyboard to learn from. Which of them
// it takes, and after how many uses, is the engine's to say (`docs/engine/touch.md`); here it is seen how a
// word came to stand in the text, and whether it was left standing.

import Foundation
import KeyboardKit
import UIKit

extension ActionHandler {
    /// What an event did that the keyboard may learn from, once the next event shows that it was meant.
    enum LearningMark {
        /// It finished these words: they count when the next event leaves them standing.
        case finished([RustEngineBridge.FinishedWord])
        /// It brought back these letters, which the keyboard had gone on with: to end them there is to choose
        /// them.
        case broughtBack(String)
    }

    /// The word before the caret, which ends now: what the keyboard writes in its place (`substitution`), else
    /// the letters of the user, brought back just now or typed. Nil for what was there before or is no word,
    /// such as part of an address.
    func endedEnglishWord(replacedBy substitution: EnglishWordEdit.Substitution?) -> RustEngineBridge.FinishedWord? {
        if let substitution {
            return .written(substitution.written)
        }
        guard let text = controllerContext.textDocumentProxy.documentContextBeforeInput,
              let word = EnglishWordEdit.wordFinishedBySpace(textBeforeCaret: text)
        else { return nil }
        let textBefore = String(text.dropLast(word.count))
        if case .broughtBack(word) = learningMarkAtEventStart {
            return ownEnglishWord(word, .chosen, behind: textBefore)
        }
        return typedTouches.hasTyped(word) ? ownEnglishWord(word, .typed, behind: textBefore) : nil
    }

    /// `word`, which stands behind `textBefore` as the user wrote it.
    func ownEnglishWord(
        _ word: String,
        _ finish: Taigi_Engine_WordFinish,
        behind textBefore: String,
    ) -> RustEngineBridge.FinishedWord {
        let capitalizesWords = controllerContext.textDocumentProxy.autocapitalizationType == .words
        return RustEngineBridge.FinishedWord(
            word: typedTouches.word(word),
            previousWord: SwipeTypingText.previousWord(textBeforeCaret: textBefore),
            knownAs: englishService?.knownSpelling(atEndOf: textBefore + word),
            finish: finish,
            // Who switched auto-capitalisation off still begins a sentence with a capital.
            isCapitalGiven: Self.englishStartsCapitalized(
                textBeforeCaret: textBefore,
                autocapitalizationType: capitalizesWords ? .words : .sentences,
            ),
        )
    }

    /// The event finished `words`. Nothing is learned in a field that takes no auto-correction or wants
    /// capitals throughout, nor before the keyboard has the words to tell a new one by.
    func noteFinishedEnglishWords(_ words: [RustEngineBridge.FinishedWord?]) {
        let words = words.compactMap(\.self)
        guard !words.isEmpty, TouchReadingData.isEnglishReady, isEnglishAutocorrectionAllowed,
              controllerContext.textDocumentProxy.autocapitalizationType != .allCharacters
        else { return }
        learningMark = .finished(words)
    }

    /// `text` is typed right behind the mark that ended a word: that was no word but the beginning of an
    /// address (`example.com`) or an abbreviation.
    func forgetEnglishWord(continuedBy text: String) {
        guard !EnglishWordEdit.endsWord(text), typedTouches.lastCharacter?.isWhitespace == false else { return }
        learningMarkAtEventStart = nil
    }

    /// The words the last event finished are meant: they count now.
    func learnFinishedEnglishWords() {
        learn(from: learningMark)
        learningMark = nil
    }

    /// Whether the next event finds the words that `mark` finished left alone: not when the user has selected
    /// text to type over, or has gone back into a word to mend it.
    func isLeftAlone(_ mark: LearningMark) -> Bool {
        guard case let .finished(words) = mark else { return true }
        let proxy = controllerContext.textDocumentProxy
        // What ends a word is a space or a mark, and with some marks both.
        let length = words.reduce(0) { $0 + $1.word.text.count + 2 }
        return (proxy.selectedText ?? "").isEmpty && !typedTouches.isCaretBack(
            into: length,
            textBefore: proxy.documentContextBeforeInput ?? "",
            textAfter: proxy.documentContextAfterInput ?? "",
        )
    }

    /// The words that `mark` finished, if any, have been left standing.
    func learn(from mark: LearningMark?) {
        guard case let .finished(words) = mark else { return }
        words.forEach(learnEnglishWord)
    }
}
