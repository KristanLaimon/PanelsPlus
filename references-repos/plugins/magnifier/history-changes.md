# Magnifier compatibility history

## Current state — 2026-12-26

Panels+ 1.7.0 on `main-nightly` at base
`68a75096d30af53d3944d21196155cfef4e7eec8` now has an uncommitted panel
magnifier, shared widget editor, settings, tests and Magnifier compatibility
adapter. The pre-existing `.gitmodules` and Magnifier gitlink remain staged;
the stable reference and history are untracked. Magnifier 0.3.0 stable is the
unaltered tag snapshot and its rolling checkout is clean on `main` at
`16f706ef4c2b541eaaaac1939f6064a2704c6df1`. KOReader reference is
`035e00b21d0286325ef2e8a7e3b6326f340e2ded`; actual device/version unknown.
The default Zooming mode is Slider; the magnifier is off until the user selects
Magnifier as the third mode. Its button settings live in Zoom settings. Smart
is the default provider and selects Magnifier only when both plugin instances
are available and Magnifier is enabled; otherwise Panels+ draws the bubble.

Stable and rolling reference suites each passed three checks, using actual
Magnifier engine, zoom and plugin lifecycle code with Meguru, KOReader UI and
pixel buffers simulated. This does not establish full three-plugin coexistence
or physical input behavior. Targeted tests pass; the broad `--quicker` run has
one pre-existing teardown failure (656 passed, 1 failed) reproduced using the
unchanged HEAD `main.lua`. No target source was changed and no installation,
publication or commit occurred. Live KOReader and multitouch e-ink validation,
especially cross-protocol touch tracking, remain pending; see the latest entry.

## 2026-12-26 — Rolling checkout added

At the user's request, cloned the upstream repository as the canonical Git
submodule `rolling.koplugin/`. It is clean on branch `main` at
`16f706ef4c2b541eaaaac1939f6064a2704c6df1`, metadata version 0.3.0.
The submodule addition and `.gitmodules` are staged by `git submodule add`;
no commit was made. Local tags include v0.3.0, but no stable artifact has
been established or verified. No tests or installation were performed.
The requested integration remains pending a stable pin and behavior decisions.

## 2026-12-26 — Stable tag and gesture investigation

The user authorized continuation. Exported the local `v0.3.0` tag to
`stable/v0_3_0/` with `git archive`; commit is
`16f706ef4c2b541eaaaac1939f6064a2704c6df1`, tree
`6e830bc5a8bfde93aff06649705316f6343aecdf`. This is a tag source snapshot,
not a verified release ZIP. Panels+ remains 1.7.0 at base
`68a75096d30af53d3944d21196155cfef4e7eec8` on `main-nightly`; `.gitmodules`
and the target gitlink are staged, with reference documentation and snapshot
untracked. KOReader source pin is `035e00b21d0286325ef2e8a7e3b6326f340e2ded`;
installed host/device versions are unverified.

The user clarified Smart uses Panels+ if Magnifier is present without Meguru,
and Meguru selection falls back to Panels+ if either dependency is unavailable.
Magnifier's image-viewer integration deliberately skips subclasses that override
`onHold`, including Panels+. KOReader's gesture detector provides a midpoint
and span for two-finger taps and only a midpoint for a two-finger pan; it does
not expose the two corner coordinates to ordinary gesture handlers. Exact
rectangle tracking therefore requires a different input approach. Asked the user
whether to investigate raw touches or approximate the rectangle. No runtime
changes, compatibility tests, build or installation; live validation pending.

The user chose investigation of raw touch tracking for exact corners. KOReader's
`frontend/device/input.lua` maintains multitouch slots and feeds them to its
gesture detector; `registerEventAdjustHook` chains permanent device hooks and
has no corresponding unregister API, so installing one blindly would risk
leaking or interfering with device-specific input adjustment. Further work must
establish a lifecycle-safe, rotation-correct approach across touch protocols
before implementing the gesture. No tests have yet been run.

## 2026-12-26 — Resumed panel magnifier implementation

Panels+ 1.7.0 remains on `main-nightly` at
`68a75096d30af53d3944d21196155cfef4e7eec8`. The pre-existing staged
`.gitmodules` and Magnifier gitlink and untracked pin and history are preserved.
Magnifier 0.3.0 stable is the tag snapshot described in `releases.md`; its
canonical rolling checkout is clean on `main` at
`16f706ef4c2b541eaaaac1939f6064a2704c6df1`. KOReader reference is
`035e00b21d0286325ef2e8a7e3b6326f340e2ded`; running device/version unknown.
The requested work is Panels+-owned, with Smart falling back unless both
Meguru and Magnifier are available. No target edits or installation are planned.

The real stable Magnifier image-viewer hook only wraps instances whose `onHold`
is the base implementation; Panels+ overrides it, so merely selecting that
provider will not integrate the existing magnifier. KOReader feeds normalized
slot frames to the gesture detector in several distinct device protocol paths;
the detector retains mutable slot references and may drop contacts on release.
No implementation or live compatibility has yet been established.

Extracted the existing slider's move/resize calculations to
`src/_widgeteditor.lua` and added square-aspect edge resizing for the future
button; `src/panelviewer/input.lua` uses the shared editor. The square mode has
no consumer yet. `./run-tests.sh --quick tests/widgeteditor_spec.lua
tests/panelviewer_gesture_zoom_spec.lua` passed 24 checks with host UI fixtures;
Go OCR worker tests passed and Python was skipped because its environment was
not synced. Targeted StyLua, Luacheck and `git diff --check` passed. No
Magnifier stable/rolling compatibility suites exist or were run; the actual
gesture, magnification rendering, settings, provider selection, lifecycle and
live device validation remain outstanding. No target changes or installation.

The user requested a task checklist and sequential implementation. Added the
magnifier work to the existing root `TODO.md` without replacing its menu list.
Further inspection found `GestureDetector.active_contacts` holds current
per-contact touch events while contacts remain active; `Input.ev_slots` also
keeps slot data. Any use still needs verification of contact lifetime, screen
rotation, release semantics and the different device protocols. The user chose
exact raw-touch investigation, rather than an approximate rectangle.

Stable snapshot verification: compared `git hash-object` of all 15 exported
files with the blob IDs from `git ls-tree -r v0.3.0`; all 15 matched. An initial
`tar -d` also reported ownership and mode differences from extraction; content
verification above avoids interpreting local ownership as upstream identity.
The detector offers `translateCoordinates` for touch rotation, but active
contacts can be dropped before release/tap dispatch; no complete implementation
or protocol validation is claimed.

## 2026-12-26 — Panel selection, bubble and provider integration

Panels+ 1.7.0 is uncommitted on `main-nightly` base
`68a75096d30af53d3944d21196155cfef4e7eec8`; Magnifier stable tag 0.3.0 and
clean rolling `main` at `16f706ef4c2b541eaaaac1939f6064a2704c6df1` are
unaltered. Host source is `035e00b21d0286325ef2e8a7e3b6326f340e2ded`.
The pre-existing staged gitlink and `.gitmodules` changes remain staged. The
active changes are in Panels+ only. Physical KOReader/device identity unknown.

The tracker observes normalized detector frames on the open viewer, copies two
main-finger slot coordinates, applies the input gesture hook and detector touch
rotation, draws a short expanding selection and follows movement. A private
synthetic gesture wakes KOReader's event loop so repaint happens while dragging;
release schedules magnification, and close detaches or inertly disarms its
wrapper, cancels the animation, and frees the bubble/icon. The tracker gates on
the topmost viewer and disables itself safely if its observer fails. Ordinary
panel entry remains outside this hook; inside panels double tap opens/dismisses
the magnifier. Two-finger gestures inside a panel are owned by this feature,
including previously configured two-finger zoom gestures while it is enabled.

Panels+ renders its own bubble when either dependency is missing, disabled or
incompatible. Otherwise the adapter uses the installed Magnifier's public
bubble geometry and painter with a crop from the panel image; it does not call
the upstream image-viewer hook, which intentionally excludes Panels+. The
More Config selector cycles Smart, Panels+, Meguru; Meguru falls back to Panels+
when dependencies are unavailable. The round PNG button appears in panel
controls: tap toggles magnification, hold opens its settings; settings include
visibility, position, square-aspect size and editable zoom slots. Existing zoom
slider and the button share the move/resize geometry editor. Rendering uses
native image pixels when available without rotation, otherwise displayed pixels.

From the project root, `./run-tests.sh --compatibility-plugin=magnifier
--compatibility-plugin-version=0.3.0` passed 3, then the same command with
`rollingrelease` passed 3. Suites load each actual target's engine, zoom and
main plugin class, and exercise enable/disable, availability order, crop,
painter and resource freeing with mocked Meguru/UI/framebuffers. The first
lifecycle test attempt failed due to a test assertion helper shadowing Lua's
`assert`; corrected and reran both. These are module-level interaction checks,
not complete KOReader plugin loading or e-ink evidence.

Targeted panel/gesture/menu/entry tests passed; Go OCR worker tests passed and
Python was omitted because its environment is not synced. `./run-tests.sh
--quicker` passed 653 tests and failed one: `closes a panel window on reader
teardown even without CloseDocument` expects teardown even though its reader has
no document. The same test failed with `main.lua` loaded from unchanged HEAD,
16 passed and 1 failed in the lifecycle suite. Targeted lint and whitespace
checks passed. The Magnifier rolling build recipe was exercised to a temporary
folder under `/tmp`; nothing was installed.

Remaining: validate actual contact streams and rotations on KOReader including
multitouch e-ink, real plugin load order and pixel output, and live control and
animation usability. Automated fixtures cannot prove those cases. In particular,
the exact hardware protocol assumptions and coexistence with other wrappers on
real devices require live checks; no claim is made beyond the automated scope.

Follow-up: `tests/contacttracker_koreader_spec.lua` loads the actual pinned host
GestureDetector and exercises two normalized contacts, independent movements above the host pan threshold, release and all four rotation modes with input/timer/geometry
fixtures. This adds host-module evidence but does not simulate device protocol
parsers or real touch hardware. Observer-error tests verify the wrapper restores
ordinary event processing. User instructions and the two-finger gesture conflict
with the existing panel spread gesture are documented in `README.md`.


The final broad unit rerun after the implementation passed 656 with the same
one baseline teardown failure. A LuaJIT/FFI targeted run of
`PANELSPLUS_LUA='luajit -l ffi' ./run-tests.sh --quick
tests/panel_magnifier_spec.lua` passed seven cases, including native cdata source
sampling and rotated displayed-bitmap fallback with buffer fixtures. Native
KOReader rendering and hardware are still not exercised. No running KOReader
process or removable e-ink block device was visible in the environment; `lsusb`
was unavailable. The physical-device validation remains a user-dependent step.

The user has a Kindle and will perform live validation after implementation;
no live result is claimed yet. A normalized combined-release-frame test covers
the host's snow-protocol-style all-contacts-up case; the pinned host source
indicates that protocol may report only the final lift, so individual lift timing
on that hardware cannot be inferred before the device reports all contacts up.
The final focused run passed 78 cases with one LuaJIT-only case skipped under
plain Lua; that native cdata case passed separately under LuaJIT. The historical
rolling and stable references remain unchanged and uninstalled.

KOReader disables double-tap detection by default. The viewer now requests it
using its own `disable_double_tap = false` flag; the pinned UIManager restores
the next window's setting on close, so the reader's panel-entry preference is
not changed. The final focused plain-Lua run passed 80 and skipped the one
LuaJIT-only sampling case, which passed separately under LuaJIT. Single taps
inside this viewer can incur KOReader's double-tap recognition delay; verify
that tradeoff on the Kindle along with the other live checks.


## 2026-12-26 — Magnifier as a zooming mode

The user reported that the magnifier button/settings were missing from the
panel configuration and clarified that Magnifier must be a third Zooming mode,
off by default. Panels+ 1.7.0 remains on `main-nightly` base
`68a75096d30af53d3944d21196155cfef4e7eec8` with the uncommitted work above;
Magnifier stable 0.3.0 and clean rolling `main` at
`16f706ef4c2b541eaaaac1939f6064a2704c6df1` remain unchanged. The host source
pin is `035e00b21d0286325ef2e8a7e3b6326f340e2ded`; running host/device not
verified. The pre-existing staged gitlink and `.gitmodules` are preserved.

Added Magnifier alongside Slider and In-config in Zoom settings. Selecting it
enables the magnifier and displays its circular button while panel controls are
shown; other modes leave its gestures inactive and retain their original slider
behavior. Button visibility, position, size and zoom configuration moved into
Zoom settings; Meguru/Magnifier Config now contains only provider selection.
The provider icon now uses opaque black strokes matching the other menu icons.
The button's icon remains opaque in both states, with a small mark when active.
Double-tap detection is requested only while Magnifier mode is active. The
adapter uses the installed Magnifier's version-specific engine functions and
validates them; no target source changes or additional monkeypatch were needed.
The existing detector wrapper remains isolated in the touch tracker.

Before the change, three focused checks failed: no third mode/settings entry,
default magnifier enabled and the settings entry in the wrong submenu. After
the change, focused menu, viewer, gesture and icon-behavior tests pass, with
LuaJIT-only sampling tested separately. The first broad run reported the known
pre-existing teardown failure and one menu test assuming the previous two
modes; the latter expectation was updated to assert all three modes. Final
results and any remaining live-device checks are reported below.
