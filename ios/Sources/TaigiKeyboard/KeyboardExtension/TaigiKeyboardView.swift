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
    /// Where the space bar reports its frame for the space-bar flick; nil where no flick is taken
    /// (the theme preview). Used only while the setting is on.
    var spaceFlickSurface: SpaceFlickSurface?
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
    /// Where the letter keys report their frames for swipe typing; nil where no swipe is taken
    /// (the theme preview). Used only while the Swipe Typing setting is on.
    var swipeSurface: SwipeTypingSurface?
    /// Ergonomic layout experiment (iOS only, not for upstream): the shape the controller resolved
    /// for this keyboard's size (`ErgonomicLayout.shape(for:keyboardWidth:screenSize:)`); nil while
    /// the setting is off, which leaves this view exactly as without the experiment.
    var ergonomicShape: ErgonomicLayout.Shape?
    /// Ergonomic layout experiment: a D + J gesture started on the normal keyboard's own keys
    /// (`ErgonomicShapeTrigger`); while it is active the ergonomic keys are drawn over them.
    @ObservedObject var ergonomicShapeSession: ErgonomicShapeSession

    @StateObject private var expandState = CandidateExpandState()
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
        spaceFlickSurface: SpaceFlickSurface? = nil,
        isSplitEligible: Bool = false,
        canOfferSplit: Bool = false,
        isSplit: Bool = false,
        onToggleSplitKeyboard: @escaping () -> Void = {},
        swipeSurface: SwipeTypingSurface? = nil,
        ergonomicShape: ErgonomicLayout.Shape? = nil,
        ergonomicShapeSession: ErgonomicShapeSession = ErgonomicShapeSession(),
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
        self.spaceFlickSurface = spaceFlickSurface
        self.isSplitEligible = isSplitEligible
        self.canOfferSplit = canOfferSplit
        self.isSplit = isSplit
        self.onToggleSplitKeyboard = onToggleSplitKeyboard
        self.swipeSurface = swipeSurface
        self.ergonomicShape = ergonomicShape
        self.ergonomicShapeSession = ergonomicShapeSession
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
    /// panel dock to right now (`settings.oneHandedMode` is the side the key rows dock to): full
    /// width under the emoji keyboard and the settings / layout / symbol panels, which are never
    /// docked, so no bar sits beside an empty corner above a full-width surface.
    private var effectiveOneHandedMode: OneHandedMode {
        // The ergonomic keys take the whole key area instead of a docked one, except the
        // one-hand arc, which docks like one-handed mode (and its candidate bar with it).
        if showsErgonomicKeys {
            guard let arcSide = ergonomicArcSide else { return .off }
            return arcSide.effective(isFullWidthSurfaceUp: panels.isFullWidthPanelOpen)
        }
        return settings.oneHandedMode.effective(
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
        // While typing the first candidate is always selected; idle has no selection.
        let selectedCandidateIndex = composingManager.isComposing ? 0 : -1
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

    /// The ergonomic layout experiment draws the letter, number and symbol pages' keys
    /// (`ErgonomicKeyboardView`) in place of the KeyboardKit rows, which stay laid out but hidden.
    /// The setting is read live as well, so turning it off hides the keys before the controller's
    /// re-render arrives.
    private var showsErgonomicKeys: Bool {
        ergonomicShape != nil
            && settings.ergonomicLayoutMode != .off
            && CustomLayoutService.isSplittable(keyboardContext.keyboardType)
    }

    /// Ergonomic layout experiment: a D + J gesture started on the normal keyboard draws the
    /// ergonomic keys over the (hidden, still touched) KeyboardKit keys.
    private var showsShapingFromNormal: Bool {
        !showsErgonomicKeys && ergonomicShapeSession.isActive
    }

    /// Ergonomic layout experiment: the D + J gesture may start on the normal keyboard's own keys:
    /// the experiment is off and the letter page is shown whole (not split, not docked).
    private var canShapeFromNormal: Bool {
        ergonomicShape == nil
            && settings.ergonomicLayoutMode == .off
            && keyboardContext.keyboardType == .alphabetic
            && !isSplit
            && settings.oneHandedMode == .off
    }

    /// The ergonomic shape the keys are drawn in now; nil while the KeyboardKit rows are shown.
    private var shownErgonomicShape: ErgonomicLayout.Shape? {
        showsErgonomicKeys ? ergonomicShape : nil
    }

    /// Ergonomic layout experiment: the side the one-hand arc is docked to while it is shown — the
    /// one-handed setting's side, the right hand while that is off; nil for every other shape.
    /// The one-hand menu's Left / Right cells and the side panel's swap button flip it.
    private var ergonomicArcSide: OneHandedMode? {
        guard showsErgonomicKeys, ergonomicShape == .oneHandArc else { return nil }
        return settings.oneHandedMode == .left ? .left : .right
    }

    /// This page is one that splits and a Split tap can split this keyboard: the one-handed
    /// callout offers Split only then (Android `canSplitCurrentMode` asks for a window that splits
    /// by itself; iOS can also force a split on a keyboard of 424 pt and up).
    private var canSplitCurrentPage: Bool {
        canOfferSplit && CustomLayoutService.isSplittable(keyboardContext.keyboardType)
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
            onSymbolInsert: { [controllerContext, unowned services] symbol in
                // Same route as an emoji: the toolbar stays reachable while
                // composing, so an active preedit commits with the symbol.
                if let handler = services.actionHandler as? ActionHandler {
                    handler.insertExternalText(symbol)
                } else {
                    controllerContext.textDocumentProxy.insertText(symbol)
                }
            },
            onOpenSettingsApp: { [unowned services] in
                services.actionHandler.handle(.settings)
            },
            // The one-hand arc shows its side as the docked one.
            oneHandedMode: ergonomicArcSide ?? settings.oneHandedMode,
            isSplitEligible: isSplitEligible,
            canSplitCurrentPage: canSplitCurrentPage,
            isSplitActive: canSplitCurrentPage && isSplit,
            ergonomicShape: shownErgonomicShape,
            effectiveOneHandedMode: effectiveOneHandedMode,
            oneHandedCalloutStyle: calloutStyle.themed(by: p.settings.colorSettings),
            onSelectOneHandedMode: { [keyboardContext, shownErgonomicShape] mode in
                panels.isOneHandedMenuExpanded = false
                // The fan split ignores the one-handed side: a side picked over it turns the
                // experiment off, so the keys dock to that side like ordinary one-handed mode.
                if shownErgonomicShape == .fanSplit, mode != .off {
                    SharedSettings.shared.ergonomicLayoutMode = .off
                }
                keyboardContext.selectOneHandedMode(mode)
            },
            onToggleSplitKeyboard: { [onToggleSplitKeyboard] in
                panels.isOneHandedMenuExpanded = false
                onToggleSplitKeyboard()
            },
            onSelectDismissKeyboard: { [keyboardContext, unowned services] in
                panels.closeAll()
                keyboardContext.selectDismissToolbarAction()
                services.actionHandler.handle(.dismissKeyboard)
            },
            onSelectErgonomicShape: { [keyboardContext] choice in
                panels.isOneHandedMenuExpanded = false
                Self.selectErgonomicShape(choice)
                keyboardContext.notifyDisplayChange()
            },
        )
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
        // Swipe typing (experimental): nil while the setting is off, so the keys measure nothing.
        let activeSwipeSurface = settings.isSwipeTypingEnabled ? swipeSurface : nil
        // The keys in D's and J's places for the D + J gesture, by what they type (any layout).
        let shapeRoles = Self.shapeTriggerRoles(layout.itemRows)
        // KeyboardKit 10: uses layout: and services: parameters
        return KeyboardView(
            layout: layout,
            services: services,
            buttonContent: { params in
                TaigiButtonContent(
                    action: params.item.action,
                    keyboardContext: keyboardContext,
                    standardContent: params.view,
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
                    Self.emojiAssetColorScheme(for: params.item.action, colors: p.settings.colorSettings)
                        ?? keyboardContext.colorScheme,
                )
            },
            buttonView: { params in
                let borderWidth = p.settings.keyBorderWidth
                // The key's whole touch area (insets included).
                let spaceBarFrame = SpaceBarFrameReporter(
                    isSpaceBar: activeFlickSurface != nil && params.item.action == .space,
                )
                // The key's whole touch area (insets included), so the letter keys tile each row.
                let swipeFrames = SwipeTypingKeyFrameReporter(
                    letter: activeSwipeSurface == nil ? nil : Self.swipeLetter(for: params.item.action),
                )
                // Under the ergonomic keys: laid out but neither drawn nor touched. Under a D + J
                // gesture started on them they keep their touches (the two fingers are theirs).
                let hidesKey = showsErgonomicKeys
                let isUndrawn = hidesKey || showsShapingFromNormal
                let shapeFrames = ErgonomicShapeKeyFrameReporter(
                    letter: Self.shapeTriggerRole(for: params.item.action, in: shapeRoles),
                )
                if borderWidth > 0, params.item.action != .none {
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
                    .modifier(swipeFrames)
                    .modifier(shapeFrames)
                    .opacity(isUndrawn ? 0 : 1)
                    .allowsHitTesting(!hidesKey)
                } else {
                    params.view
                        .modifier(spaceBarFrame)
                        .modifier(swipeFrames)
                        .modifier(shapeFrames)
                        .opacity(isUndrawn ? 0 : 1)
                        .allowsHitTesting(!hidesKey)
                }
            },
            collapsedView: { $0.view },
            emojiKeyboard: { _ in
                // KeyboardKit 10: ISEmojiView requires explicit height
                emojiKeyboardView()
                    .frame(height: layout.totalHeight)
            },
            toolbar: { params in
                // Unified CandidateView; English mode passes in KeyboardKit's default view.
                // One-handed: the bar (candidates and tool shortcuts alike) docks with the keys.
                OneHandedDockLayout(mode: effectiveOneHandedMode) {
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
                            if keyboardContext.performKeyboardToolbarAction() {
                                services.actionHandler.handle(.dismissKeyboard)
                            }
                        },
                        onKeyboardButtonLongPress: {
                            panels.closeAll()
                            expandState.collapse()
                            panels.isOneHandedMenuExpanded = true
                        },
                        currentInputMode: currentInputMode,
                        onInputModeChange: { newMode in
                            currentInputMode = newMode
                            settings.inputMode = newMode
                            panels.closeAll()
                        },
                        englishAutocompleteView: currentInputMode == .english ? AnyView(params.view) : nil,
                        isComposing: composingManager.isComposing,
                        isTPSLayout: isTPSLayout,
                    )
                    .environmentObject(expandState)
                    .candidateViewStyle(candidateStyle)
                }
            },
        )
        .keyboardButtonStyle { params in
            // The split keyboard's gap is a `.none` item: keep KeyboardKit's invisible style, or
            // the theme's shadow below would draw a key there.
            guard params.action != .none else { return params.standardStyle() }
            var style = params.standardStyle()
            style.keyboardFont = p.font.buttonKeyboardFont(for: params.action)
            style.cornerRadius = p.settings.keyCornerRadius

            // Per-theme key shadow, three-state (snapshot `keyShadowIntensity` is optional):
            //   nil → leave KK's standard button shadow (= HEAD; default + built-in themes).
            //   0   → explicit no shadow (a user theme whose shadow slider is at 0 → flat).
            //   >0  → explicit per-theme shadow of that point size.
            // The user-theme slider owns 0 = flat; the default theme must keep KK's standard
            // shadow, so its snapshot reports nil and we never touch `style.shadow`.
            // KK API: Keyboard.ButtonStyle.shadow / Keyboard.ButtonShadowStyle.noShadow.
            if let intensity = p.settings.keyShadowIntensity {
                style.shadow = intensity > 0
                    ? Keyboard.ButtonShadowStyle(color: .keyboardButtonShadow, size: intensity)
                    : .noShadow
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
            if let fill = Self.themedKeyFill(for: params.action, colors: colors, isPressed: params.isPressed) {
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
        // The ergonomic keys take the whole key area: no docking under them.
        .keyboardDockEdge(showsErgonomicKeys ? nil : settings.oneHandedMode.dockEdge)
        // Around the docked rows, so the frame is where the space bar really is.
        // No flick and no swipe over the ergonomic keys: the hidden rows' frames are not where
        // their keys are drawn.
        .modifier(SpaceFlickSurfaceHost(
            surface: activeFlickSurface,
            isPanelOpen: panels.isAnyOpen || expandState.isExpanded || showsErgonomicKeys,
        ))
        // Around the docked rows, so the frames are where the keys really are.
        .modifier(SwipeTypingSurfaceHost(
            surface: activeSwipeSurface,
            isPanelOpen: panels.isAnyOpen || expandState.isExpanded || showsErgonomicKeys,
        ))
        // Around the whole rows, like the swipe frames: where D and J are for the D + J gesture
        // on the normal keyboard.
        .modifier(ErgonomicShapeSessionHost(
            session: ergonomicShapeSession,
            isEligible: canShapeFromNormal && !(panels.isAnyOpen || expandState.isExpanded),
            triggerCharacters: Set(Self.shapeTriggerRoles(layout.itemRows).keys),
        ))
        .overlay {
            if showsErgonomicKeys, let ergonomicShape {
                ZStack {
                    ergonomicKeys(p: p, shape: ergonomicShape, isSwipeEnabled: activeSwipeSurface != nil
                        && !(panels.isAnyOpen || expandState.isExpanded))
                    // The one-hand arc leaves the other side free, like one-handed mode: the same
                    // side panel sits there. On top, so its buttons take their touches.
                    if let arcSide = ergonomicArcSide {
                        ergonomicArcSidePanel(side: arcSide)
                    }
                }
            } else if showsShapingFromNormal {
                ergonomicKeys(p: p, shape: .flat, isSwipeEnabled: false, live: ergonomicShapeSession.live)
            } else if effectiveOneHandedMode != .off {
                oneHandedSidePanel(mode: effectiveOneHandedMode)
            }
        }
    }

    /// The theme's fill for a key: the special-key fill for the function keys, the normal-key
    /// fill for letters and the space bar, the derived pressed fill while pressed; nil where the
    /// theme sets none (KeyboardKit's own fill stays). Shared by the KeyboardKit keys and the
    /// ergonomic layout experiment's keys.
    private static func themedKeyFill(
        for action: KeyboardAction,
        colors: KeyboardColorSettings,
        isPressed: Bool,
    ) -> Color? {
        let customFill: CodableColor? = switch action {
        case .backspace, .shift, .nextKeyboard, .keyboardType, .dismissKeyboard, .settings,
             .primary, .custom:
            colors.specialKeyFillColor
        case .character, .space:
            colors.normalKeyFillColor
        default:
            nil
        }
        guard let customFill else { return nil }
        return ((isPressed ? customFill.pressedKeyFill : nil) ?? customFill).color
    }

    /// Ergonomic layout experiment: the letter keys drawn bent and turned over the key area
    /// (`layout.totalHeight` high at the bottom, like the one-handed side panel), touches sent to
    /// the action handler with the gestures a KeyboardKit key sends. `live`: a D + J gesture
    /// started on the normal keyboard, which drives the keys.
    private func ergonomicKeys(
        p: RenderProviders,
        shape: ErgonomicLayout.Shape,
        isSwipeEnabled: Bool,
        live: ErgonomicShapeLive? = nil,
    ) -> some View {
        let colors = p.settings.colorSettings
        let insets = layout.itemRows.first?.first?.edgeInsets ?? EdgeInsets()
        let style = ErgonomicKeyboardView.KeyStyle(
            cornerRadius: p.settings.keyCornerRadius,
            borderWidth: p.settings.keyBorderWidth,
            borderColor: p.keyTextColor,
            shadowSize: p.settings.keyShadowIntensity,
            insets: insets,
        )
        func keys(external: ErgonomicKeyboardView.ExternalShaping?) -> ErgonomicKeyboardView {
            ErgonomicKeyboardView(
                rows: ErgonomicKeyboardView.entries(from: layout.itemRows),
                shape: shape,
                dockSide: ergonomicArcSide == .left ? .left : .right,
                style: style,
                themedFill: { action, isPressed in
                    Self.themedKeyFill(for: action, colors: colors, isPressed: isPressed)
                },
                label: { action in
                    AnyView(
                        TaigiButtonContent(
                            action: action,
                            keyboardContext: keyboardContext,
                            standardContent: ErgonomicKeyboardView.fallbackContent(
                                for: action,
                                keyboardCase: keyboardContext.keyboardCase,
                            ),
                            textProvider: p.text,
                            imageProvider: p.image,
                            fontProvider: p.font,
                            keyTextColor: p.keyTextColor,
                            inputMode: p.settings.inputMode,
                        )
                        .font(p.font.buttonKeyboardFont(for: action).font)
                        .foregroundColor(p.keyTextColor)
                        .environment(
                            \.colorScheme,
                            Self.emojiAssetColorScheme(for: action, colors: colors) ?? keyboardContext.colorScheme,
                        ),
                    )
                },
                onGesture: { [unowned services] gesture, action in
                    if let handler = services.actionHandler as? ActionHandler {
                        handler.handle(gesture, on: action)
                    } else if gesture == .release {
                        services.actionHandler.handle(action)
                    }
                },
                swipeSurface: settings.isSwipeTypingEnabled ? swipeSurface : nil,
                isSwipeEnabled: isSwipeEnabled,
                smileCurvature: SharedSettings.shared.ergonomicSmileCurvature,
                allowsShaping: keyboardContext.keyboardType == .alphabetic,
                onShapeEnded: { [keyboardContext] outcome in
                    Self.storeShape(outcome, shownShape: shape)
                    keyboardContext.notifyDisplayChange()
                },
                external: external,
            )
        }
        return GeometryReader { geo in
            Group {
                if let live {
                    ErgonomicLiveShaping(live: live) { external in keys(external: external) }
                } else {
                    keys(external: nil)
                }
            }
            .frame(width: geo.size.width, height: layout.totalHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    /// Ergonomic layout experiment: a shape picked in the callout (or the Settings picker): its
    /// mode, and the arc's hand as the one-handed side (`.off` for the others, so the normal
    /// keyboard is not left docked). Writes only changed values.
    static func selectErgonomicShape(_ choice: ErgonomicShapeChoice) {
        let settings = SharedSettings.shared
        if settings.oneHandedMode != choice.side {
            settings.oneHandedMode = choice.side
        }
        if settings.ergonomicLayoutMode != choice.mode {
            settings.ergonomicLayoutMode = choice.mode
        }
    }

    /// Ergonomic layout experiment: stores what the D + J gesture kept (`ErgonomicShapeGesture`):
    /// Normal turns the experiment off, the smile (and a curved fan) keeps its curvature, an arc stores its hand as
    /// the one-handed side (as the picker does; leaving an arc clears it). The mode is written
    /// only when the shape changes, so Auto stays Auto otherwise. `shownShape`: the shape the
    /// gesture started on, nil for the normal keyboard.
    static func storeShape(_ outcome: ErgonomicShapeGesture.Outcome, shownShape: ErgonomicLayout.Shape?) {
        let settings = SharedSettings.shared
        let choice = outcome.choice
        if let curvature = outcome.curvature {
            settings.ergonomicSmileCurvature = curvature
        }
        let isArc = choice.shape == .oneHandArc
        if isArc || choice == .normal || shownShape == .oneHandArc, settings.oneHandedMode != choice.side {
            settings.oneHandedMode = choice.side
        }
        if choice.shape != shownShape, settings.ergonomicLayoutMode != choice.mode {
            settings.ergonomicLayoutMode = choice.mode
        }
    }

    /// Ergonomic layout experiment: the one-handed side panel in the 20% the one-hand arc leaves
    /// free. Its chevron flips the arc to the other hand (the one-handed setting's side, which
    /// the arc follows; its keys swing over with the layout's spring); its restore button turns
    /// the experiment off, back to the full-width keyboard.
    private func ergonomicArcSidePanel(side: OneHandedMode) -> some View {
        GeometryReader { geo in
            OneHandedSidePanel(
                mode: side,
                onSwapSide: { keyboardContext.selectOneHandedMode(side.flipped) },
                onRestore: {
                    SharedSettings.shared.ergonomicLayoutMode = .off
                    keyboardContext.notifyDisplayChange()
                },
            )
            .frame(width: geo.size.width * (1 - OneHandedMode.keyAreaFraction), height: layout.totalHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side == .left ? .bottomTrailing : .bottomLeading)
        }
    }

    /// Side panel in the 20% gap KeyboardKit leaves beside the docked keys, key-area high: the gap
    /// beside the docked candidate bar above it stays empty.
    private func oneHandedSidePanel(mode: OneHandedMode) -> some View {
        GeometryReader { geo in
            OneHandedSidePanel(
                mode: mode,
                onSwapSide: { keyboardContext.selectOneHandedMode(mode.flipped) },
                onRestore: { keyboardContext.selectOneHandedMode(.off) },
            )
            .frame(width: geo.size.width * (1 - OneHandedMode.keyAreaFraction), height: layout.totalHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: mode == .left ? .bottomTrailing : .bottomLeading)
        }
    }

    /// Ergonomic layout experiment: the D + J gesture's keys by position, not by letter (the
    /// Taigi layouts type other letters there, or none: `ErgonomicShaping.triggerRoles`), keyed
    /// by the character they type.
    static func shapeTriggerRoles(_ itemRows: [[KeyboardLayoutItem]]) -> [String: String] {
        ErgonomicShaping.triggerRoles(typingRows: itemRows.map { row in
            row.compactMap { item -> String? in
                if case let .character(character) = item.action { return character }
                return nil
            }
        })
    }

    /// The D + J role (`ErgonomicShaping.triggerKeys`) of the key typing `action`, if any.
    private static func shapeTriggerRole(for action: KeyboardAction, in roles: [String: String]) -> String? {
        guard case let .character(character) = action else { return nil }
        return roles[character]
    }

    /// The letter a key contributes to a swipe; nil for every key that is not a basic Latin letter.
    private static func swipeLetter(for action: KeyboardAction) -> String? {
        guard case let .character(character) = action else { return nil }
        return SwipeTypingKeys.letter(forCharacter: character)
    }

    /// The colorScheme the emoji-switch key's content should render in, so KeyboardKit's
    /// `keyboardEmoji` template asset picks the variant matching the active theme's palette
    /// instead of the system appearance. Returns nil for non-emoji keys and for the
    /// default/adaptive theme (keyTextColor nil) — both keep the system colorScheme.
    /// Dark keyText ⇒ light-palette theme ⇒ `.light` (light asset variant); light keyText
    /// (e.g. Catppuccin) ⇒ `.dark` (dark variant, correctly tinted light on a dark keycap).
    private static func emojiAssetColorScheme(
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
