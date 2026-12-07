// Keyboard geometry: re-syncs KeyboardKit's context and re-lays out the keyboard whenever its
// size or the scene's interface orientation changes, not only in `viewWillTransition`.
//
// Some rotations on a foldable's inner screen arrive without `viewWillTransition(to:with:)`;
// without this the keyboard kept a stale (~10 pt) height until the host app restarted.

import KeyboardKit
import UIKit

extension KeyboardViewController {
    /// What the keyboard was last laid out for: the view's size and the scene's orientation.
    struct KeyboardGeometry: Equatable {
        var size: CGSize
        var orientation: UIInterfaceOrientation?
    }

    var currentKeyboardGeometry: KeyboardGeometry {
        KeyboardGeometry(size: view.bounds.size, orientation: view.window?.windowScene?.interfaceOrientation)
    }

    /// Called from `viewDidLayoutSubviews` and on a size-class change. Acts only when the
    /// geometry changed, and remembers it before laying out again, so the layout pass it starts
    /// finds nothing new and does not loop. Returns whether it re-laid out.
    @discardableResult
    func relayoutKeyboardIfGeometryChanged() -> Bool {
        let geometry = currentKeyboardGeometry
        guard lastKeyboardGeometry != geometry else { return false }
        lastKeyboardGeometry = geometry
        state.keyboardContext.sync(with: self)
        let hostingView = children.first?.view
        hostingView?.invalidateIntrinsicContentSize()
        hostingView?.setNeedsLayout()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        hostingView?.layoutIfNeeded()
        return true
    }

    /// Size classes change on a rotation even when no transition is reported.
    func observeKeyboardGeometryTraits() {
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (self: Self, _: UITraitCollection) in
            self.relayoutKeyboardIfGeometryChanged()
        }
    }
}
