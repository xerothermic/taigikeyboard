// UI tests for the TaigiKeyboard extension on a simulator, driven through the
// UISimHost app. Third-party keyboard keys are not in the accessibility tree, so
// the tests read the keyboard height from the host's "kbHeight" status line and
// tap keys by coordinates. Lines starting with "UISIM|" are grepped by
// ci/ui-sim/run-device.sh into the job summary.
//
// Environment (TEST_RUNNER_ prefix stripped by xcodebuild):
//   UISIM_DEVICE  label used in screenshot names (default "sim").

import XCTest

final class KeyboardUITests: XCTestCase {
    static let extensionBundleId = "com.pcintaiwan.TaigiKeyboard.TaigiKeyboardExtension"
    static let keyboardDisplayName = "TaigiKeyboard"
    /// The rotation bug left the keyboard about 10 pt tall; anything real is far above this.
    static let minKeyboardHeight: CGFloat = 120
    /// CandidateTheme.standard.height (baseHeight 50 + bottomPadding 6).
    static let toolbarHeight: CGFloat = 56

    let app = XCUIApplication()

    var device: String { ProcessInfo.processInfo.environment["UISIM_DEVICE"] ?? "sim" }

    override func setUpWithError() throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: - a) keyboard shown

    func test1_KeyboardShown() throws {
        let ours = ensureOurKeyboard()
        screenshot("portrait-keyboard")
        let m = readStatus()
        log("keyboard", "ours=\(ours) height=\(fmt(m.note)) safe=\(fmt(m.safe)) width=\(fmt(m.width))")
        XCTAssertTrue(ours, "TaigiKeyboard did not come up (see the screenshot and the UISIM|switch lines).")
        XCTAssertGreaterThan(m.note, Self.minKeyboardHeight, "Keyboard height \(m.note) pt in portrait.")
    }

    // MARK: - b) typing by coordinates (records, never fails on the typed value)

    func test2_Typing() throws {
        guard ensureOurKeyboard() else {
            log("typing", "skipped: TaigiKeyboard not up")
            throw XCTSkip("TaigiKeyboard is not the active keyboard.")
        }
        let field = app.textFields["field"]
        let m = readStatus()
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        // Face ID iPhones draw a system globe/dictation strip under a third-party keyboard,
        // inside the keyboard frame. Rough guess; tune from the screenshots.
        let bottomStrip: CGFloat = isPad ? 0 : (hasHomeIndicator() ? 45 : 0)
        let keysHeight = m.note - Self.toolbarHeight - bottomStrip
        let rowHeight = keysHeight / 5
        let top = m.top > 0 ? m.top : (m.screenH - m.note)
        let width = m.width > 0 ? m.width : app.windows.firstMatch.frame.width
        log("typing", "geometry top=\(fmt(top)) width=\(fmt(width)) note=\(fmt(m.note)) strip=\(fmt(bottomStrip)) row=\(fmt(rowHeight)) pad=\(isPad)")

        // Default layout PhahTaigi (TaigiLayouts.Alphabetic.phahTaigi_iPhone), 5 rows:
        // row 0 digits, row 1 "! ? e r t y u i o p", row 2 "a s d f g h j k l -".
        let keys: [(Character, Int, Int)] = [("t", 1, 4), ("a", 2, 0), ("i", 1, 7)]
        let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
        for (char, row, column) in keys {
            let x = width * (CGFloat(column) + 0.5) / 10
            let y = top + Self.toolbarHeight + rowHeight * (CGFloat(row) + 0.5)
            log("typing", "tap \(char) at x=\(fmt(x)) y=\(fmt(y))")
            origin.withOffset(CGVector(dx: x, dy: y)).tap()
            Thread.sleep(forTimeInterval: 0.4)
        }
        Thread.sleep(forTimeInterval: 1.0)
        screenshot("portrait-typed-tai")
        let value = (field.value as? String) ?? "<nil>"
        log("typing", "typed=\"\(value)\" expected=\"tai\" match=\(value.contains("tai"))")
        let attachment = XCTAttachment(string: "typed value: \(value)\nexpected: tai\n")
        attachment.name = "\(device)-portrait-typed-value"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - c) rotation regression (fails when the keyboard collapses)

    func test3_RotationKeepsKeyboardHeight() throws {
        guard ensureOurKeyboard() else {
            log("rotation", "skipped: TaigiKeyboard not up")
            throw XCTSkip("TaigiKeyboard is not the active keyboard.")
        }
        let steps: [(UIDeviceOrientation, String)] = [
            (.portrait, "portrait"),
            (.landscapeLeft, "landscapeLeft"),
            (.portrait, "portrait"),
            (.landscapeRight, "landscapeRight"),
            (.portrait, "portrait"),
        ]
        for (index, step) in steps.enumerated() {
            XCUIDevice.shared.orientation = step.0
            Thread.sleep(forTimeInterval: 1.5)
            let first = readStatus().note
            var height = first
            // A stuck keyboard stays stuck; give a slow re-layout up to 3 s more before judging.
            let deadline = Date().addingTimeInterval(3)
            while height <= Self.minKeyboardHeight, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.5)
                height = readStatus().note
            }
            let m = readStatus()
            screenshot("\(step.1)-step\(index + 1)")
            log("rotation", "step\(index + 1) \(step.1) height=\(fmt(height)) first=\(fmt(first)) safe=\(fmt(m.safe)) width=\(fmt(m.width)) ok=\(height > Self.minKeyboardHeight)")
            XCTAssertGreaterThan(
                height, Self.minKeyboardHeight,
                "Keyboard height \(height) pt after rotating to \(step.1) (step \(index + 1))."
            )
        }
    }

    // MARK: - Helpers

    struct Status {
        var note: CGFloat = 0
        var safe: CGFloat = 0
        var top: CGFloat = 0
        var width: CGFloat = 0
        var screenH: CGFloat = 0
    }

    func readStatus() -> Status {
        let label = app.staticTexts["kbHeight"]
        guard label.waitForExistence(timeout: 2) else { return Status() }
        var values: [String: CGFloat] = [:]
        for part in label.label.split(separator: " ") {
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2, let number = Double(pair[1]) {
                values[String(pair[0])] = CGFloat(number)
            }
        }
        return Status(
            note: values["note"] ?? 0, safe: values["safe"] ?? 0, top: values["top"] ?? 0,
            width: values["width"] ?? 0, screenH: values["screenH"] ?? 0
        )
    }

    func hasHomeIndicator() -> Bool {
        // Home-button devices (iPhone SE) have no bottom safe area while the keyboard is hidden;
        // approximate with the screen aspect ratio instead (SE: 667/375 = 1.78, Face ID phones >= 2.1).
        let frame = app.windows.firstMatch.frame
        let long = max(frame.width, frame.height), short = min(frame.width, frame.height)
        return short > 0 && long / short > 2.0
    }

    /// Our keyboard is up when a keyboard is showing but XCUI sees no system keyboard keys.
    func ourKeyboardIsUp() -> Bool {
        let m = readStatus()
        let systemKeys = app.keyboards.firstMatch.exists && app.keyboards.keys.count > 0
        return m.note > 0 && !systemKeys
    }

    func focusField() {
        let field = app.textFields["field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Host TextField missing.")
        field.tap()
        let deadline = Date().addingTimeInterval(6)
        while readStatus().note <= 0, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    func tapNextKeyboard() -> Bool {
        let candidates = [
            app.keyboards.buttons["Next keyboard"],
            app.buttons["Next keyboard"],
            app.keyboards.buttons["Next Keyboard"],
            app.buttons["Next Keyboard"],
        ]
        for button in candidates where button.exists {
            button.tap()
            Thread.sleep(forTimeInterval: 1.0)
            return true
        }
        return false
    }

    /// Focus the field and cycle keyboards with the globe key until ours is up. If that fails,
    /// add the keyboard through the Settings app (fallback, unverified) and try again.
    func ensureOurKeyboard() -> Bool {
        focusField()
        if cycleToOurKeyboard(tag: "first") { return true }
        addKeyboardThroughSettings()
        app.activate()
        focusField()
        return cycleToOurKeyboard(tag: "after-settings")
    }

    func cycleToOurKeyboard(tag: String) -> Bool {
        for attempt in 0..<5 {
            if ourKeyboardIsUp() {
                log("switch", "\(tag): TaigiKeyboard up after \(attempt) globe taps")
                return true
            }
            if !tapNextKeyboard() {
                log("switch", "\(tag): no Next keyboard button (attempt \(attempt), keyboards=\(app.keyboards.count), height=\(fmt(readStatus().note)))")
                return false
            }
        }
        let up = ourKeyboardIsUp()
        log("switch", "\(tag): after 5 globe taps ours=\(up)")
        return up
    }

    func addKeyboardThroughSettings() {
        log("settings", "trying the Settings fallback")
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        func tapCell(_ text: String, prefix: Bool = false) -> Bool {
            let predicate = prefix
                ? NSPredicate(format: "label BEGINSWITH %@", text)
                : NSPredicate(format: "label == %@", text)
            let element = settings.staticTexts.matching(predicate).firstMatch
            var tries = 0
            while !element.exists, tries < 4 {
                settings.swipeUp()
                tries += 1
            }
            guard element.waitForExistence(timeout: 5) else {
                log("settings", "not found: \(text)")
                return false
            }
            element.tap()
            Thread.sleep(forTimeInterval: 1.0)
            return true
        }
        guard tapCell("General"), tapCell("Keyboard"), tapCell("Keyboards"), tapCell("Add New Keyboard", prefix: true) else {
            screenshot("settings-fallback-failed")
            settings.terminate()
            return
        }
        let ok = tapCell(Self.keyboardDisplayName)
        screenshot("settings-fallback-\(ok ? "added" : "failed")")
        log("settings", "added=\(ok)")
        settings.terminate()
    }

    func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "\(device)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func log(_ topic: String, _ message: String) {
        print("UISIM|\(device)|\(topic)|\(message)")
    }

    func fmt(_ value: CGFloat) -> String { String(format: "%.1f", value) }
}
