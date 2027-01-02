// Ergonomic layouts (iOS only, not for upstream): how the keys stand, at rest in a shape or on the way
// from one shape to another while two fingers hold them. Pure value logic.

import CoreGraphics

/// The room that the keys have together on a keyboard.
struct ErgonomicRoom: Equatable {
    /// How high they are in straight rows, and in every shape that bends these where they are.
    let straightHeight: CGFloat
    /// How high they are on an arc, whose bow comes on top.
    let arcHeight: CGFloat
    /// How far an arc goes at most from the side it is docked to.
    let arcReach: CGFloat
}

extension ErgonomicRoom {
    /// On a keyboard `width` wide, on a screen of `screenSize`, whose `rowCount` straight rows are `straightHeight` high
    /// together.
    init(keyboardWidth width: CGFloat, screenSize: CGSize, straightHeight: CGFloat, rowCount: Int) {
        let reach = ErgonomicLayout.arcReach(keyboardWidth: width, screenWidth: screenSize.width)
        self.init(
            straightHeight: straightHeight,
            arcHeight: ErgonomicLayout.arcHeight(
                width: width,
                reach: reach,
                straightHeight: straightHeight,
                rowCount: rowCount,
                screenHeight: screenSize.height,
            ),
            arcReach: reach,
        )
    }

    /// Where no arc is to be drawn.
    init(straightHeight: CGFloat) {
        self.init(straightHeight: straightHeight, arcHeight: straightHeight, arcReach: .infinity)
    }
}

enum ErgonomicForm: Equatable {
    /// `side` is the hand of the arc, `curvature` how deep the rows of the smile and the fan bow: `at(_:side:curvature:)`.
    case resting(ErgonomicLayout.Shape, side: ErgonomicLayout.DockSide, curvature: CGFloat)
    case shaping(from: ErgonomicShapeGesture.Source, ErgonomicShapeGesture.Preview)

    /// As on the normal keyboard.
    static let straight = ErgonomicForm.at(.flat, side: .right, curvature: 0)

    /// At rest in `shape`. What a shape does not go by is the same in all of its forms, so that two forms that look
    /// alike are equal.
    static func at(
        _ shape: ErgonomicLayout.Shape,
        side: ErgonomicLayout.DockSide,
        curvature: CGFloat,
    ) -> ErgonomicForm {
        switch shape {
        case .flat: .resting(.flat, side: .right, curvature: 0)
        case .smile, .fanSplit: .resting(shape, side: .right, curvature: curvature)
        case .oneHandArc: .resting(.oneHandArc, side: side, curvature: 0)
        }
    }

    /// The shape at rest.
    var shape: ErgonomicLayout.Shape? {
        guard case let .resting(shape, _, _) = self else { return nil }
        return shape
    }

    /// The hand of the arc at rest; nil for any other form.
    var arcSide: ErgonomicLayout.DockSide? {
        guard case let .resting(.oneHandArc, side, _) = self else { return nil }
        return side
    }

    /// What two fingers start from that take hold of the keys now.
    var source: ErgonomicShapeGesture.Source {
        switch self {
        case let .resting(shape, side, curvature):
            ErgonomicShapeGesture.source(shape: shape, curvature: curvature, dockSide: side)
        case let .shaping(source, _):
            source
        }
    }

    /// How high the keys are together. Two fingers that hold them leave them their height until they let go.
    func height(in room: ErgonomicRoom) -> CGFloat {
        if case .arc = source {
            return room.arcHeight
        }
        return room.straightHeight
    }

    /// Where the keys of `rows` are drawn in a key area of `size`, an arc within `arcReach` (`ErgonomicRoom`).
    func placements(
        of rows: [[ErgonomicLayout.Key]],
        in size: CGSize,
        arcReach: CGFloat = .infinity,
    ) -> [ErgonomicLayout.Placement] {
        switch self {
        case let .resting(shape, side, curvature):
            ErgonomicLayout.layout(
                rows: rows,
                size: size,
                shape: shape,
                dockSide: side,
                smileCurvature: curvature,
                arcReach: arcReach,
            ).placements
        case let .shaping(source, preview):
            ErgonomicLayout.shaped(rows: rows, size: size, source: source, preview: preview, arcReach: arcReach).placements
        }
    }
}
