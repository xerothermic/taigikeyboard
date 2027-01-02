@testable import TaigiKeyboard
import UIKit
import XCTest

/// Pins that no label of the one-handed callout is truncated in the docked key area, where its cells are narrowest:
/// 80% of the keyboard (`OneHandedMode.keyAreaSpan`), on the narrowest one that shows Split
/// (`SplitKeyboardTrigger.canOfferSplit`) and on a small iPhone.
final class OneHandedCalloutMetricsTests: XCTestCase {
    private typealias Metrics = OneHandedModeCallout.Metrics

    private let narrowestSplitKeyboard: CGFloat = 424
    private let smallestPhone: CGFloat = 375
    /// A 375 pt phone with its display zoomed, and an iPad's floating keyboard.
    private let narrowestKeyboard: CGFloat = 320
    private let labelKeys: [StringKey] = [
        .keyboardDismissKeyboard, .keyboardSplitKeyboard, .keyboardOneHandedLeft, .keyboardOneHandedRight,
    ]

    private func labels(_ language: DisplayLanguage) -> [String] {
        let resolver = StringResolver(language)
        return labelKeys.map { resolver.resolve($0) } + ErgonomicShapeChoice.keyboardChoices.map(\.name)
    }

    /// The room for a label in the callout of `cellCount` cells over the docked keys.
    private func labelRoom(cellCount: Int, keyboardWidth: CGFloat) -> CGFloat {
        let grid = OneHandedMode.left.keyAreaSpan(inWidth: keyboardWidth).width
            - 2 * (Metrics.edgeInset + Metrics.calloutPadding)
        let columns = CGFloat(OneHandedModeCallout.gridShape(cellCount: cellCount, availableWidth: grid).columns)
        return (grid - (columns - 1) * Metrics.cellSpacing) / columns - 2 * Metrics.cellHorizontalPadding
    }

    func testOneHandedCallout_splitShowsFrom424Points() {
        XCTAssertNotNil(SplitKeyboardLayout.manualGeometry(keyboardWidth: narrowestSplitKeyboard))
        XCTAssertNil(SplitKeyboardLayout.manualGeometry(keyboardWidth: narrowestSplitKeyboard - 1))
    }

    func testOneHandedCallout_labelsFitOverTheDockedKeysInEveryLanguageAndFont() {
        // With Split and without it; over an arc's keys the callout has the shapes and Dismiss alone.
        for (cellCount, keyboardWidth) in [
            (9, narrowestSplitKeyboard), (8, smallestPhone), (6, narrowestSplitKeyboard), (6, smallestPhone),
            (8, narrowestKeyboard), (6, narrowestKeyboard),
        ] {
            let room = labelRoom(cellCount: cellCount, keyboardWidth: keyboardWidth)
            for language in DisplayLanguage.productionLanguages {
                for fontType in FontType.allCases {
                    let font = KeyboardFonts.uiFont(for: fontType, size: Metrics.labelFontSize)
                    for label in labels(language) {
                        let width = ceil((label as NSString).size(withAttributes: [.font: font]).width)
                        XCTAssertLessThanOrEqual(
                            width * Metrics.minimumLabelScale, room,
                            "\(label) in \(fontType) in one of \(cellCount) cells over \(keyboardWidth) pt",
                        )
                    }
                }
            }
        }
    }
}
