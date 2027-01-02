// Where a key is drawn: upright, or turned about its middle (ergonomic layouts). Pure value logic.

import Foundation

struct KeyShape: Equatable {
    let center: CGPoint
    let size: CGSize
    /// How far the key is turned, in radians, clockwise.
    let angle: CGFloat

    /// The key without its turn.
    var upright: CGRect {
        CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    /// `point` as seen from the middle of the key, along its own sides.
    func offset(of point: CGPoint) -> CGPoint {
        let (x, y) = (point.x - center.x, point.y - center.y)
        return CGPoint(x: x * cos(angle) + y * sin(angle), y: y * cos(angle) - x * sin(angle))
    }

    /// How far `point` is off the key; on it, how far from its edge, below 0.
    func distance(to point: CGPoint) -> CGFloat {
        let offset = offset(of: point)
        let (x, y) = (abs(offset.x) - size.width / 2, abs(offset.y) - size.height / 2)
        return max(x, y) <= 0 ? max(x, y) : hypot(max(x, 0), max(y, 0))
    }
}

extension KeyShape {
    /// An upright key.
    init(_ frame: CGRect) {
        self.init(center: CGPoint(x: frame.midX, y: frame.midY), size: frame.size, angle: 0)
    }
}
