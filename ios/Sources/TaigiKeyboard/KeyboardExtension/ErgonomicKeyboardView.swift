// Ergonomic layouts (iOS only, not for upstream): the keys of a page where `ErgonomicForm` has them, bowed, turned
// and some of them drawn twice, in place of KeyboardKit's straight rows. Each one is a key of KeyboardKit's all the
// same, with its look, its gestures and its callouts (`View.keyboardButton(for:style:actionHandler:…)`, KeyboardKit
// 11.3.2); only where it stands is worked out here (`ErgonomicLayout`).

import KeyboardKit
import SwiftUI

/// Who else hears of the touches on the keys, and so has to know where these are.
struct ErgonomicKeyWatchers: OptionSet {
    let rawValue: Int

    /// Where a finger comes down is noted (`KeyTouchSurface`).
    static let touches = ErgonomicKeyWatchers(rawValue: 1)
    /// Words are swiped, so a finger has to rest for a long press (`TouchedKey`).
    static let swipes = ErgonomicKeyWatchers(rawValue: 2)
    /// The space bar is flicked (`SpaceFlickSurface`).
    static let spaceFlick = ErgonomicKeyWatchers(rawValue: 4)
}

struct ErgonomicKeyboardView<Content: View>: View {
    let page: ErgonomicPage
    let form: ErgonomicForm
    let room: ErgonomicRoom
    let watchers: ErgonomicKeyWatchers
    /// Nil where nobody touches the keys.
    let slideTarget: KeySlideTarget?
    let services: KeyboardServices
    let keyboardContext: KeyboardContext
    let calloutContext: KeyboardCalloutContext?
    let outline: ErgonomicKeyOutline?
    @ViewBuilder let content: (KeyboardAction) -> Content

    @State private var places = ErgonomicPlaces()

    var body: some View {
        GeometryReader { proxy in
            let keys = places.keys(of: page, in: form, room: room, size: proxy.size)
            let calloutOrigin = calloutContext.map { proxy.frame(in: .named($0.coordinateSpace)).origin } ?? .zero
            let touched = touchedKeys(keys, at: proxy.frame(in: .named(KeyTouchSurface.coordinateSpaceName)).origin)
            ZStack(alignment: .topLeading) {
                ForEach(keys.placements, id: \.id) { placement in
                    if let item = page.item(of: placement.keyID) {
                        ErgonomicKey(
                            item: item,
                            placement: placement,
                            reach: keys.reaches[placement.id] ?? ErgonomicLayout.Reach(),
                            isSwiped: watchers.contains(.swipes) && Self.typesCharacter(item.action),
                            slideTarget: slideTarget,
                            services: services,
                            calloutContext: calloutContext,
                            calloutOrigin: calloutOrigin,
                            outline: outline,
                            content: content(item.action),
                            keyboardContext: keyboardContext,
                        )
                    }
                }
            }
            // Where it is drawn, each key says itself (`KeyPlace`).
            .transformPreference(TouchedKeyFrames.self) { value in
                TouchedKeyFrames.reduce(value: &value) { touched }
            }
            .preference(
                key: SpaceBarFrames.self,
                value: spaceBars(keys, at: proxy.frame(in: .named(SpaceFlickSurface.coordinateSpaceName)).origin),
            )
        }
        // As KeyboardKit has its rows.
        .environment(\.layoutDirection, .leftToRight)
    }

    private static func typesCharacter(_ action: KeyboardAction) -> Bool {
        TouchedKey.frames(of: action, in: .zero) != TouchedKeyFrames.defaultValue
    }

    /// The keys as those who read touches take them: on the straight keyboard, and the way there from where they are
    /// drawn.
    private func touchedKeys(_ keys: ErgonomicPlaces.Keys, at origin: CGPoint) -> TouchedKeyFrames.Value {
        guard watchers.contains(.touches) else { return TouchedKeyFrames.defaultValue }
        let bend = keys.bend.moved(to: origin)
        var value = TouchedKeyFrames.Value(bend: bend)
        // Of a key that is drawn twice there is one.
        var ids: Set<String> = []
        for key in bend.rows.joined() where ids.insert(key.id).inserted {
            guard let item = page.item(of: key.id) else { continue }
            let frames = TouchedKey.frames(of: item.action, in: key.straight)
            value.letters += frames.letters
            value.others += frames.others
        }
        return value
    }

    private func spaceBars(_ keys: ErgonomicPlaces.Keys, at origin: CGPoint) -> [CGRect] {
        guard watchers.contains(.spaceFlick) else { return [] }
        return keys.placements
            .filter { page.item(of: $0.keyID)?.action == .space }
            .flatMap(ErgonomicLayout.slices(of:))
            .map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }
}

/// The line around each key of a theme that has one.
struct ErgonomicKeyOutline {
    let color: Color
    let width: CGFloat
    let cornerRadius: CGFloat
}

/// Where the keys are, worked out once for a page, a form and a size: the keyboard is drawn anew with every key press.
/// They stand at the bottom: on the way from one form to another they may be higher or lower than the key area is already.
private final class ErgonomicPlaces {
    struct Keys {
        let placements: [ErgonomicLayout.Placement]
        /// By `Placement.id`.
        let reaches: [String: ErgonomicLayout.Reach]
        let bend: BentKeys
    }

    private struct Question: Equatable {
        let size: CGSize
        let room: ErgonomicRoom
        let form: ErgonomicForm
        let letters: Set<String>
        let rows: [[ErgonomicLayout.Key]]
    }

    private var last: (question: Question, keys: Keys)?

    func keys(of page: ErgonomicPage, in form: ErgonomicForm, room: ErgonomicRoom, size: CGSize) -> Keys {
        let question = Question(size: size, room: room, form: form, letters: page.letters, rows: page.rows)
        if let last, last.question == question {
            return last.keys
        }
        let height = form.height(in: room)
        let placements = form.placements(
            of: page.rows,
            in: CGSize(width: size.width, height: height),
            arcReach: room.arcReach,
        ).map { placement in
            var placement = placement
            placement.center.y += size.height - height
            return placement
        }
        // On the way from one form to another nobody touches them.
        let isAtRest = form.shape != nil
        let keys = Keys(
            placements: placements,
            reaches: isAtRest ? ErgonomicLayout.reaches(of: placements, in: size) : [:],
            bend: isAtRest
                ? ErgonomicLayout.bentKeys(
                    placements,
                    rows: page.rows,
                    size: CGSize(width: size.width, height: room.straightHeight),
                    letters: page.letters,
                )
                : BentKeys(rows: []),
        )
        last = (question, keys)
        return keys
    }
}

private struct ErgonomicKey<Content: View>: View {
    let item: KeyboardLayoutItem
    let placement: ErgonomicLayout.Placement
    /// How far beside the key a touch counts for it.
    let reach: ErgonomicLayout.Reach
    let isSwiped: Bool
    let slideTarget: KeySlideTarget?
    let services: KeyboardServices
    let calloutContext: KeyboardCalloutContext?
    /// Where the keys' corner is in the coordinates of the callouts.
    let calloutOrigin: CGPoint
    let outline: ErgonomicKeyOutline?
    let content: Content
    @ObservedObject var keyboardContext: KeyboardContext

    @Environment(\.keyboardButtonStyleBuilder) private var style
    @State private var isPressed = false
    @State private var touch = TurnedKeyActionHandler.Touch()
    @State private var isUnderSlide = false

    /// How far the cap is within the touch area. A key's place leaves `keyGap` to the next one, a cell of
    /// KeyboardKit's rows, whose insets these are, leaves none.
    private var insets: EdgeInsets {
        let gap = ErgonomicLayout.keyGap / 2
        return EdgeInsets(
            top: item.edgeInsets.top + reach.top - gap,
            leading: item.edgeInsets.leading + reach.left - gap,
            bottom: item.edgeInsets.bottom + reach.bottom - gap,
            trailing: item.edgeInsets.trailing + reach.right - gap,
        )
    }

    private var touchArea: CGSize {
        CGSize(
            width: placement.size.width + reach.left + reach.right,
            height: placement.size.height + reach.top + reach.bottom,
        )
    }

    /// The middle of the touch area, which reaches farther on one side than on another.
    private var middle: CGPoint {
        let (x, y) = ((reach.right - reach.left) / 2, (reach.bottom - reach.top) / 2)
        let (cosine, sine) = (cos(placement.angle), sin(placement.angle))
        return CGPoint(
            x: placement.center.x + x * cosine - y * sine,
            y: placement.center.y + x * sine + y * cosine,
        )
    }

    private var place: TurnedKeyActionHandler.Place {
        TurnedKeyActionHandler.Place(
            angle: placement.angle,
            middle: CGPoint(x: calloutOrigin.x + middle.x, y: calloutOrigin.y + middle.y),
            touchArea: touchArea,
            // As wide as the cell that a straight key has in its row, with the gap around the cap.
            frame: placement.shape(at: calloutOrigin).upright,
        )
    }

    var body: some View {
        Group {
            if isSwiped {
                key.keyboardGestureConfiguration(TouchedKey.gestures)
            } else {
                key
            }
        }
        .frame(width: touchArea.width, height: touchArea.height)
        .rotationEffect(.radians(placement.angle))
        .background {
            if let slideTarget {
                KeyPlace(
                    action: item.action,
                    shape: { shape(in: $0) },
                    slideTarget: slideTarget,
                    calloutContext: calloutContext,
                    isUnderSlide: $isUnderSlide,
                )
            }
        }
        .position(middle)
    }

    private var key: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: item.alignment)
            // The caps are blank while the space bar moves the cursor, as KeyboardKit has them.
            .opacity(keyboardContext.isSpacebarDragGestureActive ? 0 : 1)
            .animation(.default, value: keyboardContext.isSpacebarDragGestureActive)
            .keyboardButton(
                for: item.action,
                style: item.action.isSpacer
                    ? .spacer
                    : style(.init(action: item.action, context: keyboardContext, isPressed: isPressed || isUnderSlide)),
                actionHandler: TurnedKeyActionHandler(
                    services.actionHandler,
                    place: place,
                    touch: touch,
                    keyboardContext: keyboardContext,
                    calloutContext: calloutContext,
                ),
                repeatTimer: services.repeatGestureTimer,
                keyboardContext: keyboardContext,
                // The handler shows them.
                calloutContext: nil,
                edgeInsets: insets,
                isPressed: $isPressed,
                isGestureAutoCancellable: placement.row == 0,
                releaseOutsideTolerance: TurnedKeyActionHandler.releaseTolerance,
            )
            .overlay {
                if let outline, !item.action.isCharacterMarginAction {
                    RoundedRectangle(cornerRadius: outline.cornerRadius)
                        .strokeBorder(outline.color, lineWidth: outline.width)
                        .padding(insets)
                        .allowsHitTesting(false)
                }
            }
    }

    /// The key as it is drawn, where `around` is a rectangle around its touch area, upright or turned: both have the
    /// same middle.
    private func shape(in around: CGRect) -> KeyShape {
        placement.shape(at: CGPoint(x: around.midX - middle.x, y: around.midY - middle.y))
    }
}

/// The keys while they go from one form to another, drawn over those that take the touches (`ErgonomicShapeSession`).
struct ErgonomicDrawingView<Keys: View>: View {
    @ObservedObject var drawing: ErgonomicDrawing
    @ViewBuilder let keys: (ErgonomicForm) -> Keys

    var body: some View {
        if let form = drawing.form {
            keys(form)
                .overlay(alignment: .top) {
                    if let badge = drawing.badge {
                        Text(verbatim: badge)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.7), in: Capsule())
                            .padding(.top, 6)
                    }
                }
                .onAppear {
                    drawing.settle()
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
