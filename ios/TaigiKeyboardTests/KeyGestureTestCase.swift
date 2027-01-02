import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// A keyboard over a document in memory, driven the way KeyboardKit drives it: one gesture of one
/// key at a time into `ActionHandler.handle(_:on:)`, on a clock the test moves (`time`). Starts in
/// Taigi (TL) with an empty document; auto-space, auto-capitalization, Space Picks First Candidate
/// and key feedback are off.
@MainActor
class KeyGestureTestCase: XCTestCase {
    /// Counts the candidate requests, as every one of them runs on the main thread.
    final class Controller: KeyboardViewController {
        var autocompleteRequests: [String?] = []

        override func performAutocomplete() {
            autocompleteRequests.append(autocompleteText)
        }
    }

    final class FeedbackSpy: KeyboardFeedbackService {
        var events: [String] = []

        func triggerAudioFeedback(_ feedback: KeyboardAudioFeedback) {
            events.append("audio \(feedback)")
        }

        func triggerHapticFeedback(_ feedback: KeyboardHapticFeedback) {
            events.append("haptic \(feedback)")
        }
    }

    private(set) var controller: Controller!
    private(set) var handler: ActionHandler!
    private(set) var proxy: StatefulTextDocumentProxy!
    private(set) var feedback: FeedbackSpy!

    /// The time the handler reads, in seconds.
    var time: TimeInterval = 100

    private var restoreSettings: () -> Void = {}

    override func setUp() async throws {
        let settings = SharedSettings.shared
        let inputMode = settings.inputMode
        let isAutoSpaceEnabled = settings.isAutoSpaceEnabled
        let isHanLoAutoSpaceEnabled = settings.isHanLoAutoSpaceEnabled
        let isOutputBothScripts = settings.storedIsOutputBothScripts
        let isEnglishAutocorrectEnabled = settings.isEnglishAutocorrectEnabled
        let isTaigiAutocorrectEnabled = settings.isTaigiAutocorrectEnabled
        let isEnglishInTaigiEnabled = settings.isEnglishInTaigiEnabled
        let isSpacePickEnabled = settings.isSpacePickEnabled
        let keyboardLayoutType = settings.keyboardLayoutType
        settings.inputMode = .tl
        settings.isAutoSpaceEnabled = false
        settings.isHanLoAutoSpaceEnabled = false
        settings.storedIsOutputBothScripts = false
        settings.isEnglishAutocorrectEnabled = false
        settings.isTaigiAutocorrectEnabled = false
        settings.isEnglishInTaigiEnabled = false
        settings.isSpacePickEnabled = false

        controller = Controller()
        controller.loadViewIfNeeded()
        controller.viewWillAppear(false)
        proxy = StatefulTextDocumentProxy()
        controller.state.controllerContext.originalTextDocumentProxy = proxy
        controller.state.controllerContext.textInputProxy = proxy
        handler = try XCTUnwrap(controller.actionHandler)

        let keyboardSettings = controller.state.keyboardContext.settings
        let feedbackSettings = handler.feedbackContext.settings
        let isAutocapitalizationEnabled = keyboardSettings.isAutocapitalizationEnabled
        let isAudioFeedbackEnabled = feedbackSettings.isAudioFeedbackEnabled
        let isHapticFeedbackEnabled = feedbackSettings.isHapticFeedbackEnabled
        keyboardSettings.isAutocapitalizationEnabled = false
        feedbackSettings.isAudioFeedbackEnabled = false
        feedbackSettings.isHapticFeedbackEnabled = false
        controller.state.keyboardContext.keyboardCase = .lowercased

        restoreSettings = {
            settings.inputMode = inputMode
            settings.isAutoSpaceEnabled = isAutoSpaceEnabled
            settings.isHanLoAutoSpaceEnabled = isHanLoAutoSpaceEnabled
            settings.storedIsOutputBothScripts = isOutputBothScripts
            settings.isEnglishAutocorrectEnabled = isEnglishAutocorrectEnabled
            settings.isTaigiAutocorrectEnabled = isTaigiAutocorrectEnabled
            settings.isEnglishInTaigiEnabled = isEnglishInTaigiEnabled
            settings.isSpacePickEnabled = isSpacePickEnabled
            settings.keyboardLayoutType = keyboardLayoutType
            keyboardSettings.isAutocapitalizationEnabled = isAutocapitalizationEnabled
            feedbackSettings.isAudioFeedbackEnabled = isAudioFeedbackEnabled
            feedbackSettings.isHapticFeedbackEnabled = isHapticFeedbackEnabled
        }

        feedback = FeedbackSpy()
        handler.feedbackService = feedback
        handler.uptime = { [unowned self] in time }
        handler.clearSpaceMarks()
        handler.composingManager.bumpGeneration()
        controller.autocompleteRequests = []
    }

    override func tearDown() async throws {
        handler?.clearSpaceMarks()
        handler?.composingManager.bumpGeneration()
        restoreSettings()
        controller?.viewWillDisappear(false)
        handler = nil
        feedback = nil
        proxy = nil
        controller = nil
    }

    // MARK: - Gestures, in the order KeyboardKit sends them

    func press(_ action: KeyboardAction) {
        handler.handle(.press, on: action)
    }

    func lift(_ action: KeyboardAction) {
        handler.handle(.release, on: action)
        handler.handle(.end, on: action)
    }

    func tap(_ action: KeyboardAction) {
        press(action)
        lift(action)
    }

    func type(_ text: String) {
        for character in text {
            tap(character == " " ? .space : .character(String(character)))
        }
    }

    /// Keeps `action`, which went down at `start`, held until `end`: KeyboardKit repeats it ten
    /// times a second from half a second on, each time a little late, as timers are.
    func hold(_ action: KeyboardAction, since start: TimeInterval, until end: TimeInterval) {
        var repeatTime = start + 0.51
        while repeatTime < end {
            if repeatTime > time {
                time = repeatTime
                handler.handle(.repeatPress, on: action)
            }
            repeatTime += 0.1
        }
        time = end
    }

    /// Half a second after `key` went down KeyboardKit opens its callout. A key without one leaves an open one be.
    func longPress(_ key: KeyboardAction) {
        let params = KeyboardCalloutActions.BuilderParams(action: key, context: controller.state.keyboardContext)
        time += 0.5
        if let actions = TaigiCallouts.taigiCalloutActions(params) {
            let callout = controller.state.calloutContext
            callout.updateSecondaryActions(actions, for: key, in: GestureButtonGeometry())
        }
        handler.handle(.longPress, on: key)
    }

    /// The finger on `key` lifts while a callout is open, its own or another key's: KeyboardKit sends what is
    /// selected there in place of `key`, and closes it.
    func lift(_ key: KeyboardAction, picking action: KeyboardAction) {
        let callout = controller.state.calloutContext
        XCTAssertTrue(callout.secondaryActions.contains(action), "\(callout.secondaryActions)")
        handler.handle(.release, on: action)
        callout.resetSecondaryActions()
        handler.handle(.end, on: key)
    }

    /// The finger that is down on `action` moves to `travel` points left of where it went down, and
    /// `drift` points below it.
    func drag(_ action: KeyboardAction, left travel: CGFloat, drift: CGFloat = 0) {
        let start = CGPoint(x: 24, y: 20)
        handler.handleDrag(on: action, from: start, to: CGPoint(x: start.x - travel, y: start.y + drift))
    }

    // MARK: - Document

    /// An English document with the caret at its end.
    func startEnglish(with text: String = "") {
        SharedSettings.shared.inputMode = .english
        handler.clearSpaceMarks()
        proxy.reset()
        proxy.insertText(text)
    }
}
