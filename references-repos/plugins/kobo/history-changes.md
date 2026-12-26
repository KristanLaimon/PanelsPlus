# Kobo compatibility history

## Current state — 2026-12-26

Panels+ 1.7.0 passed 2 integration cases per reference against stable
0.4.1 and local rolling (0.4.1), clean detached HEAD
at `607691b84f93831111980f1537c84d4ca695e643`. See the 2026-12-26 entry for
release provenance, test commands and remaining physical checks.

## Previous state — 2026-11-27

Stable 0.4.1 remains the latest. Canonical rolling is clean detached HEAD
at `607691b84f93831111980f1537c84d4ca695e643` (metadata 0.4.1). Each passed
both Bluetooth page-turn action cases.

The refresh changed no plugin runtime. See the latest dated entry below
for provenance, test scope, and device coverage.

## Previous state

2026-11-15 test rerun: all retained stable and current local rolling suites passed; see the test-suite rerun entry below. No runtime changes or installation.

2026-11-15: Latest upstream stable remains v0.4.1 (published 2026-02-20).
Upstream HEAD is `cd2f75d9da57c2a4e4cfa6bbe8ab569e4ba29318`, dated
2026-11-14; local rolling stays at
`baa133794c8567a68068c7337d68d2fbf05631c7` (clean detached HEAD).
The user requested checking for updates; no rolling update or installation
was requested/performed. New upstream code is not tested here.

## 2026-11-15 — 01: Check upstream updates

Panels+ 1.6.0, `main-nightly`, base
`38022f41209497efcd1ac4e58e456c7d45c1f7e0`. Host source pin:
`035e00b21d0286325ef2e8a7e3b6326f340e2ded`. Existing in-progress parent
changes and staged Meguru/LiveLight reference registration are preserved.

Queried GitHub `/repos/OGKevin/kobo.koplugin/releases/latest` and
`/repos/OGKevin/kobo.koplugin/commits/HEAD` without fetching/updating local
refs. Stable v0.4.1 is unchanged upstream. New rolling HEAD is titled
`fix(bluetooth): detach spawned daemons from onboard storage (#244)`;
this availability check is not a compatibility result for that code.

Before this check, `./run-tests.sh --compatibility-plugin=kobo` passed two
actual Bluetooth action-dispatch integration cases per existing stable and
local rolling reference. Host Dispatcher/hardware are fixtures; physical
Bluetooth, plugin discovery and full load-order/lifecycle are unverified.
Earlier evidence remains in `../../relationships.md` (2026-11-07 entry).
No build/install/commit/push; next action is updating/testing rolling only
if requested.

After the combined Meguru/Ink Away/LiveLight registration changes, the same
`./run-tests.sh --compatibility-plugin=kobo` selector was rerun: 2 stable and
2 existing-rolling cases pass, with the same real-action/mock-hardware scope.
No local Kobo reference or runtime file changed.

## 2026-11-15 — Test-suite rerun — Panels+ 1.6.0 / kobo 0.4.1

User requested running all tests and checking green. Source: Panels+ 1.6.0,
`main-nightly`, HEAD `b966904dd0ce1937549a57ab5e02e1657a256f85`;
initial working tree clean. Dataset metadata changed during the broader run;
those changes were preserved. Target canonical `rolling.koplugin/`:
`baa133794c8567a68068c7337d68d2fbf05631c7`, detached HEAD, clean working tree and index.
Host source pin: `035e00b21d0286325ef2e8a7e3b6326f340e2ded`;
installed reader/device version was not inspected.

From the Panels+ root, `./run-tests.sh --compatibility-plugin=kobo`
ran retained immutable stable references first, then the existing local rolling
checkout. Passed counts: 0.4.1: 2; rolling: 2; zero failures or skips in each suite.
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
[0.4.1](https://github.com/OGKevin/kobo.koplugin/releases/tag/v0.4.1), published 2026-02-20T10:58:00Z.

Before the sync, rolling was clean detached HEAD
`baa133794c8567a68068c7337d68d2fbf05631c7` (metadata 0.4.1). The stable
and updated rolling references each passed both actual next/previous
action routes into Panels+. KOReader Dispatcher and Bluetooth hardware
are fixtures. Pairing and physical input remain unverified.

From the Panels+ root, `./run-tests.sh --compatibility-plugin=kobo`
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

GitHub’s latest stable is [v0.4.1](https://github.com/OGKevin/kobo.koplugin/releases/tag/v0.4.1), published
2026-02-20. Upstream default-branch HEAD is
`607691b84f93831111980f1537c84d4ca695e643`. The canonical rolling checkout remained
clean detached HEAD at `607691b84f93831111980f1537c84d4ca695e643`
(0.4.1).

The current pin already matches the latest version.

Ran from the Panels+ root with Lua 5.5.1, stable first and local rolling last.

```bash
./run-tests.sh --compatibility-plugin=kobo --compatibility-plugin-version=0.4.1
./run-tests.sh --compatibility-plugin=kobo --compatibility-plugin-version=rollingrelease
```

Every selected suite passed 2 cases with zero failures or skips.
The actual Kobo Bluetooth actions dispatch next and previous panel navigation.
Dispatcher and hardware are fixtures. Physical Bluetooth is pending.

No runtime changes, rolling fetch, build, installation, staging or commit.
Testing was pairwise. Full general/dataset suites were outside this refresh.
