# iOS ergonomic layouts — design

> **Type**: Reference
> **Keywords**: `ergonomic layout`, `smile`, `fan split`, `one-hand arc`, `D + J`, `ErgonomicLayout`, `ErgonomicKeyboardView`, `BentKeys`, `experimental`
> **Status**: Experiment, iOS only, not for upstream; off by default (Settings: Ergonomic layout (experiment)). Names are English only.
> **Related**: ios-swipe-typing.md, ios-english-typing.md, ../engine/touch.md (how touches are read), ../contributing/ios-guidelines.md

---

## Summary

- The rows of the keyboard can be bent to where thumbs reach: a curve, a half for each hand, or an arc around one thumb. Every page of keys bends, the digits and symbols too (not the emoji page, nor the GoodTaigi grid), and the keyboard keeps its height, except with an arc, which makes it higher.
- Only the places of the keys change. What a key types, its looks, pop-up, accents, repeating and sounds are those of the normal keyboard; so are swipes, autocorrection and the space bar's caret.
- Swipes and typed letters are read on the **straight** keyboard of the same rows: a letter tapped at some place of a turned key counts as one at the same place of the straight key, and a swipe is carried over sample by sample. The reader learned from straight keyboards and is not told of the shape.

## Shapes

| Name | What it does | Measures (`ErgonomicLayout`) |
| --- | --- | --- |
| Normal | The straight rows, drawn by KeyboardKit | — |
| Smile | Every row rises toward both edges, a lower row a little more | 6 to 10 pt at the edges (2 % of the width), times a curvature from 0.5 to 3, 1 by default |
| Fan split | A half for each thumb, its rows turned toward it, 8 pt between the halves; keys are as wide as the split keyboard would have them. A space bar no later than the middle of its row is there twice, and so is the middle key of a row that has no space bar and an odd number of keys; Bopomofo has its one space bar in the right half | turned by 10°, less where the key area is low for its width (the turn takes a quarter of the height at the most), bowed by a third of the smile's curvature, by two thirds of its usual bow at most |
| Left arc, Right arc | The keys stand on arcs around the thumb of one hand and take 80 % of the width; the side panel of one-handed mode takes the rest. The space bar stands a little farther in, which leaves it the height of the letters. The rows are as high as the straight ones: the keyboard grows by what the bow takes, and the GoodTaigi grid and the emoji page are as high as the arc they cover. On a keyboard 500 pt wide or more the keys end where the thumb does, with the side panel next to them and the candidate bar and its overlays within 320 pt of the same edge | 22° of arc; the key area grows to 45 % of the screen's height at the most (`arcHeight`), e.g. from 235 to 291 pt on a phone 466 pt wide. Reach on a wide keyboard: 320 pt from the screen's edge (`thumbReach`), of which iOS keeps 75 pt beside the keyboard on a phone held sideways, so 245 pt of a foldable's 740; rows of 40 pt at least |
| Auto (Settings only) | The arc on a large screen held upright (short side of 600 pt or more) whose keyboard is 600 to 700 pt wide, the fan on any other keyboard of 600 pt or more, else the smile | — |

The arc is one-handed mode with bent rows: it has the same side panel, and `oneHandedMode` says which hand.

## Choosing one

- **Settings**, **Ergonomic layout (experiment)**. It leaves the Split Keyboard setting as it is.
- **Long press on the keyboard button**: a grid of equal cells with Hide Keyboard, the split or one-handed choices where they apply, and the five shapes, the present one marked.
- **Hold D and J** for 0.25 s on a letter page, or whatever keys have their places in the row (`ErgonomicShaping.triggerRoles`). The keys then follow both fingers, a badge names what a lift keeps, and a tick is felt when that changes:

| Fingers | Keys |
| --- | --- |
| both up, both down | a deeper curve, a flatter one; less than half as deep as usual is Normal (the fan stays a fan, and the arcs have no depth) |
| apart | into the fan, also where one thumb starts well before the other |
| together | after 32 pt into Normal; from the fan first back into the curve, and only after three tenths of the width more into Normal |
| D alone to the left, J alone to the right | into the arc of that hand; a lift past half the way keeps it |
| still | nothing changes |

A move of up to 12 pt counts as none. Two fingers that have moved keys type nothing, and neither does a third one, which sees the keys where they are not. Two that only type have their letters written in the order they went down (`Actions/ShapingPair.swift`): at once where they overlap as in fast typing, and where somebody types slowly, with the first lift within 0.25 s of taking hold, or with a third finger. That finger types its own letter too, whether KeyboardKit or the trigger hears of it first: as long as no key has moved, each of the two ends the hold.

A shape picked in the keyboard ends a split, one by the Split Keyboard setting too. While a shape is on, the keyboard button offers no split; the Split Keyboard switch in the keyboard's settings ends the shape.

## Parts

| Piece | File (`ios/Sources/TaigiKeyboard/`) | Role |
| --- | --- | --- |
| `ErgonomicLayout`, `ErgonomicShaping`, `ErgonomicShapeGesture`, `ErgonomicShapeTracker` | `Layout/ErgonomicLayout.swift` | Pure geometry: each key's middle, size and turn for a shape; what two fingers do to it |
| `ErgonomicForm`, `ErgonomicPage` | `Layout/` | What the keys stand in now, between two shapes as well; the rows of a KeyboardKit layout as that geometry takes them |
| `ErgonomicShapeHold` | `Layout/` | The two fingers from touch-down to lift |
| `ErgonomicShapeTrigger` | `KeyboardExtension/` | A gesture recogniser that only watches, like those of swipes and the space bar |
| `ErgonomicShapeSession` | `KeyboardExtension/` | What the view draws: still, held, or settling in the kept shape |
| `ErgonomicKeyboardView` | `KeyboardExtension/` | Draws the page (below) |
| `TurnedKeyActionHandler` | `Actions/` | The gestures and the callouts of a turned key |
| `BentKeys` | `Input/SwipeTyping/` | From a bent page to the straight one |

## Drawing

KeyboardKit lays keys out in rows only. `TaigiKeyboardView` therefore gives it a layout of one empty cell as high as the whole keyboard, and `ErgonomicKeyboardView` fills that cell with the same finished keys (`View.keyboardButton(for:…)`, KeyboardKit 11.3.2), each at its place and turned about its middle. KeyboardKit's own container stays around it, so the toolbar, pop-ups, accents and emoji panel are the same.

- Pop-ups and rows of accents are drawn upright, over an upright rectangle as large as the key on the key's middle. That of a row is at least 32 pt wide, because its cells are as wide as the cap. KeyboardKit would take the larger one around the turned key for it, and a row of accents would leave the screen. So it is given no callout context for a turned key, and `TurnedKeyActionHandler` shows the callouts at the gestures at which KeyboardKit does.
- KeyboardKit reports a finger's way in the coordinates of its key. `TurnedKeyActionHandler` hands it on as it is on the screen, for the cells of a long press, the slide from Backspace and the caret.
- The gaps that open between bent rows belong to the nearest key, up to 12 pt (`ErgonomicLayout.reaches`). Small wedges stay that type nothing: above the inner ends of the fan's space bars, and at the ends of the arcs' rows.
- While two fingers hold the keys no swipe starts and no touch is noted. Once they let go, the keys that take the touches stand in their new places at once; only the drawing is still on its way.
- With no shape set, KeyboardKit draws the keyboard as before and none of this runs. Only the recogniser watches on, and it takes hold of nothing unless two fingers rest on the two keys of a letter page.

## Reading touches

`BentKeys` holds every key of the page twice: where it is drawn and where the straight keyboard has it.

- A **tap** is read at the same place on the straight key.
- A **swipe** is carried over sample by sample. On a key the place is that on the key; between keys, and above and below the middle line of a row, it is blended from the keys around it, so the path does not jump. Crossing the fan's gap it goes straight on.
- A letter drawn twice (on the fan `G` and `V` of QWERTY, `V` alone of the two in Pe̍h-ōe-jī and PhahTaigi, `G` alone in MOE2) is one key on the straight keyboard: a tap on either copy counts there, and a swipe from one copy to the other passes over that key once.
- On the fan **both thumbs** may swipe one word together, each the letters of its half (ios-swipe-typing.md § Both thumbs). Each of their paths is carried over by itself.
- A finger that **slides** from Shift or a page key is on the key as it is drawn ([`layout.md`](../ui/layout.md)).
- The space bar's flick knows a turned bar as eight upright pieces (`ErgonomicLayout.slices`), a touch area being a rectangle in `SpaceFlickSurface`. The caret drag is KeyboardKit's own, on the turned key.

### Measured

Recorded swipes redrawn on the bent keys of a keyboard of 466 × 260 pt, and read by the engine as it ships: the same movement over other key places, not how people swipe on a curve. The right word first / among the first four, in percent:

| Keys | English, How We Swipe (3,640) | English, FUTO (966) | Tâi-lô, made from English swipes (4,032) |
| --- | --- | --- | --- |
| straight | 94.6 / 97.4 | 91.1 / 94.7 | 93.5 / 99.5 |
| Smile | 94.6 / 97.5 | 91.1 / 94.7 | 93.4 / 99.4 |
| Smile, three times as deep | 94.5 / 97.5 | 90.2 / 94.7 | 93.2 / 99.4 |
| Fan split | 93.5 / 97.5 | 88.2 / 94.4 | 92.4 / 99.2 |
| Right arc | 93.5 / 97.1 | 90.5 / 94.2 | 92.7 / 99.1 |

## Tests

`BentKeysTests`, `ErgonomicLayoutTests`, `ErgonomicFormTests`, `ErgonomicShapeHoldTests` (pure), `ErgonomicShapeTriggerTests`, `ErgonomicShapeSessionTests`, `ActionHandlerShapingTests`, `ErgonomicShapeSettingsTests`, `ErgonomicKeyboardTests`, and `ErgonomicKeyboardOnScreenTests`: the real keyboard in a window, where the picture shows that the keys are drawn where touches are read for them, and fingers sent the way the system sends them (`RealFingers`) tap, press, slide, swipe and shape them.

## Known limits

- The fan reads swipes less well than the other shapes, those across its gap above all.
- Bopomofo keys bend, but are not swiped (ios-swipe-typing.md).
- Not tried with VoiceOver.
