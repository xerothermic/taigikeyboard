import CoreGraphics
@testable import TaigiKeyboard
import XCTest

/// Pins the space-bar flick: which touches are a flick (`SpaceFlick.direction`), when a touch is
/// armed and what it ends as (`SpaceFlickTracker`), which mode a flick switches to
/// (`SpaceFlick.toggledMode`) and how `SharedSettings` remembers the Taigi mode used last.
///
/// Touches start at x 100, y 20 on a space bar 44 pt high.
final class SpaceFlickTests: XCTestCase {
    private static let start = CGPoint(x: 100, y: 20)

    private static func point(dx: CGFloat, dy: CGFloat = 0) -> CGPoint {
        CGPoint(x: start.x + dx, y: start.y + dy)
    }

    /// A tracker whose touch went down on the space bar at time 0.
    private func trackerStartedOnSpaceBar() -> SpaceFlickTracker {
        var tracker = SpaceFlickTracker()
        tracker.begin(isOnSpaceBar: true, isAllowed: true, at: Self.start, time: 0)
        return tracker
    }

    // MARK: - Classifier

    func testSpaceFlick_quickMoveRight_isAFlickRight() {
        XCTAssertEqual(SpaceFlick.direction(from: Self.start, to: Self.point(dx: 60), duration: 0.12), .right)
    }

    func testSpaceFlick_quickMoveLeft_isAFlickLeft() {
        XCTAssertEqual(SpaceFlick.direction(from: Self.start, to: Self.point(dx: -60), duration: 0.12), .left)
    }

    func testSpaceFlick_tap_isNoFlick() {
        XCTAssertNil(SpaceFlick.direction(from: Self.start, to: Self.start, duration: 0.08))
        XCTAssertNil(SpaceFlick.direction(from: Self.start, to: Self.point(dx: 6, dy: 2), duration: 0.08))
    }

    func testSpaceFlick_shortSlide_isNoFlick() {
        let justShort = SpaceFlick.minimumTravel - 1
        XCTAssertNil(SpaceFlick.direction(from: Self.start, to: Self.point(dx: justShort), duration: 0.1))
        XCTAssertNil(SpaceFlick.direction(from: Self.start, to: Self.point(dx: -justShort), duration: 0.1))
    }

    func testSpaceFlick_exactlyTheMinimumTravel_isAFlick() {
        let travel = SpaceFlick.minimumTravel
        XCTAssertEqual(SpaceFlick.direction(from: Self.start, to: Self.point(dx: travel), duration: 0.1), .right)
    }

    func testSpaceFlick_slowDrag_isNoFlick() {
        // The long press's cursor drag: far, but the finger stayed down too long.
        XCTAssertNil(SpaceFlick.direction(from: Self.start, to: Self.point(dx: 120), duration: 0.8))
        let justLate = SpaceFlick.maximumDuration + 0.01
        XCTAssertNil(SpaceFlick.direction(from: Self.start, to: Self.point(dx: 120), duration: justLate))
    }

    func testSpaceFlick_liftAtTheTimeLimit_isAFlick() {
        let limit = SpaceFlick.maximumDuration
        XCTAssertEqual(SpaceFlick.direction(from: Self.start, to: Self.point(dx: -80), duration: limit), .left)
    }

    func testSpaceFlick_mostlyVerticalMove_isNoFlick() {
        XCTAssertNil(SpaceFlick.direction(from: Self.start, to: Self.point(dx: 45, dy: -60), duration: 0.1))
        XCTAssertNil(SpaceFlick.direction(from: Self.start, to: Self.point(dx: 45, dy: 30), duration: 0.1))
    }

    func testSpaceFlick_slightlySlantedMove_isAFlick() {
        XCTAssertEqual(SpaceFlick.direction(from: Self.start, to: Self.point(dx: 60, dy: -20), duration: 0.1), .right)
    }

    func testSpaceFlick_negativeDuration_isNoFlick() {
        XCTAssertNil(SpaceFlick.direction(from: Self.start, to: Self.point(dx: 60), duration: -0.1))
    }

    // MARK: - Path

    func testSpaceFlick_path_usesItsTwoEnds() {
        let path = [Self.start, Self.point(dx: 20, dy: 3), Self.point(dx: 45, dy: 4), Self.point(dx: 70, dy: 2)]
        XCTAssertEqual(SpaceFlick.direction(ofPath: path, duration: 0.15), .right)
        XCTAssertEqual(SpaceFlick.direction(ofPath: path.reversed(), duration: 0.15), .left)
    }

    func testSpaceFlick_pathThatComesBack_isNoFlick() {
        let path = [Self.start, Self.point(dx: 60), Self.point(dx: 5)]
        XCTAssertNil(SpaceFlick.direction(ofPath: path, duration: 0.2))
    }

    func testSpaceFlick_emptyOrSinglePointPath_isNoFlick() {
        XCTAssertNil(SpaceFlick.direction(ofPath: [], duration: 0.1))
        XCTAssertNil(SpaceFlick.direction(ofPath: [Self.start], duration: 0.1))
    }

    // MARK: - Tracker

    func testSpaceFlickTracker_touchOffTheSpaceBar_isNotTracked() {
        var tracker = SpaceFlickTracker()
        XCTAssertFalse(tracker.begin(isOnSpaceBar: false, isAllowed: true, at: Self.start, time: 0))
        XCTAssertEqual(tracker.phase, .idle)
        XCTAssertFalse(tracker.move(to: Self.point(dx: 80), time: 0.1))
        XCTAssertNil(tracker.end(at: Self.point(dx: 80), time: 0.12))
    }

    func testSpaceFlickTracker_touchWhileNotAllowed_isNotTracked() {
        var tracker = SpaceFlickTracker()
        XCTAssertFalse(tracker.begin(isOnSpaceBar: true, isAllowed: false, at: Self.start, time: 0))
        XCTAssertNil(tracker.end(at: Self.point(dx: 80), time: 0.12))
    }

    func testSpaceFlickTracker_tap_staysPendingAndEndsAsNoFlick() {
        var tracker = trackerStartedOnSpaceBar()
        XCTAssertEqual(tracker.phase, .pending)
        XCTAssertFalse(tracker.move(to: Self.point(dx: 4), time: 0.05))
        XCTAssertEqual(tracker.phase, .pending)
        XCTAssertNil(tracker.end(at: Self.point(dx: 4), time: 0.09))
        XCTAssertEqual(tracker.phase, .idle)
    }

    func testSpaceFlickTracker_flick_armsOnceAndEndsAsAFlick() {
        var tracker = trackerStartedOnSpaceBar()
        XCTAssertFalse(tracker.move(to: Self.point(dx: -20), time: 0.04))
        XCTAssertTrue(tracker.move(to: Self.point(dx: -45), time: 0.08), "armed on crossing the travel")
        XCTAssertEqual(tracker.phase, .armed)
        XCTAssertFalse(tracker.move(to: Self.point(dx: -70), time: 0.1), "armed only once")
        XCTAssertEqual(tracker.end(at: Self.point(dx: -70), time: 0.12), .left)
        XCTAssertEqual(tracker.phase, .idle)
    }

    func testSpaceFlickTracker_slowMove_neverArms() {
        var tracker = trackerStartedOnSpaceBar()
        XCTAssertFalse(tracker.move(to: Self.point(dx: 20), time: 0.3))
        XCTAssertFalse(tracker.move(to: Self.point(dx: 80), time: 0.7))
        XCTAssertEqual(tracker.phase, .pending)
        XCTAssertNil(tracker.end(at: Self.point(dx: 80), time: 0.9))
    }

    func testSpaceFlickTracker_armedButHeld_endsAsNoFlick() {
        // Moved like a flick, then stayed down into the long press: the cursor drag's, not a flick.
        var tracker = trackerStartedOnSpaceBar()
        XCTAssertTrue(tracker.move(to: Self.point(dx: 50), time: 0.1))
        XCTAssertNil(tracker.end(at: Self.point(dx: 90), time: 0.9))
    }

    func testSpaceFlickTracker_armedButCameBack_endsAsNoFlick() {
        var tracker = trackerStartedOnSpaceBar()
        XCTAssertTrue(tracker.move(to: Self.point(dx: 50), time: 0.1))
        XCTAssertNil(tracker.end(at: Self.point(dx: 3), time: 0.2))
    }

    func testSpaceFlickTracker_liftWithoutAMove_canStillBeAFlick() {
        // The touch-up sample is the first one past the travel.
        var tracker = trackerStartedOnSpaceBar()
        XCTAssertEqual(tracker.end(at: Self.point(dx: 55), time: 0.1), .right)
    }

    func testSpaceFlickTracker_cancel_endsAsNoFlick() {
        var tracker = trackerStartedOnSpaceBar()
        XCTAssertTrue(tracker.move(to: Self.point(dx: 50), time: 0.1))
        tracker.cancel()
        XCTAssertEqual(tracker.phase, .idle)
        XCTAssertNil(tracker.end(at: Self.point(dx: 60), time: 0.12))
    }

    // MARK: - Target mode

    func testSpaceFlick_toggledMode_fromATaigiMode_isEnglish() {
        XCTAssertEqual(SpaceFlick.toggledMode(from: .tl, lastTaigi: .poj), .english)
        XCTAssertEqual(SpaceFlick.toggledMode(from: .poj, lastTaigi: .tl), .english)
        XCTAssertEqual(SpaceFlick.toggledMode(from: .tps, lastTaigi: .tl), .english)
    }

    func testSpaceFlick_toggledMode_fromEnglish_isTheLastTaigiMode() {
        XCTAssertEqual(SpaceFlick.toggledMode(from: .english, lastTaigi: .tl), .tl)
        XCTAssertEqual(SpaceFlick.toggledMode(from: .english, lastTaigi: .poj), .poj)
        XCTAssertEqual(SpaceFlick.toggledMode(from: .english, lastTaigi: .tps), .tps)
        XCTAssertEqual(SpaceFlick.toggledMode(from: .english, lastTaigi: .english), .tl, "never stuck in English")
    }

    func testSpaceFlick_isAllowed_onlyWithNoPanelAndNoComposition() {
        XCTAssertTrue(SpaceFlick.isAllowed(isPanelOpen: false, isComposing: false))
        XCTAssertFalse(SpaceFlick.isAllowed(isPanelOpen: true, isComposing: false))
        XCTAssertFalse(SpaceFlick.isAllowed(isPanelOpen: false, isComposing: true))
    }

    // MARK: - Last Taigi mode (SharedSettings)

    private func withSettings(_ body: (SharedSettings) -> Void) {
        let suiteName = "SpaceFlickTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("no defaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        body(SharedSettings(userDefaults: defaults))
    }

    func testSharedSettings_lastTaigiInputMode_isTheModeEnglishWasEnteredFrom() {
        withSettings { settings in
            settings.setInputMode(.poj)
            settings.setInputMode(.english)
            XCTAssertEqual(settings.lastTaigiInputMode, .poj)

            settings.setInputMode(.tl)
            XCTAssertEqual(settings.lastTaigiInputMode, .poj, "updated on entering English, not before")
            settings.setInputMode(.english)
            XCTAssertEqual(settings.lastTaigiInputMode, .tl)
        }
    }

    func testSharedSettings_lastTaigiInputMode_englishTwice_keepsTheTaigiMode() {
        withSettings { settings in
            settings.setInputMode(.poj)
            settings.setInputMode(.english)
            settings.setInputMode(.english)
            XCTAssertEqual(settings.lastTaigiInputMode, .poj)
        }
    }

    func testSharedSettings_lastTaigiInputMode_remembersTps() {
        withSettings { settings in
            settings.setInputMode(.tps)
            settings.setInputMode(.english)
            XCTAssertEqual(settings.lastTaigiInputMode, .tps)
        }
    }

    func testSharedSettings_lastTaigiInputMode_leavingTheTpsLayoutForEnglish_remembersTps() {
        withSettings { settings in
            settings.setInputMode(.english)
            settings.setKeyboardLayoutType(.tps) // English is the mode to come back to
            XCTAssertEqual(settings.inputMode, .tps)

            settings.setKeyboardLayoutType(.qwerty)
            XCTAssertEqual(settings.inputMode, .english)
            XCTAssertEqual(settings.lastTaigiInputMode, .tps)
        }
    }

    func testSharedSettings_flickRoundTrip_returnsToTheSameTaigiMode() {
        withSettings { settings in
            for mode in [InputMode.tl, .poj, .tps] {
                settings.setInputMode(mode)
                settings.setInputMode(SpaceFlick.toggledMode(from: settings.inputMode, lastTaigi: settings.lastTaigiInputMode))
                XCTAssertEqual(settings.inputMode, .english)
                settings.setInputMode(SpaceFlick.toggledMode(from: settings.inputMode, lastTaigi: settings.lastTaigiInputMode))
                XCTAssertEqual(settings.inputMode, mode)
            }
        }
    }

    func testSharedSettings_resetToDefaults_forgetsTheLastTaigiMode() {
        withSettings { settings in
            settings.setInputMode(.poj)
            settings.setInputMode(.english)
            settings.resetToDefaults()
            XCTAssertEqual(settings.lastTaigiInputMode, .tl)
        }
    }
}
