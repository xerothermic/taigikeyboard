@testable import TaigiKeyboard
import XCTest

/// Holds the letters of a swipe under way to what the engine makes of them in the composition.
final class PojMarkerOptionsTests: XCTestCase {
    private func options(oo: Bool, nn: Bool, capitalMark: Bool) -> PojMarkerOptions {
        PojMarkerOptions(
            isDoubleTapOOEnabled: oo,
            isDoubleTapNNEnabled: nn,
            isNasalMarkerUppercaseEnabled: capitalMark,
        )
    }

    func testRendered_isWhatTheCompositionShows() {
        let readings = [
            "hoo", "khoann", "hoonn", "inn", "annoa", "anchoann", "sannhun", "hoohoo", "siunnhoo",
            "khoooo", "sannnga", "sannnng", "png", "taioan", "khng", "niau", "goa",
        ]
        // Generations no other test has, a new one for each word, so that the engine starts clean.
        var generation: UInt64 = 7_000_000
        for (oo, nn, capitalMark) in [
            (true, true, true), (true, true, false), (true, false, true), (true, false, false),
            (false, true, true), (false, true, false), (false, false, true), (false, false, false),
        ] {
            let options = options(oo: oo, nn: nn, capitalMark: capitalMark)
            let settings = StubEngineSettings(inputMode: .poj, pojMarkerOptions: options)
            for letterCase in [RustEngineBridge.CaseTransformLetterCase.lowercased, .uppercased, .capsLocked] {
                for reading in readings {
                    let letters = SwipeTypingText.cased(reading, as: letterCase)
                    generation += 1
                    let composition = RustEngineBridge.composingStart(letters, settings: settings, generation: generation)
                    XCTAssertEqual(options.rendered(letters), composition.displayText, "\(letters), \(options)")
                }
            }
        }
        _ = RustEngineBridge.composingReset(generation: generation)
    }

    func testRendered_hasTheMarks() {
        XCTAssertEqual(options(oo: true, nn: true, capitalMark: true).rendered("hoonn"), "ho\u{0358}\u{207F}")
        XCTAssertEqual(options(oo: true, nn: true, capitalMark: true).rendered("HOONN"), "HO\u{0358}\u{1D3A}")
        XCTAssertEqual(options(oo: false, nn: false, capitalMark: true).rendered("hoonn"), "hoonn")
    }
}
