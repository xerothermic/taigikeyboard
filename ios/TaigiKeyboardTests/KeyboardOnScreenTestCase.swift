import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// The real keyboard in a window of the app, over a document in memory. English, swipe typing on, the normal keyboard, a
/// theme whose keys are white on pink; no capital at the start of a sentence, no autocorrection.
///
/// Set `TEST_RUNNER_PICTURES_DIR` on the `xcodebuild` command line to keep the pictures the tests take, as PNG files.
@MainActor
class KeyboardOnScreenTestCase: XCTestCase {
    private static let theme = BuiltInThemes.families[0].themes[1].id

    private(set) var window: UIWindow!
    private(set) var controller: KeyboardViewController!
    private(set) var proxy: StatefulTextDocumentProxy!
    private(set) var fingers: RealFingers!
    /// The letter keys of the normal keyboard, in the window.
    private(set) var normalKeys: [String: CGRect] = [:]
    private var restoreSettings: () -> Void = {}

    override func setUp() async throws {
        let settings = SharedSettings.shared
        let inputMode = settings.inputMode
        let isSwipeTypingEnabled = settings.isSwipeTypingEnabled
        let isSpaceFlickEnabled = settings.isSpaceFlickEnabled
        let isEnglishAutocorrectEnabled = settings.isEnglishAutocorrectEnabled
        let oneHandedMode = settings.oneHandedMode
        let selectedThemeId = settings.selectedThemeId
        restoreSettings = {
            settings.inputMode = inputMode
            settings.isSwipeTypingEnabled = isSwipeTypingEnabled
            settings.isSpaceFlickEnabled = isSpaceFlickEnabled
            settings.isEnglishAutocorrectEnabled = isEnglishAutocorrectEnabled
            settings.oneHandedMode = oneHandedMode
            settings.selectedThemeId = selectedThemeId
        }
        settings.inputMode = .english
        settings.isSwipeTypingEnabled = true
        settings.isSpaceFlickEnabled = true
        settings.isEnglishAutocorrectEnabled = false
        settings.oneHandedMode = .off
        settings.selectedThemeId = Self.theme
        // A window without a scene never lays the keys out.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        controller = KeyboardViewController()
        window.rootViewController = controller
        window.isHidden = false
        // Asleep and not in the run loop: an `async` function runs in the main queue, and what else waits in the queue
        // (UIKit has `viewDidAppear` there, which syncs the settings) has its turn only when it sleeps.
        for _ in 0 ..< 100 where controller.keyTouches == nil || surface.keys.count != 26 {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNotNil(controller.keyTouches)
        XCTAssertEqual(surface.keys.count, 26)
        normalKeys = Dictionary(uniqueKeysWithValues: surface.keys.map { ($0.letter, $0.frame) })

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
        fingers = try RealFingers(in: window)
    }

    override func tearDown() async throws {
        window.isHidden = true
        window.rootViewController = nil
        controller = nil
        window = nil
        proxy = nil
        fingers = nil
        restoreSettings()
    }

    var surface: KeyTouchSurface {
        controller.keyTouchSurface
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
        if let name, let directory = ProcessInfo.processInfo.environment["PICTURES_DIR"] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            try XCTUnwrap(image.pngData()).write(to: url)
        }
        return try RenderedPixels(XCTUnwrap(image.cgImage))
    }

    /// Whether `point` of the window is on the cap of a key.
    func isWhite(_ point: CGPoint, in picture: RenderedPixels) -> Bool {
        let (x, y) = (Int(point.x * Self.pictureScale), Int(point.y * Self.pictureScale))
        guard (0 ..< picture.width).contains(x), (0 ..< picture.height).contains(y) else { return false }
        let (red, green, blue) = picture.rgb(x: x, y: y)
        return min(red, green, blue) >= 253
    }
}
