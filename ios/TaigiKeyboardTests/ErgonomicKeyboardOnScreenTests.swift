import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Ergonomic layouts (iOS only, not for upstream) on the real keyboard in a window: that the keys are drawn where the
/// touches are read for them, and two fingers, a swipe and a tap on bent keys.
///
/// Set `TEST_RUNNER_PICTURES_DIR` on the `xcodebuild` command line to keep the pictures the tests take, as PNG files.
@MainActor
final class ErgonomicKeyboardOnScreenTests: XCTestCase {
    private final class Finger: UITouch {
        /// In the window.
        var point: CGPoint
        var time: TimeInterval = 0
        private let home: UIWindow

        init(at point: CGPoint, in window: UIWindow) {
            self.point = point
            home = window
            super.init()
        }

        override var timestamp: TimeInterval {
            time
        }

        override func location(in view: UIView?) -> CGPoint {
            view?.convert(point, from: home) ?? point
        }
    }

    /// Its keys are white, on pink.
    private static let theme = BuiltInThemes.families[0].themes[1].id

    private static let choices: [ErgonomicShapeChoice] = [.smile, .fanSplit, .leftArc, .rightArc]

    private var window: UIWindow!
    private var controller: KeyboardViewController!
    private var proxy: StatefulTextDocumentProxy!
    private var restoreSettings: () -> Void = {}

    override func setUp() async throws {
        let settings = SharedSettings.shared
        let inputMode = settings.inputMode
        let isSwipeTypingEnabled = settings.isSwipeTypingEnabled
        let isSpaceFlickEnabled = settings.isSpaceFlickEnabled
        let ergonomicLayoutMode = settings.ergonomicLayoutMode
        let ergonomicSmileCurvature = settings.ergonomicSmileCurvature
        let oneHandedMode = settings.oneHandedMode
        let selectedThemeId = settings.selectedThemeId
        restoreSettings = {
            settings.inputMode = inputMode
            settings.isSwipeTypingEnabled = isSwipeTypingEnabled
            settings.isSpaceFlickEnabled = isSpaceFlickEnabled
            settings.ergonomicLayoutMode = ergonomicLayoutMode
            settings.ergonomicSmileCurvature = ergonomicSmileCurvature
            settings.oneHandedMode = oneHandedMode
            settings.selectedThemeId = selectedThemeId
        }
        settings.inputMode = .english
        settings.isSwipeTypingEnabled = true
        settings.isSpaceFlickEnabled = true
        settings.selectErgonomicShape(.normal)
        settings.ergonomicSmileCurvature = 1
        settings.selectedThemeId = Self.theme
        // A window without a scene never lays the keys out.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        controller = KeyboardViewController()
        window.rootViewController = controller
        window.isHidden = false
        // `syncSettings()` once the keyboard has appeared.
        wait { controller.keyTouches != nil && controller.keyTouchSurface.keys.count == 26 }
        proxy = StatefulTextDocumentProxy()
        controller.state.controllerContext.originalTextDocumentProxy = proxy
        controller.state.controllerContext.textInputProxy = proxy
        let keyboardSettings = controller.state.keyboardContext.settings
        let isAutocapitalizationEnabled = keyboardSettings.isAutocapitalizationEnabled
        keyboardSettings.isAutocapitalizationEnabled = false
        let restoreSharedSettings = restoreSettings
        restoreSettings = {
            restoreSharedSettings()
            keyboardSettings.isAutocapitalizationEnabled = isAutocapitalizationEnabled
        }
        controller.state.keyboardContext.keyboardCase = .lowercased
    }

    override func tearDown() async throws {
        window.isHidden = true
        window.rootViewController = nil
        controller = nil
        window = nil
        proxy = nil
        restoreSettings()
    }

    // MARK: - The keyboard

    /// Gives the keyboard up to five seconds until `isReached`.
    private func wait(until isReached: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        } while !isReached() && Date() < deadline
    }

    private var surface: KeyTouchSurface {
        controller.keyTouchSurface
    }

    /// Picks `choice` and waits until its keys stand.
    private func choose(_ choice: ErgonomicShapeChoice) {
        controller.selectErgonomicShape(choice)
        controller.syncSettings()
        wait {
            controller.ergonomicShapeSession.phase == .still
                && controller.ergonomicShapeSession.drawing.form == (controller.resolveErgonomicForm() ?? .straight)
                && surface.keys.count == 26
                && (surface.bend == nil) == (choice == .normal)
        }
    }

    /// The letter keys where they are drawn, on the whole surface.
    private var drawnLetters: [(letter: String, key: BentKeys.Key)] {
        (surface.bend?.rows.joined().filter(\.isLetter) ?? []).compactMap { key in
            surface.keys.first { $0.frame == key.straight }.map { ($0.letter, key) }
        }
    }

    /// The point of the window that is `share` of the key's sides off its middle.
    private func place(_ share: CGPoint, of key: BentKeys.Key) -> CGPoint {
        let (x, y) = (share.x * key.size.width, share.y * key.size.height)
        let point = CGPoint(
            x: key.center.x + x * cos(key.angle) - y * sin(key.angle),
            y: key.center.y + x * sin(key.angle) + y * cos(key.angle),
        )
        return surface.anchorView?.convert(point, to: window) ?? .zero
    }

    private func middle(of letter: String) throws -> CGPoint {
        try place(.zero, of: XCTUnwrap(drawnLetters.first { $0.letter == letter }, letter).key)
    }

    private static let pictureScale: CGFloat = 2

    /// The keyboard as it is on screen. `name` is that of the file.
    private func picture(_ name: String) throws -> RenderedPixels {
        let format = UIGraphicsImageRendererFormat()
        format.scale = Self.pictureScale
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        if let directory = ProcessInfo.processInfo.environment["PICTURES_DIR"] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            try XCTUnwrap(image.pngData()).write(to: url)
        }
        return try RenderedPixels(XCTUnwrap(image.cgImage))
    }

    private func isWhite(_ point: CGPoint, in picture: RenderedPixels) -> Bool {
        let (x, y) = (Int(point.x * Self.pictureScale), Int(point.y * Self.pictureScale))
        guard (0 ..< picture.width).contains(x), (0 ..< picture.height).contains(y) else { return false }
        let (red, green, blue) = picture.rgb(x: x, y: y)
        return min(red, green, blue) >= 253
    }

    // MARK: - Where the keys are

    func testShapes_keysAreDrawnWhereTheTouchesAreReadForThem() throws {
        let anchor = try XCTUnwrap(surface.anchorView)
        let height = anchor.bounds.height
        for choice in Self.choices {
            choose(choice)
            let picture = try picture("\(choice)")
            XCTAssertEqual(anchor.bounds.height, height, accuracy: 0.5, "\(choice): the keyboard keeps its height")
            XCTAssertEqual(Set(drawnLetters.map(\.letter)).count, 26, "\(choice)")
            for (letter, key) in drawnLetters {
                // Off the letter in the middle, and well within the cap.
                for share in [(-0.3, -0.3), (0.3, -0.3), (-0.3, 0.3), (0.3, 0.3)] {
                    let point = place(CGPoint(x: share.0, y: share.1), of: key)
                    XCTAssertTrue(isWhite(point, in: picture), "\(choice): \(letter) is not drawn at \(point)")
                    let touched = surface.touchedPlace(at: anchor.convert(point, from: window))
                    XCTAssertEqual(touched?.key.letter, letter, "\(choice): \(letter) at \(point)")
                }
            }
        }
    }

    func testShapes_spaceBarIsKnownToTheFlick() throws {
        for choice in Self.choices {
            choose(choice)
            let anchor = try XCTUnwrap(controller.spaceFlickSurface.anchorView)
            wait { !controller.spaceFlickSurface.spaceBarFrames.isEmpty }
            let frames = controller.spaceFlickSurface.spaceBarFrames
            // The fan has one for each hand.
            XCTAssertEqual(frames.count, choice == .fanSplit ? 16 : 8, "\(choice)")
            for frame in frames {
                XCTAssertTrue(anchor.bounds.insetBy(dx: -1, dy: -1).contains(frame), "\(choice): \(frame)")
            }
        }
    }

    func testNormalKeyboard_hasNoBentKeys() {
        choose(.smile)
        choose(.normal)
        XCTAssertNil(surface.bend)
        XCTAssertEqual(surface.keys.count, 26)
        XCTAssertEqual(controller.ergonomicShapeSession.drawing.form, .straight)
    }

    func testDigits_bendToo() throws {
        choose(.fanSplit)
        controller.state.keyboardContext.keyboardType = .numeric
        wait { surface.keys.isEmpty }
        XCTAssertTrue(surface.keys.isEmpty)
        _ = try picture("digits")
        XCTAssertNotNil(controller.ergonomicShapeSession.drawing.form)
    }

    // MARK: - Fingers on the keys

    /// The actions of D's and J's keys.
    private let pair = (d: KeyboardAction.character("d"), j: KeyboardAction.character("j"))

    private func press(_ action: KeyboardAction) {
        controller.actionHandler?.handle(.press, on: action)
    }

    private func lift(_ action: KeyboardAction) {
        controller.actionHandler?.handle(.release, on: action)
        controller.actionHandler?.handle(.end, on: action)
    }

    private func recognizer<Recognizer: UIGestureRecognizer>(_: Recognizer.Type) throws -> Recognizer {
        try XCTUnwrap(controller.view.gestureRecognizers?.compactMap { $0 as? Recognizer }.first)
    }

    func testTwoFingers_bowTheNormalKeyboard() throws {
        let watcher = try recognizer(ErgonomicShapeRecognizer.self)
        let session = controller.ergonomicShapeSession
        wait { session.canTakeHold }
        let keys = surface.keys
        let fingers = try ["d", "j"].map { letter in
            let key = try XCTUnwrap(keys.first { $0.letter == letter })
            let middle = CGPoint(x: key.frame.midX, y: key.frame.midY)
            return try Finger(at: XCTUnwrap(surface.anchorView).convert(middle, to: window), in: window)
        }
        for (finger, action) in zip(fingers, [pair.d, pair.j]) {
            watcher.touchesBegan([finger], with: UIEvent())
            press(action)
        }
        wait { session.phase == .held }
        XCTAssertEqual(session.phase, .held)
        XCTAssertEqual(session.drawing.badge, "Normal")

        for finger in fingers {
            finger.point.y -= 80
        }
        watcher.touchesMoved(Set(fingers), with: UIEvent())
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(session.drawing.badge, "Smile")
        XCTAssertTrue(surface.isPanelOpen, "nobody swipes meanwhile")
        _ = try picture("held")

        for (finger, action) in zip(fingers, [pair.d, pair.j]) {
            watcher.touchesEnded([finger], with: UIEvent())
            lift(action)
        }
        XCTAssertEqual(SharedSettings.shared.ergonomicLayoutMode, .smile)
        XCTAssertGreaterThan(SharedSettings.shared.ergonomicSmileCurvature, 0)
        wait { session.phase == .still && surface.bend != nil }
        XCTAssertEqual(session.phase, .still)
        XCTAssertEqual(session.drawing.form, controller.resolveErgonomicForm())
        XCTAssertEqual(surface.bend?.rows.isEmpty, false)
        XCTAssertFalse(surface.isPanelOpen)
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testSwipeAcrossBentKeys_writesTheWord() throws {
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .english)))
        for choice in Self.choices {
            choose(choice)
            proxy.reset()
            // The path goes by the middles of the keys alone.
            let keys = drawnLetters.map { letter, key in
                let middle = place(.zero, of: key)
                let origin = CGPoint(x: middle.x - key.size.width / 2, y: middle.y - key.size.height / 2)
                return SwipePath.Key(letter: letter, frame: CGRect(origin: origin, size: key.size))
            }
            let samples = DrawnSwipe.samples("world", on: keys)
            let watcher = try recognizer(KeyTouchRecognizer.self)
            let finger = Finger(at: samples[0].point, in: window)
            finger.time = 1000
            watcher.touchesBegan([finger], with: UIEvent())
            press(.character("w"))
            for sample in samples.dropFirst() {
                finger.point = sample.point
                finger.time = 1000 + sample.time
                watcher.touchesMoved([finger], with: UIEvent())
            }
            watcher.touchesEnded([finger], with: UIEvent())
            lift(.character("w"))
            XCTAssertEqual(proxy.fullDocument.trimmingCharacters(in: .whitespaces), "world", "\(choice)")
        }
    }

    /// The pop-up of a pressed key: KeyboardKit has it above its rows, and so above the one cell the bent keys are in.
    func testPressedKey_opensItsPopUpAboveIt() throws {
        for choice in Self.choices {
            choose(choice)
            let key = try XCTUnwrap(drawnLetters.first { $0.letter == "g" }).key
            let before = try picture("\(choice)")
            let middle = try middle(of: "g")
            let around = CGRect(
                x: middle.x - key.size.width / 2, y: middle.y - key.size.height / 2,
                width: key.size.width, height: key.size.height,
            )
            controller.state.calloutContext.updateInputAction(
                .character("g"), in: GestureButtonGeometry(size: key.size, frame: around),
            )
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let after = try picture("\(choice)-pressed")
            controller.state.calloutContext.resetInputAction()
            let changed = (0 ..< after.height).reduce(0) { count, y in
                count + (0 ..< after.width).count { x in after.rgb(x: x, y: y) != before.rgb(x: x, y: y) }
            }
            XCTAssertGreaterThan(changed, 1000, "\(choice): nothing popped up")
        }
    }
}
