@testable import TaigiKeyboard
import XCTest

/// Ergonomic layouts (iOS only, not for upstream): the shape as the settings keep it.
final class ErgonomicShapeSettingsTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var settings: SharedSettings!

    override func setUp() {
        super.setUp()
        suiteName = "ErgonomicShapeSettingsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        settings = SharedSettings(userDefaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        settings = nil
        defaults = nil
        super.tearDown()
    }

    private func assertStored(
        _ mode: ErgonomicLayoutMode, _ hand: OneHandedMode, curvature: CGFloat = 1, line: UInt = #line,
    ) {
        XCTAssertEqual(settings.ergonomicLayoutMode, mode, line: line)
        XCTAssertEqual(settings.oneHandedMode, hand, line: line)
        XCTAssertEqual(settings.ergonomicSmileCurvature, curvature, line: line)
    }

    func testShape_isOffUntilItIsChosenAndAfterAReset() {
        assertStored(.off, .off)
        settings.selectErgonomicShape(.leftArc)
        settings.ergonomicSmileCurvature = 2
        assertStored(.oneHandArc, .left, curvature: 2)
        XCTAssertEqual(defaults.string(forKey: "ergonomicLayoutMode"), "oneHandArc")
        settings.resetToDefaults()
        assertStored(.off, .off)
    }

    // MARK: - Picked by name

    func testPick_storesTheShapeAndTheHandOfAnArc() {
        for (choice, mode, hand) in [
            (ErgonomicShapeChoice.leftArc, ErgonomicLayoutMode.oneHandArc, OneHandedMode.left),
            (.rightArc, .oneHandArc, .right),
            (.smile, .smile, .off),
            (.fanSplit, .fanSplit, .off),
            (.auto, .auto, .off),
            (.normal, .off, .off),
        ] {
            settings.selectErgonomicShape(choice)
            assertStored(mode, hand)
        }
    }

    /// Normal is the whole keyboard, also when it was docked to a hand.
    func testPick_normal_undocksTheKeys() {
        settings.oneHandedMode = .right
        settings.selectErgonomicShape(.normal)
        assertStored(.off, .off)
    }

    /// Earlier builds stored what was left of a smile that was pulled almost flat.
    func testSmile_storedAlmostFlat_isReadAsTheFlattestThatIsKept() {
        for (stored, read) in [(0.05, 0.5), (0.5, 0.5), (0.6, 0.6), (3, 3)] as [(CGFloat, CGFloat)] {
            settings.ergonomicSmileCurvature = stored
            XCTAssertEqual(settings.ergonomicSmileCurvature, read)
        }
    }

    func testChoice_isTheOnePicked() {
        for choice in ErgonomicShapeChoice.allCases {
            settings.selectErgonomicShape(choice)
            XCTAssertEqual(settings.ergonomicShapeChoice, choice)
        }
    }

    // MARK: - Beside the split keyboard

    func testSplitKeyboard_turnedOn_endsTheShape() {
        for choice in [ErgonomicShapeChoice.smile, .leftArc, .auto] {
            settings.selectErgonomicShape(choice)
            settings.selectSplitKeyboard(true)
            XCTAssertTrue(settings.isSplitKeyboardEnabled)
            XCTAssertEqual(settings.ergonomicShapeChoice, .normal)
            settings.selectSplitKeyboard(false)
            XCTAssertFalse(settings.isSplitKeyboardEnabled)
            XCTAssertEqual(settings.ergonomicShapeChoice, .normal)
        }
    }

    func testSplitKeyboard_turnedOffOrLeftAsItIs_keepsTheShape() {
        for isOn in [false, true] {
            settings.isSplitKeyboardEnabled = isOn
            settings.selectErgonomicShape(.smile)
            settings.selectSplitKeyboard(isOn)
            XCTAssertEqual(settings.ergonomicShapeChoice, .smile)
            settings.selectSplitKeyboard(false)
            XCTAssertEqual(settings.ergonomicShapeChoice, .smile)
        }
    }

    // MARK: - Kept by two fingers

    private typealias Outcome = ErgonomicShapeGesture.Outcome

    func testLift_inAnotherShape_keepsIt() {
        settings.keepErgonomicShape(Outcome(choice: .smile, curvature: 1.5), insteadOf: nil)
        assertStored(.smile, .off, curvature: 1.5)
        settings.keepErgonomicShape(Outcome(choice: .leftArc), insteadOf: .smile)
        assertStored(.oneHandArc, .left, curvature: 1.5)
        settings.keepErgonomicShape(Outcome(choice: .fanSplit, curvature: 2), insteadOf: .oneHandArc)
        assertStored(.fanSplit, .off, curvature: 2)
        settings.keepErgonomicShape(Outcome(choice: .normal), insteadOf: .fanSplit)
        assertStored(.off, .off, curvature: 2)
    }

    /// Auto shows a smile on a phone: one that is only bowed deeper stays Auto's.
    func testLift_inTheShapeThatAutoShows_staysAuto() {
        settings.selectErgonomicShape(.auto)
        settings.keepErgonomicShape(Outcome(choice: .smile, curvature: 2), insteadOf: .smile)
        assertStored(.auto, .off, curvature: 2)
        settings.keepErgonomicShape(Outcome(choice: .fanSplit, curvature: 2), insteadOf: .smile)
        assertStored(.fanSplit, .off, curvature: 2)
    }

    func testLift_onTheOtherSide_movesTheArcAndNotAuto() {
        settings.selectErgonomicShape(.auto)
        settings.keepErgonomicShape(Outcome(choice: .leftArc), insteadOf: .oneHandArc)
        assertStored(.auto, .left)
        settings.keepErgonomicShape(Outcome(choice: .rightArc), insteadOf: .oneHandArc)
        assertStored(.auto, .right)
    }

    /// Each write has every keyboard read its settings again.
    func testLift_thatChangesNothing_writesNothing() {
        settings.keepErgonomicShape(Outcome(choice: .normal), insteadOf: nil)
        settings.selectErgonomicShape(.normal)
        for key in ["ergonomicLayoutMode", "ergonomicSmileCurvature", "oneHandedMode"] {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
    }
}
