// Which page the keyboard goes back to by itself: from the marks to the letters with a space, and from where a finger has
// slid off a page key (`KeySlide`). Pure value logic.

import KeyboardKit

struct PageReturn: Equatable {
    private static let apostrophes = ["'", "’"]

    /// The page to go back to as soon as no finger is on the keyboard.
    private(set) var page: Keyboard.KeyboardType?
    /// Whether a mark was typed since a key opened their page. Nil where no key did: a field that opens on the marks by
    /// itself keeps them.
    private var hasMark: Bool?

    /// A page key went down, which has the last word.
    mutating func turn(from page: Keyboard.KeyboardType, to next: Keyboard.KeyboardType) {
        self.page = nil
        if Self.hasMarks(next), page == .alphabetic || hasMark != nil {
            hasMark = false
        }
    }

    /// The finger on a page key that was pressed on `page` has typed another key.
    mutating func goBack(to page: Keyboard.KeyboardType) {
        self.page = page
    }

    /// A space behind a mark ends what the marks were opened for. Ahead of any it stands between a word and the mark
    /// to come. In English an apostrophe ends it too: the word goes on behind it.
    mutating func type(_ action: KeyboardAction, on page: Keyboard.KeyboardType, in mode: InputMode) {
        guard let hasMark, Self.hasMarks(page) else { return }
        switch action {
        case .space where hasMark:
            self.page = .alphabetic
        case let .character(character):
            self.hasMark = true
            if mode == .english, Self.apostrophes.contains(character) {
                self.page = .alphabetic
            }
        default:
            break
        }
    }

    /// No finger is on the keyboard. Returns the page to turn to, once.
    mutating func take() -> Keyboard.KeyboardType? {
        defer { page = nil }
        return page
    }

    private static func hasMarks(_ page: Keyboard.KeyboardType) -> Bool {
        [.numeric, .symbolic].contains(page)
    }
}
