// ActionHandler extension: the Backspace key. It deletes on touch-down and then on KeyboardKit's
// repeats for as long as it is held (`BackspaceHold`), as the system keyboard's does.

import Foundation
import KeyboardKit
import UIKit

extension ActionHandler {
    /// One gesture of the Backspace key. KeyboardKit's own action for it never runs.
    func handleBackspace(_ gesture: Keyboard.Gesture) {
        switch gesture {
        case .press:
            backspaceHold.touchDown(at: uptime())
            tryTriggerFeedback(for: .press, on: .backspace)
            if !takeBackHeldKey() {
                deleteWhileHeld { performRelease(of: .backspace) }
            }
        case .repeatPress:
            repeatBackspace()
        case .release, .end:
            heldKeys.end(.backspace)
            // The repeats leave the English strip alone; the Taigi one follows the engine.
            if backspaceHold.lift(), settings.inputMode == .english {
                keyboardController?.performAutocomplete()
            }
        default:
            break
        }
    }

    private func repeatBackspace() {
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
