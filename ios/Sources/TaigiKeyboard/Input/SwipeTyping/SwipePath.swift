// Swipe typing: what a swipe is read from, as captured on screen. Pure value logic — Foundation only.

import Foundation

/// How a touch that had become a swipe ended, for the action handler to write.
enum SwipeTypingEnd: Equatable {
    /// Nothing is written: the system took the touch, Backspace was pressed meanwhile, or the
    /// keyboard goes away.
    case abandoned
    /// The finger only brushed the next key: the one it went down on is typed, as by a tap.
    case tap(character: String)
    /// The word this path means is written.
    case path(SwipePath)
    /// What the touches mean is written that go with the swipe (`SwipeTouches`): one word of both thumbs, or several.
    case touches
}

/// A finger's path across the letter keys: where the keys were, and where the finger was when.
struct SwipePath: Equatable {
    /// A key where touches are read for it: a letter key, or one beside the letters (`KeyTouchSurface.otherKeys`). As it
    /// was drawn, or on bent rows as the straight keyboard has it (`BentKeys`).
    struct Key: Equatable {
        /// What it types, a letter in lower case (`SwipeTypingKeys.letter(forCharacter:)`).
        let letter: String
        /// Its whole touch area; the areas tile a row.
        let frame: CGRect
    }

    struct Sample: Equatable {
        let point: CGPoint
        /// Seconds since the finger went down.
        let time: TimeInterval
    }

    /// The most samples the engine takes for one swipe (`MOST_SAMPLES`, `engine/touch/src/requests.rs`).
    static let maxSampleCount = 1200

    /// The letter keys as they were when the finger went down. A split keyboard draws one letter
    /// in both halves.
    let keys: [Key]
    /// Letters that the layout has no key for, each on the mark that has its place (`SwipeTypingKeys.letters(missingFrom:marks:)`).
    /// A swipe may mean them, and no key types them.
    var missingLetters: [Key] = []
    /// Where the keys are drawn when their rows are bent; `keys` are then those of the straight keyboard.
    var bend: BentKeys?
    private(set) var samples: [Sample] = []

    /// The finger is at `point`, `time` seconds after it went down. A path that has reached the most
    /// samples is thinned to every other one first, so that one held for long keeps both its ends.
    mutating func add(_ point: CGPoint, at time: TimeInterval) {
        if samples.count >= Self.maxSampleCount {
            samples = samples.indices.filter { $0.isMultiple(of: 2) }.map { samples[$0] }
        }
        samples.append(Sample(point: point, time: time))
    }

    /// The letter key under `point`, nil between and off the keys.
    func key(at point: CGPoint) -> Key? {
        guard let bend else { return Self.key(at: point, of: keys) }
        return bend.place(of: point).flatMap { Self.key(at: $0, of: keys) }
    }

    /// The same path across the straight keyboard, where the engine reads it.
    var straightened: SwipePath {
        guard let bend else { return self }
        return SwipePath(keys: keys, missingLetters: missingLetters, samples: bend.straightened(samples))
    }

    /// An edge shared by two keys belongs to the one right of it or below it.
    static func key(at point: CGPoint, of keys: [Key]) -> Key? {
        keys.first { key in
            let offset = CGPoint(x: point.x - key.frame.origin.x, y: point.y - key.frame.origin.y)
            return offset.x >= 0 && offset.x < key.frame.size.width && offset.y >= 0 && offset.y < key.frame.size.height
        }
    }

    /// The keys with each letter once, as the engine reads them: of a letter drawn twice, the key
    /// the finger came nearest to.
    var keyOfEachLetter: [Key] {
        var nearest: [Key] = []
        for key in keys + missingLetters {
            if let index = nearest.firstIndex(where: { $0.letter == key.letter }) {
                if distance(to: key) < distance(to: nearest[index]) {
                    nearest[index] = key
                }
            } else {
                nearest.append(key)
            }
        }
        return nearest
    }

    /// How near the finger came to the middle of `key`, squared.
    private func distance(to key: Key) -> CGFloat {
        let x = key.frame.origin.x + key.frame.size.width / 2
        let y = key.frame.origin.y + key.frame.size.height / 2
        return samples.lazy
            .map { ($0.point.x - x) * ($0.point.x - x) + ($0.point.y - y) * ($0.point.y - y) }
            .min() ?? .infinity
    }
}
