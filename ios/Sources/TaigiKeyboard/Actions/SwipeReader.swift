// Swipe typing: has the engine read a swipe, now and then while the finger is on its way and once when it lifts.

import Foundation

/// What a swipe means: for the strip while it is under way (`preview`), and for the text once it is over.
///
/// Glue between the finger (`KeyTouchController`), the clock and the engine. When to read for the strip, and
/// whether the answer still counts, is for `SwipePreviewTiming` to say. Main thread only; the reads for the strip
/// run off it, and the one at the end does not wait for them.
final class SwipeReader {
    typealias Question = RustEngineBridge.SwipeQuestion
    typealias Words = [RustEngineBridge.SwipedWord]
    /// Reads off the main thread and answers on it. The work returned is dropped by cancelling it.
    typealias ReadInBackground = (Question, _ then: @escaping (Words) -> Void) -> DispatchWorkItem

    /// How long the words of a swipe that is over wait for the strip's own, in seconds.
    private static let longestHandover: TimeInterval = 0.25

    /// The words of the swipe under way, for the strip.
    let preview = SwipePreview()

    private let logger = DebugLogger(category: "SwipeReader")
    private let questionAbout: (SwipePath) -> Question
    private let shownText: (_ word: RustEngineBridge.TouchReading, _ isFirst: Bool) -> String
    private let uptime: () -> TimeInterval
    private let readInBackground: ReadInBackground

    private var timing = SwipePreviewTiming()
    /// The swipe under way, as far as it has come.
    private var path = SwipePath(keys: [])
    private var readUnderWay: DispatchWorkItem?
    private var lastAnswer: (question: Question, words: Words)?
    /// While a swipe is under way the next look at whether to read, then the end of its words.
    private var timer: DispatchWorkItem?

    /// `questionAbout` is what to ask about a path now, `shownText` a word of the answer as the strip shows it, the first
    /// one or one after it.
    init(
        questionAbout: @escaping (SwipePath) -> Question,
        shownText: @escaping (_ word: RustEngineBridge.TouchReading, _ isFirst: Bool) -> String,
        uptime: @escaping () -> TimeInterval,
        readInBackground: @escaping ReadInBackground = TouchReadingData.read,
    ) {
        self.questionAbout = questionAbout
        self.shownText = shownText
        self.uptime = uptime
        self.readInBackground = readInBackground
    }

    /// The finger that went down at `touchDownTime` is swiping, and `path` is how far it has come. With both thumbs on
    /// their way it is either's, and the strip has the last word of both.
    func follow(_ path: SwipePath, since touchDownTime: TimeInterval) {
        guard let point = path.samples.last?.point, let key = path.keys.first else { return }
        if !timing.isSwiping {
            drop()
            timing.begin(touchDownTime: touchDownTime, keyWidth: key.frame.size.width)
        }
        self.path = path
        timing.move(to: point)
        readWhenDue()
    }

    /// The other thumb has tapped a letter or lifted, and `path` is how far the one has come that still draws.
    func tapped(nextTo path: SwipePath) {
        self.path = path
        if let point = path.samples.last?.point {
            timing.move(to: point)
        }
        timing.tapped()
        readWhenDue()
    }

    /// The swipe is over, and `path` is all of it: what it means, likeliest first. Read at once, unless the last
    /// read for the strip was of the very same, or the finger has rested since where that found it: who looks at
    /// the strip before they lift means the word it highlights. Its words stay there until the strip has its own.
    func finish(_ path: SwipePath) -> [RustEngineBridge.TouchReading] {
        finish(questionAbout(path)).last?.readings ?? []
    }

    /// The same of what both thumbs have drawn: word by word.
    func finish(_ question: Question) -> Words {
        if let point = question.path.samples.last?.point {
            timing.move(to: point)
        }
        let isAtRest = timing.isResting(at: uptime())
        let answer = lastAnswer.flatMap { last in
            last.question == question || isAtRest && last.question.isAlike(question) ? last.words : nil
        }
        stop()
        wait(Self.longestHandover) { $0.preview.clear() }
        return answer ?? RustEngineBridge.readWords(question)
    }

    /// The swipe is over and means nothing: the strip has its own words back.
    func drop() {
        stop()
        preview.clear()
    }

    /// The strip's own words have changed. Those of a swipe that is over make way for them, but not for an empty
    /// strip, which the words for the swipe follow at once.
    func stripChanged(isEmpty: Bool) {
        guard !timing.isSwiping, !isEmpty else { return }
        preview.clear()
    }

    // MARK: - Private

    private func stop() {
        timing.end()
        readUnderWay?.cancel()
        readUnderWay = nil
        lastAnswer = nil
        timer?.cancel()
        timer = nil
    }

    private func readWhenDue() {
        let now = uptime()
        switch timing.step(at: now) {
        case .rest:
            break
        case let .wait(until):
            if timer == nil {
                wait(until - now) { $0.readWhenDue() }
            }
        case let .read(number):
            let question = questionAbout(path)
            readUnderWay = readInBackground(question) { [weak self] words in
                self?.take(words, number: number, to: question, askedAt: now)
            }
        }
    }

    private func take(_ words: Words, number: Int, to question: Question, askedAt: TimeInterval) {
        guard timing.takesAnswer(to: number) else { return }
        let readings = words.last?.readings ?? []
        logger.debug(
            "[SWIPE] under way samples=\(question.path.samples.count) readings=\(readings.count) "
                + "ms=\(Int((uptime() - askedAt) * 1000))",
        )
        lastAnswer = (question, words)
        preview.show(
            readings.map { shownText($0, words.count == 1) },
            probability: readings.first?.probability ?? 0,
        )
        readWhenDue()
    }

    private func wait(_ seconds: TimeInterval, then action: @escaping (SwipeReader) -> Void) {
        let timer = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.timer = nil
            action(self)
        }
        self.timer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: timer)
    }
}
