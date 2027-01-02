# iOS ergonomic layouts — design

> **Type**: Reference
> **Keywords**: `ergonomic layout`, `smile`, `fan split`, `one-hand arc`, `D + J`, `ErgonomicLayout`, `ErgonomicKeyboardView`, `BentKeys`, `experimental`
> **Status**: Experiment, iOS only, not for upstream; off by default (Settings: Ergonomic layout). Names are English only.
> **Related**: ios-swipe-typing.md, ios-english-typing.md, ../engine/touch.md (how touches are read), ../contributing/ios-guidelines.md

---

## Summary

- The rows of the keyboard can be bent to where thumbs reach: a curve, a half for each hand, or an arc around one thumb. Every page bends, the digits and symbols too, and the keyboard keeps its height.
- Only the places of the keys change. What a key types, its looks, pop-up, accents, repeating and sounds are those of the normal keyboard; so are swipes, autocorrection and the space bar's caret.
- Swipes and typed letters are read on the **straight** keyboard of the same rows: a finger at some place of a turned key counts as one at the same place of the straight key. The reader learned from straight keyboards and is not told of the shape.

## Shapes

| Name | What it does | Measures (`ErgonomicLayout`) |
| --- | --- | --- |
| Normal | The straight rows, drawn by KeyboardKit | — |
| Smile | Every row rises toward both edges, a lower row a little more | 6 to 10 pt at the edges (2 % of the width), times a curvature from 0 to 3, 1 by default |
| Fan split | A half for each thumb, its rows turned toward it, 8 pt between the halves. The space bar and, where a row has an odd number of keys, the middle key are there twice | turned by 10°, bowed by a third of the smile's curvature, by two thirds of its usual bow at most |
| Left arc, Right arc | The keys stand on arcs around the thumb of one hand and take 80 % of the width; the side panel of one-handed mode takes the rest | 22° of arc |
| Auto (Settings only) | The arc on a large screen held upright (short side of 600 pt or more, keyboard under 700 pt), the fan on any other keyboard of 600 pt or more, else the smile | — |

The arc is one-handed mode with bent rows: it has the same side panel, and `oneHandedMode` says which hand.

## Choosing one

- **Settings**, **Ergonomic layout**.
- **Long press on the keyboard button**: a grid of equal cells with Hide Keyboard, the split or one-handed choices where they apply, and the five shapes, the present one marked.
- **Hold D and J** for 0.25 s on a letter page, or whatever keys have their places in the row (`ErgonomicShaping.triggerRoles`). Neither types. The keys then follow both fingers, a badge names what a lift keeps, and a tick is felt when that changes:

| Fingers | Keys |
| --- | --- |
| both up, both down | a deeper curve, a flatter one; flat is Normal |
| apart | into the fan |
| together | back, and 32 pt further into Normal |
| D alone to the left, J alone to the right | into the arc of that hand; a lift past half the way keeps it |
| still | nothing changes |

A move of up to 12 pt counts as none. Two fingers that only overlap in fast typing type their letters: the first key waits for the other finger's verdict (`Actions/ShapingPair.swift`) and is written in its turn.

A picked shape ends a split chosen by hand, and the other way round.

## Parts

| Piece | File (`ios/Sources/TaigiKeyboard/`) | Role |
| --- | --- | --- |
| `ErgonomicLayout`, `ErgonomicShaping`, `ErgonomicShapeGesture` | `Layout/ErgonomicLayout.swift` | Pure geometry: each key's middle, size and turn for a shape; what two fingers do to it |
| `ErgonomicForm`, `ErgonomicPage` | `Layout/` | What the keys stand in now, between two shapes as well; the rows of a KeyboardKit layout as that geometry takes them |
| `ErgonomicShapeTracker` | `Layout/ErgonomicShapeHold.swift` | The two fingers from touch-down to lift |
| `ErgonomicShapeTrigger` | `KeyboardExtension/` | A gesture recogniser that only watches, like those of swipes and the space bar |
| `ErgonomicShapeSession` | `KeyboardExtension/` | What the view draws: still, held, or settling in the kept shape |
| `ErgonomicKeyboardView` | `KeyboardExtension/` | Draws the page (below) |
| `BentKeys` | `Input/SwipeTyping/` | From a bent page to the straight one |

## Drawing

KeyboardKit lays keys out in rows only. `TaigiKeyboardView` therefore gives it a layout of one empty cell as high as the whole keyboard, and `ErgonomicKeyboardView` fills that cell with the same finished keys (`View.keyboardButton(for:…)`, KeyboardKit 11.3.2), each at its place and turned about its middle. KeyboardKit's own container stays around it, so the toolbar, pop-ups, accents and emoji panel are the same.

- A key's pop-up is drawn upright: KeyboardKit takes the frame of a key for it, and for a turned key gets the upright one around the same middle (`ErgonomicKey.fitCallout`).
- KeyboardKit reports a finger's way in the coordinates of its key. `TurnedKeyActionHandler` hands it on as it is on the screen, for the cells of a long press, the slide from Backspace and the caret.
- The gaps that open between bent rows belong to the nearest key, up to 12 pt (`ErgonomicLayout.reaches`).
- While two fingers shape the keys and until these have settled, no swipe starts and nothing is measured.
- With no shape set, KeyboardKit draws the keyboard as before and none of this runs. Only the recogniser watches on, and it takes hold of nothing unless two fingers rest on the two keys of a letter page.

## Reading touches

`BentKeys` holds every key of the page twice: where it is drawn and where the straight keyboard has it.

- A **tap** is read at its place on the straight key.
- A **swipe** is carried over sample by sample. On a key the place is that on the key; between keys it is blended from the keys around it, so the path does not jump. Crossing the fan's gap it goes straight on.
- A letter drawn twice (`G` or `V` of the fan, depending on the layout) is one key on the straight keyboard: a tap on either copy counts there, and a swipe from one copy to the other passes over that key once.
- The space bar's caret drag and flick know a turned bar as eight upright pieces (`ErgonomicLayout.slices`), a touch area being a rectangle in `SpaceFlickSurface`.

### Measured

Recorded swipes redrawn on the bent keys of a keyboard of 466 × 260 pt, and read by the engine as it ships: the same movement over other key places, not how people swipe on a curve. The right word first / among the first four, in percent:

| Keys | English, How We Swipe (3,640) | English, FUTO (966) | Tâi-lô, made from English swipes (4,032) |
| --- | --- | --- | --- |
| straight | 93.7 / 96.8 | 91.0 / 94.6 | 92.8 / 99.1 |
| Smile | 93.5 / 96.8 | 91.0 / 94.5 | 92.6 / 99.1 |
| Smile, three times as deep | 93.4 / 96.9 | — | 92.4 / 99.1 |
| Fan split | 92.3 / 97.0 | 87.5 / 94.2 | 90.4 / 98.4 |
| Right arc | 92.7 / 96.5 | 90.2 / 94.1 | 91.1 / 98.5 |

## Tests

`BentKeysTests`, `ErgonomicLayoutTests`, `ErgonomicFormTests`, `ErgonomicShapeHoldTests` (pure), `ErgonomicShapeTriggerTests`, `ErgonomicShapeSessionTests`, `ActionHandlerShapingTests`, `ErgonomicShapeSettingsTests`, `ErgonomicKeyboardTests`, and `ErgonomicKeyboardOnScreenTests`: the real keyboard in a window, where the picture shows that the keys are drawn where touches are read for them, and fingers sent the way the system sends them (`RealFingers`) tap, press, swipe and shape them.

## Known limits

- One finger swipes at a time: a word swiped with both thumbs at once is read as two swipes.
- The fan reads swipes less well than the other shapes, those across its gap above all.
- Bopomofo keys bend, but are not swiped (ios-swipe-typing.md).
- Not tried with VoiceOver.
