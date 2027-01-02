// One-handed mode UI: the toolbar keyboard button's long-press callout, the side panel in the docked gap
// and the layout that docks the candidate bar with the keys.

import KeyboardKit
import SwiftUI

/// Long-press callout of the toolbar keyboard button: Dismiss / Split / Left / Right (Dismiss /
/// Left / Right where Split is hidden) and after them, iOS only and not for upstream, the ergonomic layouts
/// (`cells(showsSplit:isSplitActive:currentMode:ergonomicShape:offersShapes:)`), all in one even grid
/// (`OneHandedCalloutGrid`).
/// What the keys are now is highlighted; Dismiss never is. Mirrors Android `OneHandedMenuContent`, except that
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
    /// Ergonomic layout experiment: the keys that show now are ones that bend.
    var offersShapes = true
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

    /// The callout's cells in reading order: Dismiss, Split and the hands, then (experiment) the shapes. Only the
    /// active choice is highlighted. Cells that could change nothing are hidden: Split where the
    /// caller does not offer it (too narrow, a page that does not split) and, like the hands,
    /// while an ergonomic shape is drawn (it takes the whole key area and ignores both; the arc's
    /// hands are the Left arc / Right arc cells), and the shapes over keys that do not bend, which
    /// `offersShapes` says. Else the shapes always show, the active one highlighted. Normal is the
    /// full-width keyboard: active with the experiment off, no hand docked and no split.
    static func cells(
        showsSplit: Bool,
        isSplitActive: Bool,
        currentMode: OneHandedMode,
        ergonomicShape: ErgonomicLayout.Shape?,
        offersShapes: Bool = true,
    ) -> [CellState] {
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
        guard offersShapes else { return top }
        return top + ErgonomicShapeChoice.keyboardChoices.map {
            CellState(cell: .shape($0), isSelected: $0 == activeShape)
        }
    }

    /// Rows and columns of the callout's grid.
    struct GridShape: Equatable {
        var rows: Int
        var columns: Int
    }

    /// Under this width (what the grid may take) the callout lays out in two columns.
    static let narrowGridWidth: CGFloat = 360

    /// The grid `cellCount` cells fill, `availableWidth` wide: one row of up to 2; 4 in 2 × 2;
    /// 3, 5 and 6 in 3 columns (2 under `narrowGridWidth`, a docked arc or a phone); 7 and more
    /// in 3 columns (7–9: 3 × 3). Two rows where `availableHeight` has no room for three: on a phone held
    /// sideways, or with low keys. Filled in reading order, a short last row centred.
    static func gridShape(
        cellCount: Int,
        availableWidth: CGFloat,
        availableHeight: CGFloat = .infinity,
    ) -> GridShape {
        guard cellCount > 0 else { return GridShape(rows: 0, columns: 0) }
        let columns: Int = if cellCount <= 2 {
            cellCount
        } else if cellCount == 4 {
            2
        } else if cellCount <= 6 {
            availableWidth < narrowGridWidth ? 2 : 3
        } else {
            3
        }
        let rows = (cellCount + columns - 1) / columns
        let height = CGFloat(rows) * (Metrics.cellMinHeight + Metrics.cellSpacing) - Metrics.cellSpacing
        // The callout's padding under the last row may be cut.
        if rows > 2, height > availableHeight + Metrics.calloutPadding {
            return GridShape(rows: 2, columns: (cellCount + 1) / 2)
        }
        return GridShape(rows: rows, columns: columns)
    }

    var body: some View {
        let cells = Self.cells(
            showsSplit: showsSplit,
            isSplitActive: isSplitActive,
            currentMode: currentMode,
            ergonomicShape: ergonomicShape,
            offersShapes: offersShapes,
        )
        OneHandedCalloutGrid(spacing: Metrics.cellSpacing, minimumCellWidth: Metrics.minimumCellWidth) {
            ForEach(cells, id: \.cell) { state in
                view(for: state)
            }
        }
        .padding(Metrics.calloutPadding)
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
                // Not fixed-size: where the cells do not fit the docked key area, the label shrinks
                // instead of pushing the callout off screen.
                Text(label)
                    .font(KeyboardFonts.globalFont(size: Metrics.labelFontSize))
                    .lineLimit(1)
                    .minimumScaleFactor(Metrics.minimumLabelScale)
            }
            .foregroundColor(isSelected ? .white : style.foregroundColor)
            .frame(maxWidth: .infinity, minHeight: Metrics.cellMinHeight)
            .padding(.horizontal, Metrics.cellHorizontalPadding)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.accentColor : Color.clear),
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The callout's fixed sizes. Its host insets it by `edgeInset` on each side of the width it
    /// is offered (the docked key area in one-handed mode), so it never reaches the screen edge.
    enum Metrics {
        static let labelFontSize: CGFloat = 12
        /// The smallest a label shrinks to before it is truncated.
        static let minimumLabelScale: CGFloat = 0.55
        static let cellMinHeight: CGFloat = 56
        /// With `cellHorizontalPadding` on both sides of the label.
        static let minimumCellWidth: CGFloat = 68
        static let cellHorizontalPadding: CGFloat = 4
        static let cellSpacing: CGFloat = 4
        static let calloutPadding: CGFloat = 6
        static let edgeInset: CGFloat = 8
    }
}

/// The callout's cells as an even grid (`OneHandedModeCallout.gridShape`), filled in reading order from the
/// top left, a short last row centred. The cells are all as wide as the widest label wants, `minimumCellWidth`
/// or more, and no wider than the width offered allows, so the grid fits the docked key area too.
struct OneHandedCalloutGrid: Layout {
    var spacing: CGFloat
    var minimumCellWidth: CGFloat

    private struct Metrics {
        var shape: OneHandedModeCallout.GridShape
        var cellSize: CGSize
        var size: CGSize
    }

    private func metrics(proposal: ProposedViewSize, subviews: Subviews) -> Metrics {
        let available = proposal.width ?? .infinity
        let shape = OneHandedModeCallout.gridShape(
            cellCount: subviews.count,
            availableWidth: available,
            availableHeight: proposal.height ?? .infinity,
        )
        guard shape.columns > 0 else {
            return Metrics(shape: shape, cellSize: .zero, size: .zero)
        }
        let columns = CGFloat(shape.columns)
        let rows = CGFloat(shape.rows)
        let wanted = subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(minimumCellWidth, max)
        let cellWidth = max(1, min(wanted, (available - spacing * (columns - 1)) / columns))
        let cellHeight = subviews
            .map { $0.sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height }
            .max() ?? 0
        return Metrics(
            shape: shape,
            cellSize: CGSize(width: cellWidth, height: cellHeight),
            size: CGSize(
                width: columns * cellWidth + spacing * (columns - 1),
                height: rows * cellHeight + spacing * (rows - 1),
            ),
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        metrics(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        // The proposal, not `bounds`: the grid's own (narrower) width would pick another shape.
        let grid = metrics(proposal: proposal, subviews: subviews)
        let columns = grid.shape.columns
        guard columns > 0 else { return }
        let step = CGSize(width: grid.cellSize.width + spacing, height: grid.cellSize.height + spacing)
        let cellProposal = ProposedViewSize(grid.cellSize)
        for (index, subview) in subviews.enumerated() {
            let row = index / columns
            let column = index % columns
            let inRow = min(columns, subviews.count - row * columns)
            let inset = CGFloat(columns - inRow) * step.width / 2
            subview.place(
                at: CGPoint(
                    x: bounds.minX + inset + CGFloat(column) * step.width,
                    y: bounds.minY + CGFloat(row) * step.height,
                ),
                anchor: .topLeading,
                proposal: cellProposal,
            )
        }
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
///
/// `.left` / `.right` are the leading / trailing edge, like KeyboardKit's `Keyboard.DockEdge` the
/// key rows dock to and the side panel's alignment: the layout keeps SwiftUI's default
/// `layoutDirectionBehavior` (it mirrors), so under a right-to-left layout direction the bar
/// still sits over the keys.
struct OneHandedDockLayout: Layout {
    let mode: OneHandedMode
    /// How far from the edge it goes at most (`OneHandedMode.keyAreaSpan(inWidth:reach:)`).
    var reach: CGFloat = .infinity

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard mode != .off, let width = proposal.width, width.isFinite else {
            return fittingSize(of: subviews, proposal: proposal)
        }
        let span = mode.keyAreaSpan(inWidth: width, reach: reach)
        let content = fittingSize(
            of: subviews,
            proposal: ProposedViewSize(width: span.width, height: proposal.height),
        )
        return CGSize(width: width, height: content.height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let span = mode.keyAreaSpan(inWidth: bounds.width, reach: reach)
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
