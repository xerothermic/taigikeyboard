@testable import TaigiKeyboard
import XCTest

/// A swipe under way and its words for the strip, on a clock the test moves and with reads that are answered when
/// the test says so. The finger came down at 9 s and is swiping at 10 s.
final class SwipeReaderTests: XCTestCase {
    private struct Read {
        let question: RustEngineBridge.SwipeQuestion
        let work: DispatchWorkItem
        let answer: ([RustEngineBridge.SwipedWord]) -> Void
    }

    private var reads: [Read] = []
    private var previousWord = ""
    private var time: TimeInterval = 10
    private lazy var reader = SwipeReader(
        questionAbout: { [unowned self] path in
            RustEngineBridge.SwipeQuestion(
                path: path,
                previousWord: previousWord,
                composition: "",
                takenBack: [],
                limit: 5,
                config: RustEngineBridge.continuousAppConfig(StubEngineSettings(inputMode: .english)),
                generation: 1,
            )
        },
        shownText: { reading, isFirst in isFirst ? reading.word.capitalized : reading.word },
        uptime: { [unowned self] in time },
        readInBackground: { [unowned self] question, then in
            let work = DispatchWorkItem {}
            reads.append(Read(question: question, work: work, answer: then))
            return work
        },
    )

    /// The finger has come over `letters`.
    private func follow(_ letters: String) {
        reader.follow(DrawnSwipe.path(letters), since: 9)
    }

    /// The last read means `words`, likeliest first.
    private func answer(_ words: String...) {
        reads.last?.answer([RustEngineBridge.SwipedWord(touches: 1, readings: readings(words))])
    }

    private func readings(_ words: [String]) -> [RustEngineBridge.TouchReading] {
        words.map { RustEngineBridge.TouchReading(word: $0, probability: 1 / Double(words.count)) }
    }

    private func wait(until isReached: () -> Bool) {
        let end = Date(timeIntervalSinceNow: 5)
        while !isReached(), Date() < end {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        XCTAssertTrue(isReached())
    }

    // MARK: - Under way

    func testAnswer_isShownAsItWillBeWritten() {
        follow("he")
        XCTAssertEqual(reads.map(\.question.path), [DrawnSwipe.path("he")])
        XCTAssertEqual(reader.preview.cells, [])
        answer("he", "her")
        XCTAssertEqual(reader.preview.cells, ["He", "Her", nil])
    }

    /// Nobody tells the reader that the finger has stopped.
    func testFingerThatStops_isReadWhereItStopped() {
        follow("he")
        answer("he")
        time = 10.1
        follow("hel")
        XCTAssertEqual(reads.count, 1, "no eighth of a second has gone by")
        time = 10.2
        wait { reads.count == 2 }
        XCTAssertEqual(reads.last?.question.path, DrawnSwipe.path("hel"))
    }

    func testFingerThatGoesOn_isReadOnceMoreWhereItIsNow() {
        follow("he")
        time = 10.2
        follow("hel")
        follow("hello")
        XCTAssertEqual(reads.count, 1, "the first read is not answered")
        answer("he")
        XCTAssertEqual(reads.map(\.question.path), [DrawnSwipe.path("he"), DrawnSwipe.path("hello")])
    }

    // MARK: - Over

    func testDrop_forgetsTheWordsAndTheReadUnderWay() {
        follow("he")
        answer("he")
        time = 10.2
        follow("hello")
        XCTAssertEqual(reads.count, 2)
        reader.drop()
        XCTAssertEqual(reader.preview.cells, [])
        XCTAssertEqual(reads.last?.work.isCancelled, true)
        answer("hello")
        XCTAssertEqual(reader.preview.cells, [], "the answer comes too late")
    }

    /// The timer that was to read the finger where it stopped is gone with the swipe.
    func testDrop_readsNothingMore() {
        follow("he")
        answer("he")
        follow("hello")
        reader.drop()
        time = 10.2
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertEqual(reads.count, 1)
    }

    func testFinish_takesTheAnswerToTheSameQuestionOnly() {
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .english)))
        for (name, path, wordBefore, isSame) in [
            ("the same", DrawnSwipe.path("hello"), "say", true),
            ("drawn on", DrawnSwipe.path("hellp"), "say", false),
            ("after another word", DrawnSwipe.path("hello"), "the", false),
        ] {
            previousWord = "say"
            follow("hello")
            answer("zebra")
            previousWord = wordBefore
            let words = reader.finish(path).map(\.word)
            XCTAssertEqual(words == ["zebra"], isSame, name)
            XCTAssertFalse(words.isEmpty, name)
        }
    }

    /// A finger at rest still sends samples, of a fraction of a point.
    func testFinish_afterARest_takesTheAnswerOnTheStrip() {
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .english)))
        let keyWidth = DrawnSwipe.keySize.width
        for (name, moved, later, wordBefore, isTaken) in [
            ("rested", 0.1, 0.4, "say", true),
            ("lifted at once", 0.1, 0.1, "say", false),
            ("gone on", 0.3, 0.4, "say", false),
            ("after another word", 0.1, 0.4, "the", false),
        ] as [(String, CGFloat, TimeInterval, String, Bool)] {
            previousWord = "say"
            time = 10
            var path = DrawnSwipe.path("hello")
            reader.follow(path, since: 9)
            answer("zebra")
            var point = DrawnSwipe.center(of: "o")
            point.x += moved * keyWidth
            time += later
            path.add(point, at: 1 + later)
            previousWord = wordBefore
            XCTAssertEqual(reader.finish(path).first?.word == "zebra", isTaken, name)
        }
    }

    /// The thumb that moved last has lifted, and the other one rests until it lifts too: what counts is what the strip says
    /// of that one.
    func testFinish_afterTheOtherThumbLifted_takesTheAnswerOnTheStrip() {
        follow("he")
        answer("he")
        time = 10.2
        var path = DrawnSwipe.path("lo")
        reader.tapped(nextTo: path)
        XCTAssertEqual(reads.count, 2)
        XCTAssertEqual(reads.last?.question.path, path)
        answer("zebra")
        time = 10.6
        var point = DrawnSwipe.center(of: "o")
        point.x += 0.1 * DrawnSwipe.keySize.width
        path.add(point, at: 1.6)
        XCTAssertEqual(reader.finish(path).first?.word, "zebra")
    }

    /// An empty strip is on its way to the words for the swipe.
    func testWords_stayUntilTheStripHasItsOwn() {
        follow("he")
        answer("he", "her")
        reader.stripChanged(isEmpty: false)
        XCTAssertEqual(reader.preview.cells, ["He", "Her", nil], "the finger is still on its way")
        _ = reader.finish(DrawnSwipe.path("he"))
        XCTAssertEqual(reader.preview.cells, ["He", "Her", nil])
        reader.stripChanged(isEmpty: true)
        XCTAssertEqual(reader.preview.cells, ["He", "Her", nil])
        reader.stripChanged(isEmpty: false)
        XCTAssertEqual(reader.preview.cells, [])
    }

    func testWords_doNotStayForAStripThatHasNone() {
        follow("he")
        answer("he")
        _ = reader.finish(DrawnSwipe.path("he"))
        XCTAssertFalse(reader.preview.cells.isEmpty)
        wait { reader.preview.cells.isEmpty }
    }

    func testSwipeWithoutAWord_leavesNoneOnTheStrip() {
        follow("he")
        answer("he")
        time = 10.2
        follow("hello")
        answer()
        XCTAssertEqual(reader.preview.cells, [])
        XCTAssertEqual(reader.finish(DrawnSwipe.path("hello")), [])
    }

    /// The next swipe may begin before the strip has its words for the last one.
    func testNextSwipe_beginsWithoutTheWordsOfTheLast() {
        follow("he")
        answer("he")
        _ = reader.finish(DrawnSwipe.path("he"))
        follow("the")
        XCTAssertEqual(reader.preview.cells, [])
        XCTAssertEqual(reads.count, 2, "read at once")
        answer("the")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        XCTAssertEqual(reader.preview.cells, ["The", nil, nil], "the time of the last one's words is over")
    }

    // MARK: - In the background

    func testReadInBackground_answersOnTheMainThreadWhatAReadSaysThere() {
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .english)))
        follow("hello")
        guard let question = reads.last?.question else { return XCTFail("not read") }
        var answered: [RustEngineBridge.SwipedWord]?
        _ = TouchReadingData.read(question) { words in
            XCTAssertTrue(Thread.isMainThread)
            answered = words
        }
        XCTAssertNil(answered)
        wait { answered != nil }
        XCTAssertEqual(answered?.first?.readings.first?.word, "hello")
        XCTAssertEqual(answered, RustEngineBridge.readWords(question))
    }

    /// Those before it take their time, off the main thread.
    func testReadInBackground_cancelledBeforeItsTurn_isNotDone() {
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .english)))
        follow("hello")
        guard let question = reads.last?.question else { return XCTFail("not read") }
        var answered: [Int] = []
        let works = (0 ..< 40).map { number in
            TouchReadingData.read(question) { _ in answered.append(number) }
        }
        works[38].cancel()
        wait { answered.last == 39 }
        XCTAssertEqual(answered, (0 ..< 40).filter { $0 != 38 })
    }
}
