// ActionHandler extension: writes the words a swipe decoded to (`SwipeDecoder`) and swaps in
// one of its alternatives from the candidate strip.

import Foundation
import KeyboardKit
import UIKit

extension ActionHandler {
    /// Writes the best word of a swipe and keeps the others as alternatives. `words` are
    /// lower-case, best first, never empty when this is reached with a decoded swipe.
    func writeSwipedWords(_ words: [String]) {
        guard let best = words.first else { return }
        if settings.inputMode == .english {
            writeSwipedEnglishWords(words)
        } else {
            writeSwipedTaigiWord(best, alternatives: words)
        }
        logger.debug("[SWIPE] wrote wordLength=\(best.count) wordCount=\(words.count)")
    }

    /// Taigi: the word's letters go into the pre-edit through the same path as key taps, so the
    /// engine's candidates, the shift state and next-word clearing behave as if it had been
    /// tapped. The alternatives hold while the pre-edit stays as the swipe left it, and a
    /// Backspace pressed next takes the swiped letters out of it (`takeBackSwipedText`).
    private func writeSwipedTaigiWord(_ best: String, alternatives words: [String]) {
        let rawInputBefore = composingManager.rawInput
        for letter in best {
            performRelease(of: .character(String(letter)))
        }
        // After the last letter's event: the next event is the one that may take the swipe back.
        noteSwipedText(
            composingManager.isComposing
                ? SwipedText.typed(before: rawInputBefore, after: composingManager.rawInput)
                : nil,
            keepsArmBefore: false,
        )
        swipeAlternatives.current = SwipeAlternatives(words: words, anchor: composingManager.rawInput)
        if swipeAlternatives.current != nil {
            keyboardController?.performAutocomplete()
        }
    }

    /// English: the word goes straight to the document under the keyboard's case, with a space
    /// before it when it would run into the text there. After it comes the keyboard's own
    /// space under the rule of an English pick (`appendAutoSpaceIfEarned`: Auto-Space is on),
    /// unless the text after the caret already spaces it; the next punctuation key swaps with
    /// that space and a Space press is taken up by it. The alternatives hold while the word is
    /// still the one before the caret (`EnglishAutocompleteService`). A Backspace pressed next
    /// takes the word and the spaces written with it back (`takeBackSwipedText`).
    private func writeSwipedEnglishWords(_ words: [String]) {
        let letterCase = keyboardContext.keyboardCase.asLetterCase
        let cased = words.map { SwipeTypingText.cased($0, as: letterCase) }
        guard let best = cased.first else { return }
        TraceContext.with(TraceId.next()) {
            performInputEvent {
                let proxy = controllerContext.textDocumentProxy
                let hasLeadingSpace = SwipeTypingText.needsLeadingSpace(
                    textBeforeCaret: proxy.documentContextBeforeInput,
                )
                if hasLeadingSpace {
                    hostText.insert(" ")
                }
                hostText.insert(best)
                let hasTrailingSpace = Self.shouldAppendAutoSpace(
                    isAutoSpaceEnabled: settings.isAutoSpaceEnabled,
                    documentText: best,
                ) && SwipeTypingText.needsTrailingSpace(textAfterCaret: proxy.documentContextAfterInput)
                appendAutoSpace(ifEarned: hasTrailingSpace)
                let swiped = SwipedText.written(
                    word: best,
                    hasLeadingSpace: hasLeadingSpace,
                    hasTrailingSpace: hasTrailingSpace,
                )
                noteSwipedText(swiped, keepsArmBefore: !hasLeadingSpace)
            }
        }
        // Reset single-shift (preserve Caps Lock), as a typed letter does.
        if keyboardContext.keyboardCase == .uppercased {
            keyboardContext.keyboardCase = .lowercased
        }
        swipeAlternatives.current = SwipeAlternatives(words: cased, anchor: best)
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
                for _ in 0 ..< swap.deleteCount {
                    hostText.deleteBackward()
                }
                hostText.insert(pick)
                if swap.hasTrailingSpace, isAutoSpaceSwapArmed {
                    appendAutoSpace(ifEarned: true)
                } else if swap.hasTrailingSpace {
                    hostText.insert(" ")
                }
            }
        }
        swipeAlternatives.current = current.picking(pick, anchor: pick)
        keyboardController?.performAutocomplete()
        logger.debug("[SWIPE] picked alternative wordLength=\(pick.count)")
    }

    /// Taigi: a tap on a swipe alternative. The swiped word's letters leave the pre-edit and
    /// the pick's are typed in their place; the swiped word is then offered where the pick was.
    /// Nothing happens when the pre-edit is no longer what the swipe left (a stale strip).
    /// The pick is typed under the keyboard's case now, so a capital the swiped word got from
    /// Shift is not carried over.
    func pickTaigiSwipeAlternative(_ pick: String) {
        let rawInput = composingManager.rawInput
        guard let current = swipeAlternatives.current, current.alternatives(at: rawInput).contains(pick) else {
            swipeAlternatives.current = nil
            keyboardController?.performAutocomplete()
            return
        }
        TraceContext.with(TraceId.next()) {
            performInputEvent {
                // One letter at a time, not `handleBackspaceAction`: right after the swipe that
                // would take the whole swipe back on the first call.
                for _ in 0 ..< current.word.count where composingManager.isComposing {
                    composingManager.deleteBackward()
                }
                for letter in pick {
                    _ = handleCharacterInput(String(letter))
                }
            }
        }
        swipeAlternatives.current = current.picking(pick, anchor: composingManager.rawInput)
        keyboardController?.performAutocomplete()
        logger.debug("[SWIPE] picked alternative wordLength=\(pick.count)")
    }
}
