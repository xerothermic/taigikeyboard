import Foundation
import SwiftProtobuf

// MARK: - RustEngineBridge Touch surface

/// What touches on the letter keys mean (`engine/touch`, `docs/engine/touch.md`): which words a finger
/// drawn across them may write, and which English word was meant by keys pressed one by one. The
/// language is the input mode of the settings; the engine refuses TPS, which no swipe writes, and reads
/// key presses in English only. The English words that nobody else knows it learns from the user.
extension RustEngineBridge {
    // MARK: - Synthesized value types

    /// The bundled files touches are read with, as absolute paths.
    struct TouchFiles: Equatable, Sendable {
        /// What reads swipes; nil where none will come.
        let network: String?
        let englishWords: String
        let englishBigrams: String
    }

    /// A swipe to be read, with what its words depend on: as long as nothing is written, two equal ones have
    /// the same answer.
    struct SwipeQuestion: Equatable, Sendable {
        /// The path as it was drawn.
        let path: SwipePath
        /// English: the word before the caret when only spaces part it from what the swipe writes, else empty.
        /// TL / POJ: an English word there, composed or in the document.
        let previousWord: String
        /// TL / POJ: the letters being composed. The engine has them, and takes the word before from there.
        let composition: String
        /// Words the user has just deleted after a swipe, which the next one is unlikely to mean.
        let takenBack: [String]
        /// How many readings to answer at most.
        let limit: Int
        let config: Taigi_Engine_AppConfig
        /// That of the composition.
        let generation: UInt64
        /// What both thumbs have drawn, `path` last, on a keyboard in two halves; nil for a swipe by itself.
        var thumbs: Thumbs?

        /// Whether `other` is the same but for its path.
        func isAlike(_ other: SwipeQuestion) -> Bool {
            previousWord == other.previousWord && composition == other.composition && takenBack == other.takenBack
                && limit == other.limit && config == other.config && generation == other.generation
                && (thumbs == other.thumbs || thumbs.flatMap { mine in other.thumbs.map(mine.isAlike) } == true)
        }

        /// Touches that may have written one word, each thumb the letters of its own half, or several.
        struct Thumbs: Equatable, Sendable {
            let halves: KeyboardHalves
            /// In the order they came down.
            let touches: [SwipeTouches.Touch]
            /// So many of them, the first ones, have written `standingText`, the last thing before the caret.
            /// `previousWord` is then the word before that.
            let standing: Int
            let standingText: String

            init?(_ touches: SwipeTouches, standingText: String) {
                guard let halves = touches.halves else { return nil }
                self.halves = halves
                self.touches = Array(touches.toRead)
                standing = touches.standing?.touches ?? 0
                self.standingText = standingText
            }

            /// Whether `other` has the same touches, as far as they had come.
            func isAlike(_ other: Thumbs) -> Bool {
                halves == other.halves && standing == other.standing && standingText == other.standingText
                    && touches.count == other.touches.count
                    && zip(touches, other.touches).allSatisfy { $0.landed == $1.landed && $0.isDrawn == $1.isDrawn }
            }
        }
    }

    /// One word touches may mean.
    struct TouchReading: Equatable, Sendable {
        /// English: the word as it is written (`don't`, `Monday`). TL / POJ: the letters of its
        /// reading, without tones and hyphens (`taiuan`).
        let word: String
        /// How likely it is what was meant, from 0 to 1.
        let probability: Double
        /// TL / POJ: an English word, written as it is in English (English Words in Taigi).
        var isEnglish = false
    }

    /// TL / POJ: how the letters being composed came to be there, by which the engine reads what was meant by
    /// them.
    struct PendingWord: Equatable, Sendable {
        enum Origin: Equatable, Sendable {
            /// Key by key. `previousWord` is the English word right before the composition, else empty.
            case typed(TypedTouches.Word, previousWord: String)
            /// By a swipe: all it may mean, likeliest first.
            case swiped([TouchReading])
        }

        let origin: Origin
        /// Whether letters that are nearly an English word, and cannot be Taigi, may be written as that word.
        let isEnglishCorrected: Bool
        /// Whether letters may be read as another Taigi spelling, where their keys were hit beside those of it.
        let isTaigiCorrected: Bool
    }

    /// A word that touches wrote, or letters that they tapped: those have no readings.
    struct SwipedWord: Equatable, Sendable {
        /// How many touches wrote it.
        let touches: Int
        /// What it may be, likeliest first.
        let readings: [TouchReading]
    }

    /// What is made of an English word typed key by key.
    struct TapReadings: Equatable, Sendable {
        static let none = TapReadings(words: [], correction: nil, isWord: false)

        /// What it may be, or, unfinished, become: likeliest first, in the case of the word list, the
        /// word as typed among them where it is likely enough.
        let words: [TouchReading]
        /// What a space typed next should write in its place; nil to leave it.
        let correction: String?
        /// Whether it is a word as it stands, whatever its capitals.
        let isWord: Bool
    }

    /// An English word the user has finished and left standing.
    struct FinishedWord: Equatable {
        let word: TypedTouches.Word
        /// The word before it, as for `readTaps`.
        let previousWord: String
        /// How the system or the user writes it, where they know it.
        let knownAs: String?
        /// How it came to stand there.
        let finish: Taigi_Engine_WordFinish
        /// Whether a word has a capital in this place anyway, as at the start of a sentence.
        let isCapitalGiven: Bool

        /// One that the keyboard wrote: a correction, a pick, a swipe. All it says is that it was used.
        static func written(_ text: String) -> FinishedWord {
            FinishedWord(
                word: .untouched(text),
                previousWord: "",
                knownAs: nil,
                finish: .written,
                isCapitalGiven: false,
            )
        }
    }

    // MARK: - Methods

    /// Loads what the touches of the input mode in `config` are read with and is not loaded yet: tenths
    /// of a second the first time, next to nothing after. Call it off the main thread and once the
    /// lexicon is installed, whose words the TL / POJ swipes write. Returns whether all of it is
    /// loaded.
    @discardableResult
    static func prepareTouch(files: TouchFiles, config: Taigi_Engine_AppConfig) -> Bool {
        var payload = Taigi_Engine_PrepareTouch()
        payload.networkPath = files.network ?? ""
        payload.englishWordsPath = files.englishWords
        payload.englishBigramsPath = files.englishBigrams
        return touchDispatch(method: .prepare(payload), op: "prepareTouch", generation: 0, config: config) != nil
    }

    /// The words a swipe may mean, likeliest first; none when it meets no word. On any thread.
    ///
    /// The word before counts. TL / POJ: where nothing is being composed it is the last word committed, by the
    /// time `nowMs`.
    static func readSwipe(
        _ question: SwipeQuestion,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
    ) -> [TouchReading] {
        let path = question.path.straightened
        var payload = Taigi_Engine_ReadSwipe()
        payload.keys = path.keyOfEachLetter.map(letterKey)
        payload.x = path.samples.map { Float($0.point.x) }
        payload.y = path.samples.map { Float($0.point.y) }
        payload.time = path.samples.map { Float($0.time) }
        return answer(to: payload, of: question, nowMs: nowMs).readings.map(touchReading)
    }

    /// What `question` is about, in the order it was written: a swipe by itself is one word of one touch. On any
    /// thread.
    static func readWords(
        _ question: SwipeQuestion,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
    ) -> [SwipedWord] {
        guard let thumbs = question.thumbs else {
            return [SwipedWord(touches: 1, readings: readSwipe(question, nowMs: nowMs))]
        }
        var payload = Taigi_Engine_ReadSwipe()
        let halves = thumbs.halves
        payload.keys = (halves.left + halves.right.filter { !halves.has($0.letter, on: .left) }).map(letterKey)
        payload.thumbs.leftKeys = halves.left.map(letterKey)
        payload.thumbs.rightKeys = halves.right.map(letterKey)
        let (start, now) = (thumbs.touches[0].landed, thumbs.touches.map(\.lastHeard).max() ?? 0)
        payload.thumbs.touches = thumbs.touches.map { thumbTouch($0, since: start, until: now) }
        payload.thumbs.standing = UInt32(clamping: thumbs.standing)
        payload.thumbs.standingText = thumbs.standingText
        return answer(to: payload, of: question, nowMs: nowMs).words.map { word in
            SwipedWord(touches: Int(word.touches), readings: word.readings.map(touchReading))
        }
    }

    private static func answer(
        to swipe: Taigi_Engine_ReadSwipe,
        of question: SwipeQuestion,
        nowMs: Int64,
    ) -> Taigi_Engine_SwipeReadings {
        var payload = swipe
        payload.previousWord = question.previousWord
        payload.takenBack = question.takenBack
        payload.limit = UInt32(clamping: question.limit)
        payload.nowMs = nowMs
        guard let response = touchDispatch(
            method: .readSwipe(payload),
            op: "readSwipe",
            generation: question.generation,
            config: question.config,
        ) else { return .init() }
        guard case let .swipeReadings(result)? = response.result else {
            recordFailure(op: "readSwipe", message: "missing swipe readings")
            return .init()
        }
        return result
    }

    /// What the English word `word` may be that was typed key by key; `.none` when it holds anything
    /// but a–z, digits and apostrophes.
    ///
    /// `previousWord` is the word before it when only spaces part the two, else empty. `isFinished`: a
    /// space or a mark follows the word already. `mayFinish`: a space may also write the rest of a word
    /// that `word` only begins. `knownAs` is how the system or the user writes the word, where they know
    /// it: as it was typed, or with a capital.
    static func readTaps(
        _ word: TypedTouches.Word,
        previousWord: String,
        isFinished: Bool,
        mayFinish: Bool,
        knownAs: String?,
        limit: Int,
        settings: EngineSettings,
    ) -> TapReadings {
        var payload = taps(of: word, previousWord: previousWord, knownAs: knownAs)
        payload.isFinished = isFinished
        payload.mayFinish = mayFinish
        payload.limit = UInt32(clamping: limit)
        guard let response = touchDispatch(
            method: .readTaps(payload),
            op: "readTaps",
            generation: 0,
            config: continuousAppConfig(settings),
        ) else { return .none }
        guard case let .tapReadings(result)? = response.result else {
            recordFailure(op: "readTaps", message: "missing tap readings")
            return .none
        }
        return TapReadings(
            words: result.readings.map(touchReading),
            correction: result.correction.isEmpty ? nil : result.correction,
            isWord: result.isWord,
        )
    }

    /// Takes `words`, as they are written, for the user's own English words (names of their contacts),
    /// which swipes and key presses may then mean too, in place of those set before.
    static func setOwnWords(_ words: [String]) {
        var payload = Taigi_Engine_SetOwnWords()
        payload.words = words
        _ = touchDispatch(method: .setOwnWords(payload), op: "setOwnWords", generation: 0, config: .init())
    }

    /// Has the engine learn from `finished`: which words it takes, and after how many uses, is the engine's to
    /// say. Call it off the main thread, once `prepareTouch` has loaded English.
    static func learnWord(_ finished: FinishedWord) {
        var payload = Taigi_Engine_LearnWord()
        payload.word = taps(of: finished.word, previousWord: finished.previousWord, knownAs: finished.knownAs)
        payload.finish = finished.finish
        payload.capitalIsGiven = finished.isCapitalGiven
        _ = touchDispatch(
            method: .learnWord(payload),
            op: "learnWord",
            generation: 0,
            config: appConfig(mode: .english),
        )
    }

    static func proto(of word: PendingWord) -> Taigi_Engine_PendingWord {
        var proto = Taigi_Engine_PendingWord()
        switch word.origin {
        case let .typed(typed, previousWord):
            proto.typed = taps(of: typed, previousWord: previousWord, knownAs: nil)
        case let .swiped(readings):
            proto.swiped.readings = readings.map { reading in
                var proto = Taigi_Engine_TouchReading()
                proto.text = reading.word
                proto.probability = Float(reading.probability)
                proto.isEnglish = reading.isEnglish
                return proto
            }
        }
        proto.correctsEnglish = word.isEnglishCorrected
        proto.correctsTaigi = word.isTaigiCorrected
        return proto
    }

    private static func taps(
        of word: TypedTouches.Word,
        previousWord: String,
        knownAs: String?,
    ) -> Taigi_Engine_ReadTaps {
        var proto = Taigi_Engine_ReadTaps()
        proto.keys = word.keys.map(letterKey)
        proto.typed = word.text
        proto.x = word.points.map { point in point.map { Float($0.x) } ?? .nan }
        proto.y = word.points.map { point in point.map { Float($0.y) } ?? .nan }
        proto.previousWord = previousWord
        proto.knownAs = knownAs ?? ""
        return proto
    }

    /// `touch` with its times counted from `start`. It lasts until its finger has lifted, or until `now`: nobody tells of
    /// one that rests. One that stayed on its key is a tap there.
    private static func thumbTouch(
        _ touch: SwipeTouches.Touch,
        since start: TimeInterval,
        until now: TimeInterval,
    ) -> Taigi_Engine_ThumbTouch {
        var samples = touch.path.straightened.samples
        if !touch.isDrawn {
            samples = Array(samples.prefix(1))
        }
        let end = (touch.lifted ?? now) - touch.landed
        if let last = samples.last, last.time < end {
            samples.append(SwipePath.Sample(point: last.point, time: end))
        }
        var proto = Taigi_Engine_ThumbTouch()
        proto.isRight = touch.half == .right
        proto.x = samples.map { Float($0.point.x) }
        proto.y = samples.map { Float($0.point.y) }
        proto.time = samples.map { Float(touch.landed - start + $0.time) }
        return proto
    }

    private static func letterKey(_ key: SwipePath.Key) -> Taigi_Engine_LetterKey {
        var proto = Taigi_Engine_LetterKey()
        proto.text = key.letter
        proto.x = Float(key.frame.origin.x)
        proto.y = Float(key.frame.origin.y)
        proto.width = Float(key.frame.size.width)
        proto.height = Float(key.frame.size.height)
        return proto
    }

    private static func touchReading(_ proto: Taigi_Engine_TouchReading) -> TouchReading {
        TouchReading(word: proto.text, probability: Double(proto.probability), isEnglish: proto.isEnglish)
    }

    /// Encode → FFI roundtrip → decode for the touch slice.
    private static func touchDispatch(
        method: Taigi_Engine_TouchRequest.OneOf_Method,
        op: String,
        generation: UInt64,
        config: Taigi_Engine_AppConfig,
    ) -> Taigi_Engine_TouchResponse? {
        var touch = Taigi_Engine_TouchRequest()
        touch.method = method

        var request = Taigi_Engine_Request()
        request.id = nextRequestID()
        request.generation = generation
        request.configSnapshot = config
        request.payload = .touch(touch)

        guard let response = send(request, op: op) else { return nil }
        guard response.error == .ok else {
            recordFailure(op: op, message: "engine returned \(response.error)")
            return nil
        }
        guard case let .touch(payload) = response.payload else {
            recordFailure(op: op, message: "missing touch payload")
            return nil
        }
        return payload
    }
}
