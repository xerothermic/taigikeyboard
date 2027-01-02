// Which page the keyboard goes back to by itself: from the marks to the letters with a space, and from where a finger has
// slid off a page key (`KeySlide`). Pure value logic.

import KeyboardKit

struct PageReturn: Equatable {
    /// The page to go back to, once the keyboard can (`take()`).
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
    /// to come. An apostrophe inside a word ends it too, for the word goes on behind it.
    mutating func type(_ action: KeyboardAction, on page: Keyboard.KeyboardType, isInsideAWord: Bool) {
        if isOver(with: action, on: page, isInsideAWord: isInsideAWord) {
            self.page = .alphabetic
        }
        if hasMark != nil, Self.hasMarks(page), case .character = action {
            hasMark = true
        }
    }

    /// Whether `action` is what the letters come back with. `isInsideAWord` says that it is the apostrophe of a word.
    func isOver(with action: KeyboardAction, on page: Keyboard.KeyboardType, isInsideAWord: Bool) -> Bool {
        guard let hasMark, Self.hasMarks(page) else { return false }
        return switch action {
        case .space: hasMark
        case .character: isInsideAWord
        default: false
        }
    }

    /// The page to turn to now, once.
    mutating func take() -> Keyboard.KeyboardType? {
        defer { page = nil }
        return page
    }

    private static func hasMarks(_ page: Keyboard.KeyboardType) -> Bool {
        [.numeric, .symbolic].contains(page)
    }
}
