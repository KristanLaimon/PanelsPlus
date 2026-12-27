# Plugin relationships

Read this first at the start of a session using `panelsplus-crossplugin-dev`.
Arrows mean knowledge/support, not write permissions: `A → B` means A supports B.
Panels means Panels+ in the developer's original notes. KOReader is the host, not a plugin.

## Developer-declared relationships

These ranges reproduce developer knowledge; they are not independently verified promises about future releases. Visibility was not specified and must be established before marking Visual/Not visual.

| Relationship | Left plugin / declared range | Direction | Right plugin / declared range | Visibility | Evidence |
| --- | --- | --- | --- | --- | --- |
| OneWay Knowledge | Panels+ >= v1.3.0 | → | kobo.koplugin >= v0.4.1 | Unspecified | Developer's `promptt.md` |
| OneWay Knowledge | Meguru >= v1.7.0 | → | Panels+ >= v1.5.1 | Unspecified | Developer's `promptt.md`; identity clarified in conversation |
| Unsupported integration | Panels+ 1.6.0 | — | Ink Away stable 4.4.0 | N/A | Developer confirms no Panels+ integration compatibility; pin and versioned fallback suite retired on 2026-11-15. Historical smoke checks do not establish integration. |
| Unknown Behavior Relationship | Ink Away >= v4.4.0 | ? | Meguru >= v1.7.1 | N/A | Developer explicitly requests coexistence testing; arrow direction is unestablished |
| OneWay Knowledge | Panels+ 1.6.0 | → | LiveLight 1.2.0 | Not visual (no added Panels+ UI) | Developer reports existing manual gesture-routing support; now reference-tested below. |

## Implemented relationships (limited to the evidence below)

| Relationship | Left plugin / scope | Direction | Right plugin / scope | Visibility | Evidence |
| --- | --- | --- | --- | --- | --- |
| OneWay Knowledge | Panels+ 1.7.0 | → | Ink Away stable 4.5.4, stable 4.8.0 and rolling `9c3574fbad5f18853f5bd37f63d5c7e5cc070f1b` | Visual | Draw, toolbar fitting, navigation and ink placement, 44 integration cases plus 48 headless KOReader scenarios per reference. [History](plugins/ink-away/history-changes.md). |
| OneWay Knowledge | Panels+ 1.7.0 | → | Meguru stable 1.7.1, 1.8.10, 1.10.1 and rolling `4d5f5fc2fa0ffa69160b4cc21e1b85ab16904e55` | Not visual (no added UI) | Uses Meguru `spreadPageAt` for panel collection and selection, 14 geometry integration cases per reference. Meguru → Panels+ awareness remains developer-declared above. [History](plugins/meguru/history-changes.md). |
| OneWay Knowledge | Panels+ 1.7.0 | → | Kobo stable 0.4.1 and rolling `607691b84f93831111980f1537c84d4ca695e643` | Not visual (no added UI) | Routes the selected Kobo Bluetooth page-turn actions to panel navigation, 2 cases per reference. [History](plugins/kobo/history-changes.md). |
| OneWay Knowledge | Panels+ 1.7.0 | → | LiveLight stable 1.2.0 and rolling `af2c6bac7a81a2e175319fb57af70d0cb10c31ed` | Not visual (existing LiveLight feedback remains its UI) | Routes actual LiveLight gestures while reading panels, 18 cases per reference. [History](plugins/livelight/history-changes.md). |
| OneWay Knowledge | Panels+ 1.7.0, uncommitted working tree | → | Magnifier stable 0.3.0 and rolling `16f706ef4c2b541eaaaac1939f6064a2704c6df1` | Visual | Optional bubble painter, provider settings and reader-hold priority; four reference-backed cases per target. Host input routing uses the pinned KOReader modules; remaining UI/buffer and Meguru presence use fixtures. Live input is pending. [History](plugins/magnifier/history-changes.md). |

## Historical artifact references

Generated integration Git patch files were removed on 2026-11-02 after migration
to direct rolling development. Patch filenames/hashes in earlier dated entries
are historical identifiers, not available files or current application steps.
Their provenance remains in the target history; current code lives in each
plugin's canonical rolling checkout. Upstream runtime directories named
`patches/` are separate plugin inputs and remain intact.

## Exact tested tuples

No new compatibility testing is claimed by creation of this file. Local reference availability is not evidence of a passing integration test.

Pinned stable results determine task completion. Rolling-only failures must be reported as separate upcoming compatibility issues; do not hide them or treat them as stable failures.

Add records here with exact versions/SHAs for both plugins, stable/laboratory/rolling provenance, patch identity if applicable, KOReader version, environment/device, scenario, automated command/result, live result and date. Keep untested combinations explicitly unknown. Record evidence and scope when asserting No relationship.

### 2026-10-31 — Meguru spread touch mapping

- Source: Panels+ metadata 1.5.1, rolling working tree based on `6da28429692b0eeb17afec99ce274db403389f0e`, with the uncommitted `src/viewer_controller.lua` spread touch patch. Only Panels+ is modified.
- Stable target: original, unmodified Meguru v1.7.1 pin. SHA-256: `meguru/doc/document.lua` = `6f02b927f18d428fba94a88d83b5954108e1713854caa3ef3937d31896eb0ed8`; `meguru/spread.lua` = `80fc2aabd81ba4001151051c3ee271b80a78a6171d2ecea1ffa3d026577357d7`.
- Rolling target: original, clean Meguru checkout `8f98bd28f89ce0e769fd71a9218a320577c81618`.
- Host reference: KOReader `035e00b21d0286325ef2e8a7e3b6326f340e2ded`. No running KOReader version/device verified; automated environment is desktop Lua with KOReader fixtures.
- Kind/scope: geometry integration, not a full coexistence/lifecycle test. Each suite loads the selected target's complete document module in an isolated dependency environment and its actual spread module, then exercises Panels+ `showPanelSequence` and actual panel index selection. Network, detection results, rendering and reader screen conversion are fixtures. This does not establish plugin load-order or cleanup compatibility.
- Scenarios: Always/Landscape, both page orders, both halves and panel rows, unequal page sizes, crop offsets, gutter on/off, differing fit/growth settings; spread off, portrait Landscape mode, continuous scroll, wide standalone page, missing partner dimensions, missing API/unrelated provider and off-page gestures.
- Commands/results: `./run-tests.sh --compatibility-plugin=meguru --compatibility-plugin-version=1.7.1` and the same with `rollingrelease`: **11 passed each**. Related native zoom, collector, rotation and reader gesture suites: **25 passed**. Targeted StyLua/Luacheck and whitespace checks pass.
- Live result: pending. Restart KOReader and open upper/lower panels on both halves with Always and Landscape, including RTL and the configured entry gesture. Automated evidence does not replace this check.

### 2026-10-31 — Bottom-right panel cutoff in No crop

- Same source base, original stable target, clean rolling target and host reference as the spread-touch tuple above; additional Panels+ patch: `src/_panelcollector.lua` uses `Document.getNativePageDimensions` (with the existing layout-dimension fallback) for image crop bounds. No Meguru changes.
- User clarified the observed cutoff is in **No crop**. Its viewport was clamped against Meguru's cropped combined spread dimensions instead of the selected page's native dimensions. This can truncate the bottom-right panel. Loose expansion uses the same bounds; Tight remains covered as a control.
- Added reference-backed geometry integration checks for complete bottom-right panel containment on both pages in No crop, Loose and Tight. Uses the actual selected Meguru base-dimension shim and document geometry, and real Panels+ image-rectangle construction; pixel rendering remains untested. Reproduced a failing bounds check before the fix.
- Stable-first and rolling commands above now pass **14 checks each**. Collector, viewport, viewer margins, fold joining, rotation and page rendering regression suites: **43 passed**. Targeted formatter/linter and whitespace checks pass.
- Relationship stays Panels+ → Meguru, Not visual, scoped to these exact references. Live No crop validation on the reported pages remains pending; no new load-order/lifecycle compatibility claim.

### 2026-11-07 — Per-plugin adapters and optional Ink Away surface API

- Source: Panels+ metadata 1.6.0, working tree based on `e1c52a1aad44a671871eebd0d183725ca34f16b7`, with the `src/plugins-support/` refactor. Only Panels+ source, tests and documentation were changed.
- Host reference: KOReader `035e00b21d0286325ef2e8a7e3b6326f340e2ded`; desktop Lua fixtures, not a live reader/stylus session.
- Meguru: unchanged stable v1.7.1 pin and rolling `8f98bd28f89ce0e769fd71a9218a320577c81618`; **14 geometry integration checks pass per pin**. The existing spread gesture behavior is now attached by `meguru.lua`.
- Kobo: unchanged stable v0.4.1 pin and rolling `baa133794c8567a68068c7337d68d2fbf05631c7`; **2 action integration checks pass per pin**. The selected target's actual Bluetooth action definitions dispatch through Panels+ navigation. Bluetooth hardware and Dispatcher discovery are fixtures; this does not establish device/load-order coexistence.
- Ink Away: rolling `b5b83b2f6b67f2503e1fb4dada92dffc2a60d1c2`, whose existing staged `.foxnvim/pins.json` change remains untouched. The tested runtime API sources are unchanged. Per user direction, 4.4.0 is excluded; no stable integration claim is made.
- Ink Away scope: **12 API integration checks pass**, loading the target's actual plugin facade and integration registry. Book painting/storage and the host UI are fixtures. Checks cover both readiness orders, absent/incompatible API, pending-request cancellation, duplicate configuration, close/error cleanup, painting/snapshots, rotations, panning, folded regions, padded No crop geometry, and refusal of reflow images, transition canvases and foreign documents. Absence/incompatible API also have ordinary Panels+ unit coverage.
- Implemented relationship: Panels+ → Ink Away's optional version-1 surface API, Not visual (no new controls). Saved ink can be painted and existing Ink Away actions can select a registered panel surface. There is no claim of cross-panel editor navigation, toolbar fitting, or pixel/storage correctness on a device.
- Commands: `./run-tests.sh --compatibility-plugin=meguru`, `./run-tests.sh --compatibility-plugin=kobo`, and `./run-tests.sh --compatibility-plugin=ink-away --compatibility-plugin-version=rollingrelease`.
- Existing Gestures and LiveLight routing was extracted to individual adapters and retains unit coverage; no new version-pinned compatibility evidence is claimed for either.
- Live validation remains pending. No target references were updated, no live plugins were installed, and no annotation data format was changed.

- Full validation: `./run-tests.sh --quick --strict` ran Python (101 tests, one skip), Go OCR worker tests, and all Lua/dataset jobs. Separate native Go `-tags ocr_native` tests pass. Both plain Lua and native-FFI LuaJIT complete the dataset run with 10 jobs passing and the same 3 jobs failing. The final unit-only run passes 564 tests; formatter and Luacheck pass for all 121 owned Lua files; the deployment workflow passes 23 checks.
- Remaining failures, explicitly retained at the user's direction: Horimiya Smart recall 92.63% versus its saved 93.03% record; Chainsmoker Smart coverage 979 frames versus 975 in the saved baseline; SHY Smart F1 72.31% versus the 90% production target. Thresholds, annotation data and historical records remain unchanged.
- Stable comparison: reran all three books with complete source snapshots of tags `v1.5.0` and `v1.6.0`, using the same current images, annotations and evaluator. Both reproduce the same Smart metrics/failures. Their Smart detector blob is identical (`a6473c15917b864bff6dc2681054018569db013b`). These failures predate the adapter refactor. Stable Chainsmoker Safe also fails its current target (83.92% F1); the current Safe implementation passes (94.21% F1).

### 2026-10-31 — Ink Away document annotation surfaces

- User explicitly selected changes to both rolling sources and a new local target branch after updating the target. Source: Panels+ metadata 1.5.1, working tree based on `f5903ffaa29f5ce8f1bc223cdeb1d96f236f2264`, with the annotation-surface adapter, viewer/render/lifecycle hooks and conditional fold settings. No source release/commit was created.
- Upstream target: original stable 4.4.0 and clean rolling reference `8dda5407e05446dddb20ba5d6fbac263955d0db3`; the requested sync fetched upstream and reported no new commits. Stable SHA-256: `ink/reader/book.lua` = `852b7376d50e7c2d188837d4afb7f312b0fb7256d1d42464cf10b0642bf61f99`; `ink/reader/place.lua` = `2c415ed6e934231af86c3a410efdaf70521034018bafd4203015c4d5a41ec1b8`.
- Modified target: isolated worktree `.cache/plugin-compatibility/worktrees/ink-away-annotation-surfaces/`, local branch `feature/annotation-surfaces`, same base SHA and uncommitted patch. `annotation-surfaces.patch` SHA-256 = `f0c33b7ed9e98043af5051cd06f3cc2d43d9b42bd2af397fd70027b8650845d0`; applies cleanly to the original rolling reference. Neither original reference is edited.
- Host: KOReader reference `035e00b21d0286325ef2e8a7e3b6326f340e2ded`; desktop Lua/LuaJIT with UI/render/input fixtures. Running KOReader version and physical device remain unverified.
- Stable-first results: `./run-tests.sh --compatibility-plugin=ink-away --compatibility-plugin-version=4.4.0`: **5 passed**. Same command with `rollingrelease`: **5 passed** against unmodified rolling. These establish native fallback/coexistence smoke behavior, not annotation-surface integration.
- Modified-rolling integration: same rolling command plus `--compatibility-reference` pointing to the worktree: **18 passed**, loading the actual target modules. Scope: entry, placement, existing-ink rendering, rotations, fold discontinuities, clipping regions, cache invalidation, unchanged-item preservation, panel navigation, asynchronous page handoff, independent annotation/reading fold choices, cleanup, absent/older target, hidden ink and an unrelated generic provider. Host UI, canvas initialization and pixel painting are fixtures; no full plugin-loading or physical input claim.
- Regression: Panels+ `./run-tests.sh --quicker`: **539 passed**; target `tests/readerview.lua`: **236 checks passed**; `tests/bookink.lua`: **133 checks passed**; new generic `tests/annotation_surface.lua`: **11 checks passed**, using the real target canvas/gesture handlers, sidecar save and painter with host mocks. Targeted formatting/lint and whitespace checks pass.
- Build: target worktree built with the compatibility deployment helper, **build-only**. No live installation/publication. Exact artifact and commands, interface responsibilities, editing limits and live checklist are in [development notes](plugins/ink-away/history-changes.md).
- Live result: pending. The requested integration exists only in the modified rolling pair. Stable remains unsupported for this feature. Text/picture/fill editing across removed folds uses a local affine transform; the new original-fold option avoids that ambiguity. Native reader highlight-erasure hit boxes are not reused in the external viewport. No future version range is asserted.
- Subsequent user-authorized deployment on 2026-10-31: rebuilt the same feature-worktree source with `--install`, artifact `build.NdR55rUV`, and installed it into the sibling `ink-away.koplugin/`. Previous unchanged copy backed up outside plugins at `~/.config/koreader/.panelsplus-plugin-backups/ink-away.6or3ie4t/ink-away.koplugin/`. KOReader was not running. Installed-file verification is separate from the still-pending live input/rendering validation.

### 2026-10-31 — Ink Away reading-overlay lookup correction

- User live observation: annotation editor opens over the focused panel and shows/draws annotations, but annotations disappear when the editor closes. This confirms editor entry in the user's environment; complete coexistence remains unverified.
- Root cause: the KOReader host reference's `PluginLoader:_load` sets the plugin name from its directory and ignores `_meta.lua.name`; `ReaderUI:registerModule` uses that directory name as the UI key. The installed `ink-away.koplugin` is therefore `ui["ink-away"]`. Panels+ incorrectly looked only for `ui.inkaway`, missing the renderer, surface-release handler and settings entry. The generic editor could still discover the panel surface independently.
- Source-only follow-up on the same Panels+ base and target/host tuple above: use the canonical runtime key, with the legacy `inkaway` alias retained, for all three lookups. The installed Ink Away branch and retained target patch are unchanged; no target rebuild/reinstallation was needed.
- Corrected the shared compatibility fixture to register under the actual runtime key, cleared the paint spy before checking it, and added a save → close editor → panel paint regression. Reproduced **2 failing checks** before the source fix; afterward **19 passed** against the feature worktree. Original stable and upstream rolling fallback suites pass **5 checks each**, run stable first. These remain module-level checks with the previously documented host/pixel fixtures.
- Live result after this correction: pending restart and user validation that both pre-existing and newly drawn ink stay visible on the panel after editor closure.

### 2026-10-31 — No crop annotations across panel boundaries

- User report: in No crop, a stroke may extend outside the focused panel into a neighboring panel. Its native-page placement is correct, but moving focus to the neighboring panel shifts its rendering. Drawing outside the focused panel is explicitly intended to remain allowed.
- Same source base `f5903ffaa29f5ce8f1bc223cdeb1d96f236f2264`, target branch/patch and KOReader reference as above. Panels+-only correction: the No crop compositor records a native rectangle for the complete displayed canvas from the actual content bitmap dimensions and rounded blit offsets. The annotation surface uses this rectangle; the clipped page rectangle is retained for rendering and transition calculations. Successful canvas compositions supply the metadata; raw-bitmap fallbacks keep the ordinary rectangle mapping. No renderer, target code or saved annotation data was changed.
- Four reference-backed checks reproduced misalignment before the fix (left/right/top/bottom page edges). Each runs all four quarter rotations, widget offsets, pan/display zoom, an out-of-panel stroke, and panel navigation. Expected screen positions come from actual `PanelCollector`/`PageRender` compositing calls using a framebuffer/rendering fixture, not from a transform round-trip. The actual selected Ink Away Book/Place/Canvas/Transform code saves and reprojects the stroke. Tests assert unchanged item identity and correct native coordinates.
- Stable-first fallback suites: original stable **5 passed**, original rolling **5 passed**. Modified target worktree: **23 passed**. Panels+ general suite: **539 passed**. Targeted StyLua/Luacheck and whitespace checks pass. The installed target remains unchanged, so no target build/install was needed.
- Live result: pending restart and validation of the reported No crop cross-panel drawing scenario. Physical-device pixel rendering remains outside automated coverage.

### 2026-10-31 — Local commit snapshots

- Generic target implementation committed as `d87e2b097d6345085f9aa3ea0412bef23775ce10` on local branch `feature/annotation-surfaces`; the original rolling reference remains pinned at `8dda5407e05446dddb20ba5d6fbac263955d0db3`. Retained patch and installed runtime bytes are unchanged by committing.
- Panels+ runtime integration committed as `0af707c2b168da63ca37a10d06b9ae039a5b6ceb`, with fold-settings UI in `c93912ab4d05e96e39a48c4b046b1fca492feb9e`, on `feat/ink-away-compatibility`. No upstream push or new deployment was performed.

### 2026-10-31 — Annotations follow Smooth animation frames

- User observation: annotations stay at the old panel position during Smooth navigation and move to the destination only after the animation finishes.
- Source: Panels+ metadata 1.5.1, working tree based on `a51b870892b94aadb1932b7e1f968128e8d9f8dc`, on `feat/ink-away-compatibility`. Target: unchanged local feature-worktree commit `d87e2b097d6345085f9aa3ea0412bef23775ce10`, based on upstream `8dda5407e05446dddb20ba5d6fbac263955d0db3`; installed target runtime and retained patch remain unchanged. Host reference stays KOReader `035e00b21d0286325ef2e8a7e3b6326f340e2ded`.
- Root cause: animation bitmaps use temporary union/canvas/viewport geometry while the overlay still used the starting panel's static rectangle and fold metadata. Panels+ now associates native geometry with each temporary image. Viewport frames follow crop and zoom; Classic pans follow the shared canvas's offsets. Cross-page canvases expose two clipped regions with independent page identities and transforms. Metadata is ignored after image replacement and cleared at handoff, preview return or closure. No Ink Away API/schema change or annotation rewrite.
- Reproduced **3 failing checks** before the fix: interpolated pan/zoom, Classic shared-canvas pan and cross-page movement. The expanded checks drive real animation callbacks and the selected target's Book/Place/Canvas/Transform modules. Expected coordinates are independently tracked through rendering, copying, blitting and scaling fixtures at each intermediate repaint, including destination-page ink before handoff.
- Final stable-first results: unmodified stable **5 passed**, unmodified rolling **5 passed**, modified target worktree **30 passed**. Covers linear/eased movement, margins, Classic and bounded-frame fallback, No crop panel/page movement, both reading directions, preview return, render failure, low memory, close cleanup and unchanged annotation item identities. Panels+ general suite: **539 passed**; Meguru stable/rolling geometry suites: **14 passed each**. Targeted formatter/linter and whitespace checks pass.
- Live result: pending restart and observation of ink moving with page pixels throughout Smooth transitions. Pixel buffers, UI layout and device input remain fixtures; this is module-level integration evidence rather than physical-reader rendering validation. Only Panels+ changed, so no target rebuild/install was performed.

### 2026-11-01 — Smooth navigation inside the annotator and reading flow

- User request: the annotator's physical `<`/`>` buttons must respect Manga/Comic flow and use Smooth panel transitions while the editor remains open.
- Source: Panels+ 1.5.1, working tree on `feat/ink-away-compatibility` based on `a51b870892b94aadb1932b7e1f968128e8d9f8dc`, including the preceding animation geometry correction. Target: local `feature/annotation-surfaces` worktree based on `d87e2b097d6345085f9aa3ea0412bef23775ce10`, with the new `annotation-navigation.patch`, SHA-256 `0d6490942dea41afe1c54bfbb6261c7d88c87a5b8067067f404d59092d091735`. This is a delta after the original retained surface patch, not a replacement for it. Upstream rolling reference remains clean at `8dda5407e05446dddb20ba5d6fbac263955d0db3`; stable 4.4.0 stays untouched. Host reference remains `035e00b21d0286325ef2e8a7e3b6326f340e2ded`.
- Ink Away adds optional generic `readingDirection()` and `turn(direction, done, frame)` support. Physical arrows/navigation swipes follow RTL/LTR; explicit next/previous actions retain logical direction. During navigation the editor paints live surface snapshots with ink and its stationary toolbar, blocks edits/repeated navigation, and reloads editable ops at handoff. Hidden reading ink remains visible while editing. Late callbacks after closing/replacing the editor are ignored. No Panels+ identity or panel logic is added to Ink Away.
- Panels+ supplies Manga = RTL / Comic = LTR and uses its real Smooth camera path for annotator turns, including page boundaries when enabled. Frame callbacks request repaint of the modal editor, which otherwise obscures the underlying animated viewer. Completion/close clears progress subscriptions; saved items keep native coordinates and are not rewritten by animation.
- Stable-first checks: original stable **5 passed**, original rolling **5 passed**, navigation-patched worktree **34 passed**. The added module-level cases exercise real ReaderInkView arrows/actions, actual source camera timers and generic target snapshots, including Comic/Manga, Classic/eased Smooth, No crop, cross-page motion, repeated input and closing during animation. Host widgets/pixel buffers remain fixtures.
- Target native host-mock suites: `luajit tests/readerview.lua`: **236 passed**; expanded `luajit tests/annotation_surface.lua`: **49 passed**, including actual toolbar callbacks, real gesture input blocking, moving snapshots, visibility settings, native sidecar save and late completion. Panels+ general suite: **539 passed**. Targeted style/lint and whitespace checks pass.
- Built and installed with the deployment helper per the user's rolling-build rule. Artifact: `build.n2v16RYh` under `.cache/plugin-compatibility/builds/ink-away/v4_4_0/`; destination: sibling `ink-away.koplugin/`; previous managed copy backed up at `~/.config/koreader/.panelsplus-plugin-backups/ink-away.8rAuMrL4/ink-away.koplugin/`. KOReader was not running during installation. Runtime verification is separate from the still-pending live validation after restart.


### 2026-11-01 — Ink Away fixed-page comic export

- User approved implementing export in Ink Away, with no Panels+ export interface or per-format consumer implementation. Panels+ remains unchanged at `49c4b1ce84fd340acadc5aa102c354e9412c69ee` on `feat/ink-away-compatibility`. Target worktree remains based on `d87e2b097d6345085f9aa3ea0412bef23775ce10`, with the prior generic navigation changes retained. Stable 4.4.0 and original rolling `8dda5407e05446dddb20ba5d6fbac263955d0db3` are untouched.
- Separate `fixed-page-export.patch`, SHA-256 `e8ee5d332e91df477bcb0034d0e103e9c38eeb693e171bf4cd852d79e84bcc28`, contains only this follow-up and applies cleanly to original upstream rolling without the annotation-surface/navigation patches. Reverse application checks pass in the modified worktree. This is independent Ink Away functionality, not additional plugin knowledge.
- Fixed-page export dispatch uses paging capability rather than PDF identity. Actual PDF signatures guard editable export and its writer; CBZ/CBR use the shared full-page raster-to-PDF/PNG path. Native page coordinates position ink independently of panel/fold/view geometry. Compact (1600 px long edge / 2 MP / JPEG 80) and Detailed (2400 px / 4 MP / JPEG 90) replace editor-size-dependent raster dimensions. Existing page scopes, streaming, progress/cancellation and reflow export are retained. Missing dimensions/open/render failures now fail rather than silently exporting blank pages.
- Original stable-first fallback checks **5 passed**, original rolling **5 passed**, modified target integration **34 passed**, against host reference `035e00b21d0286325ef2e8a7e3b6326f340e2ded`. Target host-mock tests: new `tests/bookexport.lua` **42**, `tests/annots.lua` **21**, `tests/view.lua` **1462**, `tests/readerview.lua` **236**, `tests/annotation_surface.lua` **49** checks passed. Targeted Luacheck and whitespace checks pass.
- Additional native runtime: installed KOReader `v2026.07.1`, Linux x86_64, `/usr/lib/koreader`. Existing native PDF-edit suite **15**, 300-page PDF export suite **18**, new small CBZ/CBR suite **13**, large CBZ/CBR suite **17** checks passed. The new suite uses real MuPDF decoding/rendering, blitbuffers, ink compositing, JPEG encoding and PDF writing; UI and document-registry/cache behavior are adapted. It verifies reopened PDFs' page count, dimensions and annotation pixels, plus selected-page scope, cancellation cleanup and document closure.
- Synthetic original test content: small mixed-size PNG pages and 100-page noise archives, CBZ and stored RAR5/CBR, approximately **144.14 MB / 144.13 MB**. Compact exports produced **86.78 MB** PDFs, taking **6.57 / 6.63 CPU seconds** on this desktop. Sampled RSS start/peak: CBZ **8.5 / 35.4 MB**; CBR **46.0 / 46.0 MB**, flat through the second half. These are separate sequential runs in one process, not a device latency promise or compressed/solid-RAR benchmark. Source-page decoding and real host caches may add memory beyond the bounded output rasters.
- Built and installed artifact `build.yGg8gD1F` under `.cache/plugin-compatibility/builds/ink-away/v4_4_0/`; previous managed copy backed up at `~/.config/koreader/.panelsplus-plugin-backups/ink-away.7fBmIc2j/`. KOReader was not running. All **285** installed payload checksums match; the export runtime files match tested source. No push or new target commit.
- Live result: pending restart and toolbar export of a real comic while Panels+ is open. Native suites do not exercise physical reader refresh/input, the entire live host registry or an actual user comic. See [development notes](plugins/ink-away/history-changes.md) and target `docs/fixed-page-export.md` in the retained patch.


### 2026-11-01 — Export filename prompt crash on desktop

- User reported a live crash when exporting. No `crash.log` exists in the installed runtime or config tree. System journal/core dump identifies process `34540` at **06:39:52 PST**, SIGSEGV in a native `wl_cursor_surfa` thread. The core retains a complete Lua traceback beginning `frontend/ui/widget/inputtext.lua:161: attempt to call method 'getFocusableWidgetXY' (a nil value)`, propagated through input containers to UIManager and `reader.lua`. The main thread is unwinding/exiting; the native fault alone is not evidence of an encoder failure.
- Root cause: tapping an InputText on a DPad-capable device (desktop included) asks its parent for focus-layout methods. Ink Away text prompts made a plain InputContainer-based IconMenu their parent. This occurs at the filename prompt before rendering starts and also affects other text prompts. The earlier mocked text-field checks did not exercise the host's tap contract.
- Target-only correction in the same worktree/base: IconMenu derives from the host's FocusManager (an InputContainer subclass); text prompts register the field in the parent's focus layout. Back/page bindings extend the inherited key map. Input parent, keyboard ownership and close lifecycle remain on the sheet. Panels+ runtime is unchanged. No desktop/SDL or KOReader host code was modified.
- Regression `tests/realbb/promptfocus.lua` loads installed KOReader `v2026.07.1` InputText tap handling and FocusManager code with rendering/device/event adapters. It reproduced the exact `inputtext.lua:161` error for filename and range prompts before the fix; afterward **7 checks passed**, including focus ownership, Back mapping, submit callback and cancellation. It is registered with the native runner; the minimal headless FocusManager fixture is explicitly not host-contract evidence.
- Remaining checks: target view/dialog **1462**, reader **236**, generic annotation surface **49**, fixed-page export **42** passed. Original stable-first compatibility **5**, upstream rolling **5**, modified target **34** passed. Targeted Luacheck and whitespace checks pass. Pixel/large-archive benchmarks from the preceding tuple were not repeated because this fix changes prompt focus only.
- Follow-up `prompt-focus.patch`, SHA-256 `906b4e8c568235a3bd6d88de8742005d3daccaa2df1401a8bd64d84d80ed28f3`. Apply after the retained fixed-page export patch (runner registration is a delta against it). Reconstructing the navigation + export + focus patch stack over target `d87e2b097d6345085f9aa3ea0412bef23775ce10` matches all current tracked modifications. Original references and previous retained patches are unchanged.
- Built and installed artifact `build.jOs0emGa`, backup `~/.config/koreader/.panelsplus-plugin-backups/ink-away.OJO4z7UN/`. KOReader was not running during installation. Both changed runtime files and all **285** installed payload checksums match. No new commit or push. Live validation of tapping the filename and completing export remains pending restart.


### 2026-11-01 — Crop-aware Smooth transition backgrounds and ink

- User reported two related row-transition artifacts: unrelated annotations remain visible during cropped Smooth navigation, and neighboring panels in the source row appear when moving from a narrow upper panel to a wide lower panel. No crop's surrounding context is explicitly desired.
- Source: Panels+ 1.5.1 on `feat/ink-away-compatibility`, working tree based on `08b17741455d650a3528cd277fb149a496373f85`, with changes in `src/_panelviewer.lua` and `src/_panelviewport.lua`. Target remains the previously installed `d87e2b097d6345085f9aa3ea0412bef23775ce10` worktree plus retained navigation/export/focus patches; no new target runtime change or installation. Host reference `035e00b21d0286325ef2e8a7e3b6326f340e2ded`.
- Root causes: same-page Smooth navigation rendered the endpoints' rectangular bounding union, including unrelated source-row pixels and intervening gutters; annotation geometry clipped to the entire synthetic canvas rather than the two endpoint crops. Classic's padded canvas could additionally expose ink beyond that rendered union.
- Correction: Tight, Loose and Margin modes mask the rendered union to the two actual crop rectangles. Animation metadata supplies matching native clip regions for both Classic pans and eased/bounded frames. Overlapping endpoint crops are partitioned into disjoint regions so translucent ink is not composited twice. Cached document tiles are never modified; an owned mask is released through the existing animation lifecycle. Memory estimates reserve the temporary mask, with instant fallback on allocation failure. No crop retains its original unmasked context and existing geometry. Cross-page transitions continue using their separate page slices.
- Reproduced two independent failing integration checks before the fix (unrelated ink clip coverage and neighboring panel pixels). The No crop row-transition control already passed. Final tests load the selected actual Ink Away modules and drive real source animation timers/compositing calls with raster/UI fixtures: Tight/Loose/Margin, eased/Classic, annotator open, Manga flow, gutters and another row's ink. This remains module-level evidence, not physical-device pixel validation.
- Original stable-first fallback checks **5 passed**, original rolling **5 passed**, modified target **38 passed**. Source focused transition/viewport tests **30 passed**, including disjoint overlap coverage and mask allocation failure. Full `./run-tests.sh --quicker`: **541 passed**, Go checks passed. Targeted StyLua/Luacheck and whitespace checks pass.
- Test-runner pitfall observed and corrected: the default runner invokes `check.sh`, whose global formatter visits pinned references. Its incidental formatting edits were restored to their original tracked bytes; original stable and rolling references have no remaining changes. Targeted formatting/checking and `--quicker` were used thereafter. No reference sync or pointer update was performed.
- Live result: pending KOReader restart and observing panel 3 → 4 in cropped Smooth modes, with and without the annotator. Panels+ is the live development source; no Ink Away rebuild is needed. Changes remain uncommitted.


### 2026-11-01 — Opaque annotator toolbar during Smooth navigation

- User report: the Ink Away book annotation toolbar becomes transparent between icons during Smooth transitions, then returns to normal after handoff, regardless of entry action/shortcut.
- Source: unchanged Panels+ runtime at `8d44bd7c9ee7c1ae5fed63a32323e5b22e22074f`. Target-only follow-up in `ink/reader/inkview.lua`, same isolated `feature/annotation-surfaces` worktree based on `d87e2b097d6345085f9aa3ea0412bef23775ce10` plus the retained navigation/export/focus patches. Original stable 4.4.0 and upstream rolling `8dda5407e05446dddb20ba5d6fbac263955d0db3` remain untouched. Host reference remains `035e00b21d0286325ef2e8a7e3b6326f340e2ded`; native pixel checks use installed KOReader `v2026.07.1` on Linux x86_64.
- Root cause: the asynchronous live-snapshot paint path skipped the opaque backing that normal editor painting supplies around transparent toolbar cells. It painted tool marks/icons over the moving page. Correction: clear only the actual toolbar rectangle to white after the snapshot and before marks/buttons/icons/theme inversion. Hidden bars paint no backing. Clearing all ordinary canvas-surround bands was deliberately avoided because their geometry may still reflect the source panel and would obscure valid moving pixels. No provider-specific logic, surface API or saved-annotation change.
- New native pixel suite `tests/realbb/surface_toolbar.lua`: original code reproduced **48 failures in 112 checks**. Final expanded suite **160 passed**, comparing complete stationary/moving toolbar rectangles on left/right/top/bottom, light/dark and grayscale/color across three changing frames. Also checks hidden bars and live pixels outside a simulated stale editable-area clip. Real blitter, ReaderInkView layout/paint and theme code are exercised; host widgets/input and book provider are fixtures, with small opaque icon tiles inside transparent button cells. Actual SVG rendering and physical reader refresh remain unverified.
- Target reader checks **236**, generic annotation surface **49** passed; Luacheck/whitespace pass. Original stable-first compatibility **5**, upstream rolling **5**, modified-target **38** passed. Panels+ runtime is unchanged, so its full general regression suite was not repeated.
- Retained `surface-toolbar.patch`, SHA-256 `f1e68065380059eb79d1ec1d728f55bf9dafe8367fcd30e9366a0aca466f85cf`, applies after the retained navigation/export/focus patch stack. Stack reconstruction over `d87e2b097d6345085f9aa3ea0412bef23775ce10` matches all current tracked target modifications and the new test/documentation. New native suite is registered in the target runner.
- Built and installed artifact `build.rgY5ggSs`; previous managed installation backed up at `~/.config/koreader/.panelsplus-plugin-backups/ink-away.iwo1EpnM/`. KOReader was not running. Installed ReaderInkView and all **285** payload checksums verified. Target changes remain uncommitted; no push. Live toolbar validation remains pending restart.


### 2026-11-01 — Fit panel viewport beside the annotator toolbar

- User requested default automatic adaptation to the annotator's left/right/top/bottom toolbar, with a two-state cycling control under More Config → Ink-away Settings. Source: Panels+ 1.5.1 on `feat/ink-away-compatibility`, working tree based on `b682d9ac83be0fee2fd939d1def6051d34a464df`. New persisted setting `inkaway_fit_viewport` defaults true. The menu cycles **Fit beside toolbar** / **Full viewport**; the latter retains the prior overlay framing.
- Target: same isolated `feature/annotation-surfaces` worktree based on `d87e2b097d6345085f9aa3ea0412bef23775ce10`, with prior retained navigation/export/focus/toolbar patches plus the new `surface-viewport.patch`, SHA-256 `024dd32bebb363fa72055a0d704f46ee5f5eb0aba40ed247fb740d9de85bd92e`. Original stable 4.4.0 and rolling `8dda5407e05446dddb20ba5d6fbac263955d0db3` remain untouched. Host reference `035e00b21d0286325ef2e8a7e3b6326f340e2ded`.
- Separation: Ink Away reports toolbar-free screen space through optional generic `surface:setViewport(rect, refresh)`, before intersecting the content clip. Panels+ owns intersection with its image body, fit/centering, margins, own controls and Smooth geometry. No Panels+ identity or panel logic enters Ink Away. Existing providers without the optional method retain overlay behavior; version 1 remains backward compatible.
- Panel layout wraps its reduced image/control container with edge spacers and shares its size with Smooth framing. The intersection avoids double-subtracting bottom toolbar space already occupied by source controls. Cross-page canvases fit the landing tile's actual pixel dimensions, including No crop padding. Toolbar collapse restores space; editor closure clears the requested rectangle/callback and restores ordinary layout. Fit/full changes can take effect through the editor's save → reflow → snapshot/reload transaction.
- Ink Away anchors pending edits before changing provider geometry, snapshots newly created widgets before querying their clip, and reloads editable ops after reflow. This ordering is exercised by a provider that rejects stale clip access. Existing native item identities, anchor positions and newly drawn strokes remain unchanged. As with a page load, rebuilding the editable canvas replaces its local editing history; saved annotations are preserved.
- Source full `./run-tests.sh --quicker`: **546 passed**, Go checks pass. Focused viewport/settings tests **41 passed**; focused navigation/viewport **31 passed** after the cross-page fit refinement. Original stable-first fallback **5**, upstream rolling **5**, patched integration **41** passed. Integration uses the real selected target Book/ReaderInkView and source camera/geometry with host/UI/raster fixtures: all toolbar edges, eased/Classic Smooth, No crop, margins, fit/full cycling while open, and page crossings.
- Target: new generic `tests/surface_viewport.lua` **38**, reader **236**, existing generic surface **49** checks passed. Native toolbar pixel regression **160 passed** on installed KOReader `v2026.07.1`, Linux x86_64; this checks toolbar painting rather than the complete live viewer layout. Targeted StyLua/Luacheck and whitespace checks pass. Full retained target patch-stack reconstruction matches all modified tracked files and the new viewport test/docs.
- Built and installed artifact `build.7eiLxb4a`; previous managed copy backed up at `~/.config/koreader/.panelsplus-plugin-backups/ink-away.YON9nsjt/`. Checked KOReader was closed before installation. Installed viewport code and all **285** payload checksums verified. Both rolling working trees remain uncommitted; no push or stable release change.
- Live result: pending restart. Check panel centering/fit in all crop modes with each toolbar side, collapse/reopen, Smooth movement/page boundaries and the full-viewport opt-out. Automated geometry/pixel fixtures do not replace physical reader input/refresh validation.


### 2026-11-01 — Fit-viewport arrow handoff crash

- User reported a live crash when using Ink Away's physical arrow buttons with Fit beside toolbar. Latest core: process `75750`, **08:07:29 PST**, final SIGSEGV in a native Wayland cursor thread while the main thread exits. This dump does not retain a Lua traceback. No desktop/Wayland fix is inferred from it.
- Reproduced deterministically in headless SDL with the installed KOReader `v2026.07.1` real ImageViewer/ImageWidget/layout/paint code, real source and actual Ink Away toolbar callbacks. The exact previously installed target artifact `build.7eiLxb4a` fails on the first completed turn: `src/_annotationsurface.lua:198: attempt to index local 'd' (a nil value)`, reached through target `placeToolbar` → `loadBookPage` after the animation completes. The previous fixture-based source animation tests supplied painted dimensions on every update and did not expose this real widget lifecycle.
- Root cause: navigation creates a fresh ImageWidget, but the offered toolbar-free rectangle is unchanged. The pre-snapshot toolbar placement therefore queried the new widget's clip before its first paint had populated `.dimen`. The viewport-change flag alone cannot identify this case.
- Target-only fix: `ReaderInkView:loadBookPage` now marks layout pending before its preliminary viewport report, skips clip lookup, snapshots the provider, and only then reads the new clip. No extra snapshot or additional Panels+ runtime change. Existing uncommitted fit-viewport source changes are retained. Source remains based on `b682d9ac83be0fee2fd939d1def6051d34a464df`; target worktree remains based on `d87e2b097d6345085f9aa3ea0412bef23775ce10` plus the retained patches. Original references and host reference `035e00b21d0286325ef2e8a7e3b6326f340e2ded` are unchanged.
- New cross-project native regression: `tests/plugin-compatibility/shared/inkaway_native_viewport.lua`. **32 cases / 800 checks passed**, including **128 actual toolbar-arrow turns**, all four toolbar sides, Comic/Manga, eased/Classic Smooth and Tight/Margin crop. It uses real native widgets/blitter and both plugins' runtime modules; only document bitmaps and timer delivery are synthetic. It verifies handoff, current clip availability, editable mode recovery, native ink/item preservation and viewport cleanup. The test fails against the exact old artifact and passes with the fix. It uses a temporary KO_HOME and dummy SDL drivers, and does not exercise physical reader refresh/input or a user comic.
- Target portable `tests/surface_viewport.lua` now also simulates replacement of the content widget with an unchanged offered rectangle: **42 passed**. Existing target reader **236**, generic-surface **49**, source integration **41** passed. Stable-first original fallback **5**, original rolling fallback **5** passed. Targeted style/lint/whitespace checks pass. Source full **546** from the preceding feature remains the last general result; no source runtime changed for this correction.
- Retained follow-up `surface-viewport-reload.patch`, SHA-256 `2e2f3d1f21782d5edecd6647afbc5791f437b77e0438816e1d3ca4166c0a80c3`, applies after `surface-viewport.patch`. Full retained stack reconstructs all modified tracked target files and the viewport test/docs; reverse check passes.
- Installed artifact `build.1nDooCiZ`; previous managed copy backed up at `~/.config/koreader/.panelsplus-plugin-backups/ink-away.0MgfotSR/`. KOReader was closed before installation. Installed reload code and all **285** payload checksums verified. No new commit or push. Live confirmation remains pending restart.


### 2026-11-02 — Public extension boundary refactor

- Same OneWay Knowledge direction, Panels+ → Ink Away, with existing visual
  settings. Source **1.5.1 development**, HEAD
  `b648faf4ade09ea22b06716406ba2288a3389c0d` plus uncommitted provider/test changes.
  Target **4.4.0 patched rolling**, worktree HEAD
  `d87e2b097d6345085f9aa3ea0412bef23775ce10` plus the eight retained patches.
  New patch `annotation-extension-api.patch` SHA-256
  `6238cffd35f77e51be8f55e1f93f3a1f408a1bc318f7f252ceff9e08bb0d63d2`.
- Native/external adapters share an internal viewer contract. Public provider
  registration and independent open/close subscriptions have no consumer-specific
  target identities. Old version-1 discovery remains supported. Existing behavior,
  saved coordinates, export/focus fixes and source settings are preserved.
- Original stable-first / original rolling fallback **5 / 5**, patched pair
  integration **42**, source general **546** and Go checks passed. New target
  API **30**, viewport **43**, reader **236**, surface **49**, storage **133**,
  export **42 / 21** and dialogs **1462** passed with host fixtures.
- Native KOReader **v2026.07.1**, Linux x86_64: real widgets/blitter, explicit
  registration and both plugins **32 cases / 800 checks**; toolbar pixels **160**,
  focus **7** passed. Document pixels, timers and selected host dependencies remain
  fixtures; no physical-reader claim. Python environment was not synced/skipped.
- Full retained target stack reconstructs current source. References remain
  unchanged. Backups are retained; refactor is uncommitted and **not installed**.
  Existing installation remains `build.1nDooCiZ`. See [entry 14 and current state](plugins/ink-away/history-changes.md)
  for exact commands, provenance, backup identities and remaining live checks.


### 2026-11-02 — Ready-instance handshake and direct rolling development

- Panels+ **1.5.1 dev**, HEAD `b648faf4ade09ea22b06716406ba2288a3389c0d` plus
  local consumer changes; Ink Away **4.4.0 patched rolling** now lives directly in
  `plugins/ink-away/rolling.koplugin/`, branch `feature/plugin-integration`, at
  unchanged base `8dda5407e05446dddb20ba5d6fbac263955d0db3` plus local changes.
  The former worktree is a frozen backup. User explicitly replaced the prior
  immutable-rolling/worktree/patch workflow; stable pins remain unchanged.
- Relationship stays Panels+ → Ink Away, with existing visual settings. Generic
  ready-instance publication, per-widget pending configuration and idempotent
  composite installation add no Panels+ identity to Ink Away. Both loading orders
  and source cancellation are exercised through actual selected runtime modules.
- Stable fallback **5**, modified canonical rolling **44**, target init/loading
  order **47**, source full **546** plus Go passed. Target API **30**, surface
  **49**, viewport **43**, reader **236**, storage **133**, export **42 / 21** passed.
  Native KOReader **v2026.07.1**, Linux x86_64: **32 cases / 800 checks** passed
  with real widgets/blitter; synthetic document pixels/timers and host fixtures
  remain. No physical-reader claim. Python environment not synced/skipped.
- No new commit, fetch, sync, rebase, patch artifact or installation. Existing
  installation is `build.1nDooCiZ`. See [entries 17–20](plugins/ink-away/history-changes.md)
  for migration verification, branch policy, exact checks and pending live work.


### 2026-11-02 — Generated integration patch archive removed

- Removed Ink Away's eight obsolete generated `.patch` artifacts. Its history
  retains the base revisions, historical filenames, SHA-256 identities and test
  results, with file links converted to plain historical identifiers. No other
  plugin has a top-level integration archive to remove.
- The canonical rolling source, local branch/base, original staging, stable pins
  and frozen backup remain unchanged. Kobo's shipped Lua patch directories are
  preserved as runtime inputs. No runtime tests rerun for archive/docs cleanup.
  See [entry 21](plugins/ink-away/history-changes.md).


### 2026-11-02 — Ink Away consumer method readiness queue

The uncommitted canonical rolling pair now queues `pending[consumer] = true`
and invokes `consumer:configureInkAway(ink)` directly (no callback wrapper).
Same bases/branches and environment as Ink Away history entry 24. Stable
4.4.0 fallback: 5 passed; modified rolling integration: 44 passed; target
loading-order: 57 checks; registry integration: 30. Event-only method consumers
require no viewer/surface. Host UI remains mocked; no new live/device evidence.
See [history entry 24](plugins/ink-away/history-changes.md).

### 2026-11-07 — No crop Smooth toolbar fit and Draw shortcut

- Panels+ 1.6.0, `feat/ink-away-compatibility` at `d7b2f3408f8b4671e9afe2fd32f84d40e827b7e4` plus uncommitted changes → Ink Away 4.4.0-derived rolling `b5b83b2f6b67f2503e1fb4dada92dffc2a60d1c2`, `feature/plugin-integration`. OneWay Knowledge, **Visual**: conditional Draw (Ink-away) after Inverted, existing settings/toolbar fitting. No new target runtime changes or future-version range claimed.
- No crop Smooth camera framing now fits the same padded canvas as the stationary panel, eliminating the toolbar-fit scale jump. Original stable 4.4.0 fallback: **5 passed**; rolling integration: **44 passed**; Panels+ Lua units: **579 passed**. Native KOReader v2026.07.1 (host source pin unchanged): **48 cases / 2592 checks**, actual widgets/blitter/plugins with document/timer fixtures; new padded No crop geometry fails with the prior animation code. Both load orders and annotation through Draw are covered.
- No build/install/commit; live reader confirmation remains pending. Provenance, exact commands and limitations: [history](plugins/ink-away/history-changes.md#2026-11-07--smooth-toolbar-fit-and-draw-shortcut--panels-160-dev--ink-away-440-derived-rolling).

### 2026-11-07 — Installed rolling API for Draw

User authorized installing canonical Ink Away rolling `b5b83b2f6b67f2503e1fb4dada92dffc2a60d1c2`: artifact `build.uCHGAckH`, backup `ink-away.3nm5FqK3`. The older installed build lacked the registration API, explaining the hidden Draw action. No legacy fallback retained; Panels+ runtime changes remain the previously staged implementation. Newly installed target passed **48 native cases / 2592 checks**, including actual Draw-to-annotator dispatch; all **288 payload checksums** verified. Relationship remains Panels+ → Ink Away, Visual. Restart/live confirmation pending. See [history](plugins/ink-away/history-changes.md#2026-11-07--draw-hidden-with-installed-legacy-surface-api--panels-160-dev--ink-away-440-derived-installed).

### 2026-11-07 — Draw visibility under KOReader's actual plugin loader

Panels+ → installed rolling Ink Away remains Visual, at the same versions/SHAs as above. One active target exists; no duplicate required deletion. Installation alone did not fix Draw: KOReader wraps plugin handlers in callable tables, and Panels+'s plain-function gate hid the registered action. Gate corrected; native test now uses actual PluginLoader:_load, fails before the correction, and passes **48 cases / 2592 checks** after it, including wrapped annotation dispatch. Stable 5, rolling 44 and focused units 20 pass. No further install or target modification; restart/live confirmation pending. [History](plugins/ink-away/history-changes.md#2026-11-07--draw-visibility-with-koreader-handlersandbox--panels-160-dev--installed-rolling-ink-away).

### 2026-11-07 — Typed viewer contract and reusable event delegates

Panels+ 1.6.0 `feat/ink-away-compatibility` at `ec6673472a57e1c9fd997fac2324aa0b1517cea3` → Ink Away 4.4.0-derived rolling `feature/plugin-integration` at `b5b83b2f6b67f2503e1fb4dada92dffc2a60d1c2` plus uncommitted target-only refactor. Relationship remains OneWay Knowledge, Visual; no consumer identity added to Ink Away and no future-version guarantee. Public surface/API version 1 unchanged. Stable v4_4_0 fallback 5, modified rolling integration 44, native KOReader v2026.07.1 widgets/loader/blitter 48 cases / 2592 checks passed with document/timer fixtures. New delegate 10 and registry/editor 36 checks pass; LuaLS contracts and PR-boundary annotations add zero diagnostics against the full HEAD baseline (653 → 631). No runtime Panels+ changes, deployment, commits or staging. Installed build.uCHGAckH remains prior code; physical reader validation pending. See [history](plugins/ink-away/history-changes.md#2026-11-07--typed-viewer-contract-and-reusable-event-delegates--panels-160--ink-away-440-derived-rolling) for exact provenance, checks and limitations.

### 2026-11-07 — Atomic rolling refactor commits

The preceding target-only refactor is now committed through `9925fd9` (`feature/plugin-integration`), in five atomic commits from `b5b83b2`. Panels+ remains 1.6.0 at `ec6673472a57e1c9fd997fac2324aa0b1517cea3`; relationship stays Panels+ → Ink Away, Visual. Exact intermediate event/surface/type snapshot tests and lint passed; final committed tree is byte-equivalent to the original staged payload. Editor config and PR Markdown files are excluded. No push or install; prior native/stable/rolling evidence remains scoped as recorded. See the final [history entry](plugins/ink-away/history-changes.md#2026-11-07--atomic-commits-for-the-rolling-refactor) for full SHAs, tests and preservation checks.

### 2026-11-07 — Kindle Draw reclaims Panels+ options space

Panels+ → Ink Away remains Visual, scoped to Panels+ 1.6.0 base `ec6673472a57e1c9fd997fac2324aa0b1517cea3` with uncommitted surface-lifecycle correction and canonical Ink Away 4.4.0-derived rolling `356f40367a032fe5e2808abb8ff4aacb68e4674e`. Stable 4.4.0 fallback 5 / rolling integration 44 checks pass; native actual-widget regression starting with visible options fails before the fix and passes 48 cases / 2736 checks afterward. Panels+ now hides/refits its controls for annotation and restores their prior visibility on finish. Exact provenance, commands, preserved work and fixtures: [history](plugins/ink-away/history-changes.md#2026-11-07--kindle-draw-keeps-the-options-sized-panel--investigation). No target changes or deployment; physical Kindle validation pending. No future-version range is claimed.

### 2026-11-07 — Paperwhite live brush shading

Existing Visual Panels+ → Ink Away relationship retained for Panels+ 1.6.0 ec6673472a57e1c9fd997fac2324aa0b1517cea3 and Ink Away 4.4.0-derived rolling 356f40367a032fe5e2808abb8ff4aacb68e4674e with uncommitted reader drawing-waveform correction. Stable fallback 5 / rolling integration 44 pass. Target reader regression fails before and passes 241 checks after: grayscale reader backgrounds use ui instead of monochrome fast brush rectangles. Host/device refresh behavior is mocked; Paperwhite 12th-gen physical confirmation pending, no installed/build claim. [History](plugins/ink-away/history-changes.md#2026-11-07--kindle-live-brush-square-fades-panel-shading--investigation).

### 2026-11-07 — Annotator picker visibility

Existing Visual Panels+ → Ink Away relationship retained at Panels+ 1.6.0 ec6673472a57e1c9fd997fac2324aa0b1517cea3 and canonical target rolling 356f40367a032fe5e2808abb8ff4aacb68e4674e with uncommitted child-picker modal inheritance fix. Stable 5 / rolling 44 pass. Actual KOReader native stack reproduces hidden local picker before and verifies six child windows above the annotator after (48 cases / 2742 checks). [History](plugins/ink-away/history-changes.md#2026-11-07--add-image-file-picker-hidden-behind-annotation-editor). No deployment, physical Kindle or network-feature certification.

### 2026-11-07 — Text controls and grayscale previews

Same Visual Panels+ → Ink Away relationship, exact source/target bases ec6673472a57e1c9fd997fac2324aa0b1517cea3 / 356f40367a032fe5e2808abb8ff4aacb68e4674e with local corrections. Target text controls now anchor to reader viewport and accept touches beyond panel clip; ordinary grayscale e-ink liveBox previews use ui. Stable fallback 5 / rolling integration 44 pass; target reader regression 245 passes after 3 failing-before checks. [History](plugins/ink-away/history-changes.md#2026-11-07--text-edit-buttons-follow-panel-clip-and-text-drags-crush-shading). Physical Paperwhite validation pending; no deployment or future-version claim.

### 2026-11-15 — Upstream Ink Away 4.5.0 facade audit

Panels+ 1.6.0 `898635a70b26831994b158f75da99a1d9a5ed484` (`feat/ink-away-compatibility`) → clean canonical Ink Away 4.5.0 `0015691669e74baeb4b0d3e13f61f3e629279fb7` (`main`, exact local `v4.5.0` tag). No runtime changes needed on either side. Test fixtures now compose the injected registry and restricted public facade and explicitly register viewers, as required by upstream. Stable 4.4.0 fallback **5**, rolling feature integration **44**, focused units **39**, native KOReader v2026.07.1 **48 scenarios / 2742 checks** pass. Host source pin `035e00b21d0286325ef2e8a7e3b6326f340e2ded`; real modules/widgets/loader/blitter with synthetic documents, timers, device/storage fixtures. Exact scope, initial failures and commands: [history](plugins/ink-away/history-changes.md#2026-11-15--audit-merged-pr-80-against-upstream-ink-away-450). OneWay Knowledge, Visual; no new range claimed. No stable 4.5.0 artifact pin, deployment or physical Kindle validation.


### 2026-11-27 — Stable and rolling reference refresh

Panels+ 1.6.0 at `da9619b36d735d9cdc215561fbedc440fbe089e5` (`main-nightly`).
The KOReader source pin is `035e00b21d0286325ef2e8a7e3b6326f340e2ded`.
Exact targets and results are in the implemented matrix above and linked histories.
Stable tests ran first. The Lua suites load actual counterpart modules with
KOReader services and hardware mocked. Ink Away additionally passed 48 scenarios
and 2742 checks per reference using the KOReader v2026.07.1 Linux SDL runtime,
real widgets, loader and blitter with synthetic documents and timers. All runs
were pairwise. Device testing remains pending.

The broader `./run-tests.sh --quick` run passed 11 of 13 Lua jobs, including
661 unit tests (3 skipped). The Go OCR tests also passed. Two unchanged
dataset specs (Bloom Into You and Miss Kobayashi) failed when Lua 5.5.1 tried
to format fractional annotation coordinates with `%d`. Python tests were
skipped because the uv environment was unsynced.

### 2026-12-26 — Stable release refresh

Panels+ 1.7.0 on `main-nightly` at `8f34c2b7aecbdbb0e6f19ac7201ff80e6af97e45`,
with KOReader source pin `035e00b21d0286325ef2e8a7e3b6326f340e2ded`.
Added the verified Meguru 1.10.1 and Ink Away 4.8.0 stable pins and their
versioned integration suites. The matrix above records the exact pairwise
targets. All seven stable and four local rolling suites passed in Lua 5.5.1,
stable first (228 cases). Each Ink Away reference also passed 48 scenarios
and 2742 checks in headless KOReader v2026.07.1 Linux SDL with real widgets,
loader and blitter, plus synthetic documents and timers. Device testing
remains pending. No plugin runtime or installed copy was changed.
