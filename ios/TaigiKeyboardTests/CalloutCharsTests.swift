import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Pins `TaigiCallouts.calloutChars` lookup order: layout-specific → symbol →
/// tone, and English mode = the accents of its letters and symbol callouts, no
/// Taigi ones (Android English loads none — mobile parity R3b).
final class CalloutCharsTests: XCTestCase {
    private func chars(_ char: String, _ inputMode: InputMode, _ layoutType: KeyboardLayoutType) -> [String]? {
        TaigiCallouts.calloutChars(for: char, inputMode: inputMode, layoutType: layoutType)
    }

    func testTaigiMode_layoutCalloutsWinOverSymbolCallouts() {
        // trace: MOE1Callouts["."] = 。！？…  /  MOE2Callouts[","] = ，、；：（「  /  TPSCallouts["，"] = 。
        XCTAssertEqual(chars(".", .tl, .moe1), ["。", "！", "？", "…"])
        XCTAssertEqual(chars(",", .poj, .moe2), ["，", "、", "；", "：", "（", "「"])
        XCTAssertEqual(chars("，", .tps, .tps), ["。"])
    }

    func testEnglishMode_skipsLayoutCallouts_keepsSymbolCallouts() {
        // trace: SymbolCallouts["."] = 。‧·  /  [","] = ，、  /  ["-"] = ·–—﹏, less the full-width marks
        for layoutType in [KeyboardLayoutType.qwerty, .moe1, .moe2, .phahTaigi, .tps] {
            XCTAssertEqual(chars(".", .english, layoutType), ["‧", "·"], "\(layoutType)")
            XCTAssertNil(chars(",", .english, layoutType), "\(layoutType): every entry is full-width")
            XCTAssertEqual(chars("-", .english, layoutType), ["·", "–", "—", "﹏"], "\(layoutType)")
        }
    }

    /// English is always half-width: no callout offers `，` `。` `？` `！` `：` `；` `、`,
    /// while Taigi keeps them.
    func testEnglishMode_calloutsNeverOfferFullWidthPunctuation() {
        for char in [".", ",", "?", "!", ":", ";", "(", ")", "'", "~", "=", "@"] {
            let english = chars(char, .english, .qwerty) ?? []
            XCTAssertFalse(english.contains(where: TaigiCallouts.isFullWidthPunctuation), "\(char): \(english)")
        }
        XCTAssertEqual(chars("?", .english, .qwerty), ["¿"])
        XCTAssertEqual(chars("!", .english, .qwerty), ["¡", "‽"])
        XCTAssertEqual(chars(":", .english, .qwerty), ["∶"])
        XCTAssertNil(chars(";", .english, .qwerty))
        // Taigi is unchanged.
        XCTAssertEqual(chars(".", .tl, .qwerty), ["。", "‧", "·"])
        XCTAssertEqual(chars(",", .poj, .qwerty), ["，", "、"])
    }

    func testIsFullWidthPunctuation() {
        for char in ["，", "。", "、", "？", "！", "：", "；", "（", "）", "～"] {
            XCTAssertTrue(TaigiCallouts.isFullWidthPunctuation(char), char)
        }
        for char in [",", ".", "?", "!", ":", ";", "(", ")", "~", "…", "‧", "·", "﹏", "「"] {
            XCTAssertFalse(TaigiCallouts.isFullWidthPunctuation(char), char)
        }
    }

    /// Each list begins with the letter itself, which a finger that only rested on the key types.
    func testEnglishMode_lettersOfferTheirAccents() {
        XCTAssertEqual(chars("e", .english, .qwerty), ["e", "é", "è", "ê", "ë", "ē", "ė", "ę"])
        XCTAssertEqual(chars("N", .english, .qwerty), ["N", "Ñ", "Ń"])
        XCTAssertEqual(chars("s", .english, .qwerty), ["s", "ß", "ś", "š"])
        XCTAssertEqual(chars("S", .english, .qwerty), ["S", "Ś", "Š"], "ß is two letters in capitals")
        for letter in "abcdefghijklmnopqrstuvwxyz" {
            let letters = chars(String(letter), .english, .qwerty) ?? []
            XCTAssertLessThan(letters.count, 10, "\(letter): no more cells than keys in a row")
            XCTAssertEqual(Set(letters).count, letters.count, "\(letter)")
        }
    }

    /// The accents of TL and POJ are tones: `a̍` (TL) and `o͘` (POJ) are no letters of English.
    func testEnglishMode_lettersHaveNoToneCallouts() {
        XCTAssertEqual(chars("a", .tl, .qwerty)?.contains("a̍"), true, "TL tone callouts exist for the control")
        XCTAssertEqual(chars("a", .english, .qwerty)?.contains("a̍"), false)
        for letter in ["m", "b", "g", "k", "t"] {
            XCTAssertNil(chars(letter, .english, .qwerty), letter)
        }
    }

    func testEllipsisKey_isUnicodeEllipsis() {
        // Android `western_default.json`: U+2026 with popup ⋯ ‥.
        XCTAssertEqual(chars("…", .tl, .qwerty), ["⋯", "‥"])
        // Full-width key types the MOE mark U+2026 ×2 (#851); Android `western_fullwidth.json`.
        XCTAssertEqual(chars("……", .tl, .qwerty), ["⋯", "…", "‥"])
        XCTAssertEqual(chars("。", .tl, .moe1), ["。", "！", "？", "……"])
        XCTAssertEqual(chars("。", .tl, .moe2), ["。", "！", "？", "……", "）", "」"])
        XCTAssertNil(TaigiCallouts.SymbolCallouts.actions["..."])
    }
}
