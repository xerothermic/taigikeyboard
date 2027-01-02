// ActionHandler extension: while an emoji is searched for (`EmojiSearch`) the keys write into the query of the search,
// and nothing of it goes into the document. The one exception is the emoji that is picked.

import Foundation
import KeyboardKit

extension ActionHandler {
    /// Whether the keyboard goes to capitals by itself where a sentence begins. Not in a search, whose letters are not
    /// for the text: there only Shift makes capitals, as with auto-capitalization off.
    var isAutocapitalizing: Bool {
        keyboardContext.settings.isAutocapitalizationEnabled && !emojiSearch.isOpen
    }

    /// The search field above the emoji keyboard was tapped: the letters come up and write into the search. The text
    /// stays as it is, and so does a composition under way, which an emoji that is picked then commits.
    func openEmojiSearch() {
        emojiSearch.open()
        keyboardContext.keyboardCase = .lowercased
        keyboardContext.keyboardType = .alphabetic
    }

    /// The cross beside the emoji found: back to the emoji keyboard.
    func leaveEmojiSearch() {
        closeEmojiSearch()
        keyboardContext.keyboardType = .emojis
    }

    /// Ends the search, if there is one. The keys write into the document again, but none that a finger went down on
    /// before.
    func closeEmojiSearch() {
        guard emojiSearch.isOpen else { return }
        settleHeldKeys()
        emojiSearch.close()
        // Shift and Caps Lock were for the search. The case the text asks for comes with the letter page.
        keyboardContext.keyboardCase = .lowercased
    }

    /// Writes an emoji that was found, as the emoji keyboard does. The search stays open for another one.
    func writeFoundEmoji(_ emoji: String) {
        insertExternalText(emoji)
        noteRecentEmoji?(emoji)
    }

    /// What a key does on its release in the search. Returns false for the keys that write nothing and move no caret,
    /// which KeyboardKit then sees to as always; any other one that has no meaning here does nothing.
    func searchEmoji(with action: KeyboardAction) -> Bool {
        switch action {
        case .character(CustomLayout.cycleKey):
            break
        case let .character(character):
            emojiSearch.type(character)
            spendSingleShift()
        case .space:
            emojiSearch.type(" ")
        case .backspace:
            let query = emojiSearch.query
            emojiSearch.deleteBackward()
            backspaceHold.noteEdit(before: query, after: emojiSearch.query)
        case .primary:
            if let best = emojiSearch.best {
                writeFoundEmoji(best.emoji)
            }
        case let .custom(name) where action == .goodTaigi:
            handleCustomAction(name)
        case .shift, .keyboardType, .nextKeyboard, .dismissKeyboard:
            return false
        default:
            break
        }
        return true
    }
}
