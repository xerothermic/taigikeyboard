// Where each key is drawn, for a finger that slides to it from Shift or a page key (`KeySlide`), and the pressed look and
// the pop-up that the key then gets. KeyboardKit gives both only to a key that a finger came down on.

import KeyboardKit
import SwiftUI

/// The key that the finger is on. The keyboard controller writes what the action handler says, the keys watch it.
final class KeySlideTarget: ObservableObject {
    @Published var key: KeyMap.Key?
}

/// Lies behind a key, and is as large as its touch area.
struct KeyPlace: View {
    let action: KeyboardAction
    /// The key as it is drawn, by the frame of its touch area.
    let shape: (CGRect) -> KeyShape
    /// It is on the letter page of KeyboardKit's rows, and the touches there are watched (`TouchedKey`).
    var isOnTouchPage = false
    let slideTarget: KeySlideTarget
    let calloutContext: KeyboardCalloutContext?
    @Binding var isUnderSlide: Bool

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(KeyTouchSurface.coordinateSpaceName))
            let key = KeyMap.Key(action: action, shape: shape(frame))
            Color.clear
                .preference(key: TouchedKeyFrames.self, value: frames(of: key, in: frame))
                .onReceive(slideTarget.$key) { target in
                    let isTarget = target == key
                    // It is told the target again when it appears, and may be whenever it is made anew.
                    guard isUnderSlide != isTarget else { return }
                    isUnderSlide = isTarget
                    if isTarget {
                        openPopUp(by: proxy)
                    }
                }
        }
    }

    private func frames(of key: KeyMap.Key, in frame: CGRect) -> TouchedKeyFrames.Value {
        var value = isOnTouchPage ? TouchedKey.frames(of: action, in: frame) : TouchedKeyFrames.defaultValue
        value.map.keys = [key]
        return value
    }

    /// Nothing for a key that has none, as with KeyboardKit's own gesture.
    private func openPopUp(by proxy: GeometryProxy) {
        guard let calloutContext else { return }
        let frame = shape(proxy.frame(in: .named(calloutContext.coordinateSpace))).upright
        calloutContext.updateInputAction(action, in: GestureButtonGeometry(size: frame.size, frame: frame))
    }
}
