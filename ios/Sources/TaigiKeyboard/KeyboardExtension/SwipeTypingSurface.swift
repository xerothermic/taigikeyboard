// Swipe typing, phase 0: what the SwiftUI keyboard tells the UIKit swipe recogniser — where the
// letter keys are, and whether a panel covers them. A plain reference object, not SwiftUI state:
// writing it never re-renders the keyboard. The space-bar flick (`SpaceFlickController`) reads the
// space bar's frame and the panel state from the same object.

import SwiftUI
import UIKit

/// Shared between `TaigiKeyboardView` (writes) and `SwipeTypingController` (reads). The view holds
/// this object, never the controller (`docs/contributing/ios-guidelines.md` § Keyboard-extension memory).
final class SwipeTypingSurface {
    /// Coordinate space the key frames are in: the bounds of `anchorView`.
    static let coordinateSpaceName = "swipeTypingSurface"

    /// Touch area of every letter key by its letter. Covers whatever is on screen — split halves
    /// (the gap is no key) and one-handed docking included; empty off the letter page.
    var keyFrames: [String: CGRect] = [:]

    /// Touch area of the space bar, for the space-bar flick (`SpaceFlickController`); empty while
    /// that setting is off.
    var spaceBarFrames: [CGRect] = []

    /// A space-bar flick has just written the input mode: the keyboard view moves its toolbar's
    /// selected mode to the stored one on the settings change that follows, and clears this.
    var needsInputModeSync = false

    /// A toolbar panel or the expanded candidate grid is open: no swipe starts.
    var isPanelOpen = false

    /// A view that fills the area `keyFrames` are measured in, so a touch converts into the same
    /// coordinates (`UITouch.location(in:)`) whatever SwiftUI's hosting view does with safe areas.
    weak var anchorView: UIView?
}

/// Each letter key's frame in `SwipeTypingSurface.coordinateSpaceName` (pattern: `LayoutKeyGrid.KeyFrames`).
struct SwipeTypingKeyFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The space bar's frame in `SwipeTypingSurface.coordinateSpaceName`; a list, should a layout
/// ever show more than one.
struct SpaceBarFrames: PreferenceKey {
    static let defaultValue: [CGRect] = []

    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

/// Publishes one key's frame: a letter key's for swipe typing (`letter`), the space bar's for the
/// space-bar flick (`isSpaceBar`). Any other key, or the feature off, adds nothing.
struct SwipeTypingKeyFrameReporter: ViewModifier {
    let letter: String?
    var isSpaceBar = false

    func body(content: Content) -> some View {
        if let letter {
            content.background(GeometryReader { proxy in
                Color.clear.preference(
                    key: SwipeTypingKeyFrames.self,
                    value: [letter: proxy.frame(in: .named(SwipeTypingSurface.coordinateSpaceName))],
                )
            })
        } else if isSpaceBar {
            content.background(GeometryReader { proxy in
                Color.clear.preference(
                    key: SpaceBarFrames.self,
                    value: [proxy.frame(in: .named(SwipeTypingSurface.coordinateSpaceName))],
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
            .onPreferenceChange(SwipeTypingKeyFrames.self) { [surface] frames in
                surface?.keyFrames = frames
            }
            .onPreferenceChange(SpaceBarFrames.self) { [surface] frames in
                surface?.spaceBarFrames = frames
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
