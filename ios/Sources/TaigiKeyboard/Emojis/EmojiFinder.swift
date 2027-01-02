// Emoji search: finds the emoji for a query, off the main thread.

import Foundation

/// Brings together the lexicon, which knows what the letters of a query may be written with, and the words of the
/// emoji (`EmojiSearchIndex`).
enum EmojiFinder {
    /// More than anybody looks through.
    private static let mostEmoji = 60
    /// Enough rows of the lexicon for the Hanji meant to be among them, whatever else begins with the same letters.
    private static let mostRows = 200

    /// Looks for the emoji that `query` means under the settings as they are now, and hands them to `then` on the main
    /// thread. Cancelled before its turn has come, nothing is looked for.
    ///
    /// Every dictionary is asked, also those that the user has switched off: their words would be in the way where one types.
    /// By default 韓國 and 食飯 are in none of the others.
    ///
    /// Nothing stays in memory in between: the file of the words is opened for each search.
    static func find(_ query: String, then: @escaping ([FoundEmoji]) -> Void) -> DispatchWorkItem {
        let settings = SharedSettings.shared
        let isEnglishMode = settings.inputMode == .english
        // There are no Bopomofo keys in English mode, so Taigi typed there is Latin letters whatever the mode before.
        let isTpsBefore = isEnglishMode && settings.lastTaigiInputMode == .tps
        let taigiMode = isEnglishMode ? (isTpsBefore ? .tl : settings.lastTaigiInputMode) : settings.inputMode
        let isCustomDictionaryEnabled = settings.isCustomDictEnabled
        let work = DispatchWorkItem {
            let rows = RustEngineBridge.dictionarySearch(
                query: query,
                inputMode: taigiMode.rawValue,
                toggles: .all,
                customDictionaryEnabled: isCustomDictionaryEnabled,
                limit: mostRows,
            ) ?? []
            let terms = EmojiSearchTerms(
                query: query,
                words: rows.filter(\.hasHanji).map { .init(hanji: $0.hanji, romanization: $0.roman) },
                isEnglishMode: isEnglishMode,
            )
            let found = EmojiSearchIndex(bundle: .main)
                .emoji(for: terms, limit: mostEmoji, isShown: TaigiEmojiData.isRenderable)
            DispatchQueue.main.async { then(found) }
        }
        // Waits for the user data to open, as every search of the lexicon does.
        EngineUserDataClient.requests.async(execute: work)
        return work
    }
}
