// Swipe typing: the words the strip has while the finger is still on its way, and the cells they stand in.

import Foundation
import Observation

/// What the swipe under way may mean, shown in place of the strip's own words (`SwipePreviewOverlay`).
///
/// The first cell has the word a lift would write now. Which words there are, and how likely each is, changes
/// with every read, so a word that is still there keeps its cell, and only the best one moves to the first.
@Observable
final class SwipePreview {
    /// What the first word of a swipe has to be worth to be shown, from 0 to 1. From then on the strip follows
    /// the finger, however unlikely its words become: it would write them.
    private static let leastProbability = 0.25

    /// The word of each cell, nil where a cell is empty; no cells while there is nothing to show.
    private(set) var cells: [String?] = []

    /// The swipe means one of `words`, likeliest first. `probability` is that of the first, from 0 to 1.
    func show(_ words: [String], probability: Double) {
        guard !cells.isEmpty || probability >= Self.leastProbability else { return }
        let next = Self.cells(for: words, after: cells)
        if next != cells {
            cells = next
        }
    }

    func clear() {
        if !cells.isEmpty {
            cells = []
        }
    }

    /// `words` in as many cells as the strip has when a word is typed, where `before` had them.
    private static func cells(for words: [String], after before: [String?]) -> [String?] {
        guard let best = words.first else { return [] }
        var others: [String] = []
        for word in words where word != best && !others.contains(word) {
            others.append(word)
        }
        others = Array(others.prefix(EnglishStrip.cellCount - 1))
        var cells = [String?](repeating: nil, count: EnglishStrip.cellCount)
        cells[0] = best
        for index in cells.indices.dropFirst() where before.indices.contains(index) {
            if let word = before[index], let other = others.firstIndex(of: word) {
                cells[index] = others.remove(at: other)
            }
        }
        for index in cells.indices where cells[index] == nil && !others.isEmpty {
            cells[index] = others.removeFirst()
        }
        return cells
    }
}
