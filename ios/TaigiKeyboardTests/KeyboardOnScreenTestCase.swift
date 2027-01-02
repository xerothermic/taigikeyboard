import CoreGraphics
import KeyboardKit
import SwiftUI
@testable import TaigiKeyboard
import UIKit
import XCTest

/// The real keyboard in a window of the app, over a document in memory. English, swipe typing on, the normal keyboard, a
/// theme whose keys are white on pink; no capital at the start of a sentence, and Space changes no word.
///
/// Set `TEST_RUNNER_PICTURES_DIR` on the `xcodebuild` command line to keep the pictures the tests take, as PNG files, and
/// the diary of each test.
@MainActor
class KeyboardOnScreenTestCase: XCTestCase {
    private static let theme = BuiltInThemes.families[0].themes[1].id
    /// Where KeyboardKit keeps its switch for a capital at the start of a sentence.
    private static let autocapitalization = "com.keyboardkit.settings.keyboard.isAutocapitalizationEnabled"

    private(set) var window: UIWindow!
    private(set) var controller: KeyboardViewController!
    private(set) var proxy: StatefulTextDocumentProxy!
    private(set) var fingers: RealFingers!
    let diary = TouchDiary()
    /// The letter keys of the normal keyboard, in the window.
    private(set) var normalKeys: [String: CGRect] = [:]
    private let defaults = SharedSettings.sharedUserDefaults
    /// The app's settings as they were before the test, and KeyboardKit's switch.
    private var storedSettings: [String: Any] = [:]
    private var storedAutocapitalization: Any?

    override func setUp() async throws {
        storedSettings = defaults.dictionaryRepresentation()
        storedAutocapitalization = UserDefaults.keyboardSettings.object(forKey: Self.autocapitalization)
        let settings = SharedSettings.shared
        settings.inputMode = .english
        settings.isSwipeTypingEnabled = true
        settings.isSpaceFlickEnabled = true
        settings.isEnglishAutocorrectEnabled = false
        settings.isTaigiAutocorrectEnabled = false
        settings.isEnglishInTaigiEnabled = false
        settings.isSpacePickEnabled = false
        settings.oneHandedMode = .off
        settings.ergonomicLayoutMode = .off
        settings.ergonomicSmileCurvature = 1
        settings.selectedThemeId = Self.theme
        // Before there is a keyboard: it picks its case while it appears.
        UserDefaults.keyboardSettings.set(false, forKey: Self.autocapitalization)
        // A window without a scene never lays the keys out.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        controller = KeyboardViewController()
        controller.loadViewIfNeeded()
        controller.services.actionHandler = DiaryActionHandler(controller.services.actionHandler, diary: diary)
        window.rootViewController = controller
        window.isHidden = false
        // Asleep and not in the run loop: an `async` function runs in the main queue, and what else waits in the queue
        // (UIKit has `viewDidAppear` there, which syncs the settings) has its turn only when it sleeps.
        for _ in 0 ..< 100 where controller.keyTouches == nil || surface.keys.count != 26 {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNotNil(controller.keyTouches)
        XCTAssertEqual(surface.keys.count, 26)
        // KeyboardKit sets a case of its own a moment after the keys are there. They stay in small letters.
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(controller.state.keyboardContext.keyboardCase, .lowercased)
        normalKeys = Dictionary(uniqueKeysWithValues: surface.keys.map { ($0.letter, $0.frame) })

        proxy = StatefulTextDocumentProxy()
        controller.state.controllerContext.originalTextDocumentProxy = proxy
        controller.state.controllerContext.textInputProxy = proxy
        XCTAssertFalse(controller.state.keyboardContext.settings.isAutocapitalizationEnabled)
        controller.state.keyboardContext.keyboardCase = .lowercased
        fingers = try RealFingers(in: window, diary: diary)
        // A key types what it was drawn with when the finger came down.
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(controller.state.keyboardContext.keyboardCase, .lowercased)
    }

    override func tearDown() async throws {
        if let directory = RenderedPixels.directory {
            let name = name.filter { $0.isLetter || $0.isNumber || $0 == "_" }
            try diary.text.write(to: directory.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
        }
        window.isHidden = true
        window.rootViewController = nil
        controller = nil
        window = nil
        proxy = nil
        fingers = nil
        UserDefaults.keyboardSettings.set(storedAutocapitalization, forKey: Self.autocapitalization)
        let settings = defaults.dictionaryRepresentation()
        for (key, value) in settings where !(value as AnyObject).isEqual(storedSettings[key]) {
            defaults.set(storedSettings[key], forKey: key)
        }
        for (key, value) in storedSettings where settings[key] == nil {
            defaults.set(value, forKey: key)
        }
    }

    var surface: KeyTouchSurface {
        controller.keyTouchSurface
    }

    /// The middle of a key in the window, once its page is there.
    func place(of action: KeyboardAction) throws -> CGPoint {
        func key() -> KeyMap.Key? {
            surface.map.keys.first { $0.action.pressedKey == action }
        }
        wait { key() != nil }
        let middle = try XCTUnwrap(key(), "no key for \(action)").shape.center
        return try XCTUnwrap(surface.anchorView).convert(middle, to: window)
    }

    /// The middle of a letter's key in the window, of one on both halves that of the right one or the left one.
    func place(of letter: Character, isRight: Bool) throws -> CGPoint {
        let middles = surface.map.keys.filter { $0.action == .character(String(letter)) }.map(\.shape.center)
        let middle = try XCTUnwrap(middles.min { isRight ? $0.x > $1.x : $0.x < $1.x }, "no key for \(letter)")
        return try XCTUnwrap(surface.anchorView).convert(middle, to: window)
    }

    /// Draws `word` as `ThumbedWord` has it, in its time: on a slow Mac with fewer places on the way, but each thumb
    /// to its end. They stay there where `lifts` is false.
    func drawWithBothThumbs(_ word: String, lifts: Bool = true) throws {
        let steps = try ThumbedWord(word, place: place(of:isRight:)).steps
        let start = ProcessInfo.processInfo.systemUptime
        for step in steps {
            let finger = step.isRight ? 2 : 1
            let early = start + step.time - ProcessInfo.processInfo.systemUptime
            if early > 0 {
                fingers.wait(early)
            }
            switch step.event {
            case .down:
                try fingers.down(finger, at: step.point, then: 0)
            case .move where early < -0.01:
                break
            case .move:
                try fingers.move(finger, to: step.point, then: 0)
            case .up:
                try fingers.move(finger, to: step.point, then: 0)
                if lifts {
                    try fingers.up(finger, then: 0)
                }
            }
        }
    }

    /// Turns to `page`, which has the key `mark`, and gives it the moment that a finger takes to come down on it. A
    /// key hears of its first finger only once it has been on screen.
    func turn(to page: Keyboard.KeyboardType, with mark: String) throws {
        diary.note("turned to \(page)")
        controller.state.keyboardContext.keyboardType = page
        _ = try place(of: .character(mark))
        fingers.wait(0.05)
    }

    /// Goes on with `inputMode`, as the key for it does.
    func write(in inputMode: InputMode) {
        SharedSettings.shared.inputMode = inputMode
        controller.syncSettings()
        fingers.wait(0.3)
        controller.state.keyboardContext.keyboardCase = .lowercased
    }

    /// Waits for `value` to become `expected`: a slow Mac is a moment behind the fingers.
    func assertSoon<Value: Equatable>(
        _ value: @autoclosure () -> Value, _ expected: Value, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line,
    ) {
        wait { value() == expected }
        XCTAssertEqual(value(), expected, "\(message) \(diary.summary)", file: file, line: line)
    }

    /// Waits for the document to read `expected`.
    func assertText(
        _ expected: String, _ message: String = "", file: StaticString = #filePath, line: UInt = #line,
    ) {
        assertSoon(proxy.fullDocument, expected, message, file: file, line: line)
    }

    /// Turns to the page of marks and back to the letters, again and again, and each time types a key a twentieth of a
    /// second after it is there, sooner than any thumb.
    func assertFirstKeyOfAPageIsTyped(
        _ message: String = "", file: StaticString = #filePath, line: UInt = #line,
    ) throws {
        for mark in ["~", "?", "#", "[", "@"] {
            for (page, key) in [(Keyboard.KeyboardType.numeric, mark), (.alphabetic, "p")] {
                try fingers.tap(place(of: .keyboardType(page)))
                let place = try place(of: .character(key))
                diary.note("\(key) is there")
                fingers.wait(0.05)
                try fingers.tap(place)
            }
        }
        assertText("~p?p#p[p@p", message, file: file, line: line)
    }

    /// Whether the callout of a long press is open.
    var isCalloutOpen: Bool {
        !controller.state.calloutContext.secondaryActions.isEmpty
    }

    /// Comes down on `point` and stays there until the callout of its key is open.
    func longPress(
        _ point: CGPoint, _ message: String = "", file: StaticString = #filePath, line: UInt = #line,
    ) throws {
        try fingers.down(at: point)
        assertSoon(isCalloutOpen, true, message, file: file, line: line)
    }

    /// Comes down on the space bar at `point` and stays there until the caret follows the finger.
    func takeHoldOfTheCaret(at point: CGPoint) throws {
        try fingers.down(at: point)
        assertSoon(controller.state.keyboardContext.isSpacebarDragGestureActive, true)
    }

    /// Lifts the finger that holds a callout open.
    func liftFromCallout(_ message: String = "", file: StaticString = #filePath, line: UInt = #line) throws {
        try fingers.up()
        assertSoon(isCalloutOpen, false, message, file: file, line: line)
    }

    /// Takes the finger that holds a callout open at `height` over all of its cells. The one above it is the one that is
    /// picked, and the one that is highlighted.
    func assertCellsFollowTheFinger(at height: CGFloat, _ message: String) throws {
        let callout = controller.state.calloutContext
        let isLeading = callout.secondaryActionsAlignment == .leading
        let actions = isLeading ? callout.secondaryActions : callout.secondaryActions.reversed()
        let inset = KeyboardLayoutConfiguration.standard(for: controller.state.keyboardContext).buttonInsets.leading
        let cell = min(callout.buttonFrame.width - 2 * inset, 50)
        let key = try XCTUnwrap(surface.anchorView).convert(callout.buttonFrame, to: window)
        let opened = try picture()
        for (index, action) in actions.enumerated().dropFirst() {
            let way = inset + (CGFloat(index) + 0.5) * cell
            let x = isLeading ? key.minX + way : key.maxX - way
            let message = "\(message): \(action) at \(x), key \(key)"
            XCTAssertTrue((cell / 2 ... window.bounds.width - cell / 2).contains(x), "\(message): the cell is on the screen")
            try fingers.slide(to: CGPoint(x: x, y: height), in: 0.1)
            assertSoon(callout.selectedSecondaryAction, action, message)
            // The highlight has gone from the first cell to this one.
            let changes = try XCTUnwrap(picture().changes(since: opened), message)
            let end = (isLeading ? changes.maxX : changes.minX) / Self.pictureScale
            XCTAssertEqual(end, isLeading ? x + cell / 2 : x - cell / 2, accuracy: 2, message)
        }
    }

    /// Gives the keyboard up to five seconds until `isReached`.
    func wait(until isReached: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        } while !isReached() && Date() < deadline
    }

    // MARK: - Pictures

    static let pictureScale: CGFloat = 2

    /// The keyboard as it is on screen. `name` is that of the file, should the picture be kept.
    func picture(_ name: String? = nil) throws -> RenderedPixels {
        let format = UIGraphicsImageRendererFormat()
        format.scale = Self.pictureScale
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let pixels = try RenderedPixels(XCTUnwrap(image.cgImage))
        if let name {
            try pixels.keep(as: name)
        }
        return pixels
    }

    /// A key that a finger has slid to from `start` is to look as one that a finger came down on, pop-up and all, and as
    /// before once the finger has left it. The finger on `start` stays down throughout.
    func assertKeyLooksPressed(_ action: KeyboardAction, underASlideFrom start: KeyboardAction) throws {
        let start = try place(of: start)
        try fingers.down(1, at: start)
        let key = try place(of: action)
        /// The key and what is over it, without the ends of its row: `start` is there.
        func look(_ name: String) throws -> [UInt8] {
            fingers.wait(0.25)
            let picture = try picture("\(name)-\(Int(key.x))-\(Int(key.y))")
            let area = CGRect(x: key.x - 50, y: key.y - 110, width: 100, height: 130).intersection(window.bounds)
            var colors: [UInt8] = []
            for y in stride(from: area.minY, to: area.maxY, by: 1) {
                for x in stride(from: area.minX, to: area.maxX, by: 1) {
                    let (red, green, blue) = picture.rgb(x: Int(x * Self.pictureScale), y: Int(y * Self.pictureScale))
                    colors += [red, green, blue]
                }
            }
            return colors
        }
        let untouched = try look("untouched")
        try fingers.slide(1, to: key, in: 0.2)
        let underSlide = try look("slid-to")
        try fingers.slide(1, to: start, in: 0.2)
        let left = try look("left")
        try fingers.down(2, at: key)
        let pressed = try look("pressed")
        try fingers.up(2)
        try fingers.up(1)
        XCTAssertTrue(underSlide != untouched, "\(action) does not change")
        XCTAssertTrue(underSlide == pressed, "\(action) is not as under a finger that came down on it")
        XCTAssertTrue(left == untouched, "\(action) stays pressed")
    }

    /// Whether `point` of the window is on a key. A cap is white and the letter on it gray; what is behind them is pink.
    func isOnKey(_ point: CGPoint, in picture: RenderedPixels) -> Bool {
        let (x, y) = (Int(point.x * Self.pictureScale), Int(point.y * Self.pictureScale))
        guard (0 ..< picture.width).contains(x), (0 ..< picture.height).contains(y) else { return false }
        let (red, green, blue) = picture.rgb(x: x, y: y)
        return max(red, green, blue) - min(red, green, blue) <= 4
    }
}
