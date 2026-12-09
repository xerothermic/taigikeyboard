// One-handed mode UI: the toolbar keyboard button's long-press callout, the side panel in the docked gap
// and the layout that docks the candidate bar with the keys.

import KeyboardKit
import SwiftUI

/// Long-press callout of the toolbar keyboard button: Dismiss / Split / Left / Right (Dismiss /
/// Left / Right where Split is hidden). The docked side, or Split while the keys are split, is
/// highlighted; Dismiss never is. No Normal item: a tap on the toolbar button or the side panel's
/// restore button already returns to full width (or to the split keys, when Split is on). Mirrors Android `OneHandedMenuContent`, except that
/// Split also shows where the keys do not split by themselves: there it forces a split for this
/// screen size (`SplitKeyboardTrigger.ManualSplit`). It is hidden on a keyboard too narrow for two
/// 180 pt halves and a 64 pt gap (under 424 pt), where a tap could change nothing
/// (`SplitKeyboardTrigger.canOfferSplit(metrics:)`).
struct OneHandedModeCallout: View {
    let currentMode: OneHandedMode
    /// This page is one that splits (`CustomLayoutService.isSplittable(_:)`) and a tap can split
    /// this keyboard (`SplitKeyboardTrigger.canOfferSplit(metrics:)`).
    let showsSplit: Bool
    /// The keys are split now, by themselves or by hand, with no side docked.
    let isSplitActive: Bool
    /// Ergonomic layout experiment: the shape the keys are drawn in now; nil while it is off.
    var ergonomicShape: ErgonomicLayout.Shape?
    /// The key long-press callout style (theme key fill + key text), so both callouts look alike.
    let style: KeyboardCalloutStyle
    let onSelectMode: (OneHandedMode) -> Void
    let onToggleSplit: () -> Void
    let onSelectDismiss: () -> Void

    /// SF Symbol of the Split cell: a rectangle in two halves.
    static let splitSystemImageName = "rectangle.split.2x1"

    @Environment(DisplayLanguageStore.self) private var lang

    /// Ergonomic layout experiment (iOS only, not for upstream): the mode the cycling cell shows.
    /// Read once when the callout opens; each tap writes the next mode to the shared settings,
    /// which re-renders the keyboard (`TaigiKeyboardView` watches `UserDefaults`).
    @State private var ergonomicMode = SharedSettings.shared.ergonomicLayoutMode

    /// SF Symbol of the ergonomic layout cell.
    static let ergonomicSystemImageName = "scribble.variable"

    /// The Split and Left / Right cells' state, by `cells(showsSplit:isSplitActive:currentMode:ergonomicShape:)`.
    struct Cells: Equatable {
        /// Whether the Split cell is shown, and whether it is highlighted.
        var showsSplit: Bool
        var isSplitSelected: Bool
        /// The Left / Right cell highlighted; nil: neither.
        var selectedSide: OneHandedMode?
    }

    /// Ergonomic layout experiment: the fan split is already split and takes the whole width, so
    /// there it hides Split and highlights neither side (the stored one-handed side does not apply
    /// to it). Otherwise Split as the caller offers it and the current side highlighted.
    static func cells(
        showsSplit: Bool,
        isSplitActive: Bool,
        currentMode: OneHandedMode,
        ergonomicShape: ErgonomicLayout.Shape?,
    ) -> Cells {
        if ergonomicShape == .fanSplit {
            return Cells(showsSplit: false, isSplitSelected: false, selectedSide: nil)
        }
        return Cells(
            showsSplit: showsSplit,
            isSplitSelected: showsSplit && isSplitActive,
            selectedSide: currentMode == .off ? nil : currentMode,
        )
    }

    private var cells: Cells {
        Self.cells(
            showsSplit: showsSplit,
            isSplitActive: isSplitActive,
            currentMode: currentMode,
            ergonomicShape: ergonomicShape,
        )
    }

    var body: some View {
        HStack(spacing: 4) {
            cell(
                systemName: KeyboardToolbarAction.dismiss.systemImageName,
                label: lang.string(.keyboardDismissKeyboard),
                isSelected: false,
                action: onSelectDismiss,
            )
            if cells.showsSplit {
                cell(
                    systemName: Self.splitSystemImageName,
                    label: lang.string(.keyboardSplitKeyboard),
                    isSelected: cells.isSplitSelected,
                    action: onToggleSplit,
                )
            }
            modeCell(.left, systemName: KeyboardToolbarAction.left.systemImageName, labelKey: .keyboardOneHandedLeft)
            modeCell(.right, systemName: KeyboardToolbarAction.right.systemImageName, labelKey: .keyboardOneHandedRight)
            // Experiment: English label, no translation. Cycles Off, Smile, Fan, Arc, Auto.
            cell(
                systemName: Self.ergonomicSystemImageName,
                label: ergonomicMode.shortName,
                isSelected: ergonomicMode != .off,
                action: {
                    let next = ergonomicMode.next
                    ergonomicMode = next
                    SharedSettings.shared.ergonomicLayoutMode = next
                },
            )
        }
        .padding(6)
        .background(style.backgroundColor, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(lang.string(.keyboardOneHandedMode))
    }

    private func modeCell(_ mode: OneHandedMode, systemName: String, labelKey: StringKey) -> some View {
        cell(
            systemName: systemName,
            label: lang.string(labelKey),
            isSelected: cells.selectedSide == mode,
            action: { onSelectMode(mode) },
        )
    }

    private func cell(systemName: String, label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(latinSystemName: systemName)
                    .font(KeyboardFonts.globalFont(size: 22))
                    .fontWeight(.light)
                Text(label)
                    .font(KeyboardFonts.globalFont(size: 12))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundColor(isSelected ? .white : style.foregroundColor)
            .frame(minWidth: 56, minHeight: 56)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.accentColor : Color.clear),
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Buttons in the gap beside the docked keys: move the keys to the other edge, or restore full width.
/// Mirrors Android `OneHandedSidePanel`.
struct OneHandedSidePanel: View {
    let mode: OneHandedMode
    let onSwapSide: () -> Void
    let onRestore: () -> Void

    @Environment(\.candidateTheme) private var theme
    @Environment(DisplayLanguageStore.self) private var lang

    var body: some View {
        VStack(spacing: 24) {
            // The chevron points at the gap: that is where the keys move to.
            panelButton(
                systemName: mode == .left ? "chevron.right" : "chevron.left",
                label: lang.string(.keyboardOneHandedSwapSide),
                action: onSwapSide,
            )
            panelButton(
                systemName: "arrow.up.left.and.arrow.down.right",
                label: lang.string(.keyboardOneHandedOff),
                action: onRestore,
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func panelButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(latinSystemName: systemName)
                .font(KeyboardFonts.globalFont(size: 22))
                .foregroundColor(theme.primaryTextColor)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Docks its content to the key area of a one-handed keyboard, so the candidate bar and what hangs
/// off it line up with the docked keys and leave the side-panel column free. The layout itself
/// keeps the full offered width; `.off` lays the content out as if the layout were not there.
/// A `Layout`, not a `GeometryReader`: it takes its content's height, where a GeometryReader would
/// take all the height offered (the whole toolbar slot).
struct OneHandedDockLayout: Layout {
    let mode: OneHandedMode

    /// `.left` / `.right` are physical edges, like KeyboardKit's `Keyboard.DockEdge` cases the
    /// key rows dock to, so the layout never mirrors under a right-to-left layout direction
    /// (a `Layout` mirrors by default).
    static var layoutDirectionBehavior: LayoutDirectionBehavior {
        .fixed
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard mode != .off, let width = proposal.width, width.isFinite else {
            return fittingSize(of: subviews, proposal: proposal)
        }
        let span = mode.keyAreaSpan(inWidth: width)
        let content = fittingSize(
            of: subviews,
            proposal: ProposedViewSize(width: span.width, height: proposal.height),
        )
        return CGSize(width: width, height: content.height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let span = mode.keyAreaSpan(inWidth: bounds.width)
        let origin = CGPoint(x: bounds.minX + span.x, y: bounds.minY)
        let docked = ProposedViewSize(width: span.width, height: bounds.height)
        for subview in subviews {
            subview.place(at: origin, anchor: .topLeading, proposal: docked)
        }
    }

    private func fittingSize(of subviews: Subviews, proposal: ProposedViewSize) -> CGSize {
        var size = CGSize.zero
        for subview in subviews {
            let fit = subview.sizeThatFits(proposal)
            size.width = max(size.width, fit.width)
            size.height = max(size.height, fit.height)
        }
        return size
    }
}
