# Recur round 5 — LFO routing + 30 patches Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Four routable LFOs (engine + MOD dock page + per-knob routes, saved in presets) and 30 new
unique patches with ~95 new presets.

**Architecture:** LFO math lives in a new plain-C core unit (`rc_lfo`). LFO params and routes ride the
existing value-set machinery as ordinary keys (`bpm`, `lfoN.*`, `mod.L.<target>`), so settings,
presets, morph, undo and the edited dot carry them with no new storage path; the render path applies
modulation to copies of `base`/`uval` each frame. The dock gains a fifth page and a route popup.
Patches are independent `.glsl` + preset `.json` files, built in five parallel worktrees.

**Tech Stack:** C11 (libobs), C++17/Qt 6.11.1 (dock), OBS effect dialect via the GLSL shim, CMake/ctest.

**Spec:** `docs/superpowers/specs/2026-12-03-recur-round5-lfos-patches-design.md`

## Global Constraints

- Every patch ≤ 8 ms/frame at 720p on the A18 Pro (host test `all_patches`, measured serially with OBS closed).
- Patches compile on GL and D3D11 (Windows CI); one feedback pass per frame; stateful patches self-seed from an empty buffer.
- Every patch complete, bold and saturated at defaults with no input; never muddy, grey or dark; never a re-tint of another patch.
- Macro-bound uniform defaults sit at range midpoints.
- LFO motion never writes settings; dock idle (no routes, not on MOD) = no repaints/timers beyond the existing 250 ms poll.
- No Nintendo/Game Boy names in public material; README says what things do (no "won't do" sections).
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Parallel agents must not run the 8 ms budget (`RECUR_NO_BUDGET=1`): concurrent GPU load makes it meaningless; budget is checked once, serially, in Task 9.

## Review Focus

1. **Preset switch leaves stale routes** — loading a preset must clear every `mod.*` user value not in the preset, or the old preset's motion bleeds into the new one. Test in Task 3 (`lfo_routes`: apply routed preset, then a route-less preset → target stops moving).
2. **Routed int control** — an `@int` uniform under an LFO must stay whole (shader gets `int`), never e.g. 2.5. Test in Task 1 (`route_int_rounds`).
3. **Modulation past a range edge** — amount 1.0 on a knob near max must clamp, never exceed max (feedback blow-up / NaN). Test in Task 1 (`route_clamps`).
4. **Changing rate mid-cycle** — the LFO output must not jump when rate/sync/BPM change. Test in Task 1 (`rate_change_continuous`).
5. **Old presets / scenes from round 4** — load with no LFO keys and look exactly as before (all amounts 0). Test in Task 3 (`legacy_scene` still passes; `lfo_routes` checks an old preset's live values are unmodulated).

---

### Task 0: Host-test plumbing for many patches (main, before the parallel work)

**Files:** Modify `tools/recur_host_test.c` (`case_all_patches`), `tools/contact.sh`.

- [ ] **Step 1:** In `case_all_patches`, replace the two hard-coded arrays with one table `static const struct { const char *id; int input; } shipped[]` (the current 20; `input = 1` for mirror, datamosh, slitscan, pixelsort, crt). Add `RECUR_PATCH_ONLY=<id>[,<id>...]`: when set, only those ids are checked (still compile/alive/snap, plus the input run for input patches) and the "missing from shipped" check is skipped. Document it in the header comment.
- [ ] **Step 2:** `contact.sh`: `PATCHES` / `INPUT_PATCHES` overridable from the environment (`RECUR_CONTACT_PATCHES`, `RECUR_CONTACT_INPUT`), defaults unchanged.
- [ ] **Step 3:** Build; run `RECUR_NO_BUDGET=1 RECUR_PATCH_ONLY=ink,crt build/recur_host_test build/recur.plugin out/host all_patches` → `PASS all_patches`. Commit `test(host): RECUR_PATCH_ONLY + shipped table; contact sheet lists from env`.

---

## Track A — LFOs (worktree `round5-lfo`, sequential)

### Task 1: Core LFO unit

**Files:** Create `src/core/rc_lfo.h`, `src/core/rc_lfo.c`, `tests/test_lfo.c`; modify `CMakeLists.txt` (core lib sources + `lfo` in the test list).

**Interfaces — Produces:**
```c
typedef enum { RC_LFO_SINE, RC_LFO_TRI, RC_LFO_SAW, RC_LFO_SQUARE, RC_LFO_RANDOM, RC_LFO_SHAPES } rc_lfo_shape;
#define RC_LFO_COUNT 4
#define RC_LFO_DIVS 8          /* 8 bars, 4 bars, 2 bars, 1 bar, 1/2, 1/4, 1/8, 1/16 */
#define RC_MOD_MAX_ROUTES 16
typedef struct { int shape, sync, div; float rate_hz, phase; } rc_lfo_params; /* rate 0.01..10 */
typedef struct { double phase[RC_LFO_COUNT]; float rnd_from[RC_LFO_COUNT], rnd_to[RC_LFO_COUNT];
                 unsigned rnd_seed[RC_LFO_COUNT]; double beat; float bpm; } rc_lfo_state;
void  rc_lfo_init(rc_lfo_state *s, unsigned seed);            /* beat 0, bpm 120 */
/* advance by dt seconds: beat += dt*bpm/60; free LFOs phase += dt*rate; synced LFOs phase = beat/beats_per_cycle(div) */
void  rc_lfo_step(rc_lfo_state *s, const rc_lfo_params p[RC_LFO_COUNT], float bpm, double dt);
float rc_lfo_value(const rc_lfo_state *s, const rc_lfo_params *p, int i); /* -1..1, includes p->phase offset */
float rc_lfo_shape_at(int shape, double phase, float rnd_from, float rnd_to); /* pure, for the dock scope */
double rc_lfo_div_beats(int div);                            /* 32,16,8,4,2,1,0.5,0.25 */
/* tap tempo: feed tap times (seconds); returns 1 and sets *bpm (40..240) once >= 2 taps within 2 s gaps
 * (averages the last 4 intervals); a gap > 2 s restarts. On every accepted tap the caller sets beat to a bar start. */
typedef struct { double t[5]; int n; } rc_tap;
int   rc_tap_add(rc_tap *t, double now, float *bpm);
/* modulation of one control: base + sum(lfo*amount)*(max-min)/2, clamped; is_int rounds after clamp */
float rc_mod_apply(float base, float min, float max, int is_int, const float lfo[RC_LFO_COUNT], const float amount[RC_LFO_COUNT]);
```
Random shape: at each phase wrap draw a new target from `rnd_seed` (xorshift), output eases `rnd_from→rnd_to` with smoothstep over the cycle. Free-rate phase accumulates (so a rate change never jumps); synced phase is derived from `beat`, and a BPM change keeps `beat` (no jump).

- [ ] **Step 1: Failing tests** in `tests/test_lfo.c` (existing `check.h` style):
  - `shapes_at_quarter`: `rc_lfo_shape_at(SINE,0.25,..)==1`, `TRI` at 0→−1, 0.5→1; `SAW` 0→−1, 0.999→≈1; `SQUARE` 0.1→1, 0.6→−1.
  - `rate_change_continuous`: step 1 Hz sine 0.3 s, change rate to 7 Hz, one more step of 1 ms → |Δvalue| < 0.05.
  - `sync_follows_beat`: bpm 120, div 1 bar (4 beats = 2 s): after 1.0 s total, phase fract == 0.5 (±1e-6); after BPM→60 and 1 s more, phase == 0.75.
  - `random_smooth_bounded`: 10 000 steps of 1/60 s at 3 Hz: all values in [−1,1], max |Δ| per step < 0.2.
  - `route_clamps`: `rc_mod_apply(0.95, 0, 1, 0, {1,0,0,0}, {1,0,0,0}) == 1.0`; negative side clamps to min; NaN base → min.
  - `route_int_rounds`: `rc_mod_apply(2, 0, 8, 1, {0.3,..}, {0.5,..})` → `3.0f` (2 + 0.3·0.5·4 = 2.6 → 3).
  - `route_sums`: two LFOs at 0.5 with amounts 0.5 and −0.5 → base unchanged.
  - `tap_tempo`: taps at 0, 0.5, 1.0, 1.5 → bpm 120; then a tap at 4.0 restarts (returns 0).
- [ ] **Step 2:** `cmake --build build && ctest --test-dir build -R lfo` → FAIL (undefined symbols).
- [ ] **Step 3:** Implement `rc_lfo.c`.
- [ ] **Step 4:** `ctest --test-dir build` → all PASS.
- [ ] **Step 5:** Commit `feat(core): rc_lfo — four LFOs, beat clock, tap tempo, route math`.

### Task 2: Value-set rules for route keys

**Files:** Modify `src/core/rc_preset.c/.h`; tests in `tests/test_preset.c`, `tests/test_presetio.c`.

**Interfaces — Produces:** `int rc_mod_key_parse(const char *key, int *lfo, const char **target)` in `rc_preset.h` — 1 for `mod.<1-4>.<target>` (target non-empty), sets lfo 0-based. Rule: in `rc_valueset_lerp` a `mod.` key present on one side only lerps from/to 0 (FLOAT); in `rc_valueset_differs` an absent `mod.` key in `cur` counts as 0.

- [ ] **Step 1: Failing tests:** `lerp_route_fades_in` (a lacks `mod.1.zoom`, b has 0.8 → t=0.5 gives 0.4); `lerp_route_fades_out` (a has 0.8, b lacks → t=0.5 gives 0.4, t=1 gives 0 present); `differs_absent_route_is_zero` (preset `mod.2.zoom`=0 vs cur without it → not differing); `mod_key_parse` (`mod.3.u.foo` → lfo 2, target `u.foo`; `mod.5.zoom`, `mod.1.`, `modx` → 0). Presetio: a preset JSON with `"lfo1.shape": 4, "mod.1.zoom": 0.3` round-trips through write/read.
- [ ] **Step 2:** run → FAIL. **Step 3:** implement. **Step 4:** `ctest` all PASS.
- [ ] **Step 5:** Commit `feat(core): route keys fade in/out across morph; absent route = 0`.

### Task 3: Source integration (settings, presets, render, state, tap)

**Files:** Modify `src/obs/recur_source.c`, `src/core/rc_controls.{c,h}` (LFO param key table), `tools/recur_host_test.c`.

**Interfaces — Consumes:** Task 1, Task 2. **Produces (for Task 4):**
- Settings keys (doubles): `bpm` (40–240, def 120), `lfoN.shape` (0–4, STEP), `lfoN.rate` (0.01–10), `lfoN.sync` (0/1, STEP), `lfoN.div` (0–7, STEP), `lfoN.phase` (0–1), N=1..4; defaults: L1 sine 0.1 Hz free; L2 tri sync div 3 (1 bar); L3 random 0.5 Hz free; L4 saw sync div 5 (1/4). Routes `mod.L.<target>` −1..1 (unset = 0). Routable targets: core keys, `macro1..8`, `u.<name>` of float/int uniforms with no `@macro`.
- `recur_state` JSON gains: `"mod":{"bpm":…, "beat":…, "t":<source time of the snapshot>, "lfos":[{"shape","rate","sync","div","phase","value"}×4]}`, `"routable":[keys…]`, and route keys inside `values`.
- New proc `recur_tap()` (no args): feeds `rc_tap_add` with the source's clock; on accept writes `bpm` and sets `beat` to the next whole bar boundary at the tap (beat = ceil-to-bar so the tap is beat 1).

Steps:
- [ ] **Step 1: Host test `lfo_routes`** (add to case table + header list): create a source on the `default` patch; set `mod.1.zoom` = 1.0, `lfo1.rate` = 2; render 60 frames; read `recur_state` `values.zoom`/the effective zoom (expose effective core values under `"effective":{key:value}` in state for routed keys only); assert it varies across 3 snapshots (spread > 0.01) **and** settings `zoom` is unchanged. Then apply a shipped preset with no routes: effective == base (no motion) and no `mod.*` user values remain in settings. Then apply `ink-storm` (round-4 preset): edited == false. Run → FAIL.
- [ ] **Step 2:** LFO keys through values: extend `rc_values_from_settings`, `rc_values_target` (defaults + clamps from the key table; any `mod.*` key from the doc whose target is routable is kept, clamped −1..1, others logged/ignored), `rc_values_to_data`, `rc_values_live`, `rc_values_apply` (stores into `f->lfo_params[4]`, `f->bpm`, and a route table `f->route_amt[RC_C_COUNT + RC_MAX_UNIFORMS][4]` resolved against `ulist`; dormant routes to missing uniforms are simply not resolved). Route keys in settings are enumerated with `obs_data_first`/`obs_data_item_next`.
- [ ] **Step 3:** Preset apply clears stale routes: before writing a preset's values, unset every `mod.*` user value in settings (in the UI-thread settings task where values are written).
- [ ] **Step 4:** Render: `rc_tick` calls `rc_lfo_step(&f->lfo, f->lfo_params, f->bpm, seconds)` (after morph). `rc_set_uniforms` builds modulated copies of `base` and the uniform floats via `rc_mod_apply` before `rc_controls_for_frame`, and sets `lfo1..4` to the LFO values (remove them from the zero list; audio stays zero).
- [ ] **Step 5:** `rc_proc_state` additions + `recur_tap` proc (register next to the existing procs). Snapshot published by tick under `state_mutex` like `pub_live`.
- [ ] **Step 6:** `ctest` all PASS; `RECUR_NO_BUDGET=1 build/recur_host_test build/recur.plugin out/host` → every case PASS (incl. `legacy_scene`, `presets_apply`, morph cases, `lfo_routes`).
- [ ] **Step 7:** Commit `feat(source): four LFOs drive routed controls; routes save with presets; recur_tap`.

### Task 4: Dock — MOD page, route popup, knob markers

**Files:** Modify `src/dock/rc_panel.{h,cpp}`, `src/dock/rc_knob.{h,cpp}`, `src/dock/recur_dock.cpp` (bind `onTap` → `recur_tap`, writes via existing `onSet`), `tools/dock_fixtures/` (new fixture JSON with `mod` + routes), `tools/dock_preview.cpp`, `tools/pixel_test.cpp`, `data/locale/en-US.ini`.

**Interfaces — Consumes:** Task 3 state JSON + keys. **Produces:** `RcPanel::TabMod` (order `TabFeedback, TabMacros, TabPatch, TabMod, TabSetup`), `std::function<void()> onTap`, `RcPanel::openRoute(const QString &key)` / `routeKey()` (popup open on a knob), `RcKnob::setMod(float modulatedValue, int lfoMarker /*0 none, 1-4, 5='+'*/)`.

Layout per spec §B5 (rows: shape cell click-cycles, rate knob — Hz free, division label when synced — `S` switch, 4-px-tall scope, route summary; BPM knob + TAP cell). Popup per §B6: `LFO 1 2 3 4` cells (non-zero ones lit), one amount knob −100..+100 editing the selected LFO's `mod.L.<key>`, `CLEAR` (sets all four to 0), B/Escape closes; right-click on routable knobs only (`routable` list). Clicking a route summary on MOD jumps to the knob's tab/page. Animation: one `QTimer` at 66 ms runs only while (visible) && (MOD tab || current tab shows a routed knob); LFO values extrapolated from `mod.beat/t` + params with `rc_lfo_shape_at` (link core `rc_lfo` into the dock target); repaint only affected knob rects/scopes. Shift-drag on a scope edits `lfoN.phase`.

- [ ] **Step 1: Failing preview/pixel checks:** dock_preview renders `mod.json` fixture on TabMod and with the popup open (PNG written); pixel_test asserts: idle with no routes on FDBK → no timer active and `painted()` empty after 1 s; with a routed `zoom` on FDBK → timer active, painted region ⊂ zoom knob rect; tab cycle ▲▼ visits 5 tabs; right-click on a non-routable toggle opens nothing.
- [ ] **Step 2:** run → FAIL. **Step 3:** implement. **Step 4:** `ctest` (dock_preview, pixel_test, code_preview) PASS; inspect the MOD PNGs (Read the images) for legibility at scale 2.
- [ ] **Step 5:** Install (`sh tools/install.sh`), open OBS if the screen is unlocked, check log for `[recur] dock ready`, quit OBS. Commit `feat(dock): MOD page, route popup, modulated knob ticks, tap tempo`.

---

## Track B — 30 patches (five parallel worktrees, data only)

### Tasks 5a–5e: Patch batches

Each batch is its own worktree/branch `round5-patches-<a..e>` off main after Task 0, touching **only** `data/patches/<id>.glsl` and `data/presets/<id>*.json`.

| Task | Patches |
|---|---|
| 5a | aurora, caustics, lightning, dunes, harmonograph, edgeglow |
| 5b | vector, lattice, hyperbolic, moire, dither, echo |
| 5c | lavalamp, galaxy, topo, circuit, waves, thermal |
| 5d | life, fireworks, bokeh, horizon, frost, shatter |
| 5e | branch, ribbons, halftone, ascii, rain, prism |

Looks per the spec table §C9. Input-processing patches (edgeglow, echo, thermal, shatter, halftone, ascii, rain, prism) follow `datamosh.glsl`'s contract: `inputFeed` (def 1) puts the input into the effect, Input Mix lays the clean input back, and with no input they process their own built-in picture.

Per patch:
- [ ] **Write the patch:** header comment in the house style (what it looks like; how Zoom/Rotate/Decay/Hue Shift/Input Mix act; macro list), `@group`s, up to 8 `@macro`s with defaults at range midpoints. Read 2–3 existing patches first (`ink.glsl`, `datamosh.glsl`, `truchet.glsl`) and `data/patch/prelude.effect` for built-ins; avoid GLSL-only features the shim can't map (check `src/core/rc_shim.c`): no `const` arrays, no `%` on ints, loops with constant bounds.
- [ ] **Presets:** `<id>.json` (defaults, name `"<Title>"`) + 1–2 named variations `<id>-<variant>.json` (name `"<Title> — <Variant>"`, tags), at least one with LFO routes, e.g. `"lfo1.rate":0.08, "mod.1.macro2":0.4` (keys per Task 3; they are accepted once Track A merges).
- [ ] **Check:** `cmake --build build && RECUR_NO_BUDGET=1 RECUR_PATCH_ONLY=<ids of the batch> build/recur_host_test build/recur.plugin out/host all_patches` → PASS; Read `out/host/<id>.ppm` (convert with `ffmpeg -y -i out/host/<id>.ppm out/host/<id>.png`) and judge it against the Global Constraints' look rules and the spec's one-liner; iterate until it reads clearly as that thing. Also print one timing run with `RECUR_FRAME_MS=1` and report the mean (informational; under parallel load).
- [ ] **Commit per patch:** `feat(patch): <id> — <one-line look>`.

Batch done = 6 patches + presets committed, batch host check PASS, a 3×2 contact strip `RECUR_CONTACT_PATCHES="<ids>" sh tools/contact.sh out/host out/batch-<x>.png` reviewed. Report each patch's mean ms.

### Task 6: LFO-routed presets for the existing 20 (after Task 3 merges)

**Files:** Create `data/presets/<patch>-<variant>.json` ×20.
- [ ] One preset per existing patch that uses 1–3 routes to make the look evolve on its own (slow free LFOs on structure macros, a synced one on something rhythmic), based on that patch's best current preset. `RECUR_NO_BUDGET=1 RECUR_PRESET_ONLY=<id> … presets_apply` per preset, snap reviewed. Commit `feat(presets): a moving preset for every round-1/2 patch`.

---

### Task 9: Integration (main)

- [ ] Merge Track A, then 5a–5e, then Task 6 into main (no conflicts expected: disjoint files).
- [ ] Add the 30 ids to the `shipped` table (input flag on the 8) and to `contact.sh` defaults (5 columns, ten rows; input row = the 13 input patches).
- [ ] Quit OBS. Serial full run: `ctest --test-dir build` and `build/recur_host_test build/recur.plugin out/host` **with** the budget → all PASS. Any patch over 8 ms: optimise or reduce its default cost; re-run.
- [ ] Regenerate `docs/contact.png`, Read it; any patch muddy/dark/re-tint-like gets fixed or swapped (record in `docs/review-log.md`).
- [ ] README: patch table (50), preset count, input-processing list, MOD page + routing + TAP section, `lfo1..4` in Writing patches, dock pages list (five), `RECUR_PATCH_ONLY` in Testing. Regenerate `docs/dock.png` with the MOD page.
- [ ] Final whole-branch review (fresh reviewer, most capable model) → fix findings.
- [ ] `sh tools/install.sh`; push main; watch Windows CI to green (D3D11 compile of all 50).
- [ ] Update memory `project_recur.md`.
