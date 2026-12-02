import CoreGraphics
@testable import TaigiKeyboard
import XCTest

/// Pins the split keyboard: where each row breaks (`SplitKeyboardLayout`), the gap over a reported
/// fold, the Automatic trigger (`SplitKeyboardTrigger`), the setting (`SplitKeyboardMode`) and its
/// storage. Expected halves are traced by hand from `TaigiLayouts` and the `LayoutConstants` weights
/// (letter 1, Shift / Backspace / 123 / emoji / globe 1.3, Return / 文 1.5, space 0).
final class SplitKeyboardTests: XCTestCase {
    private typealias Metrics = SplitKeyboardTrigger.Metrics

    // MARK: - Halves of the built-in rows

    func testSplitKeyboardLayout_qwertyLetterRows_splitLikeTheIPadKeyboard() {
        let rows = TaigiLayouts.Alphabetic.qwerty_TL_iPhone
        // 10 letters: 5 | 5.
        assertHalves(of: rows[1], left: chars("qwert"), right: chars("yuiop"))
        // 9 letters: a 4.5 | 4.5 tie puts the extra key on the left.
        assertHalves(of: rows[2], left: chars("asdfg"), right: chars("hjkl"))
        // Shift 1.3 + z x c v = 5.3 against b n m + Backspace 1.3 = 4.3; the other split is the same
        // imbalance the other way, and the tie goes left.
        assertHalves(of: rows[3], left: [.shift] + chars("zxcv"), right: chars("bnm") + [.backspace])
    }

    func testSplitKeyboardLayout_tlBottomRow_givesEachHalfASpaceBar() {
        // Without the space: 123 1.3, emoji 1.3, ',' 1 | '-' 1, 文 1.5, Return 1.5 (3.6 | 4.0) beats
        // any other split; the space sat right after ',' so it stays left and the right half gets one.
        assertHalves(
            of: TaigiLayouts.Alphabetic.qwerty_TL_iPhone[4],
            left: [.numeric, .emoji, .char(",", fullWidth: "，"), .space],
            right: [.space, .char("-"), .translate, .return],
        )
    }

    func testSplitKeyboardLayout_englishBottomRow_givesEachHalfASpaceBar() {
        // 123 1.3 + emoji 1.3 | Return 1.5 (2.6 | 1.5) beats 1.3 | 2.8.
        assertHalves(
            of: TaigiLayouts.Alphabetic.qwerty_English_iPhone[4],
            left: [.numeric, .emoji, .space],
            right: [.space, .return],
        )
    }

    func testSplitKeyboardLayout_tpsBottomRow_closesTheLeftHalfWithASpaceBar() {
        // Without the space: 123 1.3 + ㄌ ㆡ ㄙ = 4.3 | ㆨ ㆤ emoji 1.3 Return 1.5 = 4.8. The space sits
        // in the right half, so the left half closes with a second one.
        assertHalves(
            of: TaigiLayouts.Alphabetic.tps_iPhone[4],
            left: [.numeric, .char("ㄌ"), .char("ㆡ"), .char("ㄙ"), .space],
            right: [.char("ㆨ"), .char("ㆤ"), .space, .emoji, .return],
        )
    }

    /// Every built-in page (all layouts and scripts, globe or not, both symbol pages): no key is lost
    /// or moved, only the space bar repeats, and a row with one has it in both halves.
    func testSplitKeyboardLayout_everyBuiltInRow_keepsItsKeysInOrder() {
        for (name, rows) in Self.builtInPages {
            for (index, row) in rows.enumerated() {
                let (left, right) = SplitKeyboardLayout.halves(of: row)
                let label = "\(name) row \(index)"
                XCTAssertFalse(left.isEmpty, label)
                XCTAssertFalse(right.isEmpty, label)
                if row.contains(.space) {
                    XCTAssertEqual(left.count + right.count, row.count + 1, label)
                    XCTAssertTrue(left.contains(.space) && right.contains(.space), label)
                    XCTAssertTrue(
                        Array(left.dropLast()) + right == row || left + Array(right.dropFirst()) == row,
                        "\(label): only the added space bar may differ",
                    )
                } else {
                    XCTAssertEqual(left + right, row, label)
                }
            }
        }
    }

    func testSplitKeyboardLayout_emptyRow_hasTwoEmptyHalves() {
        let (left, right) = SplitKeyboardLayout.halves(of: [])
        XCTAssertEqual(left, [])
        XCTAssertEqual(right, [])
    }

    // MARK: - Gap

    func testSplitKeyboardLayout_gapFraction_defaultWithoutAFold() {
        XCTAssertEqual(SplitKeyboardLayout.gapFraction(foldSpan: nil, keyboardWidth: 800), 0.25)
        XCTAssertEqual(SplitKeyboardLayout.gapFraction(foldSpan: 0 ... 10, keyboardWidth: 0), 0.25)
    }

    func testSplitKeyboardLayout_gapFraction_narrowCenteredFoldKeepsTheDefault() {
        // 40 pt around the middle of 800 pt: 5% < 25%.
        XCTAssertEqual(SplitKeyboardLayout.gapFraction(foldSpan: 380 ... 420, keyboardWidth: 800), 0.25)
    }

    func testSplitKeyboardLayout_gapFraction_offCenterFoldWidensTheGapToCoverIt() {
        // Middle 512; the fold reaches 192 pt left of it, so a centered gap must be 384 / 1024 =
        // 37.5% wide, rounded up to hundredths.
        XCTAssertEqual(
            SplitKeyboardLayout.gapFraction(foldSpan: 320 ... 512, keyboardWidth: 1024),
            0.38,
            accuracy: 1e-9,
        )
    }

    func testSplitKeyboardLayout_gapFraction_capsAtHalfTheWidth() {
        XCTAssertEqual(SplitKeyboardLayout.gapFraction(foldSpan: 0 ... 512, keyboardWidth: 1024), 0.5)
    }

    // MARK: - Automatic trigger

    func testSplitKeyboardTrigger_phoneInPortrait_staysWhole() {
        XCTAssertFalse(SplitKeyboardTrigger.automaticSplit(phone(keyboard: 393, screen: 393, 852)))
    }

    func testSplitKeyboardTrigger_largePhoneInLandscape_staysWhole() {
        // Wide enough, but 932 / 430 ≈ 2.17 is a phone's shape.
        XCTAssertFalse(SplitKeyboardTrigger.automaticSplit(phone(keyboard: 932, screen: 932, 430)))
    }

    func testSplitKeyboardTrigger_wideNearSquareScreen_splitsInBothOrientations() {
        XCTAssertTrue(SplitKeyboardTrigger.automaticSplit(phone(keyboard: 700, screen: 700, 860)))
        XCTAssertTrue(SplitKeyboardTrigger.automaticSplit(phone(keyboard: 860, screen: 860, 700)))
    }

    func testSplitKeyboardTrigger_thresholdsAreInclusive() {
        // Exactly 600 pt on a 960 / 600 = 1.6 screen.
        XCTAssertTrue(SplitKeyboardTrigger.automaticSplit(phone(keyboard: 600, screen: 600, 960)))
        XCTAssertFalse(SplitKeyboardTrigger.automaticSplit(phone(keyboard: 599, screen: 599, 700)))
        XCTAssertFalse(SplitKeyboardTrigger.automaticSplit(phone(keyboard: 600, screen: 600, 961)))
    }

    func testSplitKeyboardTrigger_iPad_staysWhole() {
        let iPad = Metrics(keyboardWidth: 1024, screenSize: CGSize(width: 1024, height: 1366), isPhone: false)
        XCTAssertFalse(SplitKeyboardTrigger.automaticSplit(iPad))
    }

    func testSplitKeyboardTrigger_emptyScreen_staysWhole() {
        XCTAssertFalse(SplitKeyboardTrigger.automaticSplit(phone(keyboard: 700, screen: 0, 0)))
    }

    // MARK: - Setting

    func testSplitKeyboardMode_rawValues() {
        XCTAssertEqual(SplitKeyboardMode.allCases.map(\.rawValue), ["automatic", "always", "never"])
    }

    func testSplitKeyboardMode_alwaysSplitsWithoutLookingAtTheScreen() {
        var measured = false
        func probe() -> Metrics {
            measured = true
            return phone(keyboard: 393, screen: 393, 852)
        }
        XCTAssertTrue(SplitKeyboardMode.always.isSplit(for: probe()))
        XCTAssertFalse(SplitKeyboardMode.never.isSplit(for: probe()))
        XCTAssertFalse(measured, "Always and Never must not depend on any detection")
    }

    func testSplitKeyboardMode_automaticFollowsTheTrigger() {
        XCTAssertTrue(SplitKeyboardMode.automatic.isSplit(for: phone(keyboard: 700, screen: 700, 860)))
        XCTAssertFalse(SplitKeyboardMode.automatic.isSplit(for: phone(keyboard: 393, screen: 393, 852)))
    }

    func testSplitKeyboardMode_storage_defaultsToAutomaticAndRoundTrips() {
        let suiteName = "SplitKeyboardTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = SharedSettings(userDefaults: defaults)

        XCTAssertEqual(settings.splitKeyboardMode, .automatic)
        settings.splitKeyboardMode = .never
        XCTAssertEqual(settings.splitKeyboardMode, .never)
        XCTAssertEqual(defaults.string(forKey: "splitKeyboardMode"), "never")
        // A value from a newer build falls back to the default.
        defaults.set("sometimes", forKey: "splitKeyboardMode")
        XCTAssertEqual(settings.splitKeyboardMode, .automatic)
    }

    // MARK: - Helpers

    private func phone(keyboard width: CGFloat, screen screenWidth: CGFloat, _ screenHeight: CGFloat) -> Metrics {
        Metrics(keyboardWidth: width, screenSize: CGSize(width: screenWidth, height: screenHeight), isPhone: true)
    }

    private func chars(_ letters: String) -> [KeyDef] {
        letters.map { .char(String($0)) }
    }

    private func assertHalves(
        of row: [KeyDef],
        left: [KeyDef],
        right: [KeyDef],
        file: StaticString = #filePath,
        line: UInt = #line,
    ) {
        let halves = SplitKeyboardLayout.halves(of: row)
        XCTAssertEqual(halves.left, left, "left half", file: file, line: line)
        XCTAssertEqual(halves.right, right, "right half", file: file, line: line)
    }

    private static var builtInPages: [(String, [[KeyDef]])] {
        var pages: [(String, [[KeyDef]])] = []
        for layout in KeyboardLayoutType.allCases {
            for script in [LayoutScript.tl, .poj] {
                for withGlobe in [false, true] {
                    pages.append((
                        "\(layout.rawValue)/\(script.rawValue)/globe=\(withGlobe)",
                        TaigiLayouts.Alphabetic.table(layout, script: script, withGlobe: withGlobe),
                    ))
                }
            }
        }
        pages += [
            ("english", TaigiLayouts.Alphabetic.qwerty_English_iPhone),
            ("english/globe", TaigiLayouts.Alphabetic.qwerty_English_withGlobe),
            ("numeric", TaigiLayouts.Numeric.iPhone),
            ("numeric/globe", TaigiLayouts.Numeric.withGlobe),
            ("symbolic", TaigiLayouts.Symbolic.iPhone),
            ("symbolic/globe", TaigiLayouts.Symbolic.withGlobe),
        ]
        return pages
    }
}
