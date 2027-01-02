// A finger on Shift or on a page key that slides on to the key it wants, and Shift held while another finger types.
// Pure value logic: the action handler tells it which keys go down and what is typed, the touch recogniser where the
// finger is.

import Foundation
import KeyboardKit

/// A finger on Shift or on a page key (`123`, `#+=`, `ABC`) from its touch-down to its lift.
///
/// The key acts when it goes down: capitals, or the other page. The finger may then slide on to a key that types. Its
/// lift types that one, and the keyboard is as it was before the touch. A lift anywhere else leaves what a tap does.
/// What another finger types while Shift is down comes in capitals; Shift then goes off with the lift of its own.
struct KeySlide: Equatable {
    /// What the keyboard was in when the key went down.
    enum Before: Equatable {
        case keyboardCase(Keyboard.KeyboardCase)
        case page(Keyboard.KeyboardType)
    }

    enum End: Equatable {
        /// As after a tap on the key: the page stays open, Shift stays on.
        case tap
        /// `key`, if any, is typed. Then the page goes back to the one before, and Shift goes off.
        case back(typing: KeyboardAction?)
    }

    /// How far beside its own key the finger still is on it, in points: as far as the system lets a finger wander that
    /// does not move (`UILongPressGestureRecognizer.allowableMovement`). A letter typed by mistake is worse than a
    /// slide that stays a tap.
    static let slack: CGFloat = 10

    /// `KeyboardAction.pressedKey` of the key that went down.
    let key: KeyboardAction
    let before: Before
    /// The key that the lift would type.
    private(set) var target: KeyMap.Key?
    /// The finger has been off its own key. From then on it is on whichever key it is over.
    private var hasLeft = false
    /// Another finger went down on a key that types. This one only holds its key from then on.
    private var isHeld = false
    /// Something was typed with Shift held.
    private(set) var hasTyped = false
    /// Its touch is known, and says where the finger lifts.
    var isFollowed = false
    /// The finger has lifted, but not yet another one, whose text is to come in capitals too.
    private(set) var isLifted = false

    static func starts(on action: KeyboardAction) -> Bool {
        switch action {
        case .shift, .keyboardType(.alphabetic), .keyboardType(.numeric), .keyboardType(.symbolic): true
        default: false
        }
    }

    /// Nil for a key that no slide starts on.
    init?(on action: KeyboardAction, keyboardCase: Keyboard.KeyboardCase, page: Keyboard.KeyboardType) {
        guard Self.starts(on: action) else { return nil }
        key = action.pressedKey
        before = key == .shift(.lowercased) ? .keyboardCase(keyboardCase) : .page(page)
    }

    var isOnShift: Bool {
        key == .shift(.lowercased)
    }

    /// The finger that came down on `start` is at `point`; `map` has the keys that are there now.
    mutating func move(to point: CGPoint, from start: KeyMap.Key, on map: KeyMap) {
        guard !isHeld else { return }
        hasLeft = hasLeft || start.shape.distance(to: point) > Self.slack
        // The keys of the page that opened are not there yet as long as the page key still is.
        let isOpen = isOnShift || !map.keys.contains(start)
        let key = hasLeft && isOpen ? map.key(at: point) : nil
        target = key?.action.isTextKey == true ? key : nil
    }

    /// Another finger went down on `other`. Returns whether the slide is over with that: what the finger has slid to
    /// is typed ahead of it, and only one finger slides at a time.
    mutating func press(_ other: KeyboardAction) -> Bool {
        if isLifted || target != nil || Self.starts(on: other) {
            return true
        }
        isHeld = isHeld || other.isTextKey
        return false
    }

    /// Text was typed while the finger is down.
    mutating func noteText() {
        hasTyped = isOnShift
    }

    /// The finger lifted. Returns whether the slide is over, which it is not as long as text that another finger has
    /// under it since Shift was held is still to come (`isTextPending`).
    mutating func lift(isTextPending: Bool) -> Bool {
        isLifted = hasTyped && isTextPending
        return !isLifted
    }

    /// What becomes of it, should it be over now.
    var end: End {
        target != nil || hasTyped ? .back(typing: target?.action) : .tap
    }
}
