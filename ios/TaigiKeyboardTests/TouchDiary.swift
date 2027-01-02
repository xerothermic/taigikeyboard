import Foundation
import KeyboardKit

/// What the fingers of a test did, what UIKit made of it and what the keys heard, each with its time: on a Mac far away
/// there is nothing else to tell why a letter is missing.
@MainActor
final class TouchDiary {
    private var entries: [String] = []
    private var chapter = 0
    private let start = ProcessInfo.processInfo.systemUptime

    func note(_ entry: String) {
        entries.append(String(format: "%.3f ", ProcessInfo.processInfo.systemUptime - start) + entry)
    }

    /// What comes next belongs to `title`.
    func begin(_ title: String) {
        chapter = entries.count
        note(title)
    }

    /// The first and the last of the chapter, in one line: that is how the log of a test run is read.
    var summary: String {
        let entries = entries[chapter...]
        let (first, last) = (entries.prefix(40), entries.dropFirst(40).suffix(60))
        let left = entries.count - first.count - last.count
        return (first + (left > 0 ? ["… \(left) more …"] : []) + last).joined(separator: " | ")
    }

    var text: String {
        entries.joined(separator: "\n")
    }
}

/// Notes the gestures that KeyboardKit reports and hands them on.
@MainActor
final class DiaryActionHandler: KeyboardActionHandler {
    private let handler: any KeyboardActionHandler
    private let diary: TouchDiary

    init(_ handler: any KeyboardActionHandler, diary: TouchDiary) {
        self.handler = handler
        self.diary = diary
    }

    func canHandle(_ gesture: Keyboard.Gesture, on action: KeyboardAction) -> Bool {
        handler.canHandle(gesture, on: action)
    }

    func handle(_ gesture: Keyboard.Gesture, on action: KeyboardAction) {
        diary.note("\(action) \(gesture)")
        handler.handle(gesture, on: action)
    }

    func handle(_ action: KeyboardAction) {
        handler.handle(action)
    }

    func handle(_ suggestion: AutocompleteSuggestion) {
        handler.handle(suggestion)
    }

    func handleDrag(on action: KeyboardAction, from startLocation: CGPoint, to currentLocation: CGPoint) {
        handler.handleDrag(on: action, from: startLocation, to: currentLocation)
    }

    func triggerFeedback(for gesture: Keyboard.Gesture, on action: KeyboardAction) {
        handler.triggerFeedback(for: gesture, on: action)
    }

    func triggerAudioFeedback(_ feedback: KeyboardAudioFeedback) {
        handler.triggerAudioFeedback(feedback)
    }

    func triggerHapticFeedback(_ feedback: KeyboardHapticFeedback) {
        handler.triggerHapticFeedback(feedback)
    }
}
