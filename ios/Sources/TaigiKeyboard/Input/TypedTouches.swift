// Words typed key by key: where the finger came down for each letter the keyboard wrote last, by which the
// engine reads the English word before the caret (`RustEngineBridge.readTaps`), or the letters being composed
// (`PendingLetters`). Pure value logic — Foundation only.

import Foundation

/// Remembers the touches that typed the end of the text, in memory only. Main thread only.
///
/// A finger comes down on a key, which types its letter when it lifts or when the next one comes down:
/// `typing(_:write:)` brings the two together. What the keyboard then writes and deletes is followed
/// character by character, and `word(_:before:)` goes back from the caret for as long as the text there
/// is still what the keyboard wrote. Beyond that, where the caret was moved or the host changed the text,
/// no touch is known.
final class TypedTouches {
    /// A word of the text with what is known of how it was typed.
    struct Word: Equatable {
        let text: String
        /// Where the finger came down for each Unicode scalar of `text`; nil where that is not known: of
        /// what a swipe, a pick or a correction wrote or was there before, and of what is no letter.
        let points: [CGPoint?]
        /// The letter keys `points` lie on, each letter once; empty where no point is known.
        let keys: [SwipePath.Key]

        /// `text` with no touch known.
        static func untouched(_ text: String) -> Word {
            Word(text: text, points: text.unicodeScalars.map { _ in nil }, keys: [])
        }
    }

    private struct Touch {
        let letter: String
        let point: CGPoint?
    }

    private struct Written {
        let character: Character
        /// A key typed it.
        let isTyped: Bool
        let point: CGPoint?
    }

    /// Longer than any word with what may stand between it and the caret.
    private static let longestText = 64
    /// More than are ever down at once.
    private static let mostTouches = 8
    /// How many characters a host may be behind.
    private static let mostUnreported = 3

    /// The letter keys on which the touches are read, as they were when the last finger came down.
    private var drawnKeys: [SwipePath.Key] = []
    /// The same with each letter once.
    private var keys: [SwipePath.Key] = []
    /// Touches whose letter has not been typed.
    private var touches: [Touch] = []
    /// What the key under way types, until it is written.
    private var current: Touch?
    /// The end of what the keyboard wrote.
    private var written: [Written] = []

    /// A finger came down at `point` on `key`; `drawnKeys` are the letter keys on screen. Of a letter that a
    /// split keyboard draws twice only the first key counts: one key is all the engine can take.
    func fingerCameDown(on key: SwipePath.Key, at point: CGPoint, of drawnKeys: [SwipePath.Key]) {
        if self.drawnKeys != drawnKeys {
            // The points so far lie on other keys: the keyboard was turned, split or docked.
            self.drawnKeys = drawnKeys
            keys = drawnKeys.reduce(into: []) { keys, key in
                if !keys.contains(where: { $0.letter == key.letter }) {
                    keys.append(key)
                }
            }
            touches = []
            written = written.map { Written(character: $0.character, isTyped: $0.isTyped, point: nil) }
        }
        guard let letterKey = keys.first(where: { $0.letter == key.letter }) else { return }
        touches.append(Touch(letter: key.letter, point: key == letterKey ? point : nil))
        touches.removeFirst(max(touches.count - Self.mostTouches, 0))
    }

    /// A key types `character` by `write`. The touch is the last one on that key. The ones before it typed
    /// nothing: they became a swipe or picked from a callout, or the system took them away.
    func typing(_ character: String, write: () -> Void) {
        let letter = character.lowercased()
        let index = touches.lastIndex { $0.letter == letter }
        current = Touch(letter: letter, point: index.flatMap { touches[$0].point })
        if let index {
            touches.removeSubrange(...index)
        }
        write()
        current = nil
    }

    /// The keyboard wrote `text` before the caret.
    func wrote(_ text: String) {
        for character in text {
            let isTyped = character.lowercased() == current?.letter
            written.append(Written(character: character, isTyped: isTyped, point: isTyped ? current?.point : nil))
            if isTyped {
                current = nil
            }
        }
        written.removeFirst(max(written.count - Self.longestText, 0))
    }

    /// The keyboard deleted the character before the caret.
    func deletedBackward() {
        _ = written.popLast()
    }

    /// The letters of a composition, which end the text, were `before` and are `after` now: some were typed or
    /// deleted at their end, or a pick took those at their front. Where something else became of them, or
    /// the letters do not tell which of the two it was (`tsuahtsuah`), no touch is known any more.
    func composed(_ after: String, after before: String) {
        if after.isEmpty {
            forgetText()
        } else if after.hasPrefix(before) {
            wrote(String(after.dropFirst(before.count)))
        } else if before.hasPrefix(after) == before.hasSuffix(after) {
            forgetText()
        } else if before.hasPrefix(after) {
            written.removeLast(min(before.count - after.count, written.count))
        }
    }

    /// The text is another one: what was written is not in it.
    func forgetText() {
        written = []
    }

    /// Whether a key typed the last character of `text`, the text before the caret: not when a swipe or a
    /// pick wrote it, when the caret was moved there, or when the host is still to report what was written
    /// last (`text` then goes further back with what was written before that).
    func hasTypedEnd(of text: String) -> Bool {
        guard written.last?.isTyped == true else { return false }
        let agreement = agreement(with: text, before: 0)
        return agreement > 0 && (1 ... Self.mostUnreported).allSatisfy { agreement >= self.agreement(with: text, before: $0) }
    }

    /// Whether the caret, now between `textBefore` and `textAfter`, was moved back into the last `length`
    /// characters the keyboard wrote: some of them stand behind it. None do where the host is late to report.
    func isCaretBack(into length: Int, textBefore: String, textAfter: String) -> Bool {
        (1 ... max(length, 1)).contains { count in
            let behind = written.suffix(count)
            return behind.count == count && textAfter.count >= count
                && zip(behind, textAfter).allSatisfy { Self.isSame($0.character, $1) }
                && (textBefore.isEmpty || written.count == count || agreement(with: textBefore, before: count) > 0)
        }
    }

    /// Whether keys typed every character of `word`, which stands before the caret.
    func hasTyped(_ word: String) -> Bool {
        let end = written.suffix(word.count)
        return end.count == word.count && zip(end, word).allSatisfy { $0.isTyped && Self.isSame($0.character, $1) }
    }

    /// The last character the keyboard wrote before the caret; nil where that is not known.
    var lastCharacter: Character? {
        written.last?.character
    }

    /// How many characters at the end of `text` are the ones written before the last `count`.
    private func agreement(with text: String, before count: Int) -> Int {
        zip(text.reversed(), written.dropLast(count).reversed()).prefix { Self.isSame($1.character, $0) }.count
    }

    /// `word`, which stands before the caret with `tail` behind it.
    func word(_ word: String, before tail: String = "") -> Word {
        var rest = written[...]
        func point(of character: Character) -> CGPoint? {
            guard let last = rest.popLast(), Self.isSame(last.character, character) else {
                rest = []
                return nil
            }
            return last.point
        }
        for character in tail.reversed() {
            _ = point(of: character)
        }
        var points: [CGPoint?] = []
        for character in word.reversed() {
            let point = point(of: character)
            let scalarCount = character.unicodeScalars.count
            points += Array(repeating: scalarCount == 1 ? point : nil, count: scalarCount)
        }
        let isAnyKnown = points.contains { $0 != nil }
        return Word(text: word, points: points.reversed(), keys: isAnyKnown ? keys : [])
    }

    /// A host may write a space as U+00A0, or letters in the case it wants.
    private static func isSame(_ written: Character, _ shown: Character) -> Bool {
        written == shown || written.lowercased() == shown.lowercased() || (written.isWhitespace && shown.isWhitespace)
    }
}
