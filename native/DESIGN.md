# Design

ScholarLens uses the Stone theme of Meta's Astryx, drawn as a Mac app. `Sources/ScholarUI/Design/Theme.swift` decides every
value below. Another theme is one line there (`Look.theme`), and so are the theme's own fonts (`Look.fonts`).

## Principles

1. Protect reading space. At the minimum window width of 900 points the paper keeps its breathing room even with notes
   open. Below `RailWidth.threeColumnMinimum` the requested side panel takes priority. The empty notebook starts closed.
2. Let the content explain the controls. A page on the reading map previews its heading and marks. A note leads back to
   its passage. A jump away from the text offers a return to the place where the reader started.
3. Keep the reader’s work distinct from the author’s. Notes and questions lead in Astryx Stone’s Figtree/Montserrat type.
   Quotes use a serif. Show a saved page or real excerpt where it helps someone pick up a paper again.
4. Sync every surface — sidebar, floating panels, covers, thumbnails, and the PDF itself — with light and dark mode.
   Float the sidebar, document, and notebook as rounded Stone panels over the stone frame with gutter grips, and keep
   highlights, marks, and diagrams hue-true on dark paper.
5. Preserve native menus, focus, shortcuts, text selection, drag and drop and VoiceOver navigation. Keep expensive
   operations off the main thread.

## Colours

Used as `Color.panel` in SwiftUI and `NSColor.panel` in AppKit. Values are light / dark.

| Role | Value | Use |
|---|---|---|
| `desk` | E2E2E8 / 101018 | What pages lie on |
| `sheet` | FFFFFF / 1B1B21 | Document list, Settings |
| `sidebar`, `panel` | F0F0F7 / 25252A | Sidebar; side panel, bars, dialogs |
| `raised` | FFFFFF / 302F36 | Popovers, cards, floating buttons |
| `field` | FFFFFF / 1B1B21 | Where you type |
| `quietFill`, `hoverFill`, `pressedFill` | ink at 6 / 10 %, 5 %, 10 % | Own message, code; pointer; press |
| `primaryText` | 25252A / F0F0F9 | Main text. The default inside `readableText()` |
| `secondaryText` | 5F5F64 / ABABB3 on a panel | Facts beside it. `.secondary` is the same |
| `faintMark`, `disabledText` | 848489 / 9D9EA5, D4D3DD / 5E5E64 | Decorative symbols; what is off. Never words to read |
| `border`, `controlBorder` | E2E2E8 / ink 10 %, 848489 / 77777C | Hairlines, floating edges; fields, secondary buttons |
| `actionFill` + `onAction` | 25252A / F0F0F9 | The one next step: primary button, Send |
| `progressFill`, `progressTrack` | 516074 / 9AADC7, D4D3DD / 5E5E64 | Progress |
| `success`, `warning`, `error` + `…Fill` | see `Theme.swift` | What happened, always with a symbol or words |
| `linkText`, `selectionTint`, `selectionFill` + `onSelection`, `focusRing` | the Mac's accent | Links; selected; selected under white text; keyboard focus |

The accent is for selection, focus and links only. `linkText` is moved towards the text colour until it has 4.5 to 1.
`PrimaryText()`, `SecondaryText()` and `ErrorText()` are styles that also turn white on a selected row.
`chosenTab` belongs to `PaneTabs`. `brand` and `brandFill` are old names for `linkText` and `selectionFill`.

## Space, corners, shadows, heights

- `Space`: xxs 2, xs 4, s 8, m 12, l 16, xl 24, xxl 32. Panes have 12 or 16 at the sides; things that belong together, 4 or 8.
- `Radius`: inner 4 (thumbnails, marks), control 8 (fields, tools, rows, code), container 12 (popovers, cards, messages).
  Primary and secondary buttons are capsules; tool buttons use the control radius.
- `.elevation(_:)`: low (radius 4, y 4: pages, covers), medium (6, 4: popovers, floating buttons), high (12, 12: quick open).
  `raisedSurface()` gives fill, edge and shadow at once. `NSShadow(.medium)` does it in AppKit. What does not float has none.
- `ControlHeight`: small 22, regular 28, large 32, bar 44, statusBar 28.

## Type

The theme's fonts (`Look.fonts`): Montserrat for headings, Figtree for text. `placeTitle` 24, `screenTitle` 17 semibold, `paneTitle` 13 bold, `documentTitle` and `buttonText` 13 medium, `bodyText` 13,
`meta` 11, `codeText` 12, `passage` 13 serif for words quoted from a paper only. In AppKit: `NSFont.bodyText`, `.codeText`,
`.text(size, weight)`, `.heading(size, weight)`. Sentence case everywhere.

## Controls

`PrimaryButtonStyle` (at most one in a view), `SecondaryButtonStyle` (tinted red for a destructive role), `ToolButtonStyle`
(symbols in bars), `linkStyle()`, `plainField()`, `fieldFrame(isFocused:)`, `PaneTabs`, `EmptyPane`, `InlineError`,
`ReaderBar`, `BottomBar`, `Hairline`, `BarDivider`. Each has rest, hover, pressed, focus and disabled states.

## States

- **Empty:** `EmptyPane` with a symbol, what is missing, and the action that fixes it if there is one.
- **Loading:** a small spinner with a word. Keep the layout that will be filled.
- **Error:** beside its cause, in words, with a way on. Never colour alone.
- **Streaming:** text appears at once, with no fade; Stop is where Send was. Scrolling away stops following.
- **Stopped:** keep the text that arrived, say it was stopped, offer to try again.

## Motion

`.motion(_:value:)` or `withMotion(_:)`: quick 125 ms (a button appearing), standard 167 ms (find bar, list to detail),
large 225 ms (side panel), all on the curve 0.24, 1, 0.4, 1. With Reduce Motion they change at once. Hover, page turns, quick
open, tabs and streaming text never animate.

## Copy

Plain and short. Buttons say what they do ("Add a note"). Errors say what happened and what to do. No exclamation marks.

## Not allowed

1. A colour, corner or shadow written in a screen (`DesignRuleTests` fails).
2. `import Astryx` outside `Design/`.
3. The accent on anything that is not selected, focused or a link.
4. Two primary buttons in one view.
5. Two hairlines with nothing but one row between them.
6. A box inside a box.
7. `faintMark` or `disabledText` on words people need, or grey text on a grey fill under 4.5 to 1.
8. Uppercase labels above headings.
9. Gradients, glows, or a shadow on something that does not float.
10. Uneven icon columns or row heights in one list.
11. Motion without `.motion` or `withMotion`.

## Done when

It is right in light and dark, at the least window size, with Increase Contrast and Reduce Motion. Every control has a hover
state, a label for VoiceOver and a way to reach it by keyboard. `DesignRuleTests` has a lower number for each file you restyled.
