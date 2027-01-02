// Swipe typing: the two halves of a keyboard that a gap parts, one for each thumb. Pure value logic — Foundation only.

import Foundation

/// The letter keys on either side of the gap: of the split keyboard, and of the fan in two halves of the ergonomic
/// layouts. A letter of the middle may be on both.
struct KeyboardHalves: Equatable {
    enum Half: Equatable {
        case left
        case right
    }

    let left: [SwipePath.Key]
    let right: [SwipePath.Key]
    /// Where the two part, from left to right as the keys are drawn.
    private let middle: CGFloat
    /// How far beyond it a finger is on the other half for certain: half a key.
    private let margin: CGFloat

    /// `keys` are the letter keys and `missingLetters` those of a swipe alone (`SwipePath.missingLetters`), and `bend` says
    /// where they are drawn when their rows are bent. Nil where there are no letter keys on either side.
    init?(of keys: [SwipePath.Key], missingLetters: [SwipePath.Key] = [], bend: BentKeys?) {
        let drawn = Self.drawn(keys, bend: bend)
        guard let first = drawn.map(\.middle).min(), let last = drawn.map(\.middle).max(),
              let width = drawn.map(\.width).min(), first < last
        else { return nil }
        let middle = (first + last) / 2
        self.middle = middle
        margin = width / 2
        let all = drawn + Self.drawn(missingLetters, bend: bend)
        left = all.filter { $0.middle < middle }.map(\.key)
        right = all.filter { $0.middle >= middle }.map(\.key)
    }

    /// `keys` with their middles, from left to right, and their widths as they are drawn; one that is drawn twice, twice.
    private static func drawn(
        _ keys: [SwipePath.Key],
        bend: BentKeys?,
    ) -> [(key: SwipePath.Key, middle: CGFloat, width: CGFloat)] {
        guard let bend else {
            return keys.map { ($0, $0.frame.origin.x + $0.frame.size.width / 2, $0.frame.size.width) }
        }
        return bend.rows.joined().compactMap { bent in
            keys.first { $0.frame == bent.straight }.map { ($0, bent.center.x, bent.size.width) }
        }
    }

    /// The half a finger at `point` is on.
    func half(at point: CGPoint) -> Half {
        point.x < middle ? .left : .right
    }

    /// Whether a finger that came down on `half` has gone over to the other one when it is at `point`.
    func isAcross(_ point: CGPoint, from half: Half) -> Bool {
        switch half {
        case .left: point.x > middle + margin
        case .right: point.x < middle - margin
        }
    }

    func has(_ letter: String, on half: Half) -> Bool {
        (half == .left ? left : right).contains { $0.letter == letter }
    }
}
