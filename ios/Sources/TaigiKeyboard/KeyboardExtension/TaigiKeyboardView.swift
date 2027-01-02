// Outermost SwiftUI view of the keyboard extension — candidate bar, the KeyboardKit keyboard,
// four overlays and the background. Live setting changes (colors / font size / borders) sync into
// @State via the UserDefaults didChange notification.

import KeyboardKit
import SwiftUI

struct TaigiKeyboardView: View {
    let settings: any KeyboardEnvironment
    let services: KeyboardServices
    let layout: KeyboardLayout
    let emojiKeyboardView: () -> AnyView
    let calloutStyle: KeyboardCalloutStyle

    @ObservedObject var autocompleteContext: AutocompleteContext
    @ObservedObject var keyboardContext: KeyboardContext
    let controllerContext: KeyboardControllerContext
    let composingManager: ComposingManager

    let onSuggestionTap: (AutocompleteSuggestion) -> Void
    let onTranslateToggle: () -> Void
    let onCandidateDisplayModeChange: (CandidateDisplayMode) -> Void
    var initialInputMode: InputMode?
    /// Which keyboard the theme preview shows, the GoodTaigi grid or the key rows; nil follows the setting.
    var showsGoodTaigi: Bool?
    /// Where the space bar reports its frame for the space-bar flick; nil where no flick is taken
    /// (the theme preview). Used only while the setting is on.
    var spaceFlickSurface: SpaceFlickSurface?
    /// Where the keys report their frames to the touch watchers; nil where nobody touches them (the theme
    /// preview). Likewise the key that a finger has slid to, which then looks pressed.
    var keyTouchSurface: KeyTouchSurface?
    /// The words of the swipe under way, which the strip shows; nil where nobody swipes (the theme preview).
    var swipePreview: SwipePreview?
    var keySlideTarget: KeySlideTarget?
    /// Whom the search for an emoji is with; nil where nobody types (the theme preview).
    var emojiSearchHandler: ActionHandler?
    /// The window splits by itself (`SplitKeyboardTrigger.State.isEligible`): the in-keyboard
    /// settings panel offers the Split Keyboard toggle only then.
    var isSplitEligible: Bool
    /// A Split tap can split this keyboard (`SplitKeyboardTrigger.State.canOfferSplit`), by itself
    /// or by hand: the one-handed callout offers Split only then.
    var canOfferSplit: Bool
    /// The rows are split now (`SplitKeyboardTrigger.State.geometry`), automatically or by hand;
    /// the split itself is baked into `layout`.
    var isSplit: Bool
    /// The callout's Split tap (`KeyboardViewController.toggleSplitKeyboard()`).
    let onToggleSplitKeyboard: () -> Void
    /// The GoodTaigi grid's held emoji key (`advanceToNextInputMode()`); nothing in the theme preview.
    let onNextKeyboard: () -> Void
    /// Ergonomic layouts (iOS only, not for upstream): how the settings have the keys on a keyboard of this size; nil:
    /// straight, as on the normal keyboard.
    var ergonomicForm: ErgonomicForm?
    /// Ergonomic layouts: the room the keys have together in straight rows, and on an arc.
    let ergonomicRoom: ErgonomicRoom
    /// Ergonomic layouts: the keys on their way from one form to another.
    @ObservedObject var ergonomicShapeSession: ErgonomicShapeSession
    /// Ergonomic layouts: a shape was picked in the keyboard button's callout.
    let onSelectErgonomicShape: (ErgonomicShapeChoice) -> Void
    /// Ergonomic layouts: KeyboardKit's callouts, which the bent keys open like its own.
    var calloutContext: KeyboardCalloutContext?

    @StateObject private var expandState = CandidateExpandState()
    @AppStorage("goodTaigi", store: SharedSettings.sharedUserDefaults) private var isGoodTaigiOn = false
    @State private var gridChoice = 0
    @State private var currentInputMode: InputMode
    @State private var panels = OverlayPanelState()
    // Re-render trigger for the settings-edit axis. A colorScheme change already comes through
    // `keyboardContext`, but a host-app color/theme edit leaves it untouched, so didChange bumps this.
    @State private var settingsRevision = 0
    // This extension process owns its own display-language store (the host is a separate process).
    // View-owned @State so paths that build TaigiKeyboardView directly (e.g. KeyboardPreviewPanel)
    // carry one; injected into the environment for the overlays to read.
    @State private var displayLanguageStore = DisplayLanguageStore()

    init(
        settings: any KeyboardEnvironment,
        services: KeyboardServices,
        layout: KeyboardLayout,
        emojiKeyboardView: @escaping () -> AnyView,
        calloutStyle: KeyboardCalloutStyle,
        autocompleteContext: AutocompleteContext,
        keyboardContext: KeyboardContext,
        controllerContext: KeyboardControllerContext,
        composingManager: ComposingManager,
        onSuggestionTap: @escaping (AutocompleteSuggestion) -> Void,
        onTranslateToggle: @escaping () -> Void,
        onCandidateDisplayModeChange: @escaping (CandidateDisplayMode) -> Void,
        initialInputMode: InputMode? = nil,
        showsGoodTaigi: Bool? = nil,
        spaceFlickSurface: SpaceFlickSurface? = nil,
        keyTouchSurface: KeyTouchSurface? = nil,
        swipePreview: SwipePreview? = nil,
        keySlideTarget: KeySlideTarget? = nil,
        emojiSearchHandler: ActionHandler? = nil,
        isSplitEligible: Bool = false,
        canOfferSplit: Bool = false,
        isSplit: Bool = false,
        onToggleSplitKeyboard: @escaping () -> Void = {},
        onNextKeyboard: @escaping () -> Void = {},
        ergonomicForm: ErgonomicForm? = nil,
        ergonomicRoom: ErgonomicRoom? = nil,
        ergonomicShapeSession: ErgonomicShapeSession = ErgonomicShapeSession(),
        onSelectErgonomicShape: @escaping (ErgonomicShapeChoice) -> Void = { _ in },
        calloutContext: KeyboardCalloutContext? = nil,
    ) {
        self.settings = settings
        self.services = services
        self.layout = layout
        self.emojiKeyboardView = emojiKeyboardView
        self.calloutStyle = calloutStyle
        self.autocompleteContext = autocompleteContext
        self.keyboardContext = keyboardContext
        self.controllerContext = controllerContext
        self.composingManager = composingManager
        self.onSuggestionTap = onSuggestionTap
        self.onTranslateToggle = onTranslateToggle
        self.onCandidateDisplayModeChange = onCandidateDisplayModeChange
        self.initialInputMode = initialInputMode
        self.showsGoodTaigi = showsGoodTaigi
        self.spaceFlickSurface = spaceFlickSurface
        self.keyTouchSurface = keyTouchSurface
        self.swipePreview = swipePreview
        self.keySlideTarget = keySlideTarget
        self.emojiSearchHandler = emojiSearchHandler
        self.isSplitEligible = isSplitEligible
        self.canOfferSplit = canOfferSplit
        self.isSplit = isSplit
        self.onToggleSplitKeyboard = onToggleSplitKeyboard
        self.onNextKeyboard = onNextKeyboard
        self.ergonomicForm = ergonomicForm
        self.ergonomicRoom = ergonomicRoom ?? ErgonomicRoom(straightHeight: layout.totalHeight)
        self.ergonomicShapeSession = ergonomicShapeSession
        self.onSelectErgonomicShape = onSelectErgonomicShape
        self.calloutContext = calloutContext
        _currentInputMode = State(initialValue: settings.inputMode)
    }

    /// Per-render-cycle cached settings and providers.
    /// Created once per body evaluation to avoid repeated UserDefaults reads.
    private struct RenderProviders {
        let settings: SettingsSnapshot
        let keyTextColor: Color
        let font: ButtonFontProvider
        let text: ButtonTextProvider
        let image: ButtonImageProvider

        init(
            keyboardContext: KeyboardContext,
            controllerContext: KeyboardControllerContext,
            settings: SettingsSnapshot,
        ) {
            self.settings = settings
            keyTextColor = settings.colorSettings.keyTextColor?.color ?? Color(.label)
            font = ButtonFontProvider(keyboardContext: keyboardContext, settings: settings)
            text = ButtonTextProvider(keyboardContext: keyboardContext, settings: settings)
            image = ButtonImageProvider(keyboardContext: keyboardContext, controllerContext: controllerContext)
        }
    }

    /// The side the candidate bar, the expanded candidates, the one-handed callout and the side
    /// panel dock to right now (`dockedSide` is the side the key rows dock to): full
    /// width under the emoji keyboard and the settings / layout / symbol panels, which are never
    /// docked, so no bar sits beside an empty corner above a full-width surface.
    private var effectiveOneHandedMode: OneHandedMode {
        dockedSide.effective(
            isFullWidthSurfaceUp: keyboardContext.keyboardType == .emojis || panels.isFullWidthPanelOpen,
        )
    }

    var body: some View {
        // Invalidation edge settingsRevision → body. Reading it inside body is what guarantees the
        // re-render; relying on "a @State write invalidates" alone is not a documented guarantee.
        // The `let _ =` declaration form is required — ViewBuilder rejects a bare `_ =` expression.
        let _ = settingsRevision
        // Resolved once from keyboardContext's colorScheme; all six color sinks read this one
        // `p.settings.colorSettings` so there is no duplicate resolution or split source.
        let p = RenderProviders(
            keyboardContext: keyboardContext,
            controllerContext: controllerContext,
            settings: settings.snapshot(for: keyboardContext.colorScheme),
        )
        let colors = p.settings.colorSettings

        let suggestions = autocompleteContext.suggestions
        let isHanjiFirst = keyboardContext.isHanjiFirst
        // Read beside the swap on the same live path: both come from SharedSettings via the
        // KeyboardContext extension, so a mode change re-renders exactly like a swap does.
        let candidateDisplayMode = keyboardContext.candidateDisplayMode
        // A flick can move the selection while composing.
        let selectedCandidateIndex = composingManager.isComposing ? (isGoodTaigiGridUp && suggestions.indices.contains(gridChoice) ? gridChoice : 0) : -1
        let theme = CandidateTheme.resolved(
            candidateTextSizeScale: p.settings.candidateTextSizeScale,
            colorSettings: colors,
        )
        let candidateStyle = Self.candidateStyle(
            for: keyboardContext,
            colorSettings: colors,
            height: theme.height,
        )
        // Liquid Glass only for an adaptive surface: any custom background (solid or
        // gradient) owns the whole keyboard + candidate-bar surface and paints it itself.
        let useLiquidGlassBg = keyboardContext.isLiquidGlassEnabled && colors.background == nil
        let isTPSLayout = p.settings.keyboardLayoutType == .tps

        keyboardWithOverlays(
            p: p,
            suggestions: suggestions,
            selectedCandidateIndex: selectedCandidateIndex,
            isHanjiFirst: isHanjiFirst,
            candidateDisplayMode: candidateDisplayMode,
            candidateStyle: candidateStyle,
            candidateTheme: theme,
            isTPSLayout: isTPSLayout,
        )
        .candidateTheme(theme)
        .keyboardToolbarStyle(
            Keyboard.ToolbarStyle(
                // Use Liquid Glass pass-through only when enabled AND
                // no custom background color is set; otherwise clear
                // so the external .background() color shows through.
                backgroundColor: useLiquidGlassBg
                    ? .white.opacity(0.001)
                    : .clear,
            ),
        )
        .keyboardViewStyle(
            // Always make KK's internal background transparent so our
            // external .background() controls the color consistently
            // in both the keyboard extension and the preview panel.
            KeyboardViewStyle(
                background: useLiquidGlassBg
                    ? .color(Color.white.opacity(0.001))
                    : .color(.clear),
            ),
        )
        .background {
            // The theme background paints ONE surface spanning the candidate bar down
            // to the keyboard bottom (the bar is made transparent in `candidateStyle`
            // for a gradient, and takes the same solid colour otherwise).
            if useLiquidGlassBg {
                Color.white.opacity(0.001)
            } else if let surface = colors.surface {
                ThemeBackgroundSurface(surface: surface).equatable()
            } else {
                Color.keyboardBackground
            }
        }
        // Publish the colorScheme used for theme resolution so child views still reading
        // @Environment(\.colorScheme) (CandidateView / CandidateButtonView) share its source.
        .environment(\.colorScheme, keyboardContext.colorScheme)
        // Publish the display-language store; overlays read it via @Environment and live-switch.
        // Applying it after the overlays are mounted still propagates (same path as colorScheme above).
        .environment(displayLanguageStore)
        .hidingScrollEdgeEffects()
        .onAppear {
            if initialInputMode == nil {
                SharedSettings.shared.migrateGoodTaigi(from: .standard)
                SharedSettings.shared.carryOverGoodTaigiSlots(named: displayLanguageStore.string(.layoutGoodTaigi))
                SharedSettings.shared.clearTypedGoodTaigiText()
            }
            if let mode = initialInputMode {
                currentInputMode = mode
            }
        }
        .onReceive(
            NotificationCenter.default
                .publisher(for: UserDefaults.didChangeNotification)
                .receive(on: DispatchQueue.main),
        ) { _ in
            // A host-app settings edit bumps settingsRevision to force a redraw; body re-resolves the
            // theme from the live colorScheme. Sizes / borders / shadows / font all come from
            // `settings.snapshot` (per-theme resolved) rather than separate @State mirrors.
            settingsRevision &+= 1
            // The input mode written outside the toolbar's own buttons (a space-bar flick): the
            // toolbar's selected mode follows. Not in the theme preview, which pins its own mode,
            // and not while the layout panel is open: a layout picked there is followed once the
            // panel closes (`onChange(of: panels.isLayoutExpanded)`), and no flick fires under a panel.
            if initialInputMode == nil, !panels.isLayoutExpanded, currentInputMode != settings.inputMode {
                currentInputMode = settings.inputMode
            }
            // Best-effort in-process language sync. Apple only contracts didChangeNotification for
            // writes from this process, so the reliable cross-process re-read is the overlay's
            // .onAppear. Idempotent: an unchanged language leaves the store's didSet inert.
            displayLanguageStore.syncFromSettings()
        }
    }

    /// This page is one that splits and a Split tap can split this keyboard: the one-handed
    /// callout offers Split only then (Android `canSplitCurrentMode` asks for a window that splits
    /// by itself; iOS can also force a split on a keyboard of 424 pt and up).
    private var canSplitCurrentPage: Bool {
        canOfferSplit && CustomLayoutService.isSplittable(keyboardContext.keyboardType)
    }

    private var goodTaigi: Bool {
        showsGoodTaigi ?? isGoodTaigiOn
    }

    /// The GoodTaigi grid takes the place of the key rows, which keep their height but draw no keys. An emoji is searched
    /// for with the letters of the rows: the grid writes into the text.
    private var isGoodTaigiGridUp: Bool {
        goodTaigi && !isSplit && emojiSearchHandler?.emojiSearch.isOpen != true
            && GoodTaigiKeys.showsGrid(for: keyboardContext.keyboardType, mode: currentInputMode)
    }

    /// The grid or the emoji keyboard shows in place of the key rows. KeyboardKit keeps the rows under the emoji
    /// keyboard too, transparent.
    private var areKeyRowsCovered: Bool {
        isGoodTaigiGridUp || keyboardContext.keyboardType == .emojis
    }

    /// This page is one whose rows can be split or bent, and nothing covers them.
    private var canBendCurrentPage: Bool {
        !areKeyRowsCovered && CustomLayoutService.isSplittable(keyboardContext.keyboardType)
    }

    /// The keys of this page stand in the shape of the settings, not in KeyboardKit's rows.
    private var showsErgonomicKeys: Bool {
        ergonomicForm != nil && canBendCurrentPage
    }

    /// Where the keys of this page belong; nil where they cannot bend from or to.
    private var keyForm: ErgonomicForm? {
        guard canBendCurrentPage else { return nil }
        return ergonomicForm ?? (isSplit || settings.oneHandedMode != .off ? nil : .straight)
    }

    /// The side the keys of this page dock to: an arc is on the side of its hand, and the other shapes take the whole
    /// width whatever the one-handed mode.
    private var dockedSide: OneHandedMode {
        guard showsErgonomicKeys else { return settings.oneHandedMode }
        return switch ergonomicForm?.arcSide {
        case .left: .left
        case .right: .right
        case nil: .off
        }
    }

    /// How far from the docked side the candidate bar and its overlays go at most: with an arc within a thumb's reach not
    /// much farther than its keys, or the first candidates would be out of reach of a right hand.
    private var dockReach: CGFloat {
        guard showsErgonomicKeys, isArcChosen else { return .infinity }
        return max(ergonomicRoom.arcReach, Self.leastBarWidth)
    }

    /// What the bar needs for its buttons (`ToolShortcutsToolbar`: 300 pt).
    private static let leastBarWidth: CGFloat = 320

    /// Writes the input mode and moves the view with it, so no frame shows the old one.
    func switchInputMode(to mode: InputMode) {
        // The theme editor's preview shows the Taigi keyboards only; its switch between them stands in the Taigi candidate row.
        guard showsGoodTaigi == nil || mode != .english else { return }
        currentInputMode = mode
        settings.inputMode = mode
    }

    // MARK: - Keyboard with Overlays

    /// Core keyboard + overlay panels + state change handlers.
    /// Extracted from body to reduce type-checker complexity.
    private func keyboardWithOverlays(
        p: RenderProviders,
        suggestions: [AutocompleteSuggestion],
        selectedCandidateIndex: Int,
        isHanjiFirst: Bool,
        candidateDisplayMode: CandidateDisplayMode,
        candidateStyle: CandidateView.Style,
        candidateTheme: CandidateTheme,
        isTPSLayout: Bool,
    ) -> some View {
        coreKeyboard(
            p: p,
            suggestions: suggestions,
            selectedCandidateIndex: selectedCandidateIndex,
            isHanjiFirst: isHanjiFirst,
            candidateDisplayMode: candidateDisplayMode,
            candidateStyle: candidateStyle,
            isTPSLayout: isTPSLayout,
        )
        .overlay(alignment: .bottom) {
            if isGoodTaigiGridUp {
                OneHandedDockLayout(mode: effectiveOneHandedMode) {
                    GoodTaigiGrid(parent: self, mode: currentInputMode, isFullWidth: SharedSettings.shared.isFullWidthPunctuation,
                                  left: effectiveOneHandedMode == .left, selection: $gridChoice)
                        .candidateViewStyle(candidateStyle)
                        .frame(height: keyAreaHeight)
                }
            }
        }
        .withKeyboardOverlays(
            panels: $panels,
            expandState: expandState,
            suggestions: suggestions,
            selectedCandidateIndex: selectedCandidateIndex,
            onSuggestionTap: onSuggestionTap,
            isHanjiFirst: isHanjiFirst,
            candidateDisplayMode: candidateDisplayMode,
            onTranslateToggle: onTranslateToggle,
            onCandidateDisplayModeChange: onCandidateDisplayModeChange,
            candidateStyle: candidateStyle,
            candidateTheme: candidateTheme,
            isTPSLayout: isTPSLayout,
            onSymbolInsert: { [controllerContext, weak services] symbol in
                guard let services else { return }
                // Same route as an emoji: the toolbar stays reachable while
                // composing, so an active preedit commits with the symbol.
                if let handler = services.actionHandler as? ActionHandler {
                    handler.insertExternalText(symbol)
                } else {
                    controllerContext.textDocumentProxy.insertText(symbol)
                }
            },
            onOpenSettingsApp: { [weak services] in
                services?.actionHandler.handle(.settings)
            },
            // One-handed mode takes precedence over the split keyboard: the layout is whole while
            // a side is docked (`SplitKeyboardTrigger.resolve`).
            oneHandedMode: dockedSide,
            isSplitEligible: isSplitEligible,
            canSplitCurrentPage: canSplitCurrentPage,
            isSplitActive: canSplitCurrentPage && isSplit,
            // The grid does not bend, and docks to either hand whatever shape the letter keys have.
            ergonomicShape: isGoodTaigiGridUp ? nil : ergonomicForm?.shape,
            offersErgonomicShapes: !isGoodTaigiGridUp,
            effectiveOneHandedMode: effectiveOneHandedMode,
            dockReach: dockReach,
            oneHandedCalloutStyle: calloutStyle.themed(by: p.settings.colorSettings),
            onSelectOneHandedMode: { [keyboardContext] mode in
                panels.isOneHandedMenuExpanded = false
                keyboardContext.selectOneHandedMode(mode)
            },
            onToggleSplitKeyboard: { [onToggleSplitKeyboard] in
                panels.isOneHandedMenuExpanded = false
                onToggleSplitKeyboard()
            },
            onSelectDismissKeyboard: { [keyboardContext, weak services] in
                guard let services else { return }
                panels.closeAll()
                keyboardContext.selectDismissToolbarAction()
                services.actionHandler.handle(.dismissKeyboard)
            },
            onSelectErgonomicShape: { [onSelectErgonomicShape] choice in
                panels.isOneHandedMenuExpanded = false
                onSelectErgonomicShape(choice)
            },
        )
        // The highlight and what Return commits both read `gridChoice`; a new list starts over.
        .onChange(of: goodTaigi ? suggestions.map(\.text) : []) { _, _ in
            gridChoice = 0
        }
        .onChange(of: expandState.isExpanded) { _, isExpanded in
            if isExpanded {
                panels.closeAll()
            }
        }
        .onChange(of: composingManager.isComposing) { _, isComposing in
            guard isComposing else { return }
            if panels.isSymbolExpanded {
                panels.isSymbolExpanded = false
            }
            if panels.isSettingsExpanded {
                panels.isSettingsExpanded = false
            }
        }
        // Picking a Tâi-lô / Pe̍h-ōe-jī or TPS custom layout in the layout panel switches the mode
        // (`SharedSettings.applyCustomLayout`); the toolbar follows it once the panel closes.
        .onChange(of: panels.isLayoutExpanded) { _, isExpanded in
            if !isExpanded, currentInputMode != settings.inputMode {
                currentInputMode = settings.inputMode
            }
        }
    }

    // MARK: - Core Keyboard View

    /// Builds the KeyboardView with button content, style, and toolbar.
    /// Extracted from body to reduce type-checker complexity.
    private func coreKeyboard(
        p: RenderProviders,
        suggestions: [AutocompleteSuggestion],
        selectedCandidateIndex: Int,
        isHanjiFirst: Bool,
        candidateDisplayMode: CandidateDisplayMode,
        candidateStyle: CandidateView.Style,
        isTPSLayout: Bool,
    ) -> some View {
        // The space bar measures itself only while the flick is on: nil with the setting off.
        let activeFlickSurface = settings.isSpaceFlickEnabled ? spaceFlickSurface : nil
        // Likewise the letters and what is around them, for those who read where the fingers come down.
        let isSwipeTypingEnabled = settings.isSwipeTypingEnabled
        let isTouchPage = keyTouchSurface != nil
            && KeyTouchSurface.isNeeded(
                inputMode: p.settings.inputMode,
                isSwipeTypingEnabled: isSwipeTypingEnabled,
                isEnglishInTaigiEnabled: settings.isEnglishInTaigiEnabled,
                isTaigiAutocorrectEnabled: settings.isTaigiAutocorrectEnabled,
            )
            && SwipeTypingKeys.isAllowed(
                inputMode: p.settings.inputMode,
                isAlphabeticPage: keyboardContext.keyboardType == .alphabetic,
                isPanelOpen: false,
            )
        // Keys that are on their way are drawn over these, which go on taking the touches (`ErgonomicDrawingView`). They
        // are as good as invisible: a view with an alpha below 0.01 takes none (`UIView.hitTest(_:with:)`).
        let keyOpacity = ergonomicShapeSession.phase == .still ? 1 : 0.011
        // KeyboardKit 10: uses layout: and services: parameters
        return KeyboardView(
            layout: showsErgonomicKeys || isArcCovered ? layoutOfOneCell : layout,
            services: services,
            buttonContent: { params in
                keyContent(for: params.item.action, standardContent: params.view, p: p)
            },
            buttonView: { params in
                let borderWidth = p.settings.keyBorderWidth
                // The key's whole touch area (insets included).
                let spaceBarFrame = SpaceBarFrameReporter(
                    isSpaceBar: activeFlickSurface != nil && params.item.action == .space,
                )
                // Likewise, so the keys tile each row.
                let touchedKey = TouchedKey(
                    action: params.item.action,
                    isOnTouchPage: isTouchPage,
                    isSwipeTypingEnabled: isSwipeTypingEnabled,
                    slideTarget: keySlideTarget,
                    calloutContext: calloutContext,
                )
                if let ergonomicForm, showsErgonomicKeys, params.item.action == .none {
                    ergonomicKeys(
                        in: ergonomicForm,
                        watchers: ErgonomicKeyWatchers()
                            .union(isTouchPage ? .touches : [])
                            .union(isTouchPage && isSwipeTypingEnabled ? .swipes : [])
                            .union(activeFlickSurface != nil ? .spaceFlick : []),
                        slideTarget: keySlideTarget,
                        p: p,
                    )
                    .opacity(keyOpacity)
                } else if areKeyRowsCovered {
                    // The rows hold their height and draw no key, because a key that is only transparent
                    // keeps its whole view tree in the extension's memory.
                    Color.clear.frame(height: params.item.size.height)
                } else if borderWidth > 0, !Self.isEmptyRoom(params.item.action) {
                    // Border follows the key text color (role-first → adaptive
                    // Color(.label) when the theme leaves keyTextColor nil), so the
                    // The Outlined family's outline stays visible on both light and adaptive-dark
                    // backgrounds (a hardcoded black border vanishes in dark mode).
                    params.view.overlay(
                        RoundedRectangle(cornerRadius: p.settings.keyCornerRadius)
                            .strokeBorder(p.keyTextColor, lineWidth: borderWidth)
                            .padding(params.item.edgeInsets),
                    )
                    .modifier(spaceBarFrame)
                    .modifier(touchedKey)
                    .opacity(keyOpacity)
                } else {
                    params.view
                        .modifier(spaceBarFrame)
                        .modifier(touchedKey)
                        .opacity(keyOpacity)
                }
            },
            collapsedView: { $0.view },
            emojiKeyboard: { _ in
                // KeyboardKit 10: ISEmojiView requires explicit height
                emojiKeyboardView()
                    .frame(height: keyAreaHeight)
            },
            toolbar: { _ in
                // The one candidate bar of all modes in place of KeyboardKit's toolbar.
                // One-handed: the bar (candidates and tool shortcuts alike) docks with the keys.
                OneHandedDockLayout(mode: effectiveOneHandedMode, reach: dockReach) {
                    CandidateView(
                        suggestions: suggestions,
                        selectedCandidateIndex: selectedCandidateIndex,
                        onSuggestionTap: onSuggestionTap,
                        isHanjiFirst: isHanjiFirst,
                        candidateDisplayMode: candidateDisplayMode,
                        onSettingsTap: {
                            let wasOpen = panels.isSettingsExpanded
                            panels.closeAll()
                            expandState.collapse()
                            if !wasOpen {
                                panels.isSettingsExpanded = true
                            }
                        },
                        onLayoutTap: {
                            let wasOpen = panels.isLayoutExpanded
                            panels.closeAll()
                            expandState.collapse()
                            if !wasOpen {
                                panels.isLayoutExpanded = true
                            }
                        },
                        onSymbolTap: {
                            let wasOpen = panels.isSymbolExpanded
                            panels.closeAll()
                            expandState.collapse()
                            if !wasOpen {
                                panels.isSymbolExpanded = true
                            }
                        },
                        keyboardToolbarAction: keyboardContext.keyboardToolbarAction,
                        onKeyboardButtonTap: {
                            panels.closeAll()
                            performToolbarButtonAction()
                        },
                        onKeyboardButtonLongPress: {
                            panels.closeAll()
                            expandState.collapse()
                            panels.isOneHandedMenuExpanded = true
                        },
                        currentInputMode: currentInputMode,
                        onInputModeChange: { newMode in
                            switchInputMode(to: newMode)
                            panels.closeAll()
                        },
                        isComposing: composingManager.isComposing,
                        isTPSLayout: isTPSLayout,
                    )
                    .environmentObject(expandState)
                    .environment(swipePreview)
                    .candidateViewStyle(candidateStyle)
                    .modifier(EmojiSearchCover(
                        search: emojiSearchHandler?.emojiSearch,
                        onPick: { emojiSearchHandler?.writeFoundEmoji($0, of: $1) },
                        onClose: { emojiSearchHandler?.leaveEmojiSearch() },
                    ))
                }
            },
        )
        .overlay(alignment: .bottom) {
            if ergonomicShapeSession.phase != .still {
                ErgonomicDrawingView(drawing: ergonomicShapeSession.drawing) { form in
                    ergonomicKeys(in: form, watchers: [], slideTarget: nil, p: p)
                }
            }
        }
        .keyboardButtonStyle { params in
            // Empty room keeps KeyboardKit's invisible style, or the theme's shadow below would draw a
            // key there.
            guard !Self.isEmptyRoom(params.action) else { return params.standardStyle() }
            // `台` and `ABC` of the GoodTaigi grid look like the `123` / `ABC` keys: KeyboardKit
            // fills a custom action as a letter key.
            var style = params.action.isGoodTaigiSwitch
                ? KeyboardAction.keyboardType(.alphabetic).standardButtonStyle(for: keyboardContext, isPressed: params.isPressed)
                : params.standardStyle()
            style.keyboardFont = p.font.buttonKeyboardFont(for: params.action)
            style.cornerRadius = p.settings.keyCornerRadius

            if let shadow = p.settings.themeKeyShadow {
                style.shadow = shadow
            }

            // Apply resolved theme colors (single source: the per-render snapshot).
            let colors = p.settings.colorSettings
            if let textColor = colors.keyTextColor?.color {
                style.foregroundColor = textColor
            }
            // Differentiate normal vs special key backgrounds.
            // Set both backgroundColor and background to cover KK10 rendering:
            // ButtonKey renders .background(style.background) on top of
            // .background(style.backgroundColor), so we must set both to
            // ensure the custom color shows regardless of which layer the
            // standard style populates. A pressed key takes the derived pressed fill
            // (KK API: Keyboard.ButtonStyleBuilderParams.isPressed).
            let customFill: CodableColor? = switch params.action {
            case .backspace, .shift, .nextKeyboard, .keyboardType, .dismissKeyboard, .settings,
                 .primary, .custom:
                colors.specialKeyFillColor
            case .character, .space:
                colors.normalKeyFillColor
            default:
                nil
            }
            if let customFill {
                let fill = ((params.isPressed ? customFill.pressedKeyFill : nil) ?? customFill).color
                style.backgroundColor = fill
                style.background = .color(fill)
            }
            return style
        }
        .keyboardCalloutActions(TaigiCallouts.taigiCalloutActions)
        .keyboardCalloutStyle(calloutStyle.themed(by: p.settings.colorSettings))
        // KeyboardKit docking narrows only the key rows to 80% and aligns them to the edge; the
        // toolbar slot stays full width, so `OneHandedDockLayout` docks the candidate bar inside it.
        // API: View.keyboardDockEdge(_:).
        .keyboardDockEdge(showsErgonomicKeys ? nil : settings.oneHandedMode.dockEdge)
        .modifier(EmojiSearchKeyPlace(isShown: keyboardContext.keyboardType == .emojis) { openEmojiSearch() })
        // Around the docked rows, so the frame is where the space bar really is.
        .modifier(SpaceFlickSurfaceHost(
            surface: activeFlickSurface,
            // The grid covers the space bar too, and its bottom row takes sideways drags itself.
            isPanelOpen: areKeysOutOfReach || isGoodTaigiGridUp,
        ))
        .modifier(KeyTouchSurfaceHost(surface: keyTouchSurface, isPanelOpen: areKeysOutOfReach || isGoodTaigiGridUp))
        .overlay {
            // The keys an arc leaves room beside may be anywhere while two fingers have them.
            if effectiveOneHandedMode != .off, ergonomicShapeSession.phase != .held {
                oneHandedSidePanel(mode: effectiveOneHandedMode)
            }
        }
        .onChange(of: keyForm, initial: true) { _, form in
            ergonomicShapeSession.settle(in: form)
        }
    }

    /// A panel or the expanded candidates are over the keys, or two fingers shape them.
    private var areKeysOutOfReach: Bool {
        panels.isAnyOpen || expandState.isExpanded || ergonomicShapeSession.phase == .held
    }

    private func openEmojiSearch() {
        panels.closeAll()
        expandState.collapse()
        emojiSearchHandler?.openEmojiSearch()
    }

    /// What a key shows, in KeyboardKit's rows or bent.
    private func keyContent(
        for action: KeyboardAction,
        standardContent: Keyboard.ButtonContent,
        p: RenderProviders,
    ) -> some View {
        TaigiButtonContent(
            action: action,
            keyboardContext: keyboardContext,
            standardContent: standardContent,
            textProvider: p.text,
            imageProvider: p.image,
            fontProvider: p.font,
            keyTextColor: p.keyTextColor,
            inputMode: p.settings.inputMode,
        )
        // The emoji-switch key renders KeyboardKit's `keyboardEmoji` TEMPLATE
        // asset, which ships a dark-luminosity variant selected by `\.colorScheme`.
        // Under a themed keyboard the variant must follow the THEME palette, not the
        // system appearance: a light theme in dark mode would otherwise pick the dark
        // (filled) variant and the dark keyText tint renders it as a black blob. Force
        // only this key's content scheme to the palette-matched value; every other key
        // keeps the system colorScheme (the keyboard-root environment, line ~172).
        .environment(
            \.colorScheme,
            Self.emojiAssetColorScheme(for: action, colors: p.settings.colorSettings) ?? keyboardContext.colorScheme,
        )
    }

    // MARK: - Ergonomic Keys (iOS only, not for upstream)

    /// The keys of the layout where `form` has them.
    private func ergonomicKeys(
        in form: ErgonomicForm,
        watchers: ErgonomicKeyWatchers,
        slideTarget: KeySlideTarget?,
        p: RenderProviders,
    ) -> some View {
        ErgonomicKeyboardView(
            page: ErgonomicPage(layout.itemRows),
            form: form,
            room: ergonomicRoom,
            watchers: watchers,
            slideTarget: slideTarget,
            services: services,
            keyboardContext: keyboardContext,
            calloutContext: calloutContext,
            outline: p.settings.keyBorderWidth > 0
                ? ErgonomicKeyOutline(
                    color: p.keyTextColor,
                    width: p.settings.keyBorderWidth,
                    cornerRadius: p.settings.keyCornerRadius,
                )
                : nil,
            content: { action in
                keyContent(for: action, standardContent: Keyboard.ButtonContent(action: action), p: p)
            },
        )
        .frame(height: keyAreaHeight)
    }

    /// A layout of one empty cell, as large as the bent keys together, in which these stand: KeyboardKit then puts its
    /// callouts above them as above its own keys. Made anew, because a copy of `layout` with other rows may still have the
    /// widths worked out for the old ones.
    private var layoutOfOneCell: KeyboardLayout {
        let size = KeyboardLayoutItem.Size(width: .available, height: keyAreaHeight)
        return KeyboardLayout(
            itemRows: [[KeyboardLayoutItem(action: .none, size: size)]],
            configuration: layout.configuration,
        )
    }

    /// The letter keys stand on an arc, whether they show or something else covers them, which docks to the arc's hand.
    private var isArcChosen: Bool {
        ergonomicForm?.arcSide != nil
    }

    /// The GoodTaigi grid or the emoji keyboard shows in place of an arc.
    private var isArcCovered: Bool {
        isArcChosen && areKeyRowsCovered
    }

    /// How high the keys are together. What shows in place of an arc is as high, so that the keyboard keeps its height.
    private var keyAreaHeight: CGFloat {
        guard let ergonomicForm, showsErgonomicKeys || isArcCovered else { return ergonomicRoom.straightHeight }
        return ergonomicForm.height(in: ergonomicRoom)
    }

    /// A tap on the toolbar's keyboard button (`KeyboardContext.performKeyboardToolbarAction()`). Where it docks the keys
    /// to a hand, an arc goes over to that hand; out of any other shape, and off the hand that the arc is on already, it
    /// brings the normal keyboard.
    private func performToolbarButtonAction() {
        if showsErgonomicKeys || isArcChosen,
           let side = keyboardContext.keyboardToolbarAction.tapResult(current: dockedSide)
        {
            if side == .off || showsErgonomicKeys && dockedSide == .off {
                SharedSettings.shared.selectErgonomicShape(.normal)
            }
            keyboardContext.selectOneHandedMode(side)
        } else if keyboardContext.performKeyboardToolbarAction() {
            services.actionHandler.handle(.dismissKeyboard)
        }
    }

    /// Side panel in the 20% gap KeyboardKit leaves beside the docked keys, key-area high: the gap
    /// beside the docked candidate bar above it stays empty. Beside an arc that ends sooner, it stands next to that.
    private func oneHandedSidePanel(mode: OneHandedMode) -> some View {
        GeometryReader { geo in
            let gap = geo.size.width * (1 - OneHandedMode.keyAreaFraction)
            let keys = mode.keyAreaSpan(inWidth: geo.size.width, reach: showsErgonomicKeys ? ergonomicRoom.arcReach : .infinity)
            OneHandedSidePanel(
                mode: mode,
                onSwapSide: {
                    if showsErgonomicKeys {
                        // The arc goes over, and the toolbar's button keeps its action, as with the callout's arcs.
                        SharedSettings.shared.oneHandedMode = mode.flipped
                        keyboardContext.notifyDisplayChange()
                    } else {
                        keyboardContext.selectOneHandedMode(mode.flipped)
                    }
                },
                onRestore: {
                    if isArcChosen {
                        SharedSettings.shared.selectErgonomicShape(.normal)
                    }
                    keyboardContext.selectOneHandedMode(.off)
                },
            )
            .frame(width: gap, height: keyAreaHeight)
            .padding(mode == .left ? .leading : .trailing, keys.width)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: mode == .left ? .bottomLeading : .bottomTrailing)
        }
    }

    /// Whether an item of the layout is drawn as no key: the split keyboard's gap, and the room beside a
    /// short row (`LayoutConverter`).
    private static func isEmptyRoom(_ action: KeyboardAction) -> Bool {
        action == .none || action.isCharacterMarginAction
    }

    /// The colorScheme the emoji-switch key's content should render in, so KeyboardKit's
    /// `keyboardEmoji` template asset picks the variant matching the active theme's palette
    /// instead of the system appearance. Returns nil for non-emoji keys and for the
    /// default/adaptive theme (keyTextColor nil) — both keep the system colorScheme.
    /// Dark keyText ⇒ light-palette theme ⇒ `.light` (light asset variant); light keyText
    /// (e.g. Catppuccin) ⇒ `.dark` (dark variant, correctly tinted light on a dark keycap).
    static func emojiAssetColorScheme(
        for action: KeyboardAction,
        colors: KeyboardColorSettings,
    ) -> ColorScheme? {
        guard action == .keyboardType(.emojis), let keyText = colors.keyTextColor else { return nil }
        return keyText.isDark ? .light : .dark
    }

    private static func candidateStyle(
        for context: KeyboardContext,
        colorSettings: KeyboardColorSettings,
        height: CGFloat,
    ) -> CandidateView.Style {
        var style = CandidateView.Style.adaptive(for: context)
        style.height = height
        // The candidate bar is the keyboard surface: a gradient / photo shows through (the
        // bar goes transparent so the root paint runs candidate→bottom as one fill); a
        // solid background colours the bar the same; adaptive keeps KeyboardKit's bar.
        switch colorSettings.background {
        case .gradient, .image:
            style.backgroundColor = .clear
        case let .solid(color):
            style.backgroundColor = color.color
        case nil:
            break
        }
        return style
    }
}

private extension View {
    /// Opts every SwiftUI `ScrollView` in the keyboard (candidate strip, expanded grid, toolbar
    /// overlays) out of the iOS 26+ scroll edge effect. On iOS 27 the system applied its soft
    /// blur to the top edge of the candidate strip and hid the Hanji line (#304); the keyboard
    /// pins no bars over its scroll views, so the effect never has anything to separate.
    @ViewBuilder
    func hidingScrollEdgeEffects() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
    }
}
