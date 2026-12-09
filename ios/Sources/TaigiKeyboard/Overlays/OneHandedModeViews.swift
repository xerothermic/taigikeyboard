// One-handed mode UI: the toolbar keyboard button's long-press callout, the side panel in the docked gap
// and the layout that docks the candidate bar with the keys.

import KeyboardKit
import SwiftUI

/// Long-press callout of the toolbar keyboard button: Dismiss / Split / Left / Right (Dismiss /
/// Left / Right where Split is hidden), and in the ergonomic layout experiment a second row of
/// shapes (`cellRows(showsSplit:isSplitActive:currentMode:ergonomicShape:)`). The docked side, or Split while the keys are split, is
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
    /// Ergonomic layout experiment: a shape cell was tapped.
    var onSelectShape: (ErgonomicShapeChoice) -> Void = { _ in }

    /// SF Symbol of the Split cell: a rectangle in two halves.
    static let splitSystemImageName = "rectangle.split.2x1"

    @Environment(DisplayLanguageStore.self) private var lang

    /// One cell of the callout.
    enum Cell: Hashable {
        case dismiss
        case split
        case hand(OneHandedMode)
        /// Ergonomic layout experiment: one of `ErgonomicShapeChoice.keyboardChoices`.
        case shape(ErgonomicShapeChoice)
    }

    struct CellState: Hashable {
        var cell: Cell
        var isSelected: Bool
    }

    /// The callout's rows: Dismiss, Split and the hands, then (experiment) the shapes. Only the
    /// active choice is highlighted. Cells that could change nothing are hidden: Split where the
    /// caller does not offer it (too narrow, a page that does not split) and, like the hands,
    /// while an ergonomic shape is drawn (it takes the whole key area and ignores both; the arc's
    /// hands are the Left arc / Right arc cells). The shapes always show, the active one
    /// highlighted. Normal is the full-width keyboard: active with the experiment off, no hand
    /// docked and no split.
    static func cellRows(
        showsSplit: Bool,
        isSplitActive: Bool,
        currentMode: OneHandedMode,
        ergonomicShape: ErgonomicLayout.Shape?,
    ) -> [[CellState]] {
        var top = [CellState(cell: .dismiss, isSelected: false)]
        let activeShape: ErgonomicShapeChoice?
        switch ergonomicShape {
        case nil, .flat:
            if showsSplit {
                top.append(CellState(cell: .split, isSelected: isSplitActive))
            }
            top.append(CellState(cell: .hand(.left), isSelected: currentMode == .left))
            top.append(CellState(cell: .hand(.right), isSelected: currentMode == .right))
            activeShape = currentMode == .off && !(showsSplit && isSplitActive) ? .normal : nil
        case .smile:
            activeShape = .smile
        case .fanSplit:
            activeShape = .fanSplit
        case .oneHandArc:
            activeShape = currentMode == .left ? .leftArc : .rightArc
        }
        let shapes = ErgonomicShapeChoice.keyboardChoices.map {
            CellState(cell: .shape($0), isSelected: $0 == activeShape)
        }
        return [top, shapes]
    }

    var body: some View {
        let rows = Self.cellRows(
            showsSplit: showsSplit,
            isSplitActive: isSplitActive,
            currentMode: currentMode,
            ergonomicShape: ergonomicShape,
        )
        VStack(alignment: .trailing, spacing: 4) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(row, id: \.cell) { state in
                        view(for: state)
                    }
                }
            }
        }
        .padding(6)
        .background(style.backgroundColor, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(lang.string(.keyboardOneHandedMode))
    }

    @ViewBuilder
    private func view(for state: CellState) -> some View {
        switch state.cell {
        case .dismiss:
            cell(
                systemName: KeyboardToolbarAction.dismiss.systemImageName,
                label: lang.string(.keyboardDismissKeyboard),
                isSelected: false,
                action: onSelectDismiss,
            )
        case .split:
            cell(
                systemName: Self.splitSystemImageName,
                label: lang.string(.keyboardSplitKeyboard),
                isSelected: state.isSelected,
                action: onToggleSplit,
            )
        case let .hand(mode):
            cell(
                systemName: mode == .left
                    ? KeyboardToolbarAction.left.systemImageName
                    : KeyboardToolbarAction.right.systemImageName,
                label: lang.string(mode == .left ? .keyboardOneHandedLeft : .keyboardOneHandedRight),
                isSelected: state.isSelected,
                action: { onSelectMode(mode) },
            )
        case let .shape(choice):
            // Experiment: English labels, no translation.
            cell(
                systemName: choice.systemImageName,
                label: choice.name,
                isSelected: state.isSelected,
                action: { onSelectShape(choice) },
            )
        }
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
                    .minimumScaleFactor(0.6)
            }
            .foregroundColor(isSelected ? .white : style.foregroundColor)
            // Up to 60 pt wide, narrower (label shrinking) where five cells would not fit.
            .frame(minWidth: 40, maxWidth: 60, minHeight: 52)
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
