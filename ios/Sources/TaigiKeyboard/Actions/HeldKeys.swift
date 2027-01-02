// The keys under a finger, which keep two fast thumbs in order. Pure value logic — no KeyboardKit,
// no clock: the action handler feeds it the gestures of every key (`ActionHandler.handle(_:on:)`).

import Foundation

/// The keys that are down now, oldest first, and whether each still has its text to type.
///
/// A letter key and the space bar type on their release. Two fast thumbs overlap, and would then
/// type in the order they lift. So a key that goes down first has the keys typed that are still
/// held from before it, and the release of those types nothing: whatever the order of the lifts,
/// each key types once, in the order the keys went down.
///
/// A swipe's start key is not typed for another key, nor is one whose text is still open (a
/// long-press callout, the cursor drag of the space bar): `press` is told which those are.
///
/// Generic to stay clear of KeyboardKit: a `Key` is what the key does (`KeyboardAction`), a `Page`
/// the set of keys it is on (`ActionHandler.KeyPage`).
// The Android counterpart is `KeyTouchCoordinator` (`INVARIANT_keyboard_multi_touch_first_pointer_cancels`).
struct HeldKeys<Key: Equatable, Page: Equatable>: Equatable {
    /// What the release of a key types.
    enum Release: Equatable {
        /// The key that went down under the finger.
        case types(Key)
        /// Nothing: the key was typed when another one went down, or its touch became a swipe.
        case nothing
        /// No key is known to have gone down for it.
        case unclaimed
    }

    private enum State: Equatable {
        /// Its release types it, unless another key goes down first.
        case waiting
        /// It was typed when another key went down.
        case typed
        /// Its touch became a swipe, which writes its own words.
        case swipe
        /// It types no text: Shift, Return, a page key. It acts by itself.
        case system
    }

    private struct Held: Equatable {
        let key: Key
        /// Nil once the keyboard has left it by itself.
        var page: Page?
        var state: State
        var lastHeard: TimeInterval
    }

    /// A key is taken for held only for this long, in seconds, after its touch-down, its long press (half a
    /// second later) or a move of its finger. KeyboardKit does not report a touch that the system cancels,
    /// and goes on repeating the key as if it were held (9.9, its last open-source version).
    static var silenceLimit: TimeInterval {
        0.7
    }

    private var keys: [Held] = []
    /// A swipe is under way whose start key KeyboardKit has not reported yet: the next key is that one.
    private(set) var isSwipeKeyMissing = false
    /// The key released last, until its `end`: that touch is settled, and the next one on the key is another.
    private var releasedKey: Key?

    /// The keys still held whose text is typed already.
    var typedKeys: [Key] {
        keys.filter { $0.state == .typed }.map(\.key)
    }

    /// The keys whose text is still to come.
    var waitingKeys: [Key] {
        keys.filter { $0.state == .waiting }.map(\.key)
    }

    /// Whether `key` went down and its text is still to come.
    func isWaiting(_ key: Key) -> Bool {
        waitingKeys.contains(key)
    }

    /// Whether the touch that KeyboardKit reports on `key` is known to have begun there, until its `end`.
    func isTouched(_ key: Key) -> Bool {
        releasedKey == key || keys.contains { $0.key == key }
    }

    /// Whether a finger other than that of `key` was down when the keyboard left its page by itself, and is still.
    func isTurnedUnderAnother(than key: Key) -> Bool {
        keys.contains { $0.page == nil && $0.key != key }
    }

    /// Whether the text of any key is still to come.
    var isAnyWaiting: Bool {
        keys.contains { $0.state == .waiting }
    }

    /// `key` went down. Returns the keys to type now, oldest first: the text keys held from before
    /// it, but for the `unsettled` ones, whose text is not decided yet.
    ///
    /// `hasTwin`: the page can have two keys that do the same, as the split keyboard has, so a touch that
    /// is on `key` already is another finger's. Anywhere else the system cancelled that touch.
    mutating func press(
        _ key: Key,
        isText: Bool,
        hasTwin: Bool = false,
        on page: Page,
        at time: TimeInterval,
        leaving unsettled: [Key] = [],
    ) -> [Key] {
        if !hasTwin {
            keys.removeAll { $0.key == key }
        }
        releasedKey = nil
        var overtaken: [Key] = []
        for index in keys.indices {
            let held = keys[index]
            guard held.state == .waiting, time - held.lastHeard <= Self.silenceLimit, !unsettled.contains(held.key)
            else { continue }
            keys[index].state = .typed
            overtaken.append(held.key)
        }
        let state: State = !isText ? .system : isSwipeKeyMissing ? .swipe : .waiting
        keys.append(Held(key: key, page: page, state: state, lastHeard: time))
        if isText {
            isSwipeKeyMissing = false
        }
        return overtaken
    }

    /// The finger on `key` is still there: a long press, a move. Not a repeat (`silenceLimit`).
    mutating func hear(_ key: Key, at time: TimeInterval) {
        for index in keys.indices where keys[index].key == key {
            keys[index].lastHeard = time
        }
    }

    /// The finger on `key` lifted. A page turned under a finger puts another key there, and its
    /// release then comes for that one: it is the finger's that was down when the page turned. With several
    /// of those, a text key has taken the place of a text key, and a page key that of a page key.
    ///
    /// Which of two fingers on twin keys lifted is unknown, and the same for the text: the first lift types
    /// what is still to type.
    mutating func release(_ key: Key, isText: Bool, on page: Page, at time: TimeInterval) -> Release {
        releasedKey = key
        let own = keys.firstIndex { $0.key == key && $0.state == .waiting } ?? keys.firstIndex { $0.key == key }
        let turned = keys.indices.filter { keys[$0].page != page && time - keys[$0].lastHeard <= Self.silenceLimit }
        // The newest of those that type no text: it is the one that turned the page. Return may be held from before it.
        let sameKind = isText ? turned.first { keys[$0].state != .system } : turned.last { keys[$0].state == .system }
        guard let index = own ?? sameKind ?? turned.first else { return .unclaimed }
        let held = keys.remove(at: index)
        switch held.state {
        case .waiting:
            return .types(held.key)
        case .typed, .swipe:
            return .nothing
        case .system:
            return own == nil ? .nothing : .types(held.key)
        }
    }

    /// The keyboard goes back to a page by itself: the lifts still to come are those of the keys held until now.
    mutating func pageTurned() {
        for index in keys.indices {
            keys[index].page = nil
        }
    }

    /// What `key` types is written, though its finger has not been seen to lift: it was picked from the
    /// callout of the key, which any finger's lift does.
    mutating func settle(_ key: Key) {
        guard let index = keys.firstIndex(where: { $0.key == key && $0.state == .waiting }) else { return }
        keys[index].state = .typed
    }

    /// The touch on `key` is over, released or not: a finger that slid far away types nothing.
    mutating func end(_ key: Key) {
        defer { releasedKey = nil }
        guard releasedKey != key, let index = keys.firstIndex(where: { $0.key == key }) else { return }
        keys.remove(at: index)
    }

    // MARK: - Swipe typing

    /// The newest touch became a swipe across the letter keys. Its key is none of `taps`, which are still to be released.
    mutating func beginSwipe(leaving taps: [Key] = []) {
        guard let newest = keys.indices.last, keys[newest].state == .waiting, !taps.contains(keys[newest].key) else {
            isSwipeKeyMissing = true
            return
        }
        keys[newest].state = .swipe
    }

    /// The swipe is over; its finger may still be down.
    mutating func endSwipe() {
        isSwipeKeyMissing = false
    }
}
