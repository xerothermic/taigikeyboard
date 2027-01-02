// ActionHandler extension: the Backspace key. It deletes on touch-down and then on KeyboardKit's
// repeats for as long as it is held (`BackspaceHold`), as the system keyboard's does. A finger that
// slides from it to the left deletes by words (`BackspaceSlide`).

import Foundation
import KeyboardKit
import UIKit

extension ActionHandler {
    /// One gesture of the Backspace key. KeyboardKit's own action for it never runs.
    func handleBackspace(_ gesture: Keyboard.Gesture) {
        switch gesture {
        case .press:
            isBackspaceTouchDownMissing = false
            backspaceHold.touchDown(at: uptime())
            tryTriggerFeedback(for: .press, on: .backspace)
            if !takeBackHeldKey() {
                deleteWhileHeld { performRelease(of: .backspace) }
            }
        case .repeatPress:
            repeatBackspace()
        case .release, .end:
            if gesture == .release, isBackspaceTouchDownMissing {
                handleBackspace(.press)
            }
            heldKeys.end(.backspace)
            // Repeats and slides leave the English strip alone; the Taigi one follows the engine.
            if backspaceHold.lift(), settings.inputMode == .english {
                keyboardController?.performAutocomplete()
            }
        default:
            break
        }
    }

    /// The finger that went down on Backspace at `start` is at `point`.
    func slideBackspace(from start: CGPoint, to point: CGPoint) {
        let proxy = controllerContext.textDocumentProxy
        let edit = backspaceHold.slide(
            to: start.x - point.x,
            drift: abs(start.y - point.y),
            reported: { emojiSearch.isOpen ? emojiSearch.query : proxy.documentContextBeforeInput },
        )
        guard let edit else { return }
        tickForSelection()
        if emojiSearch.isOpen {
            emojiSearch.replaceEnd(deleting: edit.deleteCount, inserting: edit.insertedText)
            return
        }
        TraceContext.with(TraceId.next()) {
            logger.debug("[INPUT] fn=slideBackspace deletes=\(edit.deleteCount) restores=\(edit.insertedText.count)")
            performInputEvent { writeSlide(edit) }
            syncEnglishKeyboardCase()
        }
    }

    private func writeSlide(_ edit: BackspaceSlide.Edit) {
        for _ in 0 ..< edit.deleteCount {
            hostText.deleteBackward()
        }
        if !edit.insertedText.isEmpty {
            hostText.insert(edit.insertedText)
        }
        noteBackspaceEdit(EnglishBackspaceEdit(
            deleting: edit.deleteCount,
            from: edit.textBefore,
            inserting: edit.insertedText,
        ))
        if settings.inputMode != .english {
            handleBackspaceForNextWord()
        }
    }

    private func repeatBackspace() {
        if emojiSearch.isOpen {
            if !emojiSearch.query.isEmpty, backspaceHold.repeatStep(at: uptime(), takesWords: false) != .nothing {
                tryTriggerFeedback(for: .repeatPress, on: .backspace)
                emojiSearch.deleteBackward()
            }
            return
        }
        let isComposing = composingManager.isComposing
        let proxy = controllerContext.textDocumentProxy
        let textBeforeCaret = isComposing
            ? nil
            : backspaceHold.textBeforeCaret(reported: proxy.documentContextBeforeInput)
        let step = backspaceHold.repeatStep(at: uptime(), takesWords: textBeforeCaret?.isEmpty == false)
        guard step != .nothing else { return }
        // A field that is empty already has nothing to click for.
        if isComposing || proxy.hasText {
            tryTriggerFeedback(for: .repeatPress, on: .backspace)
        }
        deleteWhileHeld {
            TraceContext.with(TraceId.next()) {
                logger.debug("[INPUT] fn=handleBackspace gesture=repeatPress step=\(step)")
                performInputEvent { _ = handleBackspaceAction(deletesWord: step == .word) }
                syncEnglishKeyboardCase()
            }
        }
    }

    /// Runs one delete of the held key, which rests once that has emptied the composition.
    private func deleteWhileHeld(_ delete: () -> Void) {
        let wasComposing = composingManager.isComposing
        delete()
        if wasComposing, !composingManager.isComposing {
            backspaceHold.compositionEmptied(at: uptime())
        }
    }
}
