// ActionHandler extension: a finger that slides from Shift or a page key on to the key it wants, and Shift held while
// another finger types (`KeySlide`).

import Foundation
import KeyboardKit

extension ActionHandler {
    /// A finger is on Shift, or has slid from it. The keyboard is in capitals until it lifts, whatever is typed and
    /// whatever the host reports meanwhile.
    var isShiftPressed: Bool {
        keySlide?.isOnShift == true
    }

    /// `action` is about to go down. KeyboardKit turns the page on press; Shift it has wait for the release, which is
    /// too late for a finger that slides on. Those who watch the case ask whose the capitals are (`isShiftPressed`), so
    /// the slide is there first.
    func beginKeySlide(on action: KeyboardAction) {
        guard let slide = KeySlide(
            on: action,
            keyboardCase: keyboardContext.keyboardCase,
            page: keyboardContext.keyboardType,
        ) else { return }
        keySlide = slide
        if slide.isOnShift, keyboardContext.keyboardCase == .lowercased {
            keyboardContext.keyboardCase = .uppercased
        }
    }

    /// The finger that came down on `start` is at `point`, and lifts there if `isLifted`; `map` has the keys that are
    /// on screen now.
    func followKeySlide(from start: KeyMap.Key, to point: CGPoint, on map: KeyMap, isLifted: Bool) {
        // KeyboardKit may have a finger beside the key for on none, while another one is on Shift or a page key.
        guard keySlide?.key == start.action.pressedKey else { return }
        keySlide?.isFollowed = true
        keySlide?.move(to: point, from: start, on: map)
        if isLifted {
            liftKeySlide()
        }
    }

    /// The finger lifted. What another finger still has under it since Shift was held comes in capitals too.
    func liftKeySlide() {
        guard keySlide?.lift(isTextPending: isTextPending) == true else { return }
        endKeySlide()
    }

    /// The text that kept a lifted Shift on may have come now.
    func endLiftedKeySlide() {
        guard keySlide?.isLifted == true else { return }
        liftKeySlide()
    }

    /// The slide is over: what the finger is on is typed, and the keyboard goes back. Without one it was a tap.
    func endKeySlide() {
        guard let end = keySlide?.end else { return }
        endKeySlide(end)
    }

    /// Backspace went down: the key that a finger has slid to is not typed. Returns whether there was one.
    func takeBackKeySlide() -> Bool {
        guard keySlide?.target != nil else { return false }
        endKeySlide(.back(typing: nil))
        return true
    }

    private func endKeySlide(_ end: KeySlide.End) {
        guard let slide = keySlide else { return }
        if case let .back(key?) = end {
            tryTriggerFeedback(for: .press, on: key)
            performRelease(of: key)
        }
        keySlide = nil
        switch (slide.before, end) {
        case let (.keyboardCase(before), .tap):
            // KeyboardKit makes of a tap what it makes of the case before it.
            if before == .lowercased {
                keyboardContext.keyboardCase = before
            }
            handle(.shift(keyboardContext.keyboardCase))
        case (.keyboardCase, .back):
            keyboardContext.keyboardCase = .lowercased
            syncEnglishKeyboardCase()
        case (.page, .tap):
            break
        case let (.page(before), .back):
            pageReturn.goBack(to: before)
        }
        logger.debug("[INPUT] fn=endKeySlide isOnShift=\(slide.isOnShift) isTap=\(end == .tap)")
    }

    /// The touch is gone without its lift: it types nothing, and Shift is as if it had not been touched.
    func cancelKeySlide() {
        guard let slide = keySlide else { return }
        keySlide = nil
        if case let .keyboardCase(before) = slide.before {
            keyboardContext.keyboardCase = slide.hasTyped ? .lowercased : before
        }
    }
}
