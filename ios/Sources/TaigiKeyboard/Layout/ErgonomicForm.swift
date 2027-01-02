// Ergonomic layouts (iOS only, not for upstream): how the keys stand, at rest in a shape or on the way
// from one shape to another while two fingers hold them. Pure value logic.

import CoreGraphics

/// How high the keys are together.
struct ErgonomicHeights: Equatable {
    /// In straight rows, and in every shape that bends these where they are.
    let straight: CGFloat
    /// On an arc, whose bow comes on top (`ErgonomicLayout.arcHeight(width:straightHeight:screenHeight:)`).
    let arc: CGFloat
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
    func height(in heights: ErgonomicHeights) -> CGFloat {
        if case .arc = source {
            return heights.arc
        }
        return heights.straight
    }

    /// Where the keys of `rows` are drawn in a key area of `size`.
    func placements(of rows: [[ErgonomicLayout.Key]], in size: CGSize) -> [ErgonomicLayout.Placement] {
        switch self {
        case let .resting(shape, side, curvature):
            ErgonomicLayout.layout(
                rows: rows,
                size: size,
                shape: shape,
                dockSide: side,
                smileCurvature: curvature,
            ).placements
        case let .shaping(source, preview):
            ErgonomicLayout.shaped(rows: rows, size: size, source: source, preview: preview).placements
        }
    }
}
