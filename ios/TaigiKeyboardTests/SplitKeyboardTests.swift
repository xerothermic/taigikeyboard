import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Pins the split keyboard against Android `SplitKeyboardPolicy` (`SplitKeyboardLayoutTest`):
/// the gap geometry and row rules (`SplitKeyboardLayout`), the key widths of a half, when the
/// window may split and one-handed precedence (`SplitKeyboardTrigger`), and which pages split
/// (`CustomLayoutService.isSplittable`). The setting's storage is in `SettingsKeyTests`.
final class SplitKeyboardTests: XCTestCase {
    private typealias Metrics = SplitKeyboardTrigger.Metrics

    // MARK: - Gap geometry

    func testGeometry_600pt_takesEighteenPercent() {
        // max(108, 96, 600 - 600 = 0) = 108; halves 246.
        assertGeometry(width: 600, gap: 108, half: 246)
    }

    func testGeometry_650pt_takesEighteenPercentOverTheHalfCap() {
        // Android's 650 dp case: max(117, 96, 650 - 600 = 50) = 117.
        assertGeometry(width: 650, gap: 117, half: 266.5)
    }

    func testGeometry_wideKeyboard_capsEachHalfAt300pt() {
        // An unfolded foldable (864 pt): max(155.52, 96, 864 - 600 = 264) = 264.
        assertGeometry(width: 864, gap: 264, half: 300)
        assertGeometry(width: 1024, gap: 424, half: 300)
    }

    func testGeometry_narrowKeyboard_keepsTheMinimumGapOf96pt() {
        // Below 533⅓ pt, 18% is under 96 pt.
        assertGeometry(width: 500, gap: 96, half: 202)
    }

    func testGeometry_capsTheGapSoEachHalfKeeps180pt() {
        // max(72, 96, 0) = 96, but 400 - 2 × 180 = 40 is all there is.
        assertGeometry(width: 400, gap: 40, half: 180)
    }

    func testGeometry_tooNarrowForTwo180ptHalves_staysWhole() {
        XCTAssertNil(SplitKeyboardLayout.geometry(keyboardWidth: 360))
        XCTAssertNil(SplitKeyboardLayout.geometry(keyboardWidth: 200))
        XCTAssertNil(SplitKeyboardLayout.geometry(keyboardWidth: 0))
    }

    func testGeometry_constantsMatchAndroid() {
        XCTAssertEqual(SplitKeyboardLayout.minimumGapFraction, 0.18)
        XCTAssertEqual(SplitKeyboardLayout.minimumGapWidth, 96)
        XCTAssertEqual(SplitKeyboardLayout.maximumHalfWidth, 300)
        XCTAssertEqual(SplitKeyboardLayout.minimumHalfWidth, 180)
        XCTAssertEqual(SplitKeyboardTrigger.minimumKeyboardWidth, 600)
        XCTAssertEqual(SplitKeyboardTrigger.minimumScreenSmallestSide, 600)
        XCTAssertEqual(SplitKeyboardTrigger.maximumFoldableAspectRatio, 1.6)
    }

    // MARK: - Eligibility

    func testEligibility_phone_staysWholeInBothOrientations() {
        XCTAssertFalse(SplitKeyboardTrigger.isEligible(metrics(keyboard: 393, screen: 393, 852)))
        // Landscape: wide enough, but a 430 pt smaller side and a 2.17 shape are a phone's.
        XCTAssertFalse(SplitKeyboardTrigger.isEligible(metrics(keyboard: 932, screen: 932, 430)))
        XCTAssertFalse(SplitKeyboardTrigger.isEligible(metrics(keyboard: 852, screen: 852, 393)))
    }

    func testEligibility_unfoldedFoldable_splitsInBothOrientations() {
        XCTAssertTrue(SplitKeyboardTrigger.isEligible(metrics(keyboard: 720, screen: 720, 960)))
        XCTAssertTrue(SplitKeyboardTrigger.isEligible(metrics(keyboard: 960, screen: 960, 720)))
    }

    func testEligibility_nearSquarePhoneUnder600pt_splitsAsAFoldStandIn() {
        // An unfolded foldable whose smaller side is under 600 pt (shape 1.45): the near-square
        // shape stands in for Android's vertical fold.
        XCTAssertTrue(SplitKeyboardTrigger.isEligible(metrics(keyboard: 812, screen: 812, 560)))
        XCTAssertTrue(SplitKeyboardTrigger.isEligible(metrics(keyboard: 640, screen: 640, 560)))
        // The ratio limit is inclusive: 1.6 splits, just over stays whole.
        XCTAssertTrue(SplitKeyboardTrigger.isEligible(metrics(keyboard: 800, screen: 800, 500)))
        XCTAssertFalse(SplitKeyboardTrigger.isEligible(metrics(keyboard: 801, screen: 801, 500)))
        // Still needs the 600 pt keyboard: the same screen in portrait stays whole.
        XCTAssertFalse(SplitKeyboardTrigger.isEligible(metrics(keyboard: 560, screen: 560, 812)))
        // Only a phone gets the stand-in.
        XCTAssertFalse(SplitKeyboardTrigger.isEligible(metrics(keyboard: 812, screen: 812, 560, isPhone: false)))
    }

    func testEligibility_tablet_splitsLikeAnAndroidTablet() {
        XCTAssertTrue(SplitKeyboardTrigger.isEligible(metrics(keyboard: 1024, screen: 1024, 1366, isPhone: false)))
        XCTAssertTrue(SplitKeyboardTrigger.isEligible(metrics(keyboard: 1366, screen: 1366, 1024, isPhone: false)))
    }

    func testEligibility_thresholdsAreInclusive() {
        XCTAssertTrue(SplitKeyboardTrigger.isEligible(metrics(keyboard: 600, screen: 600, 800)))
        XCTAssertFalse(SplitKeyboardTrigger.isEligible(metrics(keyboard: 599.5, screen: 599.5, 800)))
        // Not a phone: a phone's 800 × 599 screen (1.34) would pass as near-square instead.
        XCTAssertFalse(SplitKeyboardTrigger.isEligible(metrics(keyboard: 800, screen: 800, 599, isPhone: false)))
    }

    func testEligibility_emptyScreen_staysWhole() {
        XCTAssertFalse(SplitKeyboardTrigger.isEligible(metrics(keyboard: 700, screen: 0, 0)))
    }

    // MARK: - Resolve and one-handed precedence

    func testResolve_enabledOnAnEligibleWindow_splitsWithTheGeometry() {
        let state = SplitKeyboardTrigger.resolve(metrics: foldable, isEnabled: true, oneHandedMode: .off)
        XCTAssertTrue(state.isEligible)
        XCTAssertEqual(state.geometry, SplitKeyboardLayout.geometry(keyboardWidth: 864))
    }

    func testResolve_settingOff_staysWholeButEligible() {
        let state = SplitKeyboardTrigger.resolve(metrics: foldable, isEnabled: false, oneHandedMode: .off)
        XCTAssertEqual(state, SplitKeyboardTrigger.State(isEligible: true, geometry: nil))
    }

    func testResolve_oneHandedMode_takesPrecedenceOverSplit() {
        for mode in [OneHandedMode.left, .right] {
            let state = SplitKeyboardTrigger.resolve(metrics: foldable, isEnabled: true, oneHandedMode: mode)
            XCTAssertNil(state.geometry, mode.rawValue)
            // Still eligible: the callout keeps offering Split, which leaves one-handed mode.
            XCTAssertTrue(state.isEligible, mode.rawValue)
        }
    }

    func testResolve_ineligibleWindow_isWhole() {
        let phone = metrics(keyboard: 393, screen: 393, 852)
        XCTAssertEqual(SplitKeyboardTrigger.resolve(metrics: phone, isEnabled: true, oneHandedMode: .off), .whole)
    }

    func testNextToggleState_matchesAndroid() {
        // Split on → off.
        assertNextToggle(from: .off, true, to: false)
        // Split off → on.
        assertNextToggle(from: .off, false, to: true)
        // One-handed → leave it and split, whether the setting was on or off.
        assertNextToggle(from: .left, true, to: true)
        assertNextToggle(from: .right, false, to: true)
    }

    // MARK: - Which pages split

    func testIsSplittable_lettersAndBothSymbolPagesOnly() {
        XCTAssertTrue(CustomLayoutService.isSplittable(.alphabetic))
        XCTAssertTrue(CustomLayoutService.isSplittable(.numeric))
        XCTAssertTrue(CustomLayoutService.isSplittable(.symbolic))
        XCTAssertFalse(CustomLayoutService.isSplittable(.emojis))
    }

    // MARK: - Row rules

    func testHalves_tenKeyRow_breaksEvenly() {
        assertHalves(of: TaigiLayouts.Alphabetic.qwerty_TL_iPhone[1], left: chars("qwert"), right: chars("yuiop"))
        // PhahTaigi's 10-key home row ends in `-`: nothing repeats.
        assertHalves(
            of: TaigiLayouts.Alphabetic.phahTaigi_iPhone[2],
            left: chars("asdfg"),
            right: chars("hjkl") + [.char("-")],
        )
    }

    func testHalves_nineKeyHomeRow_repeatsG() {
        assertHalves(of: TaigiLayouts.Alphabetic.qwerty_TL_iPhone[2], left: chars("asdfg"), right: chars("ghjkl"))
    }

    func testHalves_nineKeyShiftRow_repeatsV() {
        assertHalves(
            of: TaigiLayouts.Alphabetic.qwerty_TL_iPhone[3],
            left: [.shift] + chars("zxcv"),
            right: chars("vbnm") + [.backspace],
        )
        // PhahTaigi: `v` sits in the same place.
        assertHalves(
            of: TaigiLayouts.Alphabetic.phahTaigi_iPhone[3],
            left: [.shift, .char(",", fullWidth: "，"), .char(".", fullWidth: "。"), .char("c"), .char("v")],
            right: chars("vbnm") + [.backspace],
        )
    }

    func testHalves_nineKeySymbolRows_repeatTheCenterKey() {
        assertHalves(
            of: TaigiLayouts.Numeric.iPhone[3],
            left: [.symbolic, .char(".", fullWidth: "。"), .char(",", fullWidth: "，"), .char("?", fullWidth: "？"), .char("!", fullWidth: "！")],
            right: [.char("!", fullWidth: "！"), .char("*"), .char("+"), .char("@"), .backspace],
        )
        assertHalves(
            of: TaigiLayouts.Symbolic.iPhone[3],
            left: [.numeric, .char("±"), .char("×"), .char("÷"), .char("≠")],
            right: [.char("≠"), .char("≈"), .char("∞"), .char("√"), .backspace],
        )
    }

    func testHalves_bottomRows_repeatTheSpaceBarAtTheInnerEdges() {
        // 7 keys, midpoint 4, space at 3.
        assertHalves(
            of: TaigiLayouts.Alphabetic.qwerty_TL_iPhone[4],
            left: [.numeric, .emoji, .char(",", fullWidth: "，"), .space],
            right: [.space, .char("-"), .translate, .return],
        )
        // 8 keys with the globe, space right at the midpoint 4.
        assertHalves(
            of: TaigiLayouts.Alphabetic.qwerty_TL_withGlobe[4],
            left: [.numeric, .globe, .emoji, .char(",", fullWidth: "，"), .space],
            right: [.space, .char("-"), .translate, .return],
        )
        assertHalves(
            of: TaigiLayouts.Alphabetic.qwerty_English_iPhone[4],
            left: [.numeric, .emoji, .space],
            right: [.space, .return],
        )
        assertHalves(
            of: TaigiLayouts.Alphabetic.phahTaigi_iPhone[4],
            left: [.numeric, .emoji, .space],
            right: [.space, .translate, .return],
        )
        assertHalves(
            of: TaigiLayouts.Symbolic.iPhone[4],
            left: [.alphabetic, .emoji, .space],
            right: [.space, .translate, .return],
        )
    }

    func testHalves_tpsBottomRow_lateSpaceBarIsNotRepeated() {
        // 9 keys, midpoint 5, space at 6: a clean 5 | 4 break, like Android.
        assertHalves(
            of: TaigiLayouts.Alphabetic.tps_iPhone[4],
            left: [.numeric, .char("ㄌ"), .char("ㆡ"), .char("ㄙ"), .char("ㆨ")],
            right: [.char("ㆤ"), .space, .emoji, .return],
        )
    }

    func testHalves_shortRows() {
        assertHalves(of: [], left: [], right: [])
        // One key: nothing to repeat.
        assertHalves(of: chars("x"), left: chars("x"), right: [])
        assertHalves(of: chars("ab"), left: chars("a"), right: chars("b"))
        // Three keys is the shortest odd row that repeats its center.
        assertHalves(of: chars("abc"), left: chars("ab"), right: chars("bc"))
    }

    /// Every built-in page: no key is lost or moved; at most one key (the space bar or the
    /// center key) repeats, at the inner edge of both halves.
    func testHalves_everyBuiltInRow_keepsItsKeysInOrder() {
        for (name, _, rows) in Self.builtInPages {
            for (index, row) in rows.enumerated() {
                let (left, right) = SplitKeyboardLayout.halves(of: row)
                let label = "\(name) row \(index)"
                XCTAssertFalse(left.isEmpty, label)
                XCTAssertFalse(right.isEmpty, label)
                if left + right != row {
                    XCTAssertEqual(left.last, right.first, label)
                    XCTAssertEqual(left + right.dropFirst(), row, label)
                }
            }
        }
    }

    // MARK: - Key widths

    func testWidths_fullHalfOfLetters_fillsItExactly() {
        let (widths, slack) = SplitKeyboardLayout.widths(of: letters(5), letterWidth: 0.08, halfWidth: 0.4)
        assertEqual(widths, [0.08, 0.08, 0.08, 0.08, 0.08])
        XCTAssertEqual(slack, 0, accuracy: 1e-9)
    }

    func testWidths_shiftBesideTheRepeatedV_shrinksToFit() {
        // Shift 1.3 + 4 letters would be 5.3 letter keys: Shift gives up the 0.3.
        let (widths, slack) = SplitKeyboardLayout.widths(
            of: [.fixed(1.3)] + letters(4),
            letterWidth: 0.08,
            halfWidth: 0.4,
        )
        assertEqual(widths, [0.08, 0.08, 0.08, 0.08, 0.08])
        XCTAssertEqual(slack, 0, accuracy: 1e-9)
    }

    func testWidths_shortHalf_leavesSlackForTheGap() {
        let (widths, slack) = SplitKeyboardLayout.widths(of: letters(4), letterWidth: 0.08, halfWidth: 0.4)
        assertEqual(widths, [0.08, 0.08, 0.08, 0.08])
        XCTAssertEqual(slack, 0.08, accuracy: 1e-9)
    }

    func testWidths_spaceBar_takesWhatItsHalfLeaves() {
        // 123 1.3, emoji 1.3, `,` 1, space: 0.4 - 0.08 - 0.208 = 0.112.
        let left = SplitKeyboardLayout.widths(
            of: [.fixed(1.3), .fixed(1.3), .letters(1), .flexible],
            letterWidth: 0.08,
            halfWidth: 0.4,
        )
        assertEqual(left.widths, [0.104, 0.104, 0.08, 0.112])
        XCTAssertEqual(left.slack, 0, accuracy: 1e-9)
        // space, `-` 1, 文 1.5, Return 1.5: the space bar is left one letter key.
        let right = SplitKeyboardLayout.widths(
            of: [.flexible, .letters(1), .letters(1.5), .fixed(1.5)],
            letterWidth: 0.08,
            halfWidth: 0.4,
        )
        assertEqual(right.widths, [0.08, 0.08, 0.12, 0.12])
    }

    func testLetterWidth_sizesForTheWidestHalfButNeverFewerThanFive() {
        XCTAssertEqual(SplitKeyboardLayout.letterWidth(halves: [letters(5), letters(4)], halfWidth: 0.4), 0.08, accuracy: 1e-9)
        XCTAssertEqual(SplitKeyboardLayout.letterWidth(halves: [letters(3)], halfWidth: 0.4), 0.08, accuracy: 1e-9)
        XCTAssertEqual(SplitKeyboardLayout.letterWidth(halves: [letters(6)], halfWidth: 0.42), 0.07, accuracy: 1e-9)
        // A function key counts at most one letter key; the 文 key all of its width.
        XCTAssertEqual(
            SplitKeyboardLayout.letterWidth(halves: [[.fixed(1.3)] + letters(5)], halfWidth: 0.42),
            0.07,
            accuracy: 1e-9,
        )
        XCTAssertEqual(
            SplitKeyboardLayout.letterWidth(halves: [[.letters(2)] + letters(4)], halfWidth: 0.42),
            0.07,
            accuracy: 1e-9,
        )
    }

    /// Every built-in page splits into two equal halves with letter keys a tenth of the key area
    /// (two halves), on every row.
    func testWidths_everyBuiltInPage_hasEqualHalvesAndUniformLetters() {
        let halfWidth: CGFloat = 0.41
        for (name, layoutType, rows) in Self.builtInPages {
            let halves = rows.map { SplitKeyboardLayout.halves(of: $0) }
            let allHalves = halves.flatMap { [$0.left, $0.right] }
            let sizes = allHalves.map { half in
                half.map { keySize($0, layoutType: layoutType) }
            }
            let letterWidth = SplitKeyboardLayout.letterWidth(halves: sizes, halfWidth: halfWidth)
            XCTAssertEqual(letterWidth, halfWidth / 5, accuracy: 1e-9, name)
            for (index, (keys, size)) in zip(allHalves, sizes).enumerated() {
                let label = "\(name) half \(index)"
                let (widths, slack) = SplitKeyboardLayout.widths(of: size, letterWidth: letterWidth, halfWidth: halfWidth)
                XCTAssertEqual(widths.reduce(0, +) + slack, halfWidth, accuracy: 1e-9, label)
                for (key, width) in zip(keys, widths) {
                    if case .char = key {
                        XCTAssertEqual(width, letterWidth, accuracy: 1e-9, label)
                    }
                    XCTAssertGreaterThan(width, 0, label)
                }
            }
        }
    }

    // MARK: - Helpers

    private var foldable: Metrics {
        metrics(keyboard: 864, screen: 864, 864)
    }

    private func metrics(
        keyboard width: CGFloat,
        screen screenWidth: CGFloat,
        _ screenHeight: CGFloat,
        isPhone: Bool = true,
    ) -> Metrics {
        Metrics(keyboardWidth: width, screenSize: CGSize(width: screenWidth, height: screenHeight), isPhone: isPhone)
    }

    private func assertGeometry(
        width: CGFloat,
        gap: CGFloat,
        half: CGFloat,
        file: StaticString = #filePath,
        line: UInt = #line,
    ) {
        guard let geometry = SplitKeyboardLayout.geometry(keyboardWidth: width) else {
            return XCTFail("\(width) pt should split", file: file, line: line)
        }
        XCTAssertEqual(geometry.gapWidth, gap, accuracy: 1e-9, "gap", file: file, line: line)
        XCTAssertEqual(geometry.halfWidth, half, accuracy: 1e-9, "half", file: file, line: line)
        XCTAssertEqual(geometry.gapFraction, gap / width, accuracy: 1e-9, "fraction", file: file, line: line)
    }

    private func assertNextToggle(
        from oneHandedMode: OneHandedMode,
        _ isEnabled: Bool,
        to expectedEnabled: Bool,
        file: StaticString = #filePath,
        line: UInt = #line,
    ) {
        let next = SplitKeyboardTrigger.nextToggleState(oneHandedMode: oneHandedMode, isEnabled: isEnabled)
        XCTAssertEqual(next.oneHandedMode, .off, "one-handed mode", file: file, line: line)
        XCTAssertEqual(next.isEnabled, expectedEnabled, "split", file: file, line: line)
    }

    private func chars(_ letters: String) -> [KeyDef] {
        letters.map { .char(String($0)) }
    }

    private func letters(_ count: Int) -> [SplitKeyboardLayout.KeySize] {
        Array(repeating: .letters(1), count: count)
    }

    private func assertEqual(
        _ actual: [CGFloat],
        _ expected: [CGFloat],
        file: StaticString = #filePath,
        line: UInt = #line,
    ) {
        XCTAssertEqual(actual.count, expected.count, "count", file: file, line: line)
        for (a, e) in zip(actual, expected) {
            XCTAssertEqual(a, e, accuracy: 1e-9, file: file, line: line)
        }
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

    /// The portrait size `LayoutConverter` gives each key (`widthFor` → `splitKeySize`).
    private func keySize(_ key: KeyDef, layoutType: KeyboardLayoutType) -> SplitKeyboardLayout.KeySize {
        switch key {
        case .char: .letters(1)
        case .translate: .letters(LayoutConverter.translateKeyScale(for: layoutType))
        case .space: .flexible
        case .shift, .backspace: .fixed(LayoutConstants.shiftBackspace * 10)
        case .return: .fixed(LayoutConstants.ReturnButton.portrait * 10)
        case .numeric, .symbolic, .alphabetic, .globe, .emoji: .fixed(LayoutConstants.BottomSystemButton.portrait * 10)
        }
    }

    /// Every page with the layout type it is shown under; the shared pages (English, numeric,
    /// symbolic) are shown under every layout type, which sets their 文 key's width.
    private static var builtInPages: [(String, KeyboardLayoutType, [[KeyDef]])] {
        var pages: [(String, KeyboardLayoutType, [[KeyDef]])] = []
        let sharedPages: [(String, [[KeyDef]])] = [
            ("english", TaigiLayouts.Alphabetic.qwerty_English_iPhone),
            ("english/globe", TaigiLayouts.Alphabetic.qwerty_English_withGlobe),
            ("numeric", TaigiLayouts.Numeric.iPhone),
            ("numeric/globe", TaigiLayouts.Numeric.withGlobe),
            ("symbolic", TaigiLayouts.Symbolic.iPhone),
            ("symbolic/globe", TaigiLayouts.Symbolic.withGlobe),
        ]
        for layout in KeyboardLayoutType.allCases {
            for script in [LayoutScript.tl, .poj] {
                for withGlobe in [false, true] {
                    pages.append((
                        "\(layout.rawValue)/\(script.rawValue)/globe=\(withGlobe)",
                        layout,
                        TaigiLayouts.Alphabetic.table(layout, script: script, withGlobe: withGlobe),
                    ))
                }
            }
            for (name, rows) in sharedPages {
                pages.append(("\(layout.rawValue)/\(name)", layout, rows))
            }
        }
        return pages
    }
}
