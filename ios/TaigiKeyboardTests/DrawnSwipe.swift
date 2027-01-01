import CoreGraphics
import Foundation
@testable import TaigiKeyboard

/// Swipes for tests, drawn as a finger draws them: from key to key, slower near each one. The
/// letter page is an iPhone's, 393 pt wide with ten keys to the row.
enum DrawnSwipe {
    static let keySize = CGSize(width: 39.3, height: 54)

    static let qwerty = keys(["qwertyuiop", "asdfghjkl", "zxcvbnm"])
    /// The Pe̍h-ōe-jī page has `o͘` at the end of its middle row.
    static let qwertyPOJ = keys(["qwertyuiop", "asdfghjklo\u{0358}", "zxcvbnm"])

    /// Keys in rows, each row in the middle of the page.
    static func keys(_ rows: [String]) -> [SwipePath.Key] {
        rows.enumerated().flatMap { row, letters in
            letters.enumerated().map { column, letter in
                let left = (CGFloat(10 - letters.count) / 2 + CGFloat(column)) * keySize.width
                let origin = CGPoint(x: left, y: CGFloat(row) * keySize.height)
                return SwipePath.Key(letter: String(letter), frame: CGRect(origin: origin, size: keySize))
            }
        }
    }

    static func center(of letter: Character, on keys: [SwipePath.Key] = qwerty) -> CGPoint {
        guard let key = keys.first(where: { $0.letter == String(letter) }) else {
            preconditionFailure("no key for \(letter)")
        }
        return CGPoint(x: key.frame.midX, y: key.frame.midY)
    }

    /// Where the finger is, 120 times a second, on its way over the keys of `letters`: 0.13 s from
    /// one key to the next. A letter that comes twice in a row is passed once.
    static func samples(_ letters: String, on keys: [SwipePath.Key] = qwerty) -> [SwipePath.Sample] {
        let centers = letters.map { center(of: $0, on: keys) }
        let stepsPerKey = 16
        var samples = [SwipePath.Sample(point: centers[0], time: 0)]
        for (from, to) in zip(centers, centers.dropFirst()) where from != to {
            for step in 1 ... stepsPerKey {
                let share = CGFloat(step) / CGFloat(stepsPerKey)
                let eased = share * share * (3 - 2 * share)
                samples.append(SwipePath.Sample(
                    point: CGPoint(x: from.x + (to.x - from.x) * eased, y: from.y + (to.y - from.y) * eased),
                    time: Double(samples.count) / 120,
                ))
            }
        }
        return samples
    }

    static func path(_ letters: String, on keys: [SwipePath.Key] = qwerty) -> SwipePath {
        var path = SwipePath(keys: keys)
        for sample in samples(letters, on: keys) {
            path.add(sample.point, at: sample.time)
        }
        return path
    }
}
