@testable import TaigiKeyboard
import XCTest

/// When a swipe under way is read, on a clock the tests move: the finger came down at 10 s, on keys 40 pt wide.
final class SwipePreviewTimingTests: XCTestCase {
    private var timing = SwipePreviewTiming()

    override func setUp() {
        timing = SwipePreviewTiming()
        timing.begin(touchDownTime: 10, keyWidth: 40)
        timing.move(to: .zero)
    }

    private func move(_ distance: CGFloat) {
        timing.move(to: CGPoint(x: distance, y: 0))
    }

    /// The first read, at 10.1 s, where the finger came down, is answered.
    private func readOnce() {
        XCTAssertEqual(timing.step(at: 10.1), .read(number: 1))
        XCTAssertTrue(timing.takesAnswer(to: 1))
    }

    func testFirstRead_isAtOnce() {
        XCTAssertEqual(timing.step(at: 10.1), .read(number: 1))
    }

    /// A touch of up to 0.07 s may still be a hurried tap of its first key.
    func testFirstRead_waitsUntilItIsNoBrushedKey() {
        XCTAssertEqual(timing.step(at: 10.05), .wait(until: 10.07))
        XCTAssertEqual(timing.step(at: 10.07), .read(number: 1))
    }

    func testNextRead_comesAnEighthOfASecondLater() {
        readOnce()
        move(40)
        XCTAssertEqual(timing.step(at: 10.2), .wait(until: 10.225))
        XCTAssertEqual(timing.step(at: 10.225), .read(number: 2))
    }

    func testNextRead_comesOnceTheFingerHasGoneAQuarterOfAKey() {
        readOnce()
        XCTAssertEqual(timing.step(at: 11), .rest)
        move(9)
        XCTAssertEqual(timing.step(at: 11), .rest)
        move(10)
        XCTAssertEqual(timing.step(at: 11), .read(number: 2))
        XCTAssertTrue(timing.takesAnswer(to: 2))
        move(19)
        XCTAssertEqual(timing.step(at: 12), .rest, "from where the last read found it")
    }

    /// A finger that trembles where it rests goes far, but nowhere.
    func testFingerThatRests_isNotReadAgain() {
        readOnce()
        for _ in 0 ..< 100 {
            move(3)
            move(-3)
        }
        XCTAssertEqual(timing.step(at: 12), .rest)
    }

    /// A little loop for a double letter ends where it began.
    func testFingerThatIsBack_isReadAgain() {
        readOnce()
        move(15)
        move(0)
        XCTAssertEqual(timing.step(at: 11), .read(number: 2))
    }

    func testOneReadAtATime() {
        XCTAssertEqual(timing.step(at: 10.1), .read(number: 1))
        move(40)
        XCTAssertEqual(timing.step(at: 10.5), .rest)
        XCTAssertTrue(timing.takesAnswer(to: 1))
        XCTAssertEqual(timing.step(at: 10.5), .read(number: 2), "what came meanwhile is read at once")
    }

    func testAnswer_countsOnce() {
        readOnce()
        XCTAssertFalse(timing.takesAnswer(to: 1))
    }

    func testAnswer_toASwipeThatIsOver_doesNotCount() {
        XCTAssertEqual(timing.step(at: 10.1), .read(number: 1))
        timing.end()
        XCTAssertFalse(timing.takesAnswer(to: 1))
    }

    /// The second swipe begins while the first one's last read is still under way.
    func testAnswer_toTheSwipeBefore_isNoneToTheNext() {
        XCTAssertEqual(timing.step(at: 10.1), .read(number: 1))
        timing.end()
        timing.begin(touchDownTime: 10.2, keyWidth: 40)
        XCTAssertEqual(timing.step(at: 10.3), .read(number: 2))
        XCTAssertFalse(timing.takesAnswer(to: 1))
        XCTAssertTrue(timing.takesAnswer(to: 2))
    }

    func testNoRead_beforeASwipeOrAfterIt() {
        var idle = SwipePreviewTiming()
        idle.move(to: CGPoint(x: 100, y: 0))
        XCTAssertEqual(idle.step(at: 11), .rest)
        readOnce()
        move(40)
        timing.end()
        XCTAssertEqual(timing.step(at: 11), .rest)
    }

    /// Two seconds of a finger that goes on and on, with reads that take their time.
    func testReadsOfALongSwipe() {
        let sample = 1.0 / 120
        for duration in [0.004, 0.05, 0.3] {
            var timing = SwipePreviewTiming()
            timing.begin(touchDownTime: 0, keyWidth: 40)
            var reads: [TimeInterval] = []
            var underWay: (number: Int, answered: TimeInterval)?
            for index in 0 ... 240 {
                let time = Double(index) * sample
                if let read = underWay, time >= read.answered {
                    XCTAssertTrue(timing.takesAnswer(to: read.number))
                    underWay = nil
                }
                timing.move(to: CGPoint(x: 4 * index, y: 0))
                if case let .read(number) = timing.step(at: time) {
                    XCTAssertNil(underWay, "one at a time")
                    reads.append(time)
                    underWay = (number, time + duration)
                }
            }
            let pauses = zip(reads, reads.dropFirst()).map { $1 - $0 }
            XCTAssertGreaterThan(pauses.min() ?? 0, 0.125 - 1e-9, "\(duration)")
            XCTAssertLessThan(pauses.max() ?? .infinity, max(0.125, duration) + sample + 1e-9, "\(duration)")
            XCTAssertLessThanOrEqual(reads.count, 16, "\(duration)")
        }
    }
}
