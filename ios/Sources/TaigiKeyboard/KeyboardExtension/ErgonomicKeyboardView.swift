// Ergonomic layout EXPERIMENT (iOS only, not for upstream): draws the letter, number and symbol pages' keys where
// `ErgonomicLayout` places them (smile, fan split, one-hand arc), turned and animated, over the
// KeyboardKit rows that `TaigiKeyboardView` hides meanwhile. Same keys, actions and labels as the
// KeyboardKit rows; every touch goes to the keyboard's action handler through
// `ErgonomicTouchView`, which also turns drags across the letter keys into swipe typing (both
// thumbs at once on the fan split). No long-press callouts, no space-bar cursor drag or flick here.

import Foundation
import KeyboardKit
import SwiftUI
import UIKit

struct ErgonomicKeyboardView: View {
    /// One key of the KeyboardKit layout.
    struct Entry {
        var id: String
        var action: KeyboardAction
        var width: ErgonomicLayout.KeyWidth
    }

    /// The key look `TaigiKeyboardView` resolves from the theme.
    struct KeyStyle {
        var cornerRadius: CGFloat
        var borderWidth: CGFloat
        var borderColor: Color
        /// nil: KeyboardKit's standard shadow; 0: none.
        var shadowSize: CGFloat?
        /// How far the drawn key sits inside its touch area, like KeyboardKit's key insets.
        var insets: EdgeInsets
    }

    let rows: [[Entry]]
    let shape: ErgonomicLayout.Shape
    let dockSide: ErgonomicLayout.DockSide
    let style: KeyStyle
    /// The key's fill: the theme's, or nil for the default fill.
    let themedFill: (KeyboardAction, Bool) -> Color?
    let label: (KeyboardAction) -> AnyView
    let onGesture: (Keyboard.Gesture, KeyboardAction) -> Void
    /// The swipe surface while the Swipe Typing setting is on; nil: taps only.
    var swipeSurface: SwipeTypingSurface?
    /// No panel covers the keys, so a swipe may start.
    var isSwipeEnabled = false
    /// The smile's depth (`SharedSettings.ergonomicSmileCurvature`).
    var smileCurvature: CGFloat = 1
    /// The D + J shaping gesture may start (the letter page).
    var allowsShaping = false
    /// The D + J gesture ended: the caller stores what it keeps.
    var onShapeEnded: (ErgonomicShapeGesture.Outcome) -> Void = { _ in }
    /// A D + J gesture started on the normal keyboard's own keys (`ErgonomicShapeTrigger`) and
    /// shown here: it drives the keys instead of this view's own gesture.
    var external: ExternalShaping?

    /// A D + J gesture this view only shows.
    struct ExternalShaping {
        var source: ErgonomicShapeGesture.Source
        var preview: ErgonomicShapeGesture.Preview
        /// The fingers are still down: the badge shows.
        var isShaping: Bool
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressedID: String?
    @State private var repeatTask: Task<Void, Never>?
    @State private var lastRelease: (id: String, date: Date)?
    /// False until the keys have bent from the flat keyboard into `shape` once.
    @State private var hasSettled = ErgonomicKeyboardView.hasShownBefore
    /// The side the keys are drawn on: the side they were last shown on until `dockSide` takes
    /// over with the spring, so a switch of hands swings the one-hand arc over even when the
    /// switch rebuilds this view.
    @State private var drawnDockSide = ErgonomicKeyboardView.lastDockSide
    /// The D + J gesture's source and preview while it runs and while the keys settle after it;
    /// nil: the keys follow `shape` and `smileCurvature`.
    @State private var shaping: (source: ErgonomicShapeGesture.Source, preview: ErgonomicShapeGesture.Preview)?
    /// The D + J gesture is under way (fingers down): its badge shows.
    @State private var isShaping = false

    /// Kept across re-renders that rebuild this view (`notifyDisplayChange`), so only turning the
    /// experiment on (or the extension's first appearance) bends the keys from the flat keyboard.
    private static var hasShownBefore = false
    /// The side the keys were last drawn on (kept across rebuilds, like `hasShownBefore`).
    private static var lastDockSide: ErgonomicLayout.DockSide = .right

    static let pressedScale: CGFloat = 1.1
    static let springResponse: Double = 0.35
    static let springDamping: Double = 0.82
    static let repeatDelay: Duration = .milliseconds(500)
    /// After the D + J gesture: how long the keys keep the settled shape before `shape` /
    /// `smileCurvature` (by then stored) take over; longer than the spring.
    static let shapeHandBackDelay: Duration = .milliseconds(650)
    static let repeatInterval: Duration = .milliseconds(100)
    static let doubleTapInterval: TimeInterval = 0.3
    /// How far outside its (turned) key a lifted finger still counts as a tap.
    static let releaseTolerance: CGFloat = 12

    private var spring: Animation? {
        reduceMotion ? nil : .spring(response: Self.springResponse, dampingFraction: Self.springDamping)
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let drawnShape = hasSettled ? shape : .flat
            let result = layout(size: size, shape: drawnShape)
            let actions = Self.actionsByID(rows)
            ZStack(alignment: .topLeading) {
                ForEach(result.placements, id: \.id) { placement in
                    if let action = actions[placement.keyID] {
                        key(placement, action: action)
                    }
                }
                // On top of the keys: takes every touch in the key area, so none reaches the
                // hidden KeyboardKit rows, and follows each finger on its own.
                ErgonomicTouchArea(
                    placements: result.placements,
                    actions: actions,
                    shapeRoles: Self.shapeTriggerRoles(rows),
                    swipeSurface: swipeSurface,
                    isSwipeEnabled: isSwipeEnabled,
                    shapeSource: allowsShaping && hasSettled && external == nil
                        ? ErgonomicShapeGesture.source(shape: shape, curvature: smileCurvature, dockSide: drawnDockSide)
                        : nil,
                    handlers: touchHandlers,
                )
                .frame(width: size.width, height: size.height)
                // Above a pressed key too (`zIndex` 1).
                .zIndex(2)
                if let current = currentShaping, external?.isShaping ?? isShaping {
                    shapeBadge(ErgonomicShapeGesture.badge(source: current.source, preview: current.preview))
                        .position(x: size.width / 2, y: 18)
                        .allowsHitTesting(false)
                        .zIndex(3)
                }
            }
            .frame(width: size.width, height: size.height)
            .animation(spring, value: AnimationKey(shape: drawnShape, size: size, dockSide: drawnDockSide))
        }
        .onChange(of: dockSide, initial: true) { _, side in
            Self.lastDockSide = side
            guard drawnDockSide != side else { return }
            if let spring {
                withAnimation(spring) { drawnDockSide = side }
            } else {
                drawnDockSide = side
            }
        }
        .onAppear {
            Self.hasShownBefore = true
            guard !hasSettled else { return }
            if let spring {
                withAnimation(spring) { hasSettled = true }
            } else {
                hasSettled = true
            }
        }
        .onDisappear {
            stopRepeating()
            pressedID = nil
        }
    }

    /// The gesture the keys follow now: the external one, else this view's own.
    private var currentShaping: (source: ErgonomicShapeGesture.Source, preview: ErgonomicShapeGesture.Preview)? {
        if let external {
            return (external.source, external.preview)
        }
        return shaping
    }

    private func layout(size: CGSize, shape drawnShape: ErgonomicLayout.Shape) -> ErgonomicLayout.Result {
        let keys = rows.map { row in row.map { ErgonomicLayout.Key(id: $0.id, width: $0.width) } }
        if let current = currentShaping {
            return ErgonomicLayout.shaped(rows: keys, size: size, source: current.source, preview: current.preview)
        }
        return ErgonomicLayout.layout(
            rows: keys,
            size: size,
            shape: drawnShape,
            dockSide: drawnDockSide,
            smileCurvature: smileCurvature,
        )
    }

    private func shapeBadge(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.black.opacity(0.7)))
            .fixedSize()
    }

    /// The D + J gesture ended: the keys spring to where they settle (snap under Reduce Motion),
    /// the caller stores it, and the keys hand back to `shape` / `smileCurvature` after the spring.
    private func endShaping(_ tracker: ErgonomicShapeTracker) {
        let settled = tracker.settled
        isShaping = false
        if let spring {
            withAnimation(spring) { shaping = (tracker.source, settled) }
        } else {
            shaping = (tracker.source, settled)
        }
        onShapeEnded(tracker.outcome)
        Task { @MainActor in
            try? await Task.sleep(for: Self.shapeHandBackDelay)
            shaping = nil
        }
    }

    /// The next appearance draws the stored shape at once: a D + J gesture started on the
    /// normal keyboard has already drawn the keys there.
    static func markShown() {
        hasShownBefore = true
    }

    /// Lets the next appearance (the experiment turned on again) bend the keys from flat.
    static func forgetShown() {
        hasShownBefore = false
    }

    private struct AnimationKey: Equatable {
        var shape: ErgonomicLayout.Shape
        var size: CGSize
        var dockSide: ErgonomicLayout.DockSide
    }

    // MARK: - Keys

    private func key(_ placement: ErgonomicLayout.Placement, action: KeyboardAction) -> some View {
        let isPressed = pressedID == placement.id
        let width = max(1, placement.size.width - style.insets.leading - style.insets.trailing)
        let height = max(1, placement.size.height - style.insets.top - style.insets.bottom)
        let fill = themedFill(action, isPressed) ?? Self.defaultFill(for: action, isPressed: isPressed)
        let shadowSize = style.shadowSize ?? 1
        return ZStack {
            RoundedRectangle(cornerRadius: style.cornerRadius)
                .fill(fill)
                .shadow(color: shadowSize > 0 ? Color.keyboardButtonShadow : .clear, radius: 0, x: 0, y: shadowSize)
            if style.borderWidth > 0 {
                RoundedRectangle(cornerRadius: style.cornerRadius)
                    .strokeBorder(style.borderColor, lineWidth: style.borderWidth)
            }
            label(action)
        }
        .frame(width: width, height: height)
        .frame(width: placement.size.width, height: placement.size.height)
        .scaleEffect(isPressed && !reduceMotion ? Self.pressedScale : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.6), value: isPressed)
        .rotationEffect(.radians(Double(placement.angle)))
        .position(placement.center)
        .zIndex(isPressed ? 1 : 0)
        // Touches are `ErgonomicTouchView`'s.
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isKeyboardKey)
        .accessibilityAction {
            onGesture(.release, action)
            onGesture(.end, action)
        }
    }

    // MARK: - Touches

    /// `ErgonomicTouchView` follows the fingers; the keys' pressed look and gestures stay here.
    private var touchHandlers: ErgonomicTouchHandlers {
        ErgonomicTouchHandlers(
            press: { id, action in press(id, action: action) },
            release: { id, action, isInside in release(id, action: action, isInside: isInside) },
            swipeStarted: { id in
                if pressedID == id {
                    pressedID = nil
                }
            },
            shapeChanged: { tracker in
                isShaping = true
                shaping = (tracker.source, tracker.preview)
            },
            shapeEnded: { tracker in endShaping(tracker) },
        )
    }

    private func press(_ id: String, action: KeyboardAction) {
        guard pressedID != id else { return }
        if pressedID != nil {
            // A second finger: only the latest key shows as pressed and repeats; the earlier key
            // still types when its finger lifts (its own gesture ends).
            stopRepeating()
        }
        pressedID = id
        onGesture(.press, action)
        if action == .backspace {
            repeatTask = Task { @MainActor in
                try? await Task.sleep(for: Self.repeatDelay)
                while !Task.isCancelled {
                    onGesture(.repeatPress, action)
                    try? await Task.sleep(for: Self.repeatInterval)
                }
            }
        }
    }

    private func release(_ id: String, action: KeyboardAction, isInside: Bool) {
        stopRepeating()
        if pressedID == id {
            pressedID = nil
        }
        if isInside {
            onGesture(.release, action)
            let now = Date()
            if case .shift = action, let last = lastRelease, last.id == id,
               now.timeIntervalSince(last.date) < Self.doubleTapInterval
            {
                // Shift twice: Caps Lock, as KeyboardKit's keys do. After the release, so the
                // release's own case change cannot undo it.
                onGesture(.doubleTap, action)
                lastRelease = nil
            } else {
                lastRelease = (id, now)
            }
        }
        onGesture(.end, action)
    }

    private func stopRepeating() {
        repeatTask?.cancel()
        repeatTask = nil
    }

    // MARK: - Helpers

    private static func actionsByID(_ rows: [[Entry]]) -> [String: KeyboardAction] {
        var actions: [String: KeyboardAction] = [:]
        for row in rows {
            for entry in row {
                actions[entry.id] = entry.action
            }
        }
        return actions
    }

    /// The D + J gesture's keys, by entry id, to their role: the keys in D's and J's places
    /// (`ErgonomicShaping.triggerRoles`), whatever the layout types there.
    static func shapeTriggerRoles(_ rows: [[Entry]]) -> [String: String] {
        ErgonomicShaping.triggerRoles(typingRows: rows.map { row in
            row.compactMap { entry -> String? in
                if case .character = entry.action { return entry.id }
                return nil
            }
        })
    }

    /// The KeyboardKit rows as entries: every key but the empty `.none` items, ids by position
    /// (stable while the page keeps its keys, so the keys animate between shapes).
    static func entries(from itemRows: [[KeyboardLayoutItem]]) -> [[Entry]] {
        itemRows.enumerated().map { rowIndex, row in
            row.enumerated().compactMap { keyIndex, item -> Entry? in
                guard item.action != .none else { return nil }
                return Entry(id: "r\(rowIndex)k\(keyIndex)", action: item.action, width: keyWidth(of: item))
            }
        }
    }

    private static func keyWidth(of item: KeyboardLayoutItem) -> ErgonomicLayout.KeyWidth {
        switch item.size.width {
        case .available: .flexible
        case let .percentage(share): .fraction(share)
        case let .inputPercentage(share): .letters(share)
        default: .letters(1)
        }
    }

    /// Whether a key takes the special-key fill (the same split as `TaigiKeyboardView.themedKeyFill`).
    static func isSpecialKey(_ action: KeyboardAction) -> Bool {
        switch action {
        case .character, .space: false
        default: true
        }
    }

    /// The fill where the theme sets none: close to the system keyboard's.
    static func defaultFill(for action: KeyboardAction, isPressed: Bool) -> Color {
        let isLight = isSpecialKey(action) == isPressed
        return Color(UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            switch (isLight, isDark) {
            case (true, false): return .white
            case (false, false): return UIColor(red: 0.68, green: 0.70, blue: 0.74, alpha: 1)
            case (true, true): return UIColor(white: 0.42, alpha: 1)
            case (false, true): return UIColor(white: 0.27, alpha: 1)
            }
        })
    }

    /// What a key shows where `TaigiButtonContent`'s providers give nothing (the content
    /// KeyboardKit would draw): symbols for the function keys, the character otherwise.
    @ViewBuilder
    static func fallbackContent(for action: KeyboardAction, keyboardCase: Keyboard.KeyboardCase) -> some View {
        switch action {
        case let .character(character):
            Text(verbatim: character)
        case .backspace:
            Image(systemName: "delete.left")
        case .shift:
            Image(systemName: keyboardCase == .capsLocked ? "capslock.fill"
                : keyboardCase == .uppercased ? "shift.fill" : "shift")
        case .nextKeyboard:
            Image(systemName: "globe")
        case .primary:
            Image(systemName: "return")
        case .keyboardType(.emojis):
            Image(systemName: "face.smiling")
        case .keyboardType(.numeric):
            Text(verbatim: "123")
        case .keyboardType(.symbolic):
            Text(verbatim: "#+=")
        case .dismissKeyboard:
            Image(systemName: "keyboard.chevron.compact.down")
        default:
            EmptyView()
        }
    }
}
