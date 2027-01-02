# Case Handling (Uppercase/Lowercase)

> **Type**: Feature
> **Keywords**: `Case`, `Shift`, `CapsLock`, `transformInputCase`
> **Related**: ../engine/composing.md

---

## Summary

- Shift / caps-lock state: KeyboardKit on iOS, `CapsStateManager` on Android
- All case-letter math lives in the engine, so tone letters convert correctly (`á` → `Á`)

---

## Core Mechanism

```
User action (Shift / sentence start)
    ↓
Shift state (iOS: KeyboardKit keyboardCase; Android: CapsStateManager)
    ↓
transformInputCase (platform bridge → engine case_transform)
    ↓
Output character
```

iOS calls `RustEngineBridge.transformInputCase` from `ActionHandler+KeyActions.swift`; Android calls the `RustEngineBridge.transformInputCase` extension in `engine/CaseTransformBridge.kt`.

---

## Auto-Capitalization Setting

| Setting | Keyboard display | Sentence start output | Manual Shift | Caps Lock |
|---------|-----------------|----------------------|--------------|-----------|
| on | Uppercase at sentence start | Uppercase | Uppercase | Uppercase |
| off | Always lowercase | Lowercase | Uppercase | Uppercase |

iOS stores the setting in KeyboardKit's own `KeyboardSettings` (`isAutocapitalizationEnabled`). When it is off, `KeyboardViewController.setPreferredKeyboardCase()` resolves the preferred case to `.lowercased`, and `KeyboardViewController+Setup.swift` forces `keyboardCase` back to `.lowercased` on a settings sync; caps lock is kept in both. KeyboardKit still sets a capital itself when the keyboard has appeared and when another page turns back to the letters: `KeyboardViewController.takeBackUnaskedCapitals()` takes back every one that does not come from Shift. Android applies it in `CapsStateManager.updateCapsState()`.

Caps lock on iOS: two taps of Shift within half a second, with no other key between them. `ActionHandler.tryChangeKeyboardCase` counts them itself, because KeyboardKit takes its own start for a tap: the first one of a keyboard that has just come up would lock the capitals.

On iOS the capitals come when the finger goes down on Shift and stay until it lifts, whatever is typed meanwhile and whatever auto-capitalization asks for (`ActionHandler.isShiftPressed`); what one and two taps make of them is KeyboardKit's. A finger may also slide from Shift to a letter: [`layout.md`](layout.md) § Shift and the page keys under a finger. Android's Shift acts when the finger lifts or the next one comes down.

---

## Core Components

| Component | Location | Description |
|-----------|----------|-------------|
| Case-letter math (mode-independent upper/lower, full-upper, candidate raising, nasal-marker case adjust) | Rust `engine/phonetics/src/case_transform.rs` | Cross-platform canonical |
| iOS bridge | `Engine/RustEngineBridge+CaseTransform.swift` | Wraps `transformInputCase` |
| Android bridge | `engine/CaseTransformBridge.kt` | Superset: `transformInputCase` + `toneCase` (per-char op by `ToneCaseKind`, `KeyLabelCaseCache` key labels) |
| iOS shift / capslock state | KeyboardKit (managed) | Drives `LetterCase` value passed into bridge |
| Android shift / capslock state | `ime/text/CapsStateManager.kt` | Same role, calls bridge per keystroke |

Candidate case: the engine cases each candidate from the user's own raw input (`composing::continuous::recase_roman`), so the strip shows what was typed — candidates arrive cased on both platforms.
