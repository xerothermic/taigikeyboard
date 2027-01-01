// English candidate row — words in cells of equal width, the one that Space writes highlighted.

import KeyboardKit
import SwiftUI

/// The strip of English mode. Which words it shows and what a cell stands for is `EnglishStrip`'s and
/// `EnglishAutocompleteService`'s; this draws them and passes a tap on.
///
/// The row is divided in three even for fewer words, so that a word stays where it is while the next
/// letters are typed.
struct EnglishCandidateRow: View {
    let suggestions: [AutocompleteSuggestion]
    let onSuggestionTap: (AutocompleteSuggestion) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.candidateViewStyle) private var style
    @Environment(\.candidateTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0 ..< max(suggestions.count, EnglishStrip.cellCount), id: \.self) { index in
                if index > 0 {
                    divider.opacity(isDividerShown(before: index) ? 1 : 0)
                }
                if suggestions.indices.contains(index) {
                    cell(suggestions[index])
                } else {
                    Color.clear
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func cell(_ suggestion: AutocompleteSuggestion) -> some View {
        let isHighlighted = Self.isHighlighted(suggestion)
        return BarButton(action: { onSuggestionTap(suggestion) }) { isPressed in
            Text(verbatim: suggestion.title)
                .font(KeyboardFonts.globalFont(size: theme.primaryFontSize * Self.letterScale))
                .foregroundColor(theme.primaryTextColor)
                .lineLimit(1)
                .minimumScaleFactor(Self.smallestScale)
                .padding(.horizontal, style.itemStyle.horizontalPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: style.itemStyle.cornerRadius ?? 8)
                        .fill(backgroundColor(isHighlighted: isHighlighted, isPressed: isPressed))
                        .padding(
                            .vertical,
                            CandidateButtonView.highlightInset(primaryFontSize: theme.primaryFontSize),
                        ),
                )
                .scaleEffect(isPressed ? 0.95 : 1.0)
        }
        .accessibilityLabel(Text(verbatim: suggestion.title))
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

    /// A line parts two words. A highlight has none beside it.
    private func isDividerShown(before index: Int) -> Bool {
        suggestions.indices.contains(index)
            && !Self.isHighlighted(suggestions[index - 1])
            && !Self.isHighlighted(suggestions[index])
    }

    /// Word dividers follow the candidate text like the Taigi grid lines.
    // CROSS-PLATFORM INVARIANT — mirrors android .../candidates/CandidateStrip.kt EnglishDivider.
    private var divider: some View {
        Rectangle()
            .fill(theme.gridLineColor ?? CandidateViewModels.Colors.separatorColor)
            .frame(width: 1.0, height: 32)
    }

    /// The highlight of the first Taigi candidate, which Space picks as well.
    private func backgroundColor(isHighlighted: Bool, isPressed: Bool) -> Color {
        style.itemStyle.resolvedBackgroundColor(
            for: colorScheme,
            isPressed: isPressed,
            isFirstCandidate: isHighlighted,
            isLiquidGlassEnabled: style.isLiquidGlassEnabled,
            firstCandidateThemeColor: theme.firstCandidateHighlightColor,
            pressedThemeColor: theme.pressedCandidateColor,
        )
    }

    private static func isHighlighted(_ suggestion: AutocompleteSuggestion) -> Bool {
        EnglishStrip.role(of: suggestion) == .chosen
    }

    /// Latin letters at the size of Hanji look too large. 17 pt at the default size, the system's body text.
    private static let letterScale: CGFloat = 0.85
    /// A word too long for its cell is drawn smaller rather than cut off.
    private static let smallestScale: CGFloat = 0.6
}
