// ActionHandler extension: has the engine read a swipe, writes the word it likely means and swaps
// in one of its alternatives from the candidate strip.

import Foundation
import KeyboardKit
import UIKit

extension ActionHandler {
    /// Writes the word `path` likely means, given the word before it; nothing when it means none.
    func writeSwipe(_ path: SwipePath) {
        writeSwipedWords(RustEngineBridge.readSwipe(
            path,
            previousWord: settings.inputMode == .english ? englishWordBeforeSwipe() : "",
            takenBack: takenBackSwipes,
            limit: 1 + SwipeAlternatives.maxCount,
            nowMs: Int64(Date().timeIntervalSince1970 * 1000),
            settings: settings,
            generation: composingManager.currentGeneration,
        ))
    }

    /// The word a swipe written now comes after: a typed one as Space would leave it, for the swipe writes
    /// the space behind it.
    private func englishWordBeforeSwipe() -> String {
        var text = controllerContext.textDocumentProxy.documentContextBeforeInput ?? ""
        if let typedWord = pendingEnglishSubstitution() {
            text = text.dropLast(typedWord.typed.count) + typedWord.written
        }
        return SwipeTypingText.previousWord(textBeforeCaret: text)
    }

    /// Writes the likeliest word of a swipe and keeps the others as alternatives. `readings` are those
    /// the engine finds worth showing, likeliest first.
    func writeSwipedWords(_ readings: [RustEngineBridge.TouchReading]) {
        guard let best = readings.first else {
            logger.debug("[SWIPE] no word")
            return
        }
        if settings.inputMode == .english {
            writeSwipedEnglishWord(best.word, words: readings.map(\.word))
        } else {
            writeSwipedTaigiWord(best.word, words: readings.map(\.word))
        }
        logger.debug("[SWIPE] wrote wordLength=\(best.word.count) readingCount=\(readings.count)")
    }

    /// Taigi: the word goes into the pre-edit under the keyboard's case as one event, which leaves
    /// the engine as typing its letters one by one would. The alternatives hold while the pre-edit
    /// stays as the swipe left it, and a Backspace pressed next takes the swiped letters out of it
    /// (`takeBackSwipedText`).
    private func writeSwipedTaigiWord(_ best: String, words: [String]) {
        let letters = SwipeTypingText.cased(best, as: keyboardContext.keyboardCase.asLetterCase)
        TraceContext.with(TraceId.next()) {
            performInputEvent {
                let rawInputBefore = composingManager.rawInput
                if composingManager.isComposing {
                    composingManager.appendCharacter(letters)
                } else {
                    if nextWordController.isShowing {
                        nextWordController.clearDisplay()
                    }
                    composingManager.startComposing(with: letters)
                }
                noteSwipedText(
                    composingManager.isComposing
                        ? SwipedText.typed(before: rawInputBefore, after: composingManager.rawInput)
                        : nil,
                    of: best,
                    keepsArmBefore: false,
                )
            }
        }
        resetSingleShift()
        swipeAlternatives.current = SwipeAlternatives(words: words, anchor: composingManager.rawInput)
        keyboardController?.performAutocomplete()
    }

    /// Reset single-shift (preserve Caps Lock), as a typed letter does.
    private func resetSingleShift() {
        if keyboardContext.keyboardCase == .uppercased {
            keyboardContext.keyboardCase = .lowercased
        }
    }

    /// English: the word goes straight to the document under the keyboard's case, with a space
    /// before it when it would run into the text there, which ends a typed word as a pressed one
    /// does (`pendingEnglishSubstitution`). After it comes the keyboard's own space,
    /// as after an English pick (`writeEnglishWord`), unless the text after the caret already
    /// spaces it. The alternatives hold while the word is still the one before the caret
    /// (`EnglishAutocompleteService`). A Backspace pressed next takes the word and the spaces
    /// written with it back (`takeBackSwipedText`).
    private func writeSwipedEnglishWord(_ word: String, words: [String]) {
        let letterCase = keyboardContext.keyboardCase.asLetterCase
        let best = SwipeTypingText.cased(word, as: letterCase)
        TraceContext.with(TraceId.next()) {
            performInputEvent {
                let proxy = controllerContext.textDocumentProxy
                let hasLeadingSpace = SwipeTypingText.needsLeadingSpace(
                    textBeforeCaret: proxy.documentContextBeforeInput,
                )
                let hasTrailingSpace = SwipeTypingText.needsTrailingSpace(
                    textAfterCaret: proxy.documentContextAfterInput,
                )
                let typedWordEdit = (hasLeadingSpace ? pendingEnglishSubstitution() : nil)
                    .map { EnglishWordEdit.edit(from: $0.typed, to: $0.written) }
                let typedWordRest = typedWordEdit?.insertText ?? ""
                let written = writeEnglishWord(
                    typedWordRest + (hasLeadingSpace ? " " : "") + best,
                    over: typedWordEdit?.deleteCount ?? 0,
                    appendsSpace: hasTrailingSpace,
                )
                let swiped = String(written.dropFirst(typedWordRest.count))
                noteSwipedText(.document(swiped), of: word, keepsArmBefore: !swiped.hasPrefix(" "))
            }
        }
        // Then the case follows the text.
        resetSingleShift()
        syncEnglishKeyboardCase()
        swipeAlternatives.current = SwipeAlternatives(
            words: words.map { SwipeTypingText.cased($0, as: letterCase) },
            anchor: best,
        )
        keyboardController?.performAutocomplete()
    }

    /// English: a tap on a swipe alternative. The swiped word before the caret, with the space
    /// after it when there is one, gives way to the pick, and that space comes back as much the
    /// keyboard's own as it was; the swiped word is then offered where the pick was. A tap on
    /// the word itself (the strip's first cell) keeps it. Nothing is written when the text
    /// before the caret is no longer the swiped word (a stale strip).
    func pickEnglishSwipeAlternative(_ pick: String) {
        guard let current = swipeAlternatives.current, pick != current.word else { return }
        let proxy = controllerContext.textDocumentProxy
        guard current.alternatives(at: current.word).contains(pick),
              let swap = SwipeTypingText.swap(of: current.word, textBeforeCaret: proxy.documentContextBeforeInput)
        else {
            swipeAlternatives.current = nil
            keyboardController?.performAutocomplete()
            return
        }
        TraceContext.with(TraceId.next()) {
            performInputEvent {
                let isOwnSpace = swap.hasTrailingSpace && wasEnglishAutoSpaceArmedAtEventStart
                let typedSpace = swap.hasTrailingSpace && !isOwnSpace ? " " : ""
                writeEnglishWord(pick + typedSpace, over: swap.deleteCount, appendsSpace: isOwnSpace)
            }
        }
        swipeAlternatives.current = current.picking(pick, anchor: pick)
        keyboardController?.performAutocomplete()
        logger.debug("[SWIPE] picked alternative wordLength=\(pick.count)")
    }

    /// Taigi: a tap on a swipe alternative. The pick takes the place of the swiped word's letters
    /// in the pre-edit, in the case they stand in; the swiped word is then offered where the pick
    /// was. Nothing happens when the pre-edit is no longer what the swipe left (a stale strip).
    func pickTaigiSwipeAlternative(_ pick: String) {
        let rawInput = composingManager.rawInput
        guard let current = swipeAlternatives.current, current.alternatives(at: rawInput).contains(pick) else {
            swipeAlternatives.current = nil
            keyboardController?.performAutocomplete()
            return
        }
        TraceContext.with(TraceId.next()) {
            performInputEvent {
                let swiped = String(rawInput.suffix(current.word.count))
                let letters = EnglishWordEdit.matchingCase(pick, typed: swiped)
                // The pick goes in before the swiped letters leave: a pre-edit emptied and filled
                // again in one event reaches the host as typed text (`HostTextWriter`).
                composingManager.appendCharacter(letters)
                composingManager.editBeforeSuffix(letters) {
                    for _ in swiped {
                        composingManager.deleteBackward()
                    }
                }
            }
        }
        swipeAlternatives.current = current.picking(pick, anchor: composingManager.rawInput)
        keyboardController?.performAutocomplete()
        logger.debug("[SWIPE] picked alternative wordLength=\(pick.count)")
    }
}
