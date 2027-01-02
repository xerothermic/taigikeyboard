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

        /// Whether `other` is the same but for its path.
        func isAlike(_ other: SwipeQuestion) -> Bool {
            previousWord == other.previousWord && composition == other.composition && takenBack == other.takenBack
                && limit == other.limit && config == other.config && generation == other.generation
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

    /// TL / POJ: how the letters being composed came to be there, by which the engine reads them as an English
    /// word.
    struct PendingWord: Equatable, Sendable {
        enum Origin: Equatable, Sendable {
            /// Key by key. `previousWord` is the English word right before the composition, else empty.
            case typed(TypedTouches.Word, previousWord: String)
            /// By a swipe: all it may mean, likeliest first.
            case swiped([TouchReading])
        }

        let origin: Origin
        /// Whether letters that are nearly a word, and cannot be Taigi, may be written as that word.
        let isCorrected: Bool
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
        payload.previousWord = question.previousWord
        payload.takenBack = question.takenBack
        payload.limit = UInt32(clamping: question.limit)
        payload.nowMs = nowMs
        guard let response = touchDispatch(
            method: .readSwipe(payload),
            op: "readSwipe",
            generation: question.generation,
            config: question.config,
        ) else { return [] }
        guard case let .swipeReadings(result)? = response.result else {
            recordFailure(op: "readSwipe", message: "missing swipe readings")
            return []
        }
        return result.readings.map(touchReading)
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
        proto.corrects = word.isCorrected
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
