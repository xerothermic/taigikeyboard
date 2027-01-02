// Swipe typing: decides whether a touch is a tap or a swipe across the letter keys. Pure value
// logic — no UIKit, no clock: the recogniser feeds it keys, points and timestamps
// (`KeyTouchRecognizer`).

import Foundation

/// A touch on the keyboard: a tap until it proves a swipe.
///
/// A touch may become a swipe when it goes down on a letter key while swiping is allowed (a
/// Tâi-lô / Pe̍h-ōe-jī / English letter page, no panel open). It is one as soon as the finger is on
/// another letter key and far enough from where it went down (`requiredTravel(at:)`), however long
/// it rested before. A finger that came down on a digit or a mark beside the letters starts its swipe
/// at the first letter key it comes to. While a long-press callout is open the finger picks in it, and
/// the touch stays the callout's.
struct SwipeTypingTracker: Equatable {
    enum Phase: Equatable {
        /// No touch that may become a swipe, or may still become one.
        case idle
        /// A touch on a key that types a character, a tap so far.
        case pending
        /// The touch is a swipe: its start key is not typed, callouts stay away.
        case swiping
    }

    /// What a touch turned out to be.
    enum Outcome: Equatable {
        /// No swipe: the keyboard handles the touch as always.
        case notSwiped
        /// The finger brushed the next key and was gone: a hurried tap of the key it went down on,
        /// which is named by what it types. KeyboardKit's release for it is swallowed like a swipe's.
        case brushed(character: String)
        case swiped
    }

    // All distances are in widths of the start key. Of 607 recorded swipes between two neighbouring
    // keys one in fifty stays under 0.75 and one in a hundred is over within 72 ms; the middle one
    // goes 1.45 in 257 ms (`docs/architecture/ios-swipe-typing.md` § Tap or swipe).

    /// How far the finger goes before the touch is a swipe.
    static let activationTravel: CGFloat = 0.75
    /// The same the moment after a letter was typed by a tap: in fast typing a finger slides, and
    /// nobody swipes that soon. It eases back to `activationTravel` over `typingInfluence` seconds.
    static let activationTravelWhileTyping: CGFloat = 2
    static let typingInfluence: TimeInterval = 0.4
    /// The same on a keyboard in two halves, where one thumb taps its letter of a word and the other one draws a short
    /// stroke next to it: `her`, `for` (`SwipeTouches`).
    static let typingInfluenceInHalves: TimeInterval = 0.2

    /// A swipe no farther than this and over this soon, in seconds, was no swipe (`Outcome.brushed`).
    static let brushTravel: CGFloat = 1.2
    static let brushDuration: TimeInterval = 0.07

    private(set) var phase: Phase = .idle
    /// The finger was on another letter key and `activationTravel` away: a swipe, or the slide of a hurried tap.
    private(set) var hasLeftKey = false
    /// What the key types that the finger went down on.
    private var startCharacter = ""
    /// The letter key a swipe begins with: that one, or the first the finger comes to; nil until then.
    private var startLetter: String?
    private var startPoint: CGPoint = .zero
    private var startTime: TimeInterval = 0
    private var keyWidth: CGFloat = 1
    private var typingInfluence = Self.typingInfluence
    private var farthestTravel: CGFloat = 0
    /// When a tap last typed a letter, a digit or a mark.
    private var lastLetterTime = -TimeInterval.infinity

    /// A finger went down on `key`, or on nothing a swipe starts from (nil). The touch before it is
    /// forgotten: `end(at:)` says what it was. `width` is that of the key as drawn, where it is not its own, and
    /// `missingLetter` the one a mark stands for in a swipe (`SwipePath.missingLetters`).
    mutating func begin(
        on key: SwipePath.Key?,
        width: CGFloat? = nil,
        missingLetter: String? = nil,
        at point: CGPoint,
        time: TimeInterval,
        isInHalves: Bool = false,
    ) {
        phase = .idle
        hasLeftKey = false
        guard let key, key.frame.size.width > 0 else { return }
        phase = .pending
        startCharacter = key.letter
        startLetter = SwipeTypingKeys.letter(forCharacter: key.letter) ?? missingLetter
        startPoint = point
        startTime = time
        keyWidth = width ?? key.frame.size.width
        typingInfluence = isInHalves ? Self.typingInfluenceInHalves : Self.typingInfluence
        farthestTravel = 0
    }

    /// The finger moved to `point`, where the letter key `letter` is (nil for none). Returns whether
    /// the touch became a swipe by it.
    mutating func move(to letter: String?, at point: CGPoint, time: TimeInterval, isCalloutOpen: Bool) -> Bool {
        let (x, y) = (point.x - startPoint.x, point.y - startPoint.y)
        let travel = (x * x + y * y).squareRoot() / keyWidth
        farthestTravel = max(farthestTravel, travel)
        guard phase == .pending else { return false }
        guard !isCalloutOpen else {
            phase = .idle
            return false
        }
        guard let letter else { return false }
        guard let startLetter else {
            startLetter = letter
            return false
        }
        guard letter != startLetter, travel >= Self.activationTravel else { return false }
        hasLeftKey = true
        guard travel >= requiredTravel(at: time) else { return false }
        phase = .swiping
        return true
    }

    /// A tap typed a letter at `time`, this touch's before it became a swipe or another one's.
    mutating func letterTyped(at time: TimeInterval) {
        lastLetterTime = time
    }

    /// The touch is over: its finger lifted, or another one went down.
    mutating func end(at time: TimeInterval) -> Outcome {
        defer { phase = .idle }
        switch phase {
        case .idle:
            return .notSwiped
        case .pending:
            lastLetterTime = time
            return .notSwiped
        case .swiping:
            guard farthestTravel <= Self.brushTravel, time - startTime <= Self.brushDuration else { return .swiped }
            lastLetterTime = time
            return .brushed(character: startCharacter)
        }
    }

    private func requiredTravel(at time: TimeInterval) -> CGFloat {
        let share = max(0, 1 - (time - lastLetterTime) / typingInfluence)
        return Self.activationTravel + CGFloat(share) * (Self.activationTravelWhileTyping - Self.activationTravel)
    }
}

/// Which keys a swipe can pass through, and when one may start.
enum SwipeTypingKeys {
    /// The letter of a swipeable key, in lower case: a basic Latin letter, or `o͘` of the
    /// Pe̍h-ōe-jī layouts. Nil for every other key (digits, punctuation, TPS symbols, keys of more
    /// than one letter, function keys, the split keyboard's gap).
    static func letter(forCharacter character: String) -> String? {
        let letter = character.lowercased()
        if letter == "o\u{0358}" {
            return letter
        }
        guard letter.unicodeScalars.count == 1, let scalar = letter.unicodeScalars.first,
              ("a" ... "z").contains(scalar)
        else { return nil }
        return letter
    }

    /// The letters that a layout has given up for marks, each on its mark: `q` and `w` on the `!` and `?` in front of `e`
    /// in PhahTaigi's. Who knows QWERTY still goes there with the finger.
    static func letters(missingFrom keys: [SwipePath.Key], marks: [SwipePath.Key]) -> [SwipePath.Key] {
        var missing: [SwipePath.Key] = []
        let marks = marks.filter { letter(forCharacter: $0.letter) == nil }
        // From right to left: the letter of a mark says what the mark in front of it has.
        for mark in marks.sorted(by: { $0.frame.origin.x > $1.frame.origin.x }) {
            let next = (keys + missing).first { mark.isRightBefore($0) }
            guard let letter = next.flatMap({ letterBefore[$0.letter] }),
                  !(keys + missing).contains(where: { $0.letter == letter })
            else { continue }
            missing.append(SwipePath.Key(letter: letter, frame: mark.frame))
        }
        return missing
    }

    /// Each letter of QWERTY but the first ones of its rows, with the one before it.
    private static let letterBefore: [String: String] = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].reduce(into: [:]) { before, row in
        for (letter, next) in zip(row, row.dropFirst()) {
            before[String(next)] = String(letter)
        }
    }

    /// Whether swiping may start: on a letter page whose keys are Latin letters (Taigi
    /// romanization or English), not on Bopomofo keys.
    static func isAllowed(inputMode: InputMode, isAlphabeticPage: Bool, isPanelOpen: Bool) -> Bool {
        guard isAlphabeticPage, !isPanelOpen else { return false }
        switch inputMode {
        case .tl, .poj, .english: return true
        case .tps: return false
        }
    }
}

private extension SwipePath.Key {
    /// Whether `next` is the key after this one in its row. The touch areas of a row leave no gap.
    func isRightBefore(_ next: SwipePath.Key) -> Bool {
        abs(frame.origin.x + frame.size.width - next.frame.origin.x) < frame.size.width / 2
            && abs(frame.origin.y - next.frame.origin.y) < frame.size.height / 2
    }
}

/// Swallows the character release KeyboardKit sends for a touch that became a swipe, so the
/// swipe's start key is not typed as well (`ActionHandler`).
///
/// From `begin()` to `end(at:)` every character release is swallowed. KeyboardKit and the swipe
/// recogniser see the same touch-up in no guaranteed order, and KeyboardKit sends no release at
/// all for a finger lifted far from its key, so a swipe that ends with nothing swallowed drops
/// one release that arrives within `lateReleaseWindow`, and no later one.
struct SwipeTypingReleaseGate: Equatable {
    /// How long after a swipe's end its late release is still swallowed, in seconds.
    static let lateReleaseWindow: TimeInterval = 0.15

    private var isActive = false
    /// The swipe's touch has had its character release swallowed already.
    private var hasSwallowedRelease = false
    /// Time until which one character release is still swallowed after the swipe ended, or nil.
    private var lateReleaseDeadline: TimeInterval?

    /// A touch became a swipe: from now on character releases are swallowed.
    mutating func begin() {
        isActive = true
        hasSwallowedRelease = false
        lateReleaseDeadline = nil
    }

    /// The swipe ended at `time` (system uptime outside tests).
    mutating func end(at time: TimeInterval) {
        lateReleaseDeadline = isActive && !hasSwallowedRelease ? time + Self.lateReleaseWindow : nil
        isActive = false
        hasSwallowedRelease = false
    }

    /// A new touch went down: a release that arrives from here on is its own.
    mutating func clearLateRelease() {
        lateReleaseDeadline = nil
    }

    /// A character release arrived at `time`. Returns whether it is swallowed rather than typed.
    mutating func swallowsRelease(at time: TimeInterval) -> Bool {
        if isActive {
            hasSwallowedRelease = true
            return true
        }
        guard let deadline = lateReleaseDeadline else { return false }
        lateReleaseDeadline = nil
        return time <= deadline
    }
}
