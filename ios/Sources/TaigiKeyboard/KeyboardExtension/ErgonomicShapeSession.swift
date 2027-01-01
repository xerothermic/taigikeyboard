// Ergonomic layouts (iOS only, not for upstream): the keys on their way from one form to another, because two
// fingers hold them or because the settings changed. Meanwhile they are drawn over the keys that take the touches:
// these stand in their new places at once, and under the two fingers they stay where they were.

import SwiftUI
import UIKit

/// Where the keys are drawn. Only the drawing observes it: it changes with every move of the two fingers, in which
/// the rest of the keyboard has no part.
final class ErgonomicDrawing: ObservableObject {
    private static let spring = Animation.spring(response: 0.35, dampingFraction: 0.82)

    /// Nil where the keys cannot bend, and before the keyboard was shown.
    @Published fileprivate(set) var form: ErgonomicForm?
    /// Where the keys belong; nil as well while two fingers hold them.
    fileprivate(set) var goal: ErgonomicForm?
    /// While two fingers hold the keys: the name of the shape they have when these let go.
    @Published fileprivate(set) var badge: String?

    /// Sends the keys to where they belong.
    func settle() {
        guard let goal, form != goal else { return }
        withAnimation(Self.spring) {
            form = goal
        }
    }
}

/// Who has the keys. Shared between the controller, whose `ErgonomicShapeTrigger` watches the fingers, and the
/// keyboard view.
final class ErgonomicShapeSession: ObservableObject {
    enum Phase {
        /// The keys are where they belong.
        case still
        /// Two fingers hold them.
        case held
        /// They are on their way.
        case settling
    }

    /// Longer than the keys take.
    static let settlingTime: TimeInterval = 0.5

    let drawing = ErgonomicDrawing()
    @Published private(set) var phase = Phase.still
    private var arrival: DispatchWorkItem?

    /// Two fingers can take hold of the keys: these belong somewhere, so they can bend, and nobody else has them.
    var canTakeHold: Bool {
        drawing.goal != nil
    }

    /// What two fingers start from that take hold of the keys now.
    var source: ErgonomicShapeGesture.Source {
        (drawing.form ?? .straight).source
    }

    /// The two fingers that hold the keys have them like this.
    func follow(_ tracker: ErgonomicShapeTracker) {
        arrival?.cancel()
        drawing.goal = nil
        drawing.form = .shaping(from: tracker.source, tracker.preview)
        drawing.badge = tracker.badge
        if phase != .held {
            phase = .held
        }
    }

    /// The fingers let go of the keys, which belong in `form` now.
    func letGo(settlingIn form: ErgonomicForm) {
        guard phase == .held else { return }
        drawing.badge = nil
        phase = .settling
        settle(in: form)
    }

    /// The keys belong in `form` now, nil where they cannot bend. Nothing while two fingers hold them: they let go of
    /// them with the form of that time.
    func settle(in form: ErgonomicForm?) {
        guard phase != .held, drawing.goal != form else { return }
        arrival?.cancel()
        drawing.goal = form
        guard form != nil, drawing.form != nil, !UIAccessibility.isReduceMotionEnabled else {
            drawing.form = form
            if phase != .still {
                phase = .still
            }
            return
        }
        if phase == .settling {
            drawing.settle()
        } else {
            // The drawing starts from where the keys are, and sends them off itself once it is there.
            phase = .settling
        }
        let arrival = DispatchWorkItem { [weak self] in
            self?.phase = .still
        }
        self.arrival = arrival
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settlingTime, execute: arrival)
    }
}
