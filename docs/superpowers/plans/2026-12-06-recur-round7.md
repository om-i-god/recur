# Recur round 7 — simulations + audio — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Patches can keep simulation state (state buffers, repeated gather steps, scatter steps); Recur listens to an OBS audio source (uniforms + LOW/MID/HIGH/FLOW mod sources); 10 simulation patches and 50 `-live` presets use both.

**Architecture:** A new pure-C `rc_sim` parses `@state/@step/@scatter` annotations; `rc_patch_assemble` emits one technique per step; `recur_source.c` owns the extra texrenders and drives the steps before Generate. Understory's analyser is ported as `rc_audio`; its four envelopes join the LFOs as mod sources through a widened `rc_mod_apply`.

**Tech Stack:** C11 + libobs 33 (GL / D3D11 effects), C++17 Qt 6.11.1 dock, ctest, `tools/recur_host_test`.

**Spec:** `docs/superpowers/specs/2026-12-05-recur-round7-simulations-design.md`

## Global Constraints
- 8 ms per 1/60 s at 720p on the A18 Pro (`all_patches`, OBS closed); sims catch up at most 2 ticks per frame.
- Every patch compiles on GL and D3D11 (Windows CI green); HLSL keywords stay renamed by the prelude.
- Patches without sim declarations: byte-identical pipeline and output (no new passes, no new cost).
- No audio / missing audio source: every audio value 0, every existing patch and preset looks exactly as before.
- Audio and LFO motion and pad bends never write settings; audio source + gains are per-source settings, never in presets.
- Value-set keys: LFO routes stay `mod.<1-4>.<key>`; audio routes are `mod.low|mid|high|flow.<key>`. Route cap 24.
- Bold saturated colour; no sim blows up (NaN/inf), dies, freezes or goes uniform at any macro/bend/LFO extreme or frame rate.
- No Nintendo/Game Boy names in public material; READMEs describe what things do.
- New data files need `cmake -S . -B build` re-run. Worktrees: `ln -s ~/dev/recur/deps <wt>/deps`.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus
1. Editing a sim patch in the code editor (state declarations change size/count mid-run) → buffers rebuilt, no crash, no stale texture bound. Test: host case `sim_engine` swaps code between two declaration sets.
2. Freeze, resize and patch crossfade on a sim patch → freeze holds sims, resize clears them, crossfade shows the old patch fading. Test: `sim_engine`.
3. Audio source removed/renamed while hooked → no callback on a freed source, values glide to 0. Test: `audio_react` removes the feed source.
4. A preset with audio routes loaded into an older build's value set / old preset with no audio keys → loads unchanged. Test: `test_presetio` round-trip + `audio_react`.
5. Low frame rate (30 fps, and a 100 ms hitch) on a sim → same sim speed, no blow-up. Test: `sim_stability` with RECUR frame dt override.

---

### Task 1: `rc_sim` — declarations and assembly

**Files:**
- Create: `src/core/rc_sim.{c,h}`, `tests/test_sim.c`
- Modify: `src/core/rc_patch.{c,h}`, `tests/test_patch.c`, `data/patch/prelude.effect`, `data/patch/passes.effect`, `CMakeLists.txt` (`rc_test(sim)`)

**Interfaces:**
- Produces:
  ```c
  #define RC_SIM_MAX_STATES 4
  #define RC_SIM_MAX_STEPS 12
  #define RC_SIM_MAX_DRAWS 64
  typedef struct { char name[32]; float scale; int fixed_w, fixed_h; int full; } rc_sim_state;   /* scale 0.25..1 or fixed WxH ≤1024 */
  typedef struct { char fn[32]; int target; int repeat; int scatter; int source; int accumulate; } rc_sim_step;
  typedef struct { rc_sim_state s[RC_SIM_MAX_STATES]; int nstates; rc_sim_step st[RC_SIM_MAX_STEPS]; int nsteps; char error[256]; } rc_sim_decl;
  int rc_sim_parse(const char *code, rc_sim_decl *out);   /* 0 ok (nstates==0 when none); -1 with "line N: msg" */
  ```
  `rc_patch_assemble` takes the parsed decl (via `rc_patch_info.sim`), emits per state `uniform texture2d rcState<i>;`, `uniform float2 <name>Texel;`, helpers `float4 <name>(float2 uv)` and `float4 <name>At(int2 px)` (Load), and per step a technique `Step<k>` (gather: pixel shader calling `<fn>(uv)`; scatter: vertex shader reading `<source>` texel by vertex index/uv, calling `<fn>`, pixel shader writing the colour). Syntax is the builder's (spec allows); document it in the header.
- Prelude adds: `iStep`, `iSeed`, `iKick`, `iSnare`, `iHat`, `iFlow`, `iAudio` uniforms (values come later; unset = 0).

- [ ] Write `test_sim.c`: parse a fluid-shaped decl (2 states, a step ×20), a scatter decl, no decl (nstates 0), and errors (5 states, unknown target, repeat total > 64, fixed > 1024, step fn missing) each with the right line number.
- [ ] Run `ctest -R sim` → fails (not built).
- [ ] Implement `rc_sim_parse`; extend `rc_patch_assemble` and `test_patch.c` (no decl → output identical to before, byte for byte; with decl → techniques `Step0..` present, user line mapping unchanged).
- [ ] `cmake --build build && ctest --test-dir build` → all pass.
- [ ] Commit `feat(sim): state/step/scatter declarations and per-step techniques`.

### Task 2: sim engine in the source

**Files:**
- Modify: `src/obs/recur_source.c`, `tools/recur_host_test.c`
- Create: `tools/sim_fixtures/gather.glsl`, `tools/sim_fixtures/scatter.glsl`, `tools/sim_fixtures/gather2.glsl`

**Interfaces:**
- Consumes: Task 1 (`rc_sim_decl` from the compiled patch, techniques `Step<k>`).
- Produces: sims run before Generate; env `RECUR_SIM_DT=<s>` in the host forces the frame dt (for Review Focus 5).

- [ ] **Spike first:** `scatter.glsl` (64×64 agents table written by a gather step, scattered as `GS_POINTS` additive into a 16F buffer, vertex-stage `Load`). Run on macOS GL; push a branch `r7-spike` and check Windows CI compiles + renders it. If either refuses, implement the gather-splat fallback for both (spec call) and note it in the header comment.
- [ ] Host case `sim_engine`: gather fixture (counter in a state buffer that the output shows) advances 1 tick per 1/60 s at RECUR_SIM_DT 1/60 and 2 at 1/30, capped at 2 at 0.1; repeat ×N runs N draws (`iStep` 0..N-1 visible); scatter fixture deposits the expected count (sum of the target ≈ agents × amount); freeze holds state; resize clears; swapping code to `gather2.glsl` (different sizes/count) rebuilds without crash; a non-sim patch renders identically to main (snap compare with `default`).
- [ ] Run → fails.
- [ ] Implement: texrenders per state (ping-pong pair for gathered targets, `GS_RGBA16F`/`GS_RGBA32F`), one cached vertex buffer of points for scatter sources, step loop with fixed tick 1/60 s and catch-up ≤ 2, draw cap, `iSeed` per fresh start, state bound to feedback/output, lifecycle (clear on resize/fresh start/patch change; keep across same-patch presets; freeze stops steps), destroy on patch change.
- [ ] Full host test passes (`all_patches` unchanged timings for the 50).
- [ ] Commit `feat(sim): the source runs simulation steps (gather, scatter, catch-up)`.

### Task 3: `rc_audio` — the analyser (parallel with 1–2)

**Files:**
- Create: `src/core/rc_audio.{c,h}`, `tests/test_audio.c` (port of `~/dev/understory/src/core/us_audio.{c,h}` and its tests in `~/dev/understory/tests/test_core.c`)
- Modify: `CMakeLists.txt`

**Interfaces:**
- Produces: `rc_audio` struct (same fields as `us_audio`), `rc_analyzer_create/destroy/push/update/reset` with Understory's signatures and semantics, renamed `us_`→`rc_`. Thread safety via a small mutex in `rc_audio.c` (no OBS dep; pthread or the existing `us_thread.h` pattern copied).
- [ ] Port the tests (kick/snare/hat detection on synthetic signals, auto-gain, silence → 0, flow idles > 0) → fail, then port the code → pass.
- [ ] Commit `feat(audio): analyser ported from Understory`.

### Task 4: audio in the source + LOW/MID/HIGH/FLOW mod sources

**Files:**
- Modify: `src/core/rc_lfo.{c,h}`, `tests/test_lfo.c`, `src/core/rc_presetio.c` (if keys are filtered), `tests/test_presetio.c`, `src/obs/recur_source.c`, `tools/recur_host_test.c`
- **After Task 2 merges** (same file).

**Interfaces:**
- Consumes: Task 3.
- Produces:
  ```c
  #define RC_MOD_SOURCES 8   /* 0-3 LFO 1-4, 4 LOW, 5 MID, 6 HIGH, 7 FLOW */
  #define RC_MOD_MAX_ROUTES 24
  float rc_mod_apply(float base, float min, float max, int is_int, const float src[RC_MOD_SOURCES], const float amount[RC_MOD_SOURCES]);
  ```
  Settings: `audio_source` (string, default "Desktop Audio"), `audio_sens` (0..2, 1), `audio_bass`, `audio_mid`, `audio_high` (0..2, 1). Value-set keys `mod.low|mid|high|flow.<key>`. `recur_state` gains `"audio":{"source":..,"active":..,"low":..,"mid":..,"high":..,"flow":..}` and routes for the 4 new sources in the existing routes shape. Proc `recur_audio_feed(in string pattern)` (host test only path: `"kick120"` synthesises the pattern into the analyser, `"off"` stops).
- LOW = max(kick, bass·0.6), MID = max(snare, mid·0.6), HIGH = max(hat, high·0.6), FLOW = `flow`; all glide (the analyser's envelopes already do).
- [ ] `test_lfo.c`: audio sources add like LFOs (0..1 unipolar), 24-route cap, old 4-source behaviour unchanged. `test_presetio.c`: audio route keys round-trip; a preset without them loads unchanged.
- [ ] Host case `audio_react`: no feed → `iKick` etc. 0 and the default patch's snap identical to main; `kick120` → uniforms move (kick > 0.3 within 1 s), a LOW→zoom route moves the effective value and returns between hits, settings untouched; removing the audio source while hooked → no crash, values glide to 0.
- [ ] Implement hook/unhook (Understory's `hook_audio` pattern, weak ref, rehook on rename/creation), analyser update on the video tick, uniforms, properties group "Audio", state JSON.
- [ ] Full host test + ctest pass. Commit `feat(audio): Recur listens; LOW/MID/HIGH/FLOW route like LFOs`.

### Task 5: dock — audio on SETUP, route popup, MOD meters

**Files:**
- Modify: `src/dock/rc_panel.{h,cpp}`, `src/dock/recur_dock.cpp`, `tools/dock_fixtures/*.json` (+ new `audio.json`), `tools/pixel_test.cpp`, `tools/dock_preview.cpp`
- **After Task 4.**

- [ ] pixel_test: route popup shows 8 cells (LFO 1–4, LOW MID HIGH FLOW) and ◀ ▶ walk all 8; MOD page draws four audio meters from `audio` state; SETUP shows the audio source field (menu lists OBS audio sources) + sensitivity/gain knobs; idle economy: meters repaint only while `active` > 0 or a value is non-zero.
- [ ] Implement; `ctest` (dock_preview, pixel_test) pass. Commit `feat(dock): audio source on SETUP, audio routes, meters`.

### Tasks 6–9: the simulation patches (parallel, after Task 2; audio uniforms are declared by Task 1)

Each patch: `data/patches/<id>.glsl` with the house header comment (what it is, core controls, macros), ≥ 3 presets in `data/presets/` (one `<id>-<variant>` drift preset with LFO routes, one with audio routes), an entry in the host test's shipped table (`{id, input}`), meets the spec row's description, bold colour, looks good within 2 s, reacts to `iKick/iSnare/iHat/iFlow` as the spec row says, Zoom/Rotate per the spec's call (fluids: push/swirl).
Each task adds its ids to host case `sim_stability` (created by Task 6): per sim patch, 600 frames at RECUR_SIM_DT 1/30 with every macro at min, then max, with the `kick120` feed when the `recur_audio_feed` proc exists (Task 4; until it lands, without) → no NaN/inf (no pixel all-black or all-white over the frame), not uniform (luma stddev > 0.02), still moving.

- **Task 6:** smoke, liquefy (input), wake (input). Creates `sim_stability`.
- **Task 7:** physarum, murmuration.
- **Task 8:** turing, lenia.
- **Task 9:** erosion, snowflake, ripple.

Steps per task: write the patch → `RECUR_PATCH_ONLY=<ids> build/recur_host_test build/recur.plugin out/host all_patches` (budget pass, OBS closed) → `sim_stability` pass → presets via `RECUR_PRESET_ONLY=<id>` `presets_apply` → look at the snaps (`out/host/*.ppm`) and judge them against the row → commit `feat(patch): <ids>`.

### Task 10: 50 `-live` presets (after Task 4)

**Files:** `data/presets/<patch>-live.json` ×50.
- [ ] For each existing patch, routes chosen for its character (≥ 2 sources, e.g. LOW → Zoom or a pulse macro, HIGH → a sparkle/detail macro, FLOW → hue speed/decay), base values from the patch's default preset, amounts that read clearly on a kick but never pin a control at its end.
- [ ] `presets_apply` with `kick120`-fed snaps (extend `audio_react` with `RECUR_PRESET_ONLY=-live` frames) shows motion vs silence for every `-live` preset. Commit `feat(presets): a -live preset for every patch`.

### Task 11: ship

- [ ] README: "Simulation patches" (declarations for patch authors) and "Audio" sections; patch/preset counts; host-test env (`RECUR_SIM_DT`, new cases).
- [ ] `tools/contact.sh` defaults include the 10 new ids (+ liquefy, wake as input) → `docs/contact.png`.
- [ ] CI: Windows host step stays under its timeout with the extra presets (lower `RECUR_PRESET_FRAMES` or limit `presets_apply` to non-`-live` on WARP, with `audio_react` covering `-live` compiles); push with git; CI green.
- [ ] Full local host test (OBS closed) + ctest; install into OBS; update `project_recur.md` memory. Commit + push.
