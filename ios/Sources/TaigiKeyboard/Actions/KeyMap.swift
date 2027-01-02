// The keys on screen, for the finger that slid from the key where it came down to another one. Pure value logic.

import Foundation
import KeyboardKit

/// Every key of the page that is on screen: what it does and where it is drawn. KeyboardKit keeps a finger on the key
/// where it came down; which one it has slid to (`KeySlide`) is read here.
struct KeyMap: Equatable {
    struct Key: Equatable {
        let action: KeyboardAction
        let shape: KeyShape
    }

    var keys: [Key] = []

    /// The key under `point`, or the nearest one that a finger beside it still counts for, as on the bent keys. The room
    /// beside a short row is that of the letter next to it.
    func key(at point: CGPoint) -> Key? {
        guard let nearest = Self.nearest(to: point, of: keys), nearest.shape.distance(to: point) <= BentKeys.reach
        else { return nil }
        guard case .characterMargin = nearest.action else { return nearest }
        return Self.nearest(to: point, of: keys.filter { $0.action == nearest.action.pressedKey })
    }

    private static func nearest(to point: CGPoint, of keys: [Key]) -> Key? {
        keys.min { $0.shape.distance(to: point) < $1.shape.distance(to: point) }
    }
}
