// Swipe typing: when a swipe that is still under way is read for the strip, and whose answer still counts.
// Pure value logic — Foundation only, no clock: whoever asks brings the time (`SwipeReader`).

import Foundation

/// The reads of the swipe under way: one at a time, eight a second at most, each of the newest path, and none
/// while the finger stays about where the last one found it.
struct SwipePreviewTiming {
    enum Step: Equatable {
        /// Read the path as it is now; the answer comes back with this number.
        case read(number: Int)
        /// Nothing before this time, whether the finger moves or not.
        case wait(until: TimeInterval)
        /// Nothing before the finger has moved or the read under way is answered.
        case rest
    }

    /// Seconds from the beginning of one read to that of the next.
    static let interval: TimeInterval = 0.125
    /// How far the finger goes from where the last read found it before the next one, in key widths.
    static let leastTravel: CGFloat = 0.25

    private(set) var isSwiping = false
    private var isReading = false
    /// Counts on from swipe to swipe, so that a late answer is none to the next one.
    private var lastNumber = 0
    private var earliestRead: TimeInterval = 0
    private var keyWidth: CGFloat = 1
    private var point: CGPoint = .zero
    private var lastReadPoint: CGPoint?
    private var hasTravelled = false

    /// The touch that came down at `touchDownTime` has become a swipe. What may still turn out to be a hurried
    /// tap is not read (`SwipeTypingTracker.Outcome.brushed`).
    mutating func begin(touchDownTime: TimeInterval, keyWidth: CGFloat) {
        isSwiping = true
        isReading = false
        earliestRead = touchDownTime + SwipeTypingTracker.brushDuration
        self.keyWidth = keyWidth
        lastReadPoint = nil
        hasTravelled = true
    }

    /// The finger is at `point`.
    mutating func move(to point: CGPoint) {
        self.point = point
        guard let lastReadPoint else { return }
        let travel = hypot(point.x - lastReadPoint.x, point.y - lastReadPoint.y)
        hasTravelled = hasTravelled || travel >= Self.leastTravel * keyWidth
    }

    /// Another finger has tapped a letter: there is something to read though this one may rest.
    mutating func tapped() {
        hasTravelled = true
    }

    /// What there is to do at `time`.
    mutating func step(at time: TimeInterval) -> Step {
        guard isSwiping, !isReading, hasTravelled else { return .rest }
        guard time >= earliestRead else { return .wait(until: earliestRead) }
        isReading = true
        lastNumber += 1
        earliestRead = time + Self.interval
        lastReadPoint = point
        hasTravelled = false
        return .read(number: lastNumber)
    }

    /// The read `number` is answered. Returns whether the answer still counts: that of a swipe that is over
    /// does not.
    mutating func takesAnswer(to number: Int) -> Bool {
        guard isReading, number == lastNumber else { return false }
        isReading = false
        return true
    }

    /// Whether the finger has stopped about where the last read found it: another was due by `time`, and there is
    /// nothing new to read.
    func isResting(at time: TimeInterval) -> Bool {
        isSwiping && !isReading && !hasTravelled && time >= earliestRead
    }

    /// The swipe is over, however it ended.
    mutating func end() {
        isSwiping = false
        isReading = false
    }
}
