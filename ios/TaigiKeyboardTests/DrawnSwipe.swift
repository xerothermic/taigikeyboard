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

    /// The letters of PhahTaigi's page, and the marks that stand where QWERTY has `q`, `w`, `z` and `x`.
    static let phahTaigi = {
        let all = keys(["!?ertyuiop", "asdfghjkl-", ",.cvbnm"])
        return (letters: all.filter { isLetter($0) }, marks: all.filter { !isLetter($0) })
    }()

    private static func isLetter(_ key: SwipePath.Key) -> Bool {
        SwipeTypingKeys.letter(forCharacter: key.letter) != nil
    }

    /// The letters in two halves with a gap between them, as the split keyboard draws them: `g` and `v` are on both.
    static let halves: [SwipePath.Key] = {
        let (left, right) = (["qwert", "asdfg", "zxcv"], ["yuiop", "ghjkl", "vbnm"])
        return zip(left, right).enumerated().flatMap { row, letters in
            let y = CGFloat(row) * keySize.height
            return keys(letters.0, from: CGPoint(x: 0, y: y))
                + keys(letters.1, from: CGPoint(x: (13 - CGFloat(letters.1.count)) * keySize.width, y: y))
        }
    }()

    /// The fan of the ergonomic layouts: the same letters with their halves leaning towards each other, over `qwerty`.
    static let fan: BentKeys = {
        func half(_ rows: [String], around pivot: CGPoint, turned angle: CGFloat) -> [[BentKeys.Key]] {
            rows.enumerated().map { row, letters in
                letters.enumerated().map { column, letter in
                    let (x, y) = ((CGFloat(column) - 2) * keySize.width, (CGFloat(row) - 2) * keySize.height)
                    let center = CGPoint(
                        x: pivot.x + x * cos(angle) - y * sin(angle),
                        y: pivot.y + x * sin(angle) + y * cos(angle),
                    )
                    let straight = qwerty.first { $0.letter == String(letter) }!.frame
                    return BentKeys.Key(
                        id: String(letter), center: center, size: keySize, angle: angle, straight: straight, isLetter: true,
                    )
                }
            }
        }
        let left = half(["qwert", "asdfg", "zxcv"], around: CGPoint(x: 100, y: 150), turned: 0.15)
        let right = half(["yuiop", "ghjkl", "vbnm"], around: CGPoint(x: 330, y: 150), turned: -0.15)
        return BentKeys(rows: zip(left, right).map { $0 + $1 })
    }()

    private static func keys(_ letters: String, from origin: CGPoint) -> [SwipePath.Key] {
        letters.enumerated().map { column, letter in
            let place = CGPoint(x: origin.x + CGFloat(column) * keySize.width, y: origin.y)
            return SwipePath.Key(letter: String(letter), frame: CGRect(origin: place, size: keySize))
        }
    }

    /// Keys in rows, each row in the middle of the page.
    static func keys(_ rows: [String]) -> [SwipePath.Key] {
        rows.enumerated().flatMap { row, letters in
            let left = CGFloat(10 - letters.count) / 2 * keySize.width
            return keys(letters, from: CGPoint(x: left, y: CGFloat(row) * keySize.height))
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
