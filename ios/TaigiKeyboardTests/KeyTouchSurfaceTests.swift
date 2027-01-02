import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// The keyboard as it is drawn says where its letter keys are, for as long as anybody asks where the fingers
/// come down (`KeyTouchSurface.isNeeded`).
@MainActor
final class KeyTouchSurfaceTests: XCTestCase {
    private static let alphabet = "abcdefghijklmnopqrstuvwxyz"

    private var window: UIWindow!
    private var controller: KeyboardViewController!
    private var restoreSettings: () -> Void = {}

    override func setUp() async throws {
        let settings = SharedSettings.shared
        let inputMode = settings.inputMode
        let isSwipeTypingEnabled = settings.isSwipeTypingEnabled
        let isEnglishInTaigiEnabled = settings.isEnglishInTaigiEnabled
        let isTaigiAutocorrectEnabled = settings.isTaigiAutocorrectEnabled
        let isSpaceFlickEnabled = settings.isSpaceFlickEnabled
        let keyboardLayoutType = settings.keyboardLayoutType
        restoreSettings = {
            settings.inputMode = inputMode
            settings.isSwipeTypingEnabled = isSwipeTypingEnabled
            settings.isEnglishInTaigiEnabled = isEnglishInTaigiEnabled
            settings.isTaigiAutocorrectEnabled = isTaigiAutocorrectEnabled
            settings.isSpaceFlickEnabled = isSpaceFlickEnabled
            settings.keyboardLayoutType = keyboardLayoutType
        }
        settings.inputMode = .english
        settings.isSwipeTypingEnabled = false
        settings.isEnglishInTaigiEnabled = false
        settings.isTaigiAutocorrectEnabled = false
        try openKeyboard()
    }

    override func tearDown() async throws {
        closeKeyboard()
        restoreSettings()
    }

    private func openKeyboard() throws {
        // A window without a scene never lays the keys out.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        controller = KeyboardViewController()
        window.rootViewController = controller
        window.isHidden = false
    }

    private func closeKeyboard() {
        window.isHidden = true
        window.rootViewController = nil
        controller = nil
        window = nil
    }

    /// Gives the keyboard up to five seconds until `isReached`.
    private func wait(until isReached: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        } while !isReached() && Date() < deadline
    }

    /// The letters whose keys are reported, once there are `count` of them.
    private func letters(count: Int) -> String {
        wait { controller.keyTouchSurface.keys.count == count }
        return controller.keyTouchSurface.keys.map(\.letter).sorted().joined()
    }

    /// The characters that the keyboard says it shows, should its letters not be the ones expected.
    private var charactersReported: String {
        controller.keyTouchSurface.map.keys.compactMap { key -> String? in
            guard case let .character(character) = key.action.pressedKey else { return nil }
            return character
        }.joined()
    }

    /// The space bar's flick is told of the same space bar as everybody else.
    private func isSpaceBarWhereItIsDrawn() -> Bool {
        let frames = controller.spaceFlickSurface.spaceBarFrames
        let key = controller.keyTouchSurface.map.keys.first { $0.action == .space }
        guard let drawn = key?.shape.upright, let frame = frames.first, frames.count == 1 else { return false }
        return abs(drawn.minX - frame.minX) < 1 && abs(drawn.width - frame.width) < 1
    }

    private func change(to inputMode: InputMode) {
        SharedSettings.shared.inputMode = inputMode
        controller.syncSettings()
    }

    func testEnglish_reportsItsLetterKeysWithSwipeTypingOff() throws {
        XCTAssertEqual(letters(count: 26), Self.alphabet)
        wait { controller.keyTouches != nil }
        XCTAssertNotNil(controller.keyTouches, "someone watches the touches")

        let surface = controller.keyTouchSurface
        let anchor = try XCTUnwrap(surface.anchorView)
        XCTAssertTrue(anchor.isDescendant(of: controller.view))
        for key in surface.keys {
            XCTAssertGreaterThan(key.frame.width, 20, key.letter)
            XCTAssertGreaterThan(key.frame.height, 20, key.letter)
            XCTAssertTrue(anchor.bounds.contains(CGPoint(x: key.frame.midX, y: key.frame.midY)), key.letter)
        }
        let first = try XCTUnwrap(surface.keys.first { $0.letter == "q" })
        let second = try XCTUnwrap(surface.keys.first { $0.letter == "w" })
        XCTAssertEqual(first.frame.maxX, second.frame.minX, accuracy: 1, "the keys leave no gap")
    }

    /// Another page has no letter keys, and none of the last one may be left behind.
    func testSymbolPage_reportsNone() {
        XCTAssertEqual(letters(count: 26), Self.alphabet)
        // KeyboardKit picks the page itself while the keyboard appears.
        wait { controller.keyTouches != nil }
        XCTAssertNotNil(controller.keyTouches)
        controller.state.keyboardContext.keyboardType = .numeric
        XCTAssertEqual(letters(count: 0), "", "on the page \(controller.state.keyboardContext.keyboardType)")
        controller.state.keyboardContext.keyboardType = .alphabetic
        XCTAssertEqual(letters(count: 26), Self.alphabet)
    }

    /// Letters that may be English words, or whose keys may have been hit beside the ones meant, are read by where the
    /// fingers came down. The page of PhahTaigi has no Q, W, X and Z.
    func testTaigi_reportsItsLetterKeysWhereTypedLettersAreReadByThem() {
        let settings = SharedSettings.shared
        settings.keyboardLayoutType = .phahTaigi
        XCTAssertEqual(letters(count: 26), Self.alphabet)
        for mode in [InputMode.tl, .poj] {
            for setting in [\SharedSettings.isEnglishInTaigiEnabled, \.isTaigiAutocorrectEnabled] {
                settings[keyPath: setting] = true
                change(to: mode)
                XCTAssertEqual(letters(count: 22), "abcdefghijklmnoprstuvy", "\(mode)")
                XCTAssertNotNil(controller.keyTouches)
                settings[keyPath: setting] = false
                controller.syncSettings()
                XCTAssertEqual(letters(count: 0), "", "\(mode)")
                XCTAssertNil(controller.keyTouches, "nobody watches the touches")
            }
        }
    }

    /// Taigi alone asks for the touches only where swipes are read.
    func testTaigi_reportsNoneWithSwipeTypingOff() {
        XCTAssertEqual(letters(count: 26), Self.alphabet)
        change(to: .tl)
        XCTAssertEqual(letters(count: 0), "")
        XCTAssertNil(controller.keyTouches, "nobody watches the touches")
        change(to: .english)
        XCTAssertEqual(letters(count: 26), Self.alphabet, charactersReported)
        XCTAssertNotNil(controller.keyTouches)
    }

    /// A keyboard that has just opened may change its keys more than once within a frame. SwiftUI then leaves calls of
    /// an `onPreferenceChange` action out, and the keys of Taigi stayed, on one keyboard of a few.
    func testModeChangedJustAfterOpening_reportsTheKeysOfTheLastOne() throws {
        SharedSettings.shared.isSpaceFlickEnabled = true
        for round in 1 ... 30 {
            closeKeyboard()
            SharedSettings.shared.inputMode = .english
            try openKeyboard()
            XCTAssertEqual(letters(count: 26), Self.alphabet, "keyboard \(round)")
            change(to: .tl)
            XCTAssertEqual(letters(count: 0), "", "keyboard \(round)")
            change(to: .english)
            guard letters(count: 26) == Self.alphabet else {
                return XCTFail("keyboard \(round) is said to show \(charactersReported)")
            }
            wait(until: isSpaceBarWhereItIsDrawn)
            XCTAssertTrue(isSpaceBarWhereItIsDrawn(), "keyboard \(round)")
        }
    }

    /// A finger may slide to any key from Shift or `123` (`KeySlide`), whoever watches the letters.
    func testEveryPage_reportsAllItsKeys_inTaigiWithSwipeTypingOff() throws {
        XCTAssertEqual(letters(count: 26), Self.alphabet)
        // KeyboardKit picks the page itself while the keyboard appears.
        wait { controller.keyTouches != nil }
        change(to: .tl)
        XCTAssertEqual(letters(count: 0), "")
        let surface = controller.keyTouchSurface
        let pages: [(page: Keyboard.KeyboardType, keys: [KeyboardAction], other: KeyboardAction)] = [
            (.alphabetic, [.character("g"), .shift(.lowercased), .keyboardType(.numeric)], .character("#")),
            (.numeric, [.character("#"), .keyboardType(.symbolic), .keyboardType(.alphabetic)], .character("g")),
            (.symbolic, [.character("€"), .keyboardType(.numeric), .keyboardType(.alphabetic)], .character("#")),
        ]
        for (page, keys, other) in pages {
            controller.state.keyboardContext.keyboardType = page
            let wanted = keys + [.space, .backspace, .primary(.return)]
            func actions() -> [KeyboardAction] {
                surface.map.keys.map(\.action.pressedKey)
            }
            wait { wanted.allSatisfy(actions().contains) }
            for key in wanted {
                XCTAssertEqual(actions().filter { $0 == key }.count, 1, "\(key) on \(page)")
            }
            XCTAssertFalse(actions().contains(other), "\(other) on \(page)")
            let bounds = try XCTUnwrap(surface.anchorView).bounds
            XCTAssertTrue(surface.map.keys.allSatisfy { bounds.contains($0.shape.center) })
        }
    }
}
