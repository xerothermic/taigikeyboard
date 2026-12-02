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
    /// tapped. The alternatives hold while the pre-edit stays as the swipe left it.
    private func writeSwipedTaigiWord(_ best: String, alternatives words: [String]) {
        for letter in best {
            performRelease(of: .character(String(letter)))
        }
        swipeAlternatives.current = SwipeAlternatives(words: words, anchor: composingManager.rawInput)
        if swipeAlternatives.current != nil {
            keyboardController?.performAutocomplete()
        }
    }

    /// English: the word goes straight to the document under the keyboard's case, with a space
    /// before it when it would run into the text there, and the keyboard's own space after it
    /// (as after a pick; the next punctuation key swaps with it, a Space press is taken up by
    /// it) unless the text after the caret already spaces it. The alternatives hold while
    /// the word is still the one before the caret (`EnglishAutocompleteService`).
    private func writeSwipedEnglishWords(_ words: [String]) {
        let letterCase = keyboardContext.keyboardCase.asLetterCase
        let cased = words.map { SwipeTypingText.cased($0, as: letterCase) }
        guard let best = cased.first else { return }
        TraceContext.with(TraceId.next()) {
            performInputEvent {
                let proxy = controllerContext.textDocumentProxy
                if SwipeTypingText.needsLeadingSpace(textBeforeCaret: proxy.documentContextBeforeInput) {
                    hostText.insert(" ")
                }
                hostText.insert(best)
                let textAfterCaret = proxy.documentContextAfterInput
                appendAutoSpace(ifEarned: SwipeTypingText.needsTrailingSpace(textAfterCaret: textAfterCaret))
            }
        }
        // Reset single-shift (preserve Caps Lock), as a typed letter does.
        if keyboardContext.keyboardCase == .uppercased {
            keyboardContext.keyboardCase = .lowercased
        }
        syncEnglishKeyboardCase()
        swipeAlternatives.current = SwipeAlternatives(words: cased, anchor: best)
        keyboardController?.performAutocomplete()
    }

    /// Taigi: a tap on a swipe alternative. The swiped word's letters leave the pre-edit and
    /// the pick's are typed in their place; the swiped word is then offered where the pick was.
    /// Nothing happens when the pre-edit is no longer what the swipe left (a stale strip).
    /// The pick is typed under the keyboard's case now, so a capital the swiped word got from
    /// Shift is not carried over.
    func pickSwipeAlternative(_ pick: String) {
        let rawInput = composingManager.rawInput
        guard let current = swipeAlternatives.current, current.alternatives(at: rawInput).contains(pick) else {
            swipeAlternatives.current = nil
            keyboardController?.performAutocomplete()
            return
        }
        TraceContext.with(TraceId.next()) {
            performInputEvent {
                for _ in 0 ..< current.word.count where composingManager.isComposing {
                    _ = handleBackspaceAction()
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
