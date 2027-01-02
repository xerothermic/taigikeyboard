// Emoji search: the query, which the keys write into while the search is open, and the emoji found for it.

import Foundation
import Observation

/// The search for an emoji by a word, which the key above the emoji keyboard opens (`EmojiSearchKeyPlace`). While it is
/// open the keys write here and not into the document (`ActionHandler+EmojiSearch`), and the strip above them shows
/// what is found (`EmojiSearchRow`).
///
/// The query is a plain string in small letters. The engine has one composition, and that is the document's, which
/// stays as it is. Main thread only; the emoji are looked for off it, and only those for the query as it stands count.
@Observable
final class EmojiSearch {
    /// Looks for the emoji that a query means, off the main thread, and answers on it. The work returned is dropped by
    /// cancelling it.
    typealias Find = (_ query: String, _ then: @escaping ([FoundEmoji]) -> Void) -> DispatchWorkItem

    private(set) var isOpen = false
    private(set) var query = ""
    /// The best first. While `isLooking` they are those of the query before, which stay until there are new ones.
    private(set) var found: [FoundEmoji] = []
    /// The one of them whose skin tones are offered in place of all.
    private(set) var toned: FoundEmoji?
    private(set) var isLooking = false

    @ObservationIgnored private let find: Find
    @ObservationIgnored private var work: DispatchWorkItem?
    /// The query before the swipe that ended last, as long as nothing has changed it since.
    @ObservationIgnored private var queryBeforeSwipe: String?

    init(find: @escaping Find = EmojiFinder.find) {
        self.find = find
    }

    /// The emoji that the query means most likely; nil while it is still looked for, and where there is none.
    var best: FoundEmoji? {
        isLooking ? nil : toned ?? found.first
    }

    /// There is no emoji for the query.
    var hasFoundNothing: Bool {
        !isLooking && !words.isEmpty && found.isEmpty
    }

    /// The query without the spaces around it.
    var words: String {
        query.trimmingCharacters(in: .whitespaces)
    }

    func open() {
        isOpen = true
    }

    func close() {
        isOpen = false
        setQuery("")
    }

    /// The emoji was held, until another is looked for.
    func showSkinTones(of emoji: FoundEmoji) {
        toned = emoji
    }

    func hideSkinTones() {
        toned = nil
    }

    /// A key has typed `text`.
    func type(_ text: String) {
        setQuery(query + text.lowercased())
    }

    /// A swipe has written `word`, which stands apart from the one before it.
    func addSwipedWord(_ word: String) {
        let before = query
        setQuery(before + (before.isEmpty || before.hasSuffix(" ") ? "" : " ") + word.lowercased())
        queryBeforeSwipe = before
    }

    /// Takes back the word of a swipe that has just ended, else the last character.
    func deleteBackward() {
        setQuery(queryBeforeSwipe ?? String(query.dropLast()))
    }

    /// Writes `text` in place of the last `count` characters.
    func replaceEnd(deleting count: Int, inserting text: String) {
        setQuery(String(query.dropLast(count)) + text)
    }

    private func setQuery(_ newQuery: String) {
        let wordsBefore = words
        query = newQuery
        queryBeforeSwipe = nil
        toned = nil
        guard words != wordsBefore else { return }
        work?.cancel()
        isLooking = !words.isEmpty
        guard isLooking else {
            work = nil
            found = []
            return
        }
        work = find(words) { [weak self, words] found in
            guard let self, isLooking, self.words == words else { return }
            self.found = found
            isLooking = false
        }
    }
}
