// Candidate scroll row — LazyHStack + expand chevron in Taigi mode, `EnglishCandidateRow` in English mode.

import KeyboardKit
import SwiftUI

/// Horizontal candidate list plus the expand chevron, or the words of English mode. Empty suggestions
/// render a spacer. While a swipe is under way its words stand over them.
struct CandidateSuggestionsRow: View {
    let suggestions: [AutocompleteSuggestion]
    let selectedCandidateIndex: Int
    let onSuggestionTap: (AutocompleteSuggestion) -> Void
    let isHanjiFirst: Bool
    let candidateDisplayMode: CandidateDisplayMode
    let isTPSLayout: Bool
    let currentInputMode: InputMode

    @EnvironmentObject private var expandState: CandidateExpandState
    @Environment(\.candidateTheme) private var theme
    @Environment(\.leavesExpandSlotEmpty) private var leavesExpandSlotEmpty

    // Resolves the expand-chevron a11y label under the display-language picker (live-switch on read).
    @Environment(DisplayLanguageStore.self) private var lang

    var body: some View {
        HStack(spacing: 0) {
            if suggestions.isEmpty {
                Spacer()
            } else if currentInputMode == .english {
                EnglishCandidateRow(suggestions: suggestions, onSuggestionTap: onSuggestionTap)
            } else {
                taigiCandidateList

                if leavesExpandSlotEmpty {
                    Color.clear
                        .frame(width: Self.expandSlotWidth, height: theme.rowHeight)
                        .anchorPreference(key: CandidateExpandSlotKey.self, value: .bounds) { $0 }
                } else {
                    separator

                    Spacer()
                        .frame(width: 0)

                    expandChevronButton
                }
            }
        }
        .modifier(SwipePreviewOverlay())
    }

    private static let expandSlotWidth: CGFloat = 42
    private static let rowID = "candidate_row"

    private var taigiCandidateList: some View {
        // §42: whether any cell in the strip renders a subtitle — computed ONCE
        // per render here (not per cell) and passed down so single-line cells
        // only reserve the second line when the content actually has one
        // (mixed Hanji–Romanization Pairing lists keep rows aligned; Romanization Only / Hanji with Romanization / TPS content
        // is one line tall).
        let contentHasSubtitles = CandidateCellHelper.contentHasSubtitles(
            suggestions,
            isHanjiFirst: isHanjiFirst,
            isTPSLayout: isTPSLayout,
            candidateDisplayMode: candidateDisplayMode,
        )
        return ScrollView(.horizontal, showsIndicators: false) {
            ScrollViewReader { proxy in
                LazyHStack(spacing: CandidateViewModels.UI.buttonSpacing) {
                    ForEach(suggestions.indices, id: \.self) { index in
                        CandidateButtonView(
                            suggestion: suggestions[index],
                            isHanjiFirst: isHanjiFirst,
                            candidateDisplayMode: candidateDisplayMode,
                            contentHasSubtitles: contentHasSubtitles,
                            isTPSLayout: isTPSLayout,
                            isSelected: selectedCandidateIndex == index,
                            isFirstCandidate: index == 0,
                            onTap: onSuggestionTap,
                        )
                        .id("candidate_\(index)")
                    }
                }
                .padding(.horizontal, CandidateViewModels.Spacing.small)
                .id(Self.rowID)
                .onChange(of: selectedCandidateIndex) { _, newIndex in
                    if newIndex >= 0 {
                        let animationDuration = if #available(iOS 16.0, *) {
                            0.25
                        } else {
                            0.15
                        }
                        withAnimation(.easeInOut(duration: animationDuration)) {
                            // CROSS-PLATFORM INVARIANT — mirrors android .../candidates/CandidateStrip.kt reveal.
                            if newIndex == 0 {
                                // The first candidate is where a new list starts, padding included.
                                proxy.scrollTo(Self.rowID, anchor: .leading)
                            } else {
                                // Without an anchor the row scrolls only as far as it takes to show all of
                                // the candidate, so those in view stay where they are. One wider than the
                                // row shows its end, where Android shows its start.
                                proxy.scrollTo("candidate_\(newIndex)")
                            }
                        }
                    }
                }
            }
        }
        .scrollDisabled(false)
        .frame(maxHeight: .infinity)
    }

    /// Divider before the expand chevron: the theme's candidate text color when set (matches
    /// the expanded grid lines), else the system separator.
    // CROSS-PLATFORM INVARIANT — mirrors android .../smartbar/SmartbarView.kt applyDividerColor.
    private var separator: some View {
        Rectangle()
            .fill(theme.gridLineColor ?? CandidateViewModels.Colors.separatorColor)
            .frame(width: 1.0, height: 32)
    }

    private var expandChevronButton: some View {
        BarButton(action: { expandState.toggle() }) { isPressed in
            Image(latinSystemName: expandState.isExpanded ? "chevron.up" : "chevron.down")
                .font(KeyboardFonts.globalFont(size: 18))
                .foregroundColor(theme.primaryTextColor)
                .scaleEffect(1.2)
                .opacity(isPressed ? 0.5 : 1.0)
                .frame(width: Self.expandSlotWidth, height: theme.rowHeight)
        }
        .accessibilityLabel(lang.string(.keyboardExpandCandidates))
    }
}
