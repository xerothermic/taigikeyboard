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

    /// What the engine is asked about a swipe that has come as far as `path`, with what the other thumb has drawn and
    /// tapped when both may write one word. The text says nothing about one that goes into the search for an emoji.
    func swipeQuestion(about path: SwipePath) -> RustEngineBridge.SwipeQuestion {
        let isSearching = emojiSearch.isOpen
        let standing = standingTextOfOneWord
        return RustEngineBridge.SwipeQuestion(
            path: path,
            previousWord: isSearching ? "" : englishWordBeforeSwipe(over: standing),
            composition: isSearching ? "" : composingManager.rawInput,
            takenBack: isSearching ? [] : swipeTouches.place?.takenBack ?? takenBackSwipes,
            limit: 1 + SwipeAlternatives.maxCount,
            config: RustEngineBridge.continuousAppConfig(settings),
            generation: composingManager.currentGeneration,
            thumbs: standing.flatMap { RustEngineBridge.SwipeQuestion.Thumbs(swipeTouches, standingText: $0.text) },
        )
    }

    /// A word a swipe under way may mean, as it will be written. `isFirst`: of the words of the swipe; the ones after it
    /// begin no sentence.
    func shownSwipeWord(_ reading: RustEngineBridge.TouchReading, isFirst: Bool) -> String {
        let letterCase = (swipeTouches.place ?? placeOfNextWord).letterCase
        let text = SwipeTypingText.cased(reading.word, as: isFirst || letterCase == .capsLocked ? letterCase : .lowercased)
        return settings.inputMode == .poj && !reading.isEnglish ? settings.pojMarkerOptions.rendered(text) : text
    }

    /// The English word a swipe written now comes after: a typed one as Space would leave it, for the swipe writes
    /// the space behind it. One that takes the place of `standing` comes after the word before that.
    private func englishWordBeforeSwipe(over standing: StandingText?) -> String {
        guard settings.inputMode == .english else {
            return composingManager.englishWordBeforeSwipe(over: standing?.text ?? "")
        }
        if let standing, !standing.text.isEmpty {
            return SwipeTypingText.previousWord(textBeforeCaret: standing.textBefore)
        }
        var text = controllerContext.textDocumentProxy.documentContextBeforeInput ?? ""
        if let typedWord = pendingEnglishSubstitution() {
            text = text.dropLast(typedWord.typed.count) + typedWord.written
        }
        return SwipeTypingText.previousWord(textBeforeCaret: text)
    }

    /// Writes the likeliest word of a swipe and keeps the others. `readings` are those the engine finds
    /// worth showing, likeliest first. The word begins at `place`, by default here, and takes the place of
    /// `standingText`, the last thing before the caret.
    func writeSwipedWords(
        _ readings: [RustEngineBridge.TouchReading],
        at place: SwipeTouches.Place? = nil,
        over standingText: String = "",
    ) {
        guard let best = readings.first else {
            logger.debug("[SWIPE] no word")
            return
        }
        if emojiSearch.isOpen {
            emojiSearch.addSwipedWord(best.word)
            spendSingleShift()
            return
        }
        let place = place ?? placeOfNextWord
        if settings.inputMode == .english {
            writeSwipedEnglishWord(best.word, words: readings.map(\.word), at: place, over: standingText)
        } else {
            composeSwipedWord(readings, at: place, over: standingText)
        }
        logger.debug("[SWIPE] wrote wordLength=\(best.word.count) readingCount=\(readings.count)")
    }

    /// Taigi: the word goes into the pre-edit under the keyboard's case as one event, a space apart from
    /// the word in front of it. The candidates that come with it hold the words of the other readings as
    /// well (`ComposingManager.appendSwipedWord`). A Backspace pressed next takes it out again
    /// (`takeBackSwipedText`).
    private func composeSwipedWord(
        _ readings: [RustEngineBridge.TouchReading],
        at place: SwipeTouches.Place,
        over standingText: String,
    ) {
        guard let best = readings.first else { return }
        let readings = readings.map { reading in
            RustEngineBridge.TouchReading(
                word: SwipeTypingText.cased(reading.word, as: place.letterCase),
                probability: reading.probability,
                isEnglish: reading.isEnglish,
            )
        }
        TraceContext.with(TraceId.next()) {
            performInputEvent {
                if !composingManager.isComposing, nextWordController.isShowing {
                    nextWordController.clearDisplay()
                }
                let front = put(readings, isEnglish: best.isEnglish, over: standingText)
                noteSwipedText(
                    composingManager.isComposing
                        ? SwipedText.typed(before: front, after: composingManager.rawInput)
                        : nil,
                    of: best.word,
                    takenBackBefore: place.takenBack,
                    keepsArmBefore: false,
                    replacesSwipe: !standingText.isEmpty,
                )
            }
        }
        spendSingleShift()
    }

    /// Writes what a swipe may mean in place of `standingText`. Returns the letters still waiting in front of it.
    private func put(
        _ readings: [RustEngineBridge.TouchReading],
        isEnglish: Bool,
        over standingText: String,
    ) -> String {
        let front = String(composingManager.rawInput.dropLast(standingText.count))
        // A word whose touches wrote something began there, and what is in front of it was picked then. Only a Taigi
        // word may still wait in front of a Taigi one.
        if !standingText.isEmpty, !isEnglish || front.isEmpty {
            composingManager.replaceEnd(standingText, withSwipedWord: readings)
            return front
        }
        if !standingText.isEmpty {
            composingManager.dropEnd(standingText)
        }
        return beginWord(isEnglish: isEnglish) {
            composingManager.appendSwipedWord(readings)
        }
    }

    /// English: the word goes straight to the document under the keyboard's case, with a space
    /// before it when it would run into the text there, which ends a typed word as a pressed one
    /// does (`pendingEnglishSubstitution`). After it comes the keyboard's own space,
    /// as after an English pick (`writeEnglishWord`), unless the text after the caret already
    /// spaces it. The alternatives hold while the word is still the one before the caret
    /// (`EnglishAutocompleteService`). A Backspace pressed next takes the word and the spaces
    /// written with it back (`takeBackSwipedText`).
    private func writeSwipedEnglishWord(
        _ word: String,
        words: [String],
        at place: SwipeTouches.Place,
        over standingText: String,
    ) {
        let best = SwipeTypingText.cased(word, as: place.letterCase)
        TraceContext.with(TraceId.next()) {
            performInputEvent {
                let proxy = controllerContext.textDocumentProxy
                let textBeforeCaret = proxy.documentContextBeforeInput
                let isReplacing = !standingText.isEmpty
                // With the space that the keyboard has written behind it.
                let standingCount = isReplacing && HostTextWriter.isSpaceOrOwnNbsp(textBeforeCaret?.last)
                    ? standingText.count + 1
                    : standingText.count
                let hasLeadingSpace = !isReplacing && SwipeTypingText.needsLeadingSpace(textBeforeCaret: textBeforeCaret)
                let hasTrailingSpace = SwipeTypingText.needsTrailingSpace(
                    textAfterCaret: proxy.documentContextAfterInput,
                )
                let typedWordSubstitution = hasLeadingSpace && !hasWrittenInThisTurn
                    ? pendingEnglishSubstitution()
                    : nil
                let typedWord = hasLeadingSpace ? endedEnglishWord(replacedBy: typedWordSubstitution) : nil
                let typedWordEdit = typedWordSubstitution
                    .map { EnglishWordEdit.edit(from: $0.typed, to: $0.written) }
                let typedWordRest = typedWordEdit?.insertText ?? ""
                let written = writeEnglishWord(
                    typedWordRest + (hasLeadingSpace ? " " : "") + best,
                    over: typedWordEdit?.deleteCount ?? standingCount,
                    appendsSpace: hasTrailingSpace,
                )
                let swiped = String(written.dropFirst(typedWordRest.count))
                noteSwipedText(
                    .document(swiped),
                    of: word,
                    takenBackBefore: place.takenBack,
                    keepsArmBefore: !swiped.hasPrefix(" "),
                    replacesSwipe: isReplacing,
                )
                noteFinishedEnglishWords([typedWord, .written(best)])
            }
        }
        // Then the case follows the text.
        spendSingleShift()
        syncEnglishKeyboardCase()
        swipeAlternatives.current = SwipeAlternatives(
            words: words.map { SwipeTypingText.cased($0, as: place.letterCase) },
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
