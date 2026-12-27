# magnifier

An independent KOReader plugin: holding on a fixed-layout page shows a magnified copy of
the spot under the finger, and releases when the finger lifts. It was grown inside
Meguru's panel views and moved out; it must stay usable without Meguru, with PDFs, CBZ and
Meguru books alike.

## Environment

- Lua 5.1 / LuaJIT only: no `//`, no bitwise operators, no `goto`.
- No test framework. Parse the Lua with `luaparser` when it is available, then verify
  behaviour on the device:
  `python -c "from luaparser import ast; ast.parse(open('main.lua').read()); ast.parse(open('magnifier_engine.lua').read())"`
- The plugin is installed by copying this folder into `koreader/plugins/`.
- Meguru's repo and `meguru.koplugin` are read-only references.

## Layout

```
main.lua           plugin class: Dispatcher actions, hold hooks, lifecycle
magnifier_engine.lua   geometry, crop rendering, bubble drawing, the view module
magnifier_button.lua   round on/off button and zoom menu, above the bottom menu
magnifier_zoom.lua     the three editable zoom slots and the level in use
magnifier_imageviewer.lua  the magnifier over KOReader's image viewer
assets/            Lucide search-sparkles glyph and its licence
_meta.lua          plugin metadata; its version is the release version
README.md          user-facing usage and settings
LICENSE            AGPL-3.0, same as KOReader
```

## Invariants

- **No Meguru dependency.** Never `require("meguru/...")`; use stock KOReader APIs only.
  Meguru is read through duck typing: an optional `spreadPageAt` (its fourth return is
  the page's scale inside the pair), an optional `releasePanelTile`, an optional
  `getPageDims` for one page's size inside a spread, and the extra `tw`/`th` arguments
  `drawPagePart` accepts on its side but stock documents ignore. Anything that checks
  for these must stay inert elsewhere.
- **The document owns its tiles.** The buffer `drawPagePart` returns belongs to the document
  cache; copy or scale it into a buffer this plugin owns and frees. When the document has
  `releasePanelTile`, hand its tile back after copying so the page LRU is not filled with
  bubbles.
- **The hold is the gesture.** Wrap `ui.highlight`'s instance methods in `onReaderReady`,
  and only when `ui.paging`: `onHold` starts, `onHoldPan` follows, `onHoldRelease` ends.
  While the plugin is enabled it owns the long-press; the on-screen button gives it
  back to panel zoom. Never patch `onPanelZoom`.
- **`onPageUpdate` must not return true.** It is a notification other reader modules still
  need; consuming it stops their handlers.
- **Dispatcher actions are per process.** Register `magnifier_show`, `magnifier_toggle` and
  `magnifier_zoom` in `onReaderReady` only for paging documents, and remove them from
  `onCloseWidget`/`onCloseDocument`. A stored binding then means nothing in another
  document.
- **A magnifier with no finger has no release.** The show action bound to a non-hold gesture,
  a key or a profile leaves a persistent bubble; a tap on the page, a page turn, or the
  action invoked without a gesture closes it.
- **Settings are plugin-wide**, in `G_reader_settings`: `magnifier_enabled` (nil means on),
  `magnifier_zooms` (three editable slots, default `2`, `3`, `4`) and `magnifier_zoom`
  (the level in use, `1`–`8` in `0.1` steps; default `3`). There are no per-book settings.
- **Zoom is a multiple of the displayed page.** The scale is the view's own page scale
  (`pos.zoom`) times the level, not a multiple of the file's pixels. The bubble window is
  fixed, so a higher level shows less of the page at a larger size.
- **Placement is per orientation, never a per-placement shrink.** Portrait uses 0.71×0.44
  of the screen and sits above or below the finger, on the far side of the hand, with its
  height capped so one of the two always has room. Landscape sits **beside** the finger:
  up to 0.55 of the screen width, a 1.25 aspect, capped by the roomier side's room. The
  source crop is clamped to the page and never stretched.
- **The menu button is painted and hit-tested by the `ConfigDialog` itself.** It must
  not be a window of its own: a window outlives the menu and, because `ReaderUI` is not
  `is_always_active`, then swallows every reader gesture. The dialog paints it after
  its frame, and passes gestures on the circle or a chip to the button before its own
  zones. It is repositioned from `BottomContainer:contentRange()` whenever the dialog
  is rebuilt, and freed in the dialog's `onCloseWidget`. The glass is the Lucide
  search-sparkles SVG; on paints it white by inverting its patch, off paints it black
  under the slash. The disc and the zoom chips are drawn in code.
- **The zoom menu belongs to the button.** A long-press fans out three round chips
  (an arc above, or a row to the left when the arc has no room). Taps and slides over
  a chip are consumed; a release or tap on one saves `magnifier_zoom` and leaves the
  menu open. A long-press on a chip edits its slot through an input dialog. Its
  `TextWidget` labels are owned by the button and freed with it.
- **The frame is a rounded ring.** The content is blitted row by row, clipped to the outer
  silhouette, and the frame then paints the ring between the outer rounded rectangle and
  the inner window. Nothing may be painted outside the outer rectangle: the page under
  those corners was never copied and cannot be restored.
- **E-ink first.** A deliberate move hides the bubble and re-arms a rest timer; a small
  movement stays inside the dead zone and leaves it alone. The tile is reused when the
  spot has not changed and freed when hidden, replaced or the reader view closes.
- **Tone follows the document.** Night-mode inversion is applied when the document
  pre-inverts its pages (`nightmode_document == 1`), dithering when `sw_dithering` is on,
  in the same order the document's page paint uses.

## Comments

- English only.
- Explain WHY, never WHAT. One line per comment, max ~80 characters.
- No TODO/FIXME notes, no reasoning traces, no "added/changed/previously" descriptions.
- If in doubt, write no comment.

## Commits

- Conventional Commits, subject line only: `feat:`, `fix:`, `refactor:`, `docs:`, `chore:`.
- One line, max 60 characters, imperative, lowercase after the prefix, no trailing period.
- One logical change per commit. Never commit unless asked.
- Branch flow: feature branch → `develop` → `main`, with `main` and `develop` at the same
  commit for a release.

## Versions

- `_meta.lua`'s `version` is the release version. Bump it before tagging; the release
  workflow fails when the tag and `_meta.lua` disagree.
- A tag with a hyphen is a prerelease, which `/releases/latest` skips.

## Docs

- `README.md` is the only document, and it is user-facing. Update it when usage,
  settings or behaviour changes.
- Never add journals, changelogs, status notes or task files. Git history is the log.
