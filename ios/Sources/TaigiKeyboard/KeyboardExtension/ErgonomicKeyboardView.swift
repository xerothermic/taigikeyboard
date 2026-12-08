// Ergonomic layout EXPERIMENT (iOS only, not for upstream): draws the letter page's keys where
// `ErgonomicLayout` places them (smile, fan split, one-hand arc), turned and animated, over the
// KeyboardKit rows that `TaigiKeyboardView` hides meanwhile. Same keys, actions and labels as the
// KeyboardKit rows; every touch goes to the keyboard's action handler. No long-press callouts,
// no swipe typing, no space-bar cursor drag or flick here.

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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressedID: String?
    @State private var repeatTask: Task<Void, Never>?
    @State private var lastRelease: (id: String, date: Date)?
    /// False until the keys have bent from the flat keyboard into `shape` once.
    @State private var hasSettled = ErgonomicKeyboardView.hasShownBefore

    /// Kept across re-renders that rebuild this view (`notifyDisplayChange`), so only turning the
    /// experiment on (or the extension's first appearance) bends the keys from the flat keyboard.
    private static var hasShownBefore = false

    static let pressedScale: CGFloat = 1.1
    static let springResponse: Double = 0.35
    static let springDamping: Double = 0.82
    static let repeatDelay: Duration = .milliseconds(500)
    static let repeatInterval: Duration = .milliseconds(100)
    static let doubleTapInterval: TimeInterval = 0.3
    /// How far outside its key a lifted finger still counts as a tap.
    static let releaseTolerance: CGFloat = 12

    private var spring: Animation? {
        reduceMotion ? nil : .spring(response: Self.springResponse, dampingFraction: Self.springDamping)
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let drawnShape = hasSettled ? shape : .flat
            let result = ErgonomicLayout.layout(
                rows: rows.map { row in row.map { ErgonomicLayout.Key(id: $0.id, width: $0.width) } },
                size: size,
                shape: drawnShape,
                dockSide: dockSide,
            )
            let actions = Self.actionsByID(rows)
            ZStack(alignment: .topLeading) {
                // Takes every touch in the key area, so none reaches the hidden KeyboardKit rows.
                Color.white.opacity(0.001)
                ForEach(result.placements, id: \.id) { placement in
                    if let action = actions[placement.keyID] {
                        key(placement, action: action)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .animation(spring, value: AnimationKey(shape: drawnShape, size: size, dockSide: dockSide))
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
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in press(placement.id, action: action) }
                .onEnded { value in
                    let area = CGRect(origin: .zero, size: placement.size)
                        .insetBy(dx: -Self.releaseTolerance, dy: -Self.releaseTolerance)
                    release(placement.id, action: action, isInside: area.contains(value.location))
                },
        )
        .scaleEffect(isPressed && !reduceMotion ? Self.pressedScale : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.6), value: isPressed)
        .rotationEffect(.radians(Double(placement.angle)))
        .position(placement.center)
        .zIndex(isPressed ? 1 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isKeyboardKey)
    }

    // MARK: - Touches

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
