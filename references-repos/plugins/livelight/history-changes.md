# LiveLight compatibility history

## Current state — 2026-12-26

Panels+ 1.7.0 passed 18 integration cases per reference against stable
1.2.0 and local rolling (unversioned metadata, exact v1.2.0 tag), clean on `main`
at `af2c6bac7a81a2e175319fb57af70d0cb10c31ed`. See the 2026-12-26 entry for
release provenance, test commands and remaining physical checks.

## Previous state — 2026-11-27

Stable 1.2.0 remains the latest. Canonical rolling was already current,
clean on `main` at `af2c6bac7a81a2e175319fb57af70d0cb10c31ed` (v1.2.0).
Each passed 18 gesture integration cases.

The refresh changed no plugin runtime. See the latest dated entry below
for provenance, test scope, and device coverage.

## Previous state

2026-11-15 test rerun: all retained stable and current local rolling suites passed; see the test-suite rerun entry below. No runtime changes or installation.

2026-11-15: Registered stable 1.2.0 and canonical rolling submodule, clean
`main` at `af2c6bac7a81a2e175319fb57af70d0cb10c31ed` (exact v1.2.0 tag).
Both pass 18 reference-backed integration cases using the existing Panels+
adapter without runtime changes. Rolling's runtime is nested at
`rolling.koplugin/livelight.koplugin/`. No installation/commit/publication;
registration staged `.gitmodules` and its pointer, leaving other changes
unstaged. Physical light/input and level-box rendering remain unverified.

## 2026-11-15 — 01: Register existing LiveLight gesture support

User requested registering https://github.com/ironicsans/livelight.koplugin
and verifying the existing manual compatibility fix. Source: Panels+ 1.6.0,
`main-nightly`, base `38022f41209497efcd1ac4e58e456c7d45c1f7e0`. Ongoing
formatter/lint and Meguru reference/fixture changes are preserved. Host pin:
`035e00b21d0286325ef2e8a7e3b6326f340e2ded`; physical device/runtime unverified.

Existing `src/plugins-support/livelight.lua` lets LiveLight's complete edge
slide reach the reader, including when the image is pannable. Classify the
intended relation as Panels+ → LiveLight, Not visual: Panels+ adds no new UI.
LiveLight's own brightness/warmth feedback is its existing UI. Prior tests
use invented touch-zone handlers and are unit coverage only; they do not
establish counterpart integration. New tests will load the actual selected
target's registration and gesture handling, with host/device services mocked.
No target runtime changes, build, installation or publication requested.

GitHub reports latest release v1.2.0, published 2026-10-18. Initial submodule
registration was blocked by read-only Git metadata; retried with escalation.
Stable artifact digest and exact rolling revision/results are recorded below
when verified. Live reader/input/lighting validation remains pending.

### Registration and tests

Canonical source: upstream main/tag v1.2.0 at the SHA above, no local edits.
Stable release ZIP SHA-256:
`fbaff3639981b61d6b26242007d5351214d45cc67c4ab17b6c1e26d314dd9ee8`,
verified against GitHub's API digest. Its `_meta.lua` and `main.lua` are byte
identical to rolling's nested runtime. Upstream omits metadata version and
ZIP license; stable identity is recorded in `releases.md` and enforced using
the adjacent `stable/v1_2_0.sha256`. The unmodified upstream root AGPL license
is retained at `LICENSE`. Stable payload files are not patched.

Registered selector aliases and nested runtime path in compatibility tooling,
and a runtime builder retaining the root license. Existing deployment version
inference requires a metadata version and is not extended here: no deploy
support or live installation is claimed for this unversioned target.

`./run-tests.sh --compatibility-plugin=livelight` runs stable before rolling,
**18 passed / 0 failed / 0 skipped per reference**, from the Panels+ root using
desktop Lua. The fixture loads actual target `main.lua`, calls actual `init`
and captures its four registered touch zones; Panels+'s real dispatch reaches
actual handlers. Tests assert brightness/warmth values and resume-state saves,
pan/release/swipe/multiswipe while pannable and unzoomed, movement off-edge,
quick flicks, disabled/unused/horizontal/center gestures, missing warmth,
suspend timer cleanup, and absent frontlight/touch capabilities. No failures
were observed before a fix; no runtime fix was needed. UI registration,
gesture-range matching, screen, power hardware and timers are fixtures;
`show_level=false` intentionally leaves actual level-box rendering untested.
These are gesture integration checks, not full plugin lifecycle/load-order or
physical-device certification. Existing Panels+ absence/unit tests remain.

User-facing defaults are unchanged: LiveLight's settings choose enabled edges
and controls; Panels+ only passes claimed gestures through. Next action is
optional live reader confirmation of lighting while zoomed. No builds or
installation requested; a recipe smoke-check may create only a `/tmp` payload.

### Final verification of the combined reference update

After formatting the new fixture/specs, all four plugin selectors passed:
Meguru 14/14/14 (1.7.1, 1.8.7, rolling); Ink Away 5/44/44 (4.4.0,
4.5.0, rolling); LiveLight 18/18; existing Kobo 2/2. Kobo's newer upstream
rolling remains deliberately untested/unmodified, as recorded in its history.

`PANELSPLUS_LUA='luajit -l ffi' UV_CACHE_DIR=/tmp/panelsplus-uv-cache
./run-tests.sh --quick --strict` passed Python 101 (one skip), Go worker tests,
and all 13 Lua/dataset jobs: **645 passed, zero failed, five skipped** for
pending Safe mappings. `./check.sh` passed **151 files, zero warnings/errors**;
`bash tests/plugin_workflow_spec.sh` passed **26 checks**, including accepted
unversioned pins, rejection of a tampered pin, and scoped LiveLight syncing.
Shell syntax and whitespace checks passed. A `/tmp` builder smoke-check
confirmed exact copies of both runtime files and the upstream license; it did
not install a plugin or retain a project build artifact. All three newly pinned
release payloads (Meguru, Ink Away and LiveLight) were compared byte-for-byte
and by complete file set to their original ZIPs after `check.sh`: unchanged.
Old stable references and all target runtime working trees remain unchanged.

## 2026-11-15 — Test-suite rerun — Panels+ 1.6.0 / livelight unversioned metadata; release/tag 1.2.0

User requested running all tests and checking green. Source: Panels+ 1.6.0,
`main-nightly`, HEAD `b966904dd0ce1937549a57ab5e02e1657a256f85`;
initial working tree clean. Dataset metadata changed during the broader run;
those changes were preserved. Target canonical `rolling.koplugin/`:
`af2c6bac7a81a2e175319fb57af70d0cb10c31ed`, main, clean working tree and index.
Host source pin: `035e00b21d0286325ef2e8a7e3b6326f340e2ded`;
installed reader/device version was not inspected.

From the Panels+ root, `./run-tests.sh --compatibility-plugin=livelight`
ran retained immutable stable references first, then the existing local rolling
checkout. Passed counts: 1.2.0: 18; rolling: 18; zero failures or skips in each suite.
These are the existing reference-backed desktop Lua tests with mocked KOReader
services; their established scenario scope and physical-device limits remain
as documented above. No counterpart source changes, updates, builds, deployment,
commits or publication. User-facing defaults unchanged. Live reader validation
was not rerun; further device validation remains separate from this test rerun.

Broader validation completed: `./run-tests.sh --strict --quick` passed all 13
Lua/dataset jobs (plain Lua); Python ran 101 tests with one skip and Go passed.
Separate read-only StyLua and gofmt checks passed; Luacheck reported zero
warnings/errors in 150 files. Workflow shell checks: 26 passed.


## 2026-11-27 — Refresh stable and rolling compatibility

Panels+ 1.6.0, clean `main-nightly` at
`da9619b36d735d9cdc215561fbedc440fbe089e5`; KOReader source pin
`035e00b21d0286325ef2e8a7e3b6326f340e2ded`. GitHub's release API reports
[1.2.0](https://github.com/ironicsans/livelight.koplugin/releases/tag/v1.2.0), published 2026-10-18T21:35:35Z.

Rolling started and ended clean on `main` at the SHA above. The metadata
has no version field and the stable suite verifies the pinned payload
using its existing SHA-256 manifest. Each reference passed all 18 real
gesture registration/routing cases. Screen, timers, and power controls
are fixtures. Physical light changes and level-box rendering remain
unverified.

From the Panels+ root, `./run-tests.sh --compatibility-plugin=livelight`
ran stable first and rolling last with zero failures and zero skips after
the refresh. Scoped `run-sync-submodules.sh` checked the four upstream
references and staged only the three changed parent pointers. The target
working trees and indexes are clean. No plugin runtime edits, installation,
commit, or push.


## 2026-12-26 — Stable release refresh and integration verification

Panels+ 1.7.0 on clean `main-nightly` at
`8f34c2b7aecbdbb0e6f19ac7201ff80e6af97e45`. KOReader source pin
`035e00b21d0286325ef2e8a7e3b6326f340e2ded`. The request covers checking
upstream, retaining new stable references, and testing the existing integration.

GitHub’s latest stable is [v1.2.0](https://github.com/ironicsans/livelight.koplugin/releases/tag/v1.2.0), published
2026-10-18. Upstream default-branch HEAD is
`af2c6bac7a81a2e175319fb57af70d0cb10c31ed`. The canonical rolling checkout remained
clean on `main` at `af2c6bac7a81a2e175319fb57af70d0cb10c31ed`
(unversioned metadata, exact v1.2.0 tag).

The current pin already matches the latest version.

Ran from the Panels+ root with Lua 5.5.1, stable first and local rolling last.

```bash
./run-tests.sh --compatibility-plugin=livelight --compatibility-plugin-version=1.2.0
./run-tests.sh --compatibility-plugin=livelight --compatibility-plugin-version=rollingrelease
```

Every selected suite passed 18 cases with zero failures or skips.
The actual LiveLight runtime registers touch zones and handles warmth,
brightness, absent device capabilities, and suspend cleanup with host and
device fixtures. Physical touch and frontlight behavior are pending.

No runtime changes, rolling fetch, build, installation, staging or commit.
Testing was pairwise. Full general/dataset suites were outside this refresh.
