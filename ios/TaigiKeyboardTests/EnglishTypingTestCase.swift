import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// English typed key by key on an iPhone's letter page and read with what the app bundles. Starts with an empty
/// document, and with Auto-Correction and Space Picks First Candidate on.
@MainActor
class EnglishTypingTestCase: KeyGestureTestCase {
    private(set) var service: EnglishAutocompleteService!

    override func setUp() async throws {
        try await super.setUp()
        let settings = StubEngineSettings(inputMode: .english)
        XCTAssertTrue(TouchReadingData.loadNow(for: settings))
        SharedSettings.shared.isEnglishAutocorrectEnabled = true
        SharedSettings.shared.isSpacePickEnabled = true
        startEnglish()
        // The keyboard makes a service of its own a moment after the input mode changed.
        try await Task.sleep(nanoseconds: 20_000_000)
        service = EnglishAutocompleteService(settings: StubEngineSettingsProvider(settings))
        service.typing = handler
        service.swipeAlternatives = handler.swipeAlternatives
        handler.englishService = service
    }

    override func tearDown() async throws {
        service.setUserLexicon(.empty)
        controller.state.keyboardContext.textInputType = .text
        service = nil
        try await super.tearDown()
    }

    /// The document after `text` is typed into an empty field.
    func document(after text: String) -> String {
        startEnglish()
        typeOnKeys(text)
        return proxy.fullDocument
    }

    func strip() async throws -> [AutocompleteSuggestion] {
        let text = proxy.documentContextBeforeInput ?? ""
        return try await service.autocomplete(text: text, in: Locale(identifier: "en")).suggestions
    }
}

extension KeyGestureTestCase {
    /// Types `text` with the finger in the middle of each letter key, or `offset` points right of it, and
    /// with Shift before each capital.
    func typeOnKeys(_ text: String, right offset: CGFloat = 0) {
        for character in text {
            if character.isUppercase {
                controller.state.keyboardContext.keyboardCase = .uppercased
            }
            if let key = DrawnSwipe.qwerty.first(where: { $0.letter == character.lowercased() }) {
                let center = DrawnSwipe.center(of: Character(key.letter))
                let point = CGPoint(x: center.x + offset, y: center.y)
                handler.typedTouches.fingerCameDown(on: key, at: point, of: DrawnSwipe.qwerty)
            }
            tap(action(for: character))
        }
    }

    private func action(for character: Character) -> KeyboardAction {
        switch character {
        case " ": .space
        case "\n": .primary(.return)
        default: .character(String(character))
        }
    }
}

/// A field that says how it wants to be typed into.
final class TraitsProxy: StatefulTextDocumentProxy {
    @objc var autocorrectionType = UITextAutocorrectionType.default
    @objc var autocapitalizationType = UITextAutocapitalizationType.sentences
    @objc var textContentType: UITextContentType!
    @objc var isSecureTextEntry = false
}
