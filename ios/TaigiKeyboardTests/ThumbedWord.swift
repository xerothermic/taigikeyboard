import CoreGraphics
import Foundation

/// A word as both thumbs draw it on a keyboard in two halves, a letter every `pace` seconds: its small letters with the
/// left thumb, its capitals with the right one.
///
/// A thumb comes down on its first letter and lifts a little after its last one; with only one it taps it. A letter that
/// comes twice in a row for a thumb is one of a second touch.
struct ThumbedWord {
    enum Event {
        case down, move, up
    }

    struct Step {
        /// In seconds from the first touch on.
        let time: TimeInterval
        let event: Event
        let isRight: Bool
        let point: CGPoint
        /// The letter its thumb came down on.
        let key: Character
    }

    private typealias Stop = (letter: Character, time: TimeInterval)

    /// As they follow each other.
    let steps: [Step]

    /// `place` is the middle of a letter's key, of one on both halves that of the right one or the left one.
    init(
        _ word: String,
        pace: TimeInterval = 0.13,
        place: (_ letter: Character, _ isRight: Bool) throws -> CGPoint,
    ) rethrows {
        var steps: [Step] = []
        for isRight in [false, true] {
            var touches: [[Stop]] = []
            for (index, letter) in word.enumerated() where letter.isUppercase == isRight {
                let stop = (letter: Character(letter.lowercased()), time: Double(index) * pace)
                if let last = touches.last?.last, last.letter != stop.letter {
                    touches[touches.count - 1].append(stop)
                } else {
                    touches.append([stop])
                }
            }
            for touch in touches {
                let points = try touch.map { try place($0.letter, isRight) }
                steps += Self.steps(of: touch, at: points, isRight: isRight)
            }
        }
        self.steps = steps.sorted { $0.time < $1.time }
    }

    /// 120 a second, slower near each letter.
    private static func steps(of touch: [Stop], at points: [CGPoint], isRight: Bool) -> [Step] {
        func step(_ event: Event, to point: CGPoint, at time: TimeInterval) -> Step {
            Step(time: time, event: event, isRight: isRight, point: point, key: touch[0].letter)
        }
        var steps = [step(.down, to: points[0], at: touch[0].time)]
        for index in touch.indices.dropLast() {
            let (start, end) = (touch[index].time, touch[index + 1].time)
            let (from, to) = (points[index], points[index + 1])
            let count = Int(((end - start) * 120).rounded())
            for number in 1 ... count {
                let share = CGFloat(number) / CGFloat(count)
                let eased = share * share * (3 - 2 * share)
                let point = CGPoint(x: from.x + (to.x - from.x) * eased, y: from.y + (to.y - from.y) * eased)
                steps.append(step(.move, to: point, at: start + (end - start) * Double(share)))
            }
        }
        return steps + [step(.up, to: points[points.count - 1], at: touch[touch.count - 1].time + 0.06)]
    }
}
