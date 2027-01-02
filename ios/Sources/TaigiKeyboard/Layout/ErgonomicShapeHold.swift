// Ergonomic layouts (iOS only, not for upstream): which two fingers have hold of the keys. Pure value logic, which
// `ErgonomicShapeTrigger` feeds with the touches.

import CoreGraphics
import Foundation

/// What two fingers leave behind that had hold of the keys.
enum ErgonomicShapeEnd: Equatable {
    case keeps(ErgonomicShapeGesture.Outcome)
    /// One of them lifted, or a third one came down, before they had moved any: they type.
    case untouched
    /// The system took a touch away.
    case cancelled
}

/// Two fingers that rest on the keyboard, and no third one, may take hold of the keys. They have them until both of
/// them are gone; as long as they have moved none, until one of them is or a third one comes.
struct ErgonomicShapeHold<Finger: Hashable> {
    private struct Grip {
        /// On D's key and on J's.
        let pair: [Finger]
        var tracker: ErgonomicShapeTracker
        /// The fingers that lifted. From the first one on the keys stay as they are.
        var lifted: Set<Finger> = []
        var hasMovedKeys = false
        var isCancelled = false
    }

    /// How far a resting finger may wander.
    static var slop: CGFloat {
        ErgonomicShaping.deadZone
    }

    /// Where each finger on the keyboard is.
    private var fingers: [Finger: CGPoint] = [:]
    /// Where the two fingers came to rest that may take hold; empty while there are none.
    private var rest: [Finger: CGPoint] = [:]
    private var grip: Grip?

    /// Two fingers are down, and neither has moved since the second one came.
    var isResting: Bool {
        !rest.isEmpty
    }

    /// Where the two fingers have the keys.
    var tracker: ErgonomicShapeTracker? {
        grip?.tracker
    }

    /// What ends with it, nil as long as the keys are held, and where they were not.
    mutating func cameDown(_ finger: Finger, at point: CGPoint) -> ErgonomicShapeEnd? {
        fingers[finger] = point
        rest = fingers.count == 2 && grip == nil ? fingers : [:]
        guard let grip, !grip.hasMovedKeys else { return nil }
        self.grip = nil
        return .untouched
    }

    /// The fingers that moved are at `points`. Whether that moved the keys, and whether another shape is kept now.
    mutating func moved(to points: [Finger: CGPoint]) -> (keys: Bool, outcome: Bool) {
        for (finger, point) in points where fingers[finger] != nil {
            fingers[finger] = point
            if let start = rest[finger], hypot(point.x - start.x, point.y - start.y) > Self.slop {
                rest = [:]
            }
        }
        guard var grip, grip.lifted.isEmpty, let d = fingers[grip.pair[0]], let j = fingers[grip.pair[1]]
        else { return (false, false) }
        let change = grip.tracker.move(d: d, j: j)
        if change.changed {
            grip.hasMovedKeys = true
        }
        self.grip = grip
        return (change.changed, change.outcomeChanged)
    }

    /// The two resting fingers take hold of the keys, which are as `source` says, on a keyboard `width` wide.
    mutating func takeHold(from source: ErgonomicShapeGesture.Source, width: CGFloat) {
        let pair = rest.keys.sorted { (fingers[$0]?.x ?? 0) < (fingers[$1]?.x ?? 0) }
        rest = [:]
        guard pair.count == 2, let d = fingers[pair[0]], let j = fingers[pair[1]] else { return }
        grip = Grip(pair: pair, tracker: ErgonomicShapeTracker(source: source, dStart: d, jStart: j, width: width))
    }

    /// Nil as long as the keys are held, and where they were not.
    mutating func left(_ finger: Finger, isCancelled: Bool) -> ErgonomicShapeEnd? {
        fingers[finger] = nil
        if rest[finger] != nil {
            rest = [:]
        }
        guard var grip, grip.pair.contains(finger) else { return nil }
        grip.lifted.insert(finger)
        grip.isCancelled = grip.isCancelled || isCancelled
        let isOver = !grip.hasMovedKeys || grip.lifted.count == grip.pair.count
        self.grip = isOver ? nil : grip
        guard isOver else { return nil }
        if grip.isCancelled {
            return .cancelled
        }
        return grip.hasMovedKeys ? .keeps(grip.tracker.outcome) : .untouched
    }
}
