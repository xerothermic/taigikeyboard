// The taps KeyboardKit says nothing of: once the keyboard has hung, or has just drawn its keys anew, a quick tap can be
// over without a press, and its letter would be lost. Pure value logic, fed by the action handler.

import Foundation

/// The fingers on the keys, from touch-down until each has lifted and its press was reported.
///
/// KeyboardKit reports a press within some 30 ms of the touch, and nothing says whether before our own recogniser hears
/// of it or after. So a finger that lifted `patience` ago without a press was a tap all the same, and a press that comes
/// for it later still is not another one.
struct UnheardTaps<Key: Equatable, Finger: Hashable>: Equatable {
    /// How long KeyboardKit has for the press of a finger that has lifted, in seconds.
    static var patience: TimeInterval {
        0.05
    }

    /// How long after its key was typed without it a press may come: no longer than a keyboard hangs. One that never
    /// comes costs the next tap on the key nothing, whose own finger is asked for first (`heard`).
    private static var lateness: TimeInterval {
        2
    }

    /// What a press says of the taps.
    struct Press: Equatable {
        /// The keys of the taps before it that KeyboardKit never reported, oldest first: they are typed ahead of it.
        var missed: [Key] = []
        /// Its key was typed without it.
        var isTyped = false
    }

    private struct Tap: Equatable {
        let finger: Finger
        let key: Key
        let isText: Bool
        let downAt: TimeInterval
        var isHeard = false
        var liftedAt: TimeInterval?

        /// It has lifted, and no press was reported for it.
        var isMissed: Bool {
            !isHeard && liftedAt != nil
        }

        /// UIKit may have the next finger in the place of one that has lifted.
        func isOf(_ finger: Finger) -> Bool {
            self.finger == finger && liftedAt == nil
        }
    }

    private struct Event: Equatable {
        let key: Key
        let time: TimeInterval
    }

    /// Oldest first.
    private var taps: [Tap] = []
    /// The presses of keys on which no finger was known, until their end: each may be ahead of its touch, and for another
    /// key than the one that is drawn there.
    private var earlyPresses: [Key] = []
    /// The keys typed without a press.
    private var typed: [Event] = []

    /// `finger` came down on `key`. While another one is on the same key it is no tap of its own: KeyboardKit may report
    /// one press for both.
    mutating func cameDown(_ finger: Finger, on key: Key, isText: Bool, at time: TimeInterval) {
        forget(finger)
        guard !taps.contains(where: { $0.key == key && $0.liftedAt == nil }) else { return }
        let early = earlyPresses.firstIndex(of: key) ?? earlyPresses.indices.first
        if let early {
            earlyPresses.remove(at: early)
        }
        taps.append(Tap(finger: finger, key: key, isText: isText, downAt: time, isHeard: early != nil))
    }

    /// `finger` lifted. Returns whether its press is still to come.
    mutating func lifted(_ finger: Finger, at time: TimeInterval) -> Bool {
        guard let index = taps.firstIndex(where: { $0.isOf(finger) }) else { return false }
        if taps[index].isHeard {
            taps.remove(at: index)
            return false
        }
        taps[index].liftedAt = time
        return true
    }

    /// KeyboardKit reported a press of `key`.
    mutating func heard(_ key: Key, at time: TimeInterval) -> Press {
        typed.removeAll { time - $0.time > Self.lateness }
        let unheard = taps.indices.filter { !taps[$0].isHeard && taps[$0].key == key }
        // That of a finger which is there, before one that has gone: should it be late after all, its key is `typed`.
        if let index = unheard.first(where: { taps[$0].liftedAt == nil }) ?? unheard.first {
            // KeyboardKit says of a finger that rests on a key what it says as soon as it came down, or never.
            let older = taps[..<index].filter { $0.isMissed || !$0.isHeard && time - $0.downAt >= Self.patience }
            if taps[index].liftedAt == nil {
                taps[index].isHeard = true
            } else {
                taps.remove(at: index)
            }
            return Press(missed: take(older, at: time))
        }
        if let index = typed.firstIndex(where: { $0.key == key }) {
            typed.remove(at: index)
            return Press(isTyped: true)
        }
        // Ahead of its touch, or of a finger under which the page has turned.
        earlyPresses.append(key)
        if let index = taps.firstIndex(where: { !$0.isHeard && $0.liftedAt == nil }) {
            taps[index].isHeard = true
        }
        return Press(missed: take(taps.filter(\.isMissed), at: time))
    }

    /// KeyboardKit reported the lift of a finger on `key` whose press it never reported: a touch that the system cancelled
    /// has left the key pressed for it. Returns whether the key is typed already.
    mutating func heardLift(of key: Key, at time: TimeInterval) -> Bool {
        typed.removeAll { time - $0.time > Self.lateness }
        if let index = taps.firstIndex(where: { !$0.isHeard && $0.key == key }) {
            if taps[index].liftedAt == nil {
                taps[index].isHeard = true
            } else {
                taps.remove(at: index)
            }
            return false
        }
        guard let index = typed.firstIndex(where: { $0.key == key }) else { return false }
        typed.remove(at: index)
        return true
    }

    /// The touch that KeyboardKit had on `key` is over.
    mutating func ended(_ key: Key) {
        earlyPresses.removeAll { $0 == key }
    }

    /// The keys of all taps that have lifted without a press, oldest first: what comes now is behind them.
    mutating func allMissed(at time: TimeInterval) -> [Key] {
        take(taps.filter(\.isMissed), at: time)
    }

    /// The keys of the taps that KeyboardKit has had its time for, oldest first.
    mutating func missed(at time: TimeInterval) -> [Key] {
        take(taps.filter { $0.isMissed && time - ($0.liftedAt ?? time) >= Self.patience }, at: time)
    }

    private mutating func take(_ missed: [Tap], at time: TimeInterval) -> [Key] {
        taps.removeAll { missed.contains($0) }
        let keys = missed.filter(\.isText).map(\.key)
        typed += keys.map { Event(key: $0, time: time) }
        return keys
    }

    /// The fingers on the keys are to type nothing more, not by a press that is still to come either.
    mutating func settle(at time: TimeInterval) {
        typed += taps.filter { !$0.isHeard && $0.isText }.map { Event(key: $0.key, time: time) }
        taps = []
    }

    /// The system took `finger` away: it taps nothing.
    mutating func forget(_ finger: Finger) {
        taps.removeAll { $0.isOf(finger) }
    }

    /// No finger is on the keys. What was typed without a press stays known.
    mutating func forgetFingers() {
        taps = []
        earlyPresses = []
    }

    /// The newest finger swipes: its key types nothing by itself.
    mutating func forgetNewest() {
        if let index = taps.lastIndex(where: { $0.liftedAt == nil }) {
            taps.remove(at: index)
        }
    }
}
