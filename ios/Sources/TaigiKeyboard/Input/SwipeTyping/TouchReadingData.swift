// Typing by touch: has the engine load the bundled files swipes and key presses are read with.
// Foundation only.

import Foundation

/// The network and the English word data of `docs/engine/touch.md`, bundled next to this file. The
/// Taigi words are the dictionary's own.
enum TouchReadingData {
    private static let queue = DispatchQueue(label: "TouchReadingData", qos: .userInitiated)

    /// Whether the engine has the English words, without which it reads no English. Main thread only.
    private(set) static var isEnglishReady = false
    /// What the words were loaded for last. Main thread only.
    private static var readyFor: Taigi_Engine_AppConfig?

    /// Loads, off the main thread, what the input mode of `settings` needs and is not loaded yet, so
    /// that the first swipe does not wait for it. Called again whenever the input mode or the
    /// dictionary switches may have changed; does nothing for TPS, which takes no swipe.
    /// `readsSwipes`: swipe typing is on. `whenReady` is called on the main thread by the call that gets
    /// the words ready for other settings than before: until then the letters typed are read without them.
    static func load(
        for settings: EngineSettings,
        readsSwipes: Bool,
        from bundle: Bundle = .main,
        whenReady: @escaping () -> Void = {},
    ) {
        guard settings.inputMode != .tps, let files = files(in: bundle, readsSwipes: readsSwipes) else { return }
        let isEnglish = readsEnglish(settings)
        let config = RustEngineBridge.continuousAppConfig(settings)
        queue.async {
            guard RustEngineBridge.prepareTouch(files: files, config: config) else { return }
            DispatchQueue.main.async {
                isEnglishReady = isEnglishReady || isEnglish
                guard readyFor != config else { return }
                readyFor = config
                whenReady()
            }
        }
    }

    /// Has a swipe read off the main thread, one after the other and after what is still loading, and hands
    /// `then` the answer on the main thread. Cancelled before its turn has come, it is not read.
    static func read(
        _ question: RustEngineBridge.SwipeQuestion,
        then: @escaping ([RustEngineBridge.SwipedWord]) -> Void,
    ) -> DispatchWorkItem {
        let work = DispatchWorkItem {
            let words = RustEngineBridge.readWords(question)
            DispatchQueue.main.async { then(words) }
        }
        queue.async(execute: work)
        return work
    }

    /// Has the engine take the names of the user's contacts for English words, off the main thread.
    static func setOwnWords(_ words: [String]) {
        queue.async {
            RustEngineBridge.setOwnWords(words)
        }
    }

    /// Has the engine learn from an English word the user has finished, off the main thread. Only once
    /// `isEnglishReady`.
    static func learn(_ word: RustEngineBridge.FinishedWord) {
        queue.async {
            RustEngineBridge.learnWord(word)
        }
    }

    /// The same as `load` at once, for tests: after every load that was asked for before it.
    static func loadNow(for settings: EngineSettings, from bundle: Bundle = .main) -> Bool {
        guard let files = files(in: bundle, readsSwipes: true) else { return false }
        let config = RustEngineBridge.continuousAppConfig(settings)
        guard queue.sync(execute: { RustEngineBridge.prepareTouch(files: files, config: config) }) else { return false }
        isEnglishReady = isEnglishReady || readsEnglish(settings)
        readyFor = config
        return true
    }

    /// Whether the engine gets the English words ready for `settings`.
    private static func readsEnglish(_ settings: EngineSettings) -> Bool {
        settings.inputMode == .english || settings.isEnglishAmongTaigi
    }

    /// Nil when one of them is missing from `bundle`: `make ios-lexicons` was not run before the build.
    static func files(in bundle: Bundle, readsSwipes: Bool) -> RustEngineBridge.TouchFiles? {
        guard let network = bundle.path(forResource: "swipe_network", ofType: "kvsw"),
              let englishWords = bundle.path(forResource: "english_words", ofType: "txt"),
              let englishBigrams = bundle.path(forResource: "english_bigrams", ofType: "bin")
        else {
            RustEngineBridge.recordFailure(op: "touchFiles", message: "a file touches are read with is not bundled")
            return nil
        }
        return RustEngineBridge.TouchFiles(
            network: readsSwipes ? network : nil,
            englishWords: englishWords,
            englishBigrams: englishBigrams,
        )
    }
}
