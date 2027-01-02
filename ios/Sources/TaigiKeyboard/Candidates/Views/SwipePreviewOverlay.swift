// Swipe typing: the words of the swipe under way, in place of the strip's own.

import KeyboardKit
import SwiftUI

/// Shows the words of `SwipePreview` while it has any. The strip's own stay underneath as they are, and are
/// there again, scrolled as they were, after a swipe that writes nothing.
///
/// In every mode the words stand in cells of equal width, like those of English mode: a word keeps its place
/// while the others change. There is nothing to tap before the finger lifts.
struct SwipePreviewOverlay: ViewModifier {
    @Environment(SwipePreview.self) private var preview: SwipePreview?

    func body(content: Content) -> some View {
        let words = preview?.cells ?? []
        ZStack {
            content
                .opacity(words.isEmpty ? 1 : 0)
            if !words.isEmpty {
                EnglishCandidateRow(suggestions: Self.suggestions(for: words), onSuggestionTap: { _ in })
                    .allowsHitTesting(false)
            }
        }
    }

    /// The first word is the one a lift would write.
    private static func suggestions(for words: [String?]) -> [AutocompleteSuggestion?] {
        let chosen = [EnglishStrip.roleInfoKey: EnglishStrip.Role.chosen.rawValue]
        return words.enumerated().map { index, word in
            word.map { AutocompleteSuggestion(text: $0, title: $0, additionalInfo: index == 0 ? chosen : [:]) }
        }
    }
}
