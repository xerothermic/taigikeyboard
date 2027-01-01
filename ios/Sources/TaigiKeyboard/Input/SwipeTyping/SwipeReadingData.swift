// Swipe typing: has the engine load the bundled files swipes are read with. Foundation only.

import Foundation

/// The network and the English word data of `docs/engine/touch.md`, bundled next to this file. The
/// Taigi words are the dictionary's own.
enum SwipeReadingData {
    private static let queue = DispatchQueue(label: "SwipeReadingData", qos: .userInitiated)

    /// Loads, off the main thread, what the swipes of the input mode of `settings` need and is not
    /// loaded yet, so that the first swipe does not wait for it. Called again whenever the input
    /// mode or the dictionary switches may have changed; does nothing for TPS, which takes no swipe.
    static func load(for settings: EngineSettings, from bundle: Bundle = .main) {
        guard settings.inputMode != .tps, let files = files(in: bundle) else { return }
        let config = RustEngineBridge.continuousAppConfig(settings)
        queue.async {
            RustEngineBridge.prepareSwipes(files: files, config: config)
        }
    }

    /// Nil when one of them is missing from `bundle`: `make ios-lexicons` was not run before the build.
    static func files(in bundle: Bundle) -> RustEngineBridge.SwipeFiles? {
        guard let network = bundle.path(forResource: "swipe_network", ofType: "kvsw"),
              let englishWords = bundle.path(forResource: "english_words", ofType: "txt"),
              let englishBigrams = bundle.path(forResource: "english_bigrams", ofType: "bin")
        else {
            RustEngineBridge.recordFailure(op: "swipeFiles", message: "a file swipes are read with is not bundled")
            return nil
        }
        return RustEngineBridge.SwipeFiles(network: network, englishWords: englishWords, englishBigrams: englishBigrams)
    }
}
