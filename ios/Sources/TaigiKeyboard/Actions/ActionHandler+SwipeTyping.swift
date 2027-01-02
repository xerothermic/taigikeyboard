// ActionHandler extension: writes the word a swipe likely means and keeps what else it may mean for the
// candidate strip.

import Foundation
import KeyboardKit
import UIKit

extension ActionHandler {
    /// Writes the word `path` likely means, given the word before it; nothing when it means none.
    func writeSwipe(_ path: SwipePath) {
        writeSwipedWords(swipeReader.finish(path))
    }

    /// What the engine is asked about a swipe that has come as far as `path`.
    func swipeQuestion(about path: SwipePath) -> RustEngineBridge.SwipeQuestion {
        RustEngineBridge.SwipeQuestion(
            path: path,
            previousWord: settings.inputMode == .english
                ? englishWordBeforeSwipe()
                : composingManager.englishWordBeforeSwipe,
            composition: composingManager.rawInput,
            takenBack: takenBackSwipes,
            limit: 1 + SwipeAlternatives.maxCount,
            config: RustEngineBridge.continuousAppConfig(settings),
            generation: composingManager.currentGeneration,
        )
    }

    /// A word a swipe under way may mean, as it will be written.
    func shownSwipeWord(_ reading: RustEngineBridge.TouchReading) -> String {
        let text = SwipeTypingText.cased(reading.word, as: keyboardContext.keyboardCase.asLetterCase)
        return settings.inputMode == .poj && !reading.isEnglish ? settings.pojMarkerOptions.rendered(text) : text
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

    /// Writes the likeliest word of a swipe and keeps the others. `readings` are those the engine finds
    /// worth showing, likeliest first.
    func writeSwipedWords(_ readings: [RustEngineBridge.TouchReading]) {
        guard let best = readings.first else {
            logger.debug("[SWIPE] no word")
            return
        }
        if settings.inputMode == .english {
            writeSwipedEnglishWord(best.word, words: readings.map(\.word))
        } else {
            composeSwipedWord(best, among: readings)
        }
        logger.debug("[SWIPE] wrote wordLength=\(best.word.count) readingCount=\(readings.count)")
    }

    /// Taigi: the word goes into the pre-edit under the keyboard's case as one event, a space apart from
    /// the word in front of it. The candidates that come with it hold the words of the other readings as
    /// well (`ComposingManager.appendSwipedWord`). A Backspace pressed next takes it out again
    /// (`takeBackSwipedText`).
    private func composeSwipedWord(
        _ best: RustEngineBridge.TouchReading,
        among readings: [RustEngineBridge.TouchReading],
    ) {
        let letterCase = keyboardContext.keyboardCase.asLetterCase
        TraceContext.with(TraceId.next()) {
            performInputEvent {
                if !composingManager.isComposing, nextWordController.isShowing {
                    nextWordController.clearDisplay()
                }
                let front = beginWord(isEnglish: best.isEnglish) {
                    composingManager.appendSwipedWord(readings.map { reading in
                        RustEngineBridge.TouchReading(
                            word: SwipeTypingText.cased(reading.word, as: letterCase),
                            probability: reading.probability,
                            isEnglish: reading.isEnglish,
                        )
                    })
                }
                noteSwipedText(
                    composingManager.isComposing
                        ? SwipedText.typed(before: front, after: composingManager.rawInput)
                        : nil,
                    of: best.word,
                    keepsArmBefore: false,
                )
            }
        }
        spendSingleShift()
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
                let typedWordSubstitution = hasLeadingSpace ? pendingEnglishSubstitution() : nil
                let typedWord = hasLeadingSpace ? endedEnglishWord(replacedBy: typedWordSubstitution) : nil
                let typedWordEdit = typedWordSubstitution
                    .map { EnglishWordEdit.edit(from: $0.typed, to: $0.written) }
                let typedWordRest = typedWordEdit?.insertText ?? ""
                let written = writeEnglishWord(
                    typedWordRest + (hasLeadingSpace ? " " : "") + best,
                    over: typedWordEdit?.deleteCount ?? 0,
                    appendsSpace: hasTrailingSpace,
                )
                let swiped = String(written.dropFirst(typedWordRest.count))
                noteSwipedText(.document(swiped), of: word, keepsArmBefore: !swiped.hasPrefix(" "))
                noteFinishedEnglishWords([typedWord, .written(best)])
            }
        }
        // Then the case follows the text.
        spendSingleShift()
        syncEnglishKeyboardCase()
        swipeAlternatives.current = SwipeAlternatives(
            words: words.map { SwipeTypingText.cased($0, as: letterCase) },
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
        guard let picked = current.picking(pick),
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
                noteFinishedEnglishWords([.written(pick)])
            }
        }
        swipeAlternatives.current = picked
        keyboardController?.performAutocomplete()
        logger.debug("[SWIPE] picked alternative wordLength=\(pick.count)")
    }
}
