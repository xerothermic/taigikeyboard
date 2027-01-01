import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// What the keys that end a composition say they do.
@MainActor
final class ButtonTextProviderTests: XCTestCase {
    private struct Labels: Equatable {
        let space: String?
        let confirm: String?
    }

    private func provider(
        _ inputMode: InputMode,
        isHanjiFirst: Bool = true,
        isSpacePickEnabled: Bool = false,
        isComposing: Bool = false,
        field: Keyboard.TextInputType = .text,
    ) -> ButtonTextProvider {
        let context = KeyboardContext(settings: KeyboardSettings())
        context.isComposingText = isComposing
        context.textInputType = field
        let snapshot = SettingsSnapshot(
            inputMode: inputMode,
            fontType: .system,
            keyboardLayoutType: inputMode == .tps ? .tps : .phahTaigi,
            activeCustomLayout: nil,
            isHanjiFirst: isHanjiFirst,
            isTpsOrMappedToER: false,
            isNasalMarkerUppercaseEnabled: false,
            isSpacePickEnabled: isSpacePickEnabled,
            keyFontSizeScale: 1,
            keyCornerRadius: 5,
            colorSettings: .default,
            candidateTextSizeScale: 1,
            keyBorderWidth: 0,
            keyShadowIntensity: nil,
            goodTaigiWheelStyle: .circle,
        )
        return ButtonTextProvider(keyboardContext: context, settings: snapshot)
    }

    private func labels(
        _ inputMode: InputMode,
        isHanjiFirst: Bool = true,
        isSpacePickEnabled: Bool,
        isComposing: Bool = true,
        field: Keyboard.TextInputType = .text,
    ) -> Labels {
        let provider = provider(
            inputMode,
            isHanjiFirst: isHanjiFirst,
            isSpacePickEnabled: isSpacePickEnabled,
            isComposing: isComposing,
            field: field,
        )
        return Labels(
            space: provider.buttonText(for: .space),
            confirm: provider.buttonText(for: .primary(.return)),
        )
    }

    func testReturn_selects() {
        XCTAssertEqual(labels(.tl, isSpacePickEnabled: false), Labels(space: nil, confirm: "選"))
        XCTAssertEqual(labels(.tl, isHanjiFirst: false, isSpacePickEnabled: false), Labels(space: nil, confirm: "suán"))
        XCTAssertEqual(labels(.poj, isHanjiFirst: false, isSpacePickEnabled: false), Labels(space: nil, confirm: "soán"))
        XCTAssertEqual(labels(.tps, isSpacePickEnabled: false), Labels(space: nil, confirm: "選"))
    }

    /// Space selects, and Return takes the letters as they are.
    func testSpacePick_movesTheLabelToSpace() {
        XCTAssertEqual(labels(.tl, isSpacePickEnabled: true), Labels(space: "選", confirm: "好"))
        XCTAssertEqual(labels(.tl, isHanjiFirst: false, isSpacePickEnabled: true), Labels(space: "suán", confirm: "hó"))
        XCTAssertEqual(labels(.poj, isHanjiFirst: false, isSpacePickEnabled: true), Labels(space: "soán", confirm: "hó"))
    }

    /// There Space may be the tone of the syllable first.
    func testSpacePick_inTPS_saysNothingOnSpace() {
        XCTAssertEqual(labels(.tps, isSpacePickEnabled: true), Labels(space: nil, confirm: "好"))
    }

    /// Space picks nothing in an address.
    func testSpacePick_inAnAddressField_changesNoLabel() {
        for field in [Keyboard.TextInputType.emailAddress, .url] {
            XCTAssertEqual(labels(.tl, isSpacePickEnabled: true, field: field), labels(.tl, isSpacePickEnabled: false))
        }
    }

    func testRoomBesideAShortRow_isBlank() {
        XCTAssertEqual(provider(.english).buttonText(for: .characterMargin("a")), "")
    }

    func testIdleKeys_sayNothingOfTheirOwn() {
        for isSpacePickEnabled in [false, true] {
            XCTAssertEqual(
                labels(.tl, isSpacePickEnabled: isSpacePickEnabled, isComposing: false),
                Labels(space: nil, confirm: nil),
            )
        }
    }
}
