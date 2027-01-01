import Foundation
import SwiftProtobuf

// MARK: - RustEngineBridge Touch surface

/// Swipe reading (`engine/touch`, `docs/engine/touch.md`): which words a finger drawn across the
/// letter keys may mean. The language is the input mode of the settings; the engine refuses TPS,
/// which no swipe writes.
extension RustEngineBridge {
    // MARK: - Synthesized value types

    /// The bundled files swipes are read with, as absolute paths.
    struct SwipeFiles: Equatable, Sendable {
        let network: String
        let englishWords: String
        let englishBigrams: String
    }

    /// One word a swipe may mean.
    struct SwipeReading: Equatable, Sendable {
        /// English: the word as it is written (`don't`, `Monday`). TL / POJ: the letters of its
        /// reading, without tones and hyphens (`taiuan`).
        let word: String
        /// How likely it is what was meant, from 0 to 1.
        let probability: Double
    }

    // MARK: - Methods

    /// Loads what the swipes of the input mode in `config` need and is not loaded yet: tenths of a
    /// second the first time, next to nothing after. Call it off the main thread and once the
    /// lexicon is installed, whose words the TL / POJ swipes write. Returns whether all of it is
    /// loaded.
    @discardableResult
    static func prepareSwipes(files: SwipeFiles, config: Taigi_Engine_AppConfig) -> Bool {
        var payload = Taigi_Engine_PrepareTouch()
        payload.networkPath = files.network
        payload.englishWordsPath = files.englishWords
        payload.englishBigramsPath = files.englishBigrams
        return touchDispatch(method: .prepare(payload), op: "prepareSwipes", generation: 0, config: config) != nil
    }

    /// The words `path` may mean, likeliest first and at most `limit`; none when it meets no word.
    ///
    /// The word before counts. TL / POJ: the engine takes it from the composition of `generation`,
    /// or from the last word committed by `nowMs`. English: `previousWord`, the word before the
    /// caret when only spaces part it from what the swipe writes, else empty. `takenBack` are words
    /// the user has just deleted after a swipe, which the next one is unlikely to mean.
    static func readSwipe(
        _ path: SwipePath,
        previousWord: String,
        takenBack: [String],
        limit: Int,
        nowMs: Int64,
        settings: EngineSettings,
        generation: UInt64,
    ) -> [SwipeReading] {
        var payload = Taigi_Engine_ReadSwipe()
        payload.keys = path.keyOfEachLetter.map { key in
            var proto = Taigi_Engine_LetterKey()
            proto.text = key.letter
            proto.x = Float(key.frame.origin.x)
            proto.y = Float(key.frame.origin.y)
            proto.width = Float(key.frame.size.width)
            proto.height = Float(key.frame.size.height)
            return proto
        }
        payload.x = path.samples.map { Float($0.point.x) }
        payload.y = path.samples.map { Float($0.point.y) }
        payload.time = path.samples.map { Float($0.time) }
        payload.previousWord = previousWord
        payload.takenBack = takenBack
        payload.limit = UInt32(clamping: limit)
        payload.nowMs = nowMs
        guard let response = touchDispatch(
            method: .readSwipe(payload),
            op: "readSwipe",
            generation: generation,
            config: continuousAppConfig(settings),
        ) else { return [] }
        guard case let .swipeReadings(result)? = response.result else {
            recordFailure(op: "readSwipe", message: "missing swipe readings")
            return []
        }
        return result.readings.map { SwipeReading(word: $0.text, probability: Double($0.probability)) }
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
