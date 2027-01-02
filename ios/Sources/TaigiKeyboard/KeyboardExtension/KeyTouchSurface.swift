// What the SwiftUI keyboard tells the UIKit touch watchers — where the keys are, and whether a panel
// covers them. A plain reference object, not SwiftUI state: writing it never re-renders the keyboard.

import KeyboardKit
import SwiftUI
import UIKit

/// Shared between `TaigiKeyboardView` (writes), `KeyTouchController` and `TouchPresenceRecognizer` (read).
/// The view holds this object, never the controller (`docs/contributing/ios-guidelines.md` § Keyboard-extension
/// memory).
final class KeyTouchSurface {
    /// Whether anything asks where the fingers come down on the letters: swipe typing, and words that are
    /// read by it (`TypedTouches`), in English, and in Taigi where the user wants that. Otherwise `keys` and
    /// `otherKeys` are empty.
    static func isNeeded(
        inputMode: InputMode,
        isSwipeTypingEnabled: Bool,
        isEnglishInTaigiEnabled: Bool,
        isTaigiAutocorrectEnabled: Bool,
    ) -> Bool {
        isSwipeTypingEnabled || inputMode == .english
            || (isEnglishInTaigiEnabled || isTaigiAutocorrectEnabled) && inputMode != .tps
    }

    /// Coordinate space the key frames are in: the bounds of `anchorView`.
    static let coordinateSpaceName = "keyTouchSurface"

    /// Every key on screen where it is drawn, on any page and in any mode: for a finger that slides from one to
    /// another (`KeySlide`).
    var map = KeyMap()

    /// Every letter key with its touch area. Covers whatever is on screen — split halves (the gap
    /// is no key, and a letter may be in both) and one-handed docking included; empty off the
    /// letter page.
    var keys: [SwipePath.Key] = []

    /// The rest of the letter page that types a character: the digits and marks around the letters,
    /// and the room beside a short row. A finger that aims at a letter may come down there and swipe on.
    /// A key of several letters (`tsh`) is none of them: no swipe is read with it, so one that begins
    /// there would write another word.
    var otherKeys: [SwipePath.Key] = []

    /// Where the keys are drawn when their rows are bent (ergonomic layouts); `keys` and `otherKeys` are then
    /// those of the straight keyboard, on which every touch is read.
    var bend: BentKeys?

    /// A toolbar panel or the expanded candidate grid is open: no touch is on a key.
    var isPanelOpen = false

    /// A view that fills the area `keys` are measured in, so a touch converts into the same
    /// coordinates (`UITouch.location(in:)`) whatever SwiftUI's hosting view does with safe areas.
    weak var anchorView: UIView?

    /// What a finger that came down is on.
    struct TouchedPlace: Equatable {
        /// The key; in the room beside a short row, the letter key next to it.
        let key: SwipePath.Key
        /// Where the finger is, among `keys`.
        let point: CGPoint
        /// How wide the key is drawn.
        let drawnWidth: CGFloat
    }

    /// The key under `point` and the finger's place on it; nil beside the keys.
    func touchedPlace(at point: CGPoint) -> TouchedPlace? {
        guard let place = bend.map({ $0.place(of: point) }) ?? point, let key = key(at: place) else { return nil }
        let drawnKey = bend?.rows.joined().first { $0.straight == key.frame }
        return TouchedPlace(key: key, point: place, drawnWidth: drawnKey?.size.width ?? key.frame.size.width)
    }

    private func key(at point: CGPoint) -> SwipePath.Key? {
        if let letterKey = SwipePath.key(at: point, of: keys) {
            return letterKey
        }
        guard let other = SwipePath.key(at: point, of: otherKeys) else { return nil }
        return keys.first { $0.letter == other.letter } ?? other
    }
}

/// The keys with their frames in `KeyTouchSurface.coordinateSpaceName` (pattern: `LayoutKeyGrid.KeyFrames`).
struct TouchedKeyFrames: PreferenceKey {
    struct Value: Equatable {
        var map = KeyMap()
        var letters: [SwipePath.Key] = []
        var others: [SwipePath.Key] = []
        var bend: BentKeys?
    }

    static let defaultValue = Value()

    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        value.map.keys += next.map.keys
        value.letters += next.letters
        value.others += next.others
        value.bend = value.bend ?? next.bend
    }
}

/// A key of KeyboardKit's rows that may be touched. One that swipes start on or pass through opens its long-press
/// callout only under a finger that rests.
struct TouchedKey: ViewModifier {
    /// How far the finger may wander, in points, for the press still to become a long one: the
    /// system's own limit (`UILongPressGestureRecognizer.allowableMovement`) where KeyboardKit has
    /// 50, more than a key's width. A finger that starts a swipe slowly is past it in time.
    static let gestures = GestureButtonConfiguration(longPressMaxDragDistance: 10)

    let action: KeyboardAction
    /// Touches on the letters are watched, and this is their page.
    let isOnTouchPage: Bool
    let isSwipeTypingEnabled: Bool
    /// Nil where nobody touches the keys (the theme preview).
    let slideTarget: KeySlideTarget?
    let calloutContext: KeyboardCalloutContext?

    @State private var isUnderSlide = false

    func body(content: Content) -> some View {
        Group {
            // A key that types no character keeps its identity when the page is turned: the finger is still on it.
            if isOnTouchPage, isSwipeTypingEnabled, Self.frames(of: action, in: .zero) != TouchedKeyFrames.defaultValue {
                content.keyboardGestureConfiguration(Self.gestures)
            } else {
                content
            }
        }
        .transformEnvironment(\.keyboardButtonStyleBuilder) { [isUnderSlide] style in
            guard isUnderSlide else { return }
            let keyStyle = style
            style = Keyboard.ButtonStyleBuilderBox { params in
                keyStyle(.init(action: params.action, context: params.context, isPressed: true))
            }
        }
        .background {
            // The gap of the split keyboard is no key.
            if let slideTarget, action != .none {
                KeyPlace(
                    action: action,
                    shape: { KeyShape($0) },
                    isOnTouchPage: isOnTouchPage,
                    slideTarget: slideTarget,
                    calloutContext: calloutContext,
                    isUnderSlide: $isUnderSlide,
                )
            }
        }
    }

    static func frames(of action: KeyboardAction, in frame: CGRect) -> TouchedKeyFrames.Value {
        switch action {
        case let .character(character):
            if let letter = SwipeTypingKeys.letter(forCharacter: character) {
                return TouchedKeyFrames.Value(letters: [SwipePath.Key(letter: letter, frame: frame)])
            }
            guard !character.contains(where: \.isLetter) else { return TouchedKeyFrames.defaultValue }
            return TouchedKeyFrames.Value(others: [SwipePath.Key(letter: character, frame: frame)])
        case let .characterMargin(character):
            // A swipe is read with the letter's own key, so this is none of them.
            return TouchedKeyFrames.Value(others: [SwipePath.Key(letter: character, frame: frame)])
        default:
            return TouchedKeyFrames.defaultValue
        }
    }
}

/// Applied to the key area: defines the coordinate space, mounts the anchor view and copies the
/// key frames and the panel state into the surface.
struct KeyTouchSurfaceHost: ViewModifier {
    let surface: KeyTouchSurface?
    let isPanelOpen: Bool

    func body(content: Content) -> some View {
        content
            // The anchor is updated for every change that reaches it. An `onPreferenceChange` action may miss the last
            // one when the keys change more than once within a frame, and the surface then keeps the keys before it.
            .backgroundPreferenceValue(TouchedKeyFrames.self) { [surface, isPanelOpen] keys in
                KeyTouchAnchor(surface: surface, keys: keys, isPanelOpen: isPanelOpen)
            }
            .coordinateSpace(name: KeyTouchSurface.coordinateSpaceName)
    }
}

/// An empty, non-interactive UIKit view the size of the key area. Every update writes the surface afresh.
private struct KeyTouchAnchor: UIViewRepresentable {
    let surface: KeyTouchSurface?
    let keys: TouchedKeyFrames.Value
    let isPanelOpen: Bool

    func makeUIView(context _: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context _: Context) {
        guard let surface else { return }
        surface.anchorView = uiView
        surface.map = keys.map
        surface.keys = keys.letters
        surface.otherKeys = keys.others
        surface.bend = keys.bend
        surface.isPanelOpen = isPanelOpen
    }
}
