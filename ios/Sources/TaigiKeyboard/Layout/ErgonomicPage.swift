// Ergonomic layouts (iOS only, not for upstream): the keys of a KeyboardKit layout as the geometry of the bent rows
// takes them (`ErgonomicLayout`).

import CoreGraphics
import KeyboardKit

struct ErgonomicPage {
    /// Each row from left to right, without the empty cells. The ids go by the place in the layout, so a key keeps
    /// its own from one shape to the next.
    let rows: [[ErgonomicLayout.Key]]
    /// The ids of the keys that type a letter, which a swipe may mean.
    let letters: Set<String>
    private let items: [String: KeyboardLayoutItem]

    init(_ itemRows: KeyboardLayoutItemRows) {
        var items: [String: KeyboardLayoutItem] = [:]
        rows = itemRows.enumerated().map { row, rowItems in
            rowItems.enumerated().compactMap { column, item in
                guard item.action != .none else { return nil }
                let id = "r\(row)k\(column)"
                items[id] = item
                return ErgonomicLayout.Key(id: id, width: Self.width(of: item))
            }
        }
        self.items = items
        letters = Set(items.filter { _, item in
            guard case let .character(character) = item.action else { return false }
            return SwipeTypingKeys.letter(forCharacter: character) != nil
        }.keys)
    }

    /// The item of the key with `id` (`ErgonomicLayout.Placement.keyID`).
    func item(of id: String) -> KeyboardLayoutItem? {
        items[id]
    }

    /// The keys in D's and J's places, whatever they type (`ErgonomicShaping.triggerRoles`); none on a page without
    /// such a row.
    var shapingKeys: Set<KeyboardAction> {
        let typingRows = rows.map { row in
            row.map(\.id).filter { id in
                guard case .character = items[id]?.action else { return false }
                return true
            }
        }
        return Set(ErgonomicShaping.triggerRoles(typingRows: typingRows).keys.compactMap { items[$0]?.action })
    }

    private static func width(of item: KeyboardLayoutItem) -> ErgonomicLayout.KeyWidth {
        if item.action.isCharacterMarginAction {
            return .room
        }
        return switch item.size.width {
        case .available: .flexible
        case let .percentage(share): .fraction(share)
        case let .inputPercentage(share): .letters(share)
        default: .letters(1)
        }
    }
}
