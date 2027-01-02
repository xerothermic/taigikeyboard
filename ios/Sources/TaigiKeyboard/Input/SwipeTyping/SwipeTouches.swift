// Swipe typing: which touches on the letter keys may write one word together, and what of it stands in the text
// already. Pure value logic — Foundation only, no clock: `KeyTouchController` brings the fingers, `ActionHandler` the
// letters that the keys type.

import Foundation

/// The touches on the letter keys that belong together, in the order they came down.
///
/// On a keyboard in one piece that is the newest touch alone: two thumbs take turns there, and what an older finger
/// still does after the next one came down is no part of any swipe.
///
/// On a keyboard in two halves each thumb has letters of its own, and both may write one word. A finger goes on with the
/// word when it comes down on a letter of the half that no finger is on, while the other one is on the keyboard or has
/// just left it. Whether the two did write one word is for the engine to say (`RustEngineBridge.readWords`), and
/// `take(_:isFirst:at:)` says what the keyboard writes for its answer.
///
/// Nothing waits for a touch that may still come: a swipe writes its word as soon as no finger is drawing any more, and
/// a tap its letter. That text stands from then on, and gives way to the word of more touches (`Standing`).
struct SwipeTouches: Equatable {
    typealias Finger = ObjectIdentifier

    struct Touch: Equatable {
        fileprivate enum State: Equatable {
            /// On its key, whose letter it types when it lifts.
            case resting
            /// A swipe under way.
            case drawing
            /// Read with the others: a swipe that is over, or a tap whose letter was held back for the word.
            case over
        }

        fileprivate let finger: Finger
        /// The keyboard as it was when the finger came down, and the half it came down on; nil where there are none.
        fileprivate let halves: KeyboardHalves?
        let half: KeyboardHalves.Half?
        /// What the key types that it came down on, a letter in lower case.
        let character: String
        let landed: TimeInterval
        fileprivate(set) var lifted: TimeInterval?
        fileprivate(set) var path: SwipePath
        fileprivate var state = State.resting
        /// What the touch was. Once that is known, what its finger still does is no part of anything.
        fileprivate var outcome: SwipeTypingTracker.Outcome?
        /// Its key types nothing any more: it has, or the letter is read with the others.
        fileprivate var isKeyDone = false
        /// It went over to the other half: its word is drawn by one finger.
        fileprivate var hasCrossed = false
        fileprivate var tracker: SwipeTypingTracker

        var isSwipe: Bool {
            state == .drawing || outcome == .swiped
        }

        /// Whether all of its path counts, and not only the key it came down on. The slide of a hurried tap does next to
        /// a swipe, and is a tap's otherwise.
        var isDrawn: Bool {
            isSwipe || tracker.hasLeftKey
        }

        /// When it was last heard of.
        var lastHeard: TimeInterval {
            lifted ?? landed + (path.samples.last?.time ?? 0)
        }

        fileprivate var isDown: Bool {
            lifted == nil
        }

        fileprivate var isLetter: Bool {
            SwipeTypingKeys.letter(forCharacter: character) != nil
        }

        /// Whether the finger has rested on its key for as long as one that waits for the callout.
        fileprivate func isHeld(at time: TimeInterval) -> Bool {
            state != .drawing && time - landed >= SwipeTouches.longestTap
        }
    }

    /// What the first touches have written.
    struct Standing: Equatable {
        /// How many they are.
        fileprivate(set) var touches: Int
        /// Their word as it was written; nil where keys typed their letters.
        let word: String?
        let place: Place
    }

    /// What counts for a word where it begins.
    struct Place: Equatable {
        /// The case of the keyboard.
        let letterCase: RustEngineBridge.CaseTransformLetterCase
        /// The words Backspace has just taken back there.
        let takenBack: [String]
    }

    /// What becomes of a letter that its key is about to type.
    enum Typing: Equatable {
        /// The key types it.
        case byItself
        /// It is read with a swipe that is still to be written, or is the first one of it.
        case withTheSwipe
        /// It follows a word that was drawn and may belong to it: now both are read.
        case afterTheWord
    }

    /// What the keyboard writes for a word of the engine's answer.
    enum Writing: Equatable {
        /// Nothing: it stands already, or it is a swipe that means nothing.
        case nothing
        /// The letters that were tapped.
        case letters([String])
        /// The likeliest of the readings; `replacesStanding`: in place of what its first touches have written.
        case word([RustEngineBridge.TouchReading], replacesStanding: Bool, at: Place)
    }

    /// The most touches the engine takes for a word (`MOST_TOUCHES`, `engine/touch/src/requests.rs`).
    static let mostTouches = 8
    /// How long after a finger has lifted the next one may still go on with the word, in seconds
    /// (`docs/architecture/ios-swipe-typing.md` § Both thumbs).
    static let longestPause: TimeInterval = 0.25
    /// A finger that rests on its key for so long holds it, for the callout, and is no part of a word, in seconds:
    /// KeyboardKit's long press.
    static let longestTap: TimeInterval = 0.5

    private(set) var touches: [Touch] = []
    private(set) var standing: Standing?
    /// What the next word begins with, once a finger has come down that does not go on with this one: its touch, or
    /// nothing where it came down off the letters. Until its key is known, which may have letters of this word typed
    /// first (`settle`).
    private var next: [Touch]?
    /// Knows when a tap typed a letter last, from one touch to the next.
    private var typing = SwipeTypingTracker()

    /// The halves of the keyboard; nil where it is in one piece.
    var halves: KeyboardHalves? {
        touches.first?.halves
    }

    /// Whether any finger is swiping.
    var isDrawing: Bool {
        touches.contains { $0.state == .drawing }
    }

    /// Whether there is a swipe under way, or one that is over and not written. One that only its letter stands for is
    /// to have it taken back (`takeBackLetters`).
    private var hasSwipeToWrite: Bool {
        touches.dropFirst(standing?.word == nil ? 0 : standingCount).contains(where: \.isSwipe)
    }

    /// Whether a finger is drawing that came down on the key of `letter`.
    func isDrawing(from letter: String) -> Bool {
        touches.contains { $0.state == .drawing && $0.character == letter }
    }

    /// Whether the finger that came down last put an end to the word, which is written before it has its say.
    var isOvertaken: Bool {
        next != nil
    }

    // MARK: - Fingers

    /// `finger` came down at `point` on `key`, which is drawn `width` wide, and goes on with the word or begins the next
    /// one. `path` has the keys as they are drawn now, and `halves` too.
    mutating func land(
        _ finger: Finger,
        on key: SwipePath.Key,
        width: CGFloat,
        at point: CGPoint,
        time: TimeInterval,
        path: SwipePath,
        halves: KeyboardHalves?,
    ) {
        settle()
        let goesOn = SwipeTypingKeys.letter(forCharacter: key.letter) != nil && halves == self.halves
            && halves.map { isOpen($0.half(at: point), at: time) } == true
        if !goesOn {
            end(at: time)
        } else if let last = touches.last, last.isDown, !last.isSwipe {
            // Its key types its letter for this one.
            typing.letterTyped(at: time)
            touches[touches.count - 1].tracker.letterTyped(at: time)
        }
        var touch = Touch(
            finger: finger,
            halves: halves,
            half: halves?.half(at: point),
            character: key.letter,
            landed: time,
            path: path,
            tracker: typing,
        )
        touch.path.add(point, at: 0)
        touch.tracker.begin(
            on: key,
            width: width,
            missingLetter: path.missingLetters.first { $0.frame == key.frame }?.letter,
            at: point,
            time: time,
            isInHalves: halves != nil,
        )
        if goesOn || touches.isEmpty {
            touches.append(touch)
        } else {
            next = [touch]
        }
    }

    /// A finger came down off the letters at `time`: there is nothing to go on with any more.
    mutating func leave(at time: TimeInterval) {
        settle()
        end(at: time)
        next = []
    }

    /// The key is known of the finger that came down last, and what it put an end to is written: from now on its word
    /// counts.
    mutating func settle() {
        guard let next else { return }
        forget()
        touches = next
    }

    /// The fingers mean something else: the next one begins a word.
    mutating func forget() {
        touches = []
        standing = nil
        next = nil
    }

    /// Whether a finger that comes down on `half` at `time` goes on with the word.
    private func isOpen(_ half: KeyboardHalves.Half, at time: TimeInterval) -> Bool {
        guard touches.count < Self.mostTouches, touches.allSatisfy({ touch in
            (touch.isSwipe || touch.isLetter) && !touch.hasCrossed
                && !(touch.isDown && (touch.half == half || touch.isHeld(at: time)))
        }) else { return false }
        return touches.contains(where: \.isDown)
            || touches.compactMap(\.lifted).max().map { time - $0 <= Self.longestPause } == true
    }

    /// Whether the finger that presses the key of `letter` at `time` may go on with a swipe that is still to be written.
    /// It came down in the same moment, but whether that is known before its key is not certain.
    func isPressedForTheWord(_ letter: String, at time: TimeInterval) -> Bool {
        guard hasSwipeToWrite, !isOvertaken, let halves else { return false }
        if awaits(letter) {
            return true
        }
        if let newest = touches.last, newest.state == .resting, newest.isDown, newest.character == letter {
            return true
        }
        // A swipe that is over is written in the next turn of the main thread: it is late where `time` is.
        let time = isDrawing ? time : touches.compactMap(\.lifted).max() ?? time
        return [.left, .right].contains { halves.has(letter, on: $0) && isOpen($0, at: time) }
    }

    /// The touch of `finger`, for as long as it counts what the finger does.
    func touch(of finger: Finger) -> Touch? {
        index(of: finger).map { touches[$0] }
    }

    private func index(of finger: Finger) -> Int? {
        touches.lastIndex { $0.finger == finger && $0.outcome == nil }
    }

    /// `finger` is at `point`. Returns whether its touch became a swipe by that.
    mutating func move(_ finger: Finger, to point: CGPoint, time: TimeInterval, isCalloutOpen: Bool) -> Bool {
        guard let index = index(of: finger), touches[index].tracker.phase != .idle else { return false }
        touches[index].path.add(point, at: time - touches[index].landed)
        if let half = touches[index].half, halves?.isAcross(point, from: half) == true {
            touches[index].hasCrossed = true
        }
        guard touches[index].tracker.move(
            to: touches[index].path.key(at: point)?.letter,
            at: point,
            time: time,
            isCalloutOpen: isCalloutOpen,
        ) else { return false }
        touches[index].state = .drawing
        return true
    }

    /// A tap before the swipe that begins whose key has typed nothing by now never will: it slid off. Not one of
    /// `waiting`, the letters whose keys are still held as far as KeyboardKit has told: these are read with the swipe from
    /// now on, whenever it tells of their release.
    mutating func forgetUntypedTaps(but waiting: [String]) {
        for index in touches.indices.dropFirst(standingCount).reversed()
            where touches[index].state == .resting && !touches[index].isDown
        {
            if waiting.contains(touches[index].character) {
                touches[index].state = .over
            } else {
                touches.remove(at: index)
            }
        }
    }

    /// `finger` began to swipe after its key had typed its letter, for another finger was quick to follow. Returns that
    /// letter and those typed since, the end of the text: they are written no more, but read with the swipe.
    mutating func takeBackLetters(of finger: Finger) -> [String] {
        guard standing?.word == nil, let index = touches.lastIndex(where: { $0.finger == finger && $0.isSwipe }),
              index < standingCount
        else { return [] }
        defer { standing?.touches = index }
        return touches[index ..< standingCount].map(\.character)
    }

    /// The fingers of `lifts` left the keyboard together, each at its time.
    mutating func lift(_ lifts: [(finger: Finger, time: TimeInterval)]) {
        let holdsLettersBack = hasSwipeToWrite
        for (finger, time) in lifts {
            guard let index = touches.lastIndex(where: { $0.finger == finger && $0.isDown }) else { continue }
            touches[index].lifted = time
            guard touches[index].outcome == nil else { continue }
            finish(index, at: time)
            if holdsLettersBack {
                touches[index].state = .over
            }
        }
    }

    /// What the fingers do from now on is no part of the word any more. One that holds its key has it still.
    mutating func end(at time: TimeInterval) {
        for index in touches.indices where touches[index].outcome == nil {
            let isHeld = touches[index].isHeld(at: time)
            finish(index, at: time)
            if !isHeld {
                touches[index].state = .over
            }
        }
    }

    private mutating func finish(_ index: Int, at time: TimeInterval) {
        let isTap = touches[index].tracker.phase == .pending
        let outcome = touches[index].tracker.end(at: time)
        touches[index].outcome = outcome
        switch outcome {
        case .swiped:
            touches[index].state = .over
        case .brushed:
            touches[index].state = .over
            touches[index].isKeyDone = true
            typing.letterTyped(at: time)
        case .notSwiped:
            if isTap {
                typing.letterTyped(at: time)
            }
        }
    }

    /// How the swipe ends, now that no finger draws any more.
    var ending: SwipeTypingEnd {
        guard halves == nil else { return hasWordToWrite ? .touches : .abandoned }
        return switch touches.last?.outcome {
        case .swiped: .path(touches[touches.count - 1].path)
        case let .brushed(character): .tap(character: character)
        case .notSwiped, nil: .abandoned
        }
    }

    // MARK: - Keys

    /// The first touch on the key of `letter` that has not typed it yet.
    private func touch(toType letter: String) -> Int? {
        guard halves != nil else { return nil }
        return touches.indices.dropFirst(standingCount).first { touches[$0].character == letter && !touches[$0].isKeyDone }
    }

    /// Whether the key of `letter` is still to type it for one of these touches.
    func awaits(_ letter: String) -> Bool {
        touch(toType: letter) != nil
    }

    /// Whether the finger that came down last is on the key of `letter`, and its word is still to begin (`settle`).
    func isNext(_ letter: String) -> Bool {
        next?.first?.character == letter
    }

    /// The key of `letter` is about to type it, at `time` and `place`.
    mutating func type(_ letter: String, at time: TimeInterval, place: Place) -> Typing {
        guard let index = touch(toType: letter) else { return .byItself }
        touches[index].isKeyDone = true
        guard !touches[index].isSwipe else { return .withTheSwipe }
        guard !hasSwipeToWrite else {
            touches[index].state = .over
            return .withTheSwipe
        }
        // Keys type in the order they went down: one before it has slid off or is held, and types nothing for this word.
        let count = standingCount
        touches.removeSubrange(count ..< index)
        let isHeld = touches[count].isHeld(at: touches[count].lifted ?? time)
        touches[count].state = .over
        if mayBeOneWord, !isHeld {
            return .afterTheWord
        }
        if standing?.word != nil {
            part()
        }
        standing = Standing(touches: standingCount + 1, word: nil, place: standing?.place ?? place)
        return .byItself
    }

    /// The letters that are read with the others now, while their keys have them still to type.
    var lettersTakenFromKeys: [String] {
        toRead.dropFirst(standingCount).filter { !$0.isSwipe && !$0.isKeyDone }.map(\.character)
    }

    // MARK: - Words

    private var standingCount: Int {
        standing?.touches ?? 0
    }

    /// How many touches there are to read: all up to the first one that still rests on its key. That one may be
    /// waiting for its callout, or for its turn.
    private var readCount: Int {
        touches.indices.dropFirst(standingCount).first { touches[$0].state == .resting } ?? touches.count
    }

    /// How many of those are over, before the first one whose finger draws still.
    private var overCount: Int {
        touches.prefix(readCount).firstIndex { $0.state == .drawing } ?? readCount
    }

    /// The touches there are to read, those that stand in the text among them.
    var toRead: ArraySlice<Touch> {
        touches.prefix(readCount)
    }

    /// The touches that are over, for when each of them stands by itself (`part`).
    var over: ArraySlice<Touch> {
        touches.prefix(overCount)
    }

    /// Whether any touch is over and not written.
    var hasWordToWrite: Bool {
        overCount > standingCount
    }

    /// Whether `toRead` may be one word: each thumb has drawn some of it on its own half, or tapped.
    var mayBeOneWord: Bool {
        let touches = toRead
        return touches.count > standingCount && touches.contains { $0.half != touches.first?.half }
            && touches.contains(where: \.isSwipe) && !touches.contains(where: \.hasCrossed)
    }

    /// Where the word of `toRead` begins, when some of it was written before.
    var place: Place? {
        standingCount == 0 || mayBeOneWord ? standing?.place : nil
    }

    /// The path of the finger that still draws.
    var pathUnderWay: SwipePath? {
        touches.last { $0.state == .drawing }?.path
    }

    /// The path that went on last.
    var newestPath: SwipePath? {
        toRead.filter(\.isSwipe).max { $0.lastHeard < $1.lastHeard }?.path
    }

    /// The end of `text` where the standing touches wrote it; empty when none stand, nil when it is not there any more.
    func standingText(endOf text: String) -> String? {
        guard let standing else { return "" }
        if let word = standing.word {
            return text.hasSuffix(word) ? word : nil
        }
        let letters = touches.prefix(standing.touches).map(\.character).joined()
        let typed = text.suffix(letters.count)
        return typed.lowercased() == letters ? String(typed) : nil
    }

    /// What stands has had its say: the touches after it begin a word of their own.
    mutating func part() {
        guard standingCount > 0 else { return }
        touches.removeFirst(standingCount)
        standing = nil
    }

    /// What the keyboard writes for `word`, the next one of what `toRead` means, where it would be written at `place`.
    /// Nil when one of its touches is still drawn: it is not over, nor is any word behind it.
    mutating func take(_ word: RustEngineBridge.SwipedWord, isFirst: Bool, at place: Place) -> Writing? {
        guard (isFirst ? 0 : standingCount) + word.touches <= overCount else { return nil }
        if !isFirst {
            part()
        }
        let count = standingCount
        guard word.touches > count else { return .nothing }
        let place = standing?.place ?? place
        let taps = touches[count ..< word.touches].filter { !$0.isSwipe }.map(\.character)
        // The engine has words for a slide next to a swipe; by itself it is a tap.
        let isWord = touches.prefix(word.touches).contains(where: \.isSwipe)
        guard isWord, let best = word.readings.first else {
            if isWord {
                touches.removeFirst(word.touches)
                standing = nil
            } else {
                standing = Standing(touches: word.touches, word: nil, place: place)
            }
            return taps.isEmpty ? .nothing : .letters(taps)
        }
        for index in 0 ..< word.touches where touches[index].outcome == nil {
            touches[index].outcome = .notSwiped
        }
        standing = Standing(
            touches: word.touches,
            word: SwipeTypingText.cased(best.word, as: place.letterCase),
            place: place,
        )
        return .word(word.readings, replacesStanding: count > 0, at: place)
    }
}
