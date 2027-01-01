// Swipe typing: what the SwiftUI keyboard tells the UIKit swipe recogniser — where the
// letter keys are, and whether a panel covers them. A plain reference object, not SwiftUI state:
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

    /// A toolbar panel or the expanded candidate grid is open: no swipe starts.
    var isPanelOpen = false

    /// A view that fills the area `keys` are measured in, so a touch converts into the same
    /// coordinates (`UITouch.location(in:)`) whatever SwiftUI's hosting view does with safe areas.
    weak var anchorView: UIView?
}

/// Each letter key with its frame in `SwipeTypingSurface.coordinateSpaceName` (pattern: `LayoutKeyGrid.KeyFrames`).
struct SwipeTypingKeyFrames: PreferenceKey {
    static let defaultValue: [SwipePath.Key] = []

    static func reduce(value: inout [SwipePath.Key], nextValue: () -> [SwipePath.Key]) {
        value += nextValue()
    }
}

/// Makes a key one that swipes pass through: publishes its frame, and opens its long-press callout
/// only under a finger that rests. `letter` nil (swipe typing off, or not a letter key) changes nothing.
struct SwipeTypingLetterKey: ViewModifier {
    /// How far the finger may wander, in points, for the press still to become a long one: the
    /// system's own limit (`UILongPressGestureRecognizer.allowableMovement`) where KeyboardKit has
    /// 50, more than a key's width. A finger that starts a swipe slowly is past it in time.
    private static let gestures = GestureButtonConfiguration(longPressMaxDragDistance: 10)

    let letter: String?

    func body(content: Content) -> some View {
        if let letter {
            content
                .keyboardGestureConfiguration(Self.gestures)
                .background(GeometryReader { proxy in
                    Color.clear.preference(
                        key: SwipeTypingKeyFrames.self,
                        value: [SwipePath.Key(
                            letter: letter,
                            frame: proxy.frame(in: .named(SwipeTypingSurface.coordinateSpaceName)),
                        )],
                    )
                })
        } else {
            content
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
                surface?.keys = keys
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
