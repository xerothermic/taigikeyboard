// Ergonomic layout EXPERIMENT (iOS only, not for upstream): the pure part of swipe typing over
// the bent keys `ErgonomicKeyboardView` draws. Which turned key a point is on, the frames the
// decoder measures the keys by, and how the strokes of one word — one thumb, or both thumbs of
// the fan split at once or one after the other — become one key sequence and one path for
// `SwipeDecoder`. No UIKit, no clock.

import CoreGraphics
import Foundation

enum ErgonomicSwipe {
    /// How far outside a key a touch still goes to it: the 1 pt gaps between the bent keys and a
    /// little beyond the outer keys' edges.
    static let hitTolerance: CGFloat = 6

    /// After the last thumb of a swipe lifts, how long another thumb may still start (or finish)
    /// a swipe that continues the same word.
    static let graceInterval: TimeInterval = 0.15

    // MARK: - Hit testing

    /// `point` in the key's own upright frame: origin at the key's centre, x along the key's
    /// width. The inverse of the turn `ErgonomicLayout.corners(of:)` applies.
    static func localPoint(_ point: CGPoint, in placement: ErgonomicLayout.Placement) -> CGPoint {
        let dx = point.x - placement.center.x
        let dy = point.y - placement.center.y
        let cosine = cos(placement.angle)
        let sine = sin(placement.angle)
        return CGPoint(x: dx * cosine + dy * sine, y: -dx * sine + dy * cosine)
    }

    /// How far `point` lies outside the turned key; 0 inside it.
    static func distance(from point: CGPoint, to placement: ErgonomicLayout.Placement) -> CGFloat {
        let local = localPoint(point, in: placement)
        let outsideX = max(0, abs(local.x) - placement.size.width / 2)
        let outsideY = max(0, abs(local.y) - placement.size.height / 2)
        return hypot(outsideX, outsideY)
    }

    /// The key under `point`: the turned key containing it, else the nearest one no further than
    /// `tolerance` away; nil over empty space (the fan's gap, the arc's free side).
    static func placement(
        at point: CGPoint,
        in placements: [ErgonomicLayout.Placement],
        tolerance: CGFloat = ErgonomicSwipe.hitTolerance,
    ) -> ErgonomicLayout.Placement? {
        var best: ErgonomicLayout.Placement?
        var bestDistance = CGFloat.infinity
        for placement in placements {
            let distance = distance(from: point, to: placement)
            if distance < bestDistance {
                best = placement
                bestDistance = distance
                if distance == 0 { break }
            }
        }
        return bestDistance <= tolerance ? best : nil
    }

    /// What `SwipeDecoder` measures the letter keys by: an upright frame of each key's size around
    /// its turned centre (the decoder reads only centres and widths). `letters` maps a key id to
    /// its swipe letter. A letter the fan repeats in both halves keeps the left copy.
    static func decoderFrames(
        of placements: [ErgonomicLayout.Placement],
        letters: [String: String],
    ) -> [String: CGRect] {
        var frames: [String: CGRect] = [:]
        for placement in placements {
            guard let letter = letters[placement.keyID] else { continue }
            let isRepeat = placement.id != placement.keyID
            if isRepeat, frames[letter] != nil { continue }
            frames[letter] = CGRect(
                x: placement.center.x - placement.size.width / 2,
                y: placement.center.y - placement.size.height / 2,
                width: placement.size.width,
                height: placement.size.height,
            )
        }
        return frames
    }

    // MARK: - Strokes

    /// The moment a finger entered a letter key (or went down on it).
    struct KeyEntry: Equatable {
        var key: String
        var time: TimeInterval
        var point: CGPoint
    }

    /// One finger's part of a swipe.
    struct Stroke: Equatable {
        /// The letter keys it entered, in order.
        var entries: [KeyEntry] = []
        /// Every point it went through, with its time, in order.
        var points: [CGPoint] = []
        var times: [TimeInterval] = []

        var startTime: TimeInterval? {
            times.first ?? entries.first?.time
        }

        var endTime: TimeInterval? {
            times.last ?? entries.last?.time
        }

        mutating func add(_ point: CGPoint, time: TimeInterval) {
            points.append(point)
            times.append(time)
        }

        /// Records `key` unless the finger is still on the key it entered last.
        mutating func enter(_ key: String, at point: CGPoint, time: TimeInterval) {
            guard key != entries.last?.key else { return }
            entries.append(KeyEntry(key: key, time: time, point: point))
        }
    }

    /// Every stroke's key entries in one list ordered by time (a stable sort: entries of the same
    /// moment keep stroke order), a key entered again right after itself counted once — the
    /// passed-key sequence the tracker gives for one finger (`SwipeTypingTracker.end()`).
    static func mergedEntries(_ strokes: [Stroke]) -> [KeyEntry] {
        var all: [(entry: KeyEntry, stroke: Int, index: Int)] = []
        for (strokeIndex, stroke) in strokes.enumerated() {
            for (index, entry) in stroke.entries.enumerated() {
                all.append((entry: entry, stroke: strokeIndex, index: index))
            }
        }
        let sorted = all.sorted { lhs, rhs in
            if lhs.entry.time != rhs.entry.time { return lhs.entry.time < rhs.entry.time }
            if lhs.stroke != rhs.stroke { return lhs.stroke < rhs.stroke }
            return lhs.index < rhs.index
        }
        var result: [KeyEntry] = []
        for item in sorted where item.entry.key != result.last?.key {
            result.append(item.entry)
        }
        return result
    }

    /// The keys of `mergedEntries`.
    static func mergedKeys(_ strokes: [Stroke]) -> [String] {
        mergedEntries(strokes).map(\.key)
    }

    /// The path the decoder matches. One stroke: its own points. Strokes one after the other
    /// (each starts once the one before has lifted): their points end to end, so the path jumps
    /// the gap from one thumb's last point to the other's first, as the word's template does.
    /// Strokes at the same time: the points where the keys were entered, in merged order — the
    /// two thumbs' raw points interleaved would zigzag across the gap at every sample.
    static func combinedPath(_ strokes: [Stroke]) -> [CGPoint] {
        let strokes = strokes.filter { !$0.entries.isEmpty || !$0.points.isEmpty }
        if strokes.count == 1, let only = strokes.first {
            return only.points.isEmpty ? only.entries.map(\.point) : only.points
        }
        let ordered = strokes.sorted { ($0.startTime ?? 0) < ($1.startTime ?? 0) }
        if isSequential(ordered) {
            return ordered.flatMap { $0.points.isEmpty ? $0.entries.map(\.point) : $0.points }
        }
        var path = mergedEntries(ordered).map(\.point)
        // The lift of the stroke that ended last: where the finger aimed for the last letter.
        if let last = ordered.max(by: { ($0.endTime ?? 0) < ($1.endTime ?? 0) })?.points.last {
            path.append(last)
        }
        return path
    }

    /// Whether every stroke of `ordered` (sorted by start) starts at or after the one before ends.
    static func isSequential(_ ordered: [Stroke]) -> Bool {
        for (previous, next) in zip(ordered, ordered.dropFirst()) {
            guard let end = previous.endTime, let start = next.startTime, start >= end else { return false }
        }
        return true
    }
}
