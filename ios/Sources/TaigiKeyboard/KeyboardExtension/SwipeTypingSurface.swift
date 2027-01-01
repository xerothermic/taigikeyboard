// Swipe typing: what the SwiftUI keyboard tells the UIKit swipe recogniser — where the
// keys of the letter page are, and whether a panel covers them. A plain reference object, not SwiftUI state:
// writing it never re-renders the keyboard.

import KeyboardKit
import SwiftUI
import UIKit

/// Shared between `TaigiKeyboardView` (writes) and `SwipeTypingController` (reads). The view holds
/// this object, never the controller (`docs/contributing/ios-guidelines.md` § Keyboard-extension memory).
final class SwipeTypingSurface {
    /// Coordinate space the key frames are in: the bounds of `anchorView`.
    static let coordinateSpaceName = "swipeTypingSurface"

    /// Every letter key with its touch area. Covers whatever is on screen — split halves (the gap
    /// is no key, and a letter may be in both) and one-handed docking included; empty off the
    /// letter page.
    var keys: [SwipePath.Key] = []

    /// The rest of the letter page that types a character: the digits and marks around the letters,
    /// and the room beside a short row. A finger that aims at a letter may come down there and swipe on.
    /// A key of several letters (`tsh`) is none of them: no swipe is read with it, so one that begins
    /// there would write another word.
    var otherKeys: [SwipePath.Key] = []

    /// A toolbar panel or the expanded candidate grid is open: no swipe starts.
    var isPanelOpen = false

    /// A view that fills the area `keys` are measured in, so a touch converts into the same
    /// coordinates (`UITouch.location(in:)`) whatever SwiftUI's hosting view does with safe areas.
    weak var anchorView: UIView?

    /// The key under `point`; in the room beside a short row, the letter key next to it.
    func key(at point: CGPoint) -> SwipePath.Key? {
        if let letterKey = SwipePath.key(at: point, of: keys) {
            return letterKey
        }
        guard let other = SwipePath.key(at: point, of: otherKeys) else { return nil }
        return keys.first { $0.letter == other.letter } ?? other
    }
}

/// The keys of the letter page with their frames in `SwipeTypingSurface.coordinateSpaceName`
/// (pattern: `LayoutKeyGrid.KeyFrames`).
struct SwipeTypingKeyFrames: PreferenceKey {
    struct Value: Equatable {
        var letters: [SwipePath.Key] = []
        var others: [SwipePath.Key] = []
    }

    static let defaultValue = Value()

    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        value.letters += next.letters
        value.others += next.others
    }
}

/// Makes a key one that swipes start on or pass through: publishes its frame, and opens its long-press
/// callout only under a finger that rests. Changes nothing for a key that types no character, nor for any
/// key where `action` is nil: with swipe typing off, and off the letter page.
struct SwipeTypingKey: ViewModifier {
    /// How far the finger may wander, in points, for the press still to become a long one: the
    /// system's own limit (`UILongPressGestureRecognizer.allowableMovement`) where KeyboardKit has
    /// 50, more than a key's width. A finger that starts a swipe slowly is past it in time.
    private static let gestures = GestureButtonConfiguration(longPressMaxDragDistance: 10)

    let action: KeyboardAction?

    func body(content: Content) -> some View {
        if let action, Self.frames(of: action, in: .zero) != SwipeTypingKeyFrames.defaultValue {
            content
                .keyboardGestureConfiguration(Self.gestures)
                .background(GeometryReader { proxy in
                    Color.clear.preference(
                        key: SwipeTypingKeyFrames.self,
                        value: Self.frames(
                            of: action,
                            in: proxy.frame(in: .named(SwipeTypingSurface.coordinateSpaceName)),
                        ),
                    )
                })
        } else {
            content
        }
    }

    static func frames(of action: KeyboardAction, in frame: CGRect) -> SwipeTypingKeyFrames.Value {
        switch action {
        case let .character(character):
            if let letter = SwipeTypingKeys.letter(forCharacter: character) {
                return SwipeTypingKeyFrames.Value(letters: [SwipePath.Key(letter: letter, frame: frame)])
            }
            guard !character.contains(where: \.isLetter) else { return SwipeTypingKeyFrames.defaultValue }
            return SwipeTypingKeyFrames.Value(others: [SwipePath.Key(letter: character, frame: frame)])
        case let .characterMargin(character):
            // A swipe is read with the letter's own key, so this is none of them.
            return SwipeTypingKeyFrames.Value(others: [SwipePath.Key(letter: character, frame: frame)])
        default:
            return SwipeTypingKeyFrames.defaultValue
        }
    }
}

/// Applied to the key area: defines the coordinate space, mounts the anchor view and copies the
/// key frames and the panel state into the surface.
struct SwipeTypingSurfaceHost: ViewModifier {
    let surface: SwipeTypingSurface?
    let isPanelOpen: Bool

    func body(content: Content) -> some View {
        content
            .background(SwipeTypingAnchor(surface: surface))
            .coordinateSpace(name: SwipeTypingSurface.coordinateSpaceName)
            .onPreferenceChange(SwipeTypingKeyFrames.self) { [surface] keys in
                surface?.keys = keys.letters
                surface?.otherKeys = keys.others
            }
            .onChange(of: isPanelOpen, initial: true) { _, isOpen in
                surface?.isPanelOpen = isOpen
            }
    }
}

/// An empty, non-interactive UIKit view the size of the key area.
private struct SwipeTypingAnchor: UIViewRepresentable {
    let surface: SwipeTypingSurface?

    func makeUIView(context _: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context _: Context) {
        surface?.anchorView = uiView
    }
}
