# Recur round 6 — game controller Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An SN30 Pro (any SDL-supported pad) plays Recur on macOS and Windows: sticks bend Zoom/Rotate/macro pairs and spring back, clicks keep, buttons smear/flash/freeze/kick/step/shuffle.

**Architecture:** Pure-C `rc_pad` (shaping, envelopes, keep arithmetic, stepping) is unit-tested. The source gains procs (`recur_pad`, `recur_keep`, `recur_freeze`, `recur_shuffle`, `recur_hue_kick`, `recur_step`) and applies bends after LFOs in `rc_modulated`; freeze skips generate+feedback; the hue kick is a host-side rotation in `passes.effect`'s PSOutput. A Qt-side `RcGamepad` (dock library) owns SDL3, pumps it on the UI thread, picks the target source and calls the procs. The dock shows a pad glyph, `FRZ`, the macro pair and bend ticks.

**Tech Stack:** C11/libobs, C++17/Qt 6.11.1, SDL3 (static, gamepad+joystick+HIDAPI only), CMake/ctest, GitHub Actions (Windows x64).

**Spec:** `docs/superpowers/specs/2026-12-03-recur-gamepad-design.md`

## Global Constraints
- Bends never write settings/presets; only keep/shuffle/step/revert/tap write, through the existing settings path.
- No overlay on the output. Dock idle = no repaints; pad loop with no pad = SDL hotplug check ≤ 2 Hz only.
- A stick push shows within 1–2 frames.
- Pinned SDL3 release `3.2.x` (latest 3.2 tag at fetch time; record it in fetch-deps and CI), built static with `SDL_VIDEO=OFF SDL_AUDIO=OFF SDL_RENDER=OFF SDL_GPU=OFF SDL_CAMERA=OFF SDL_JOYSTICK=ON SDL_HIDAPI=ON SDL_HAPTIC=OFF SDL_SENSOR=OFF SDL_POWER=OFF SDL_TESTS=OFF SDL_SHARED=OFF SDL_STATIC=ON`. Hints before `SDL_Init(SDL_INIT_GAMEPAD)`: `SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS=1`.
- Build stays green without SDL (`RECUR_GAMEPAD=OFF`, or SDL not fetched): no pad, everything else intact.
- No device/LAN/personal names in the repo; commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Parallel agents run host tests with `RECUR_NO_BUDGET=1`.

## Review Focus
1. **Pad disconnects mid-bend / mid-hold** (Bluetooth sleep): bends and SMEAR/FLASH must glide to 0, freeze stays as it was. Test in Task 2 (`pad_bends`: send a bend, then `recur_pad` with `{}`/connected=false → effective returns to base within 0.5 s).
2. **Keep while the stick is still held**: after keep, the held push must not re-apply until the stick recentres. Test in Task 1 (`keep_requires_recentre`).
3. **Stepping with a single-preset patch / only user presets / unknown current preset**: ◀▶ stays put or wraps sanely, L/R never lands on a patch with no presets. Test in Task 1 (`step_*`).
4. **Bend on an @int macro-driven uniform or a macro already at range edge**: clamped, whole. Test in Task 1 (`keep_clamps_int`) and Task 2.
5. **Freeze then preset change / patch change**: freeze ends, new patch renders. Test in Task 2.

---

### Task 1: Core `rc_pad`

**Files:** Create `src/core/rc_pad.{h,c}`, `tests/test_pad.c`; modify `CMakeLists.txt` (core sources, `pad` test).

**Interfaces — Produces:**
```c
#define RC_PAD_DEADZONE 0.12f
#define RC_PAD_CURVE 1.6f
/* stick (x,y in -1..1, y up positive) -> shaped (radial dead zone rescaled to 0..1, then sign*|v|^1.6 per axis) */
void  rc_pad_shape(float x, float y, float *ox, float *oy);
/* one-pole follow: toward target with tau_s (0.04 while target != 0, release 0.25 s glide when target == 0) */
float rc_pad_follow(float cur, float target, float dt);
/* hold envelope for SMEAR/FLASH: attack 0.1 s, release 0.3 s, 0..1 */
float rc_pad_env(float cur, int held, float dt);
/* hue kick envelope: add 0.25 per kick (cap 1.0), ease to 0 over ~1 s (exp decay, tau 0.3 s) */
float rc_pad_kick_decay(float cur, float dt);
/* keep: base + bend*(max-min)/2, clamped, rounded if is_int */
float rc_pad_keep(float base, float bend, float min, float max, int is_int);
/* re-arm after keep: returns 1 when |shaped stick| < 0.05 (stick recentred) */
int   rc_pad_recentred(float sx, float sy);
/* macro pair 0..3 stepped by dir, wrapping */
int   rc_pad_pair_step(int pair, int dir);
typedef struct { const char *id, *patch; } rc_pad_preset;   /* list order = preset list order */
/* ◀▶: next/prev preset of `cur_patch` from `cur_id` (NULL/unknown -> that patch's first); NULL if patch has none */
const char *rc_pad_step_preset(const rc_pad_preset *l, int n, const char *cur_patch, const char *cur_id, int dir);
/* L/R: the patch id after/before cur_patch in alphabetical order among patches with >=1 preset (wraps) */
const char *rc_pad_step_patch(const rc_pad_preset *l, int n, const char *cur_patch, int dir);
```

- [ ] **Step 1: Failing tests** (`tests/test_pad.c`, check.h style): `shape_deadzone` (0.1,0 → 0,0; 1,0 → 1,0; 0.56,0 → ≈0.5^1.6); `follow_spring_back` (cur 1, target 0, 0.25 s in 1/60 steps → |cur| < 0.05; with target 1 from 0, 0.04·3 s → > 0.9); `env_attack_release`; `kick_cap_and_decay` (4 kicks → 1.0; after 1.5 s < 0.02); `keep_clamps_int` (`rc_pad_keep(7, 0.9, 0, 8, 1)` → 8; `(0.5,0.5,0,1,0)` → 0.75); `keep_requires_recentre` (recentred(0.3,0)=0, (0.01,0.02)=1); `pair_wraps` (3,+1 → 0; 0,−1 → 3); `step_preset_*` (wraps inside patch; single-preset patch returns itself; unknown cur_id → first; patch with no presets → NULL; user preset with same patch is in the group); `step_patch_*` (alphabetical; wraps; unknown cur_patch → first).
- [ ] **Step 2:** `cmake --build build && ctest --test-dir build -R pad` → FAIL. **Step 3:** implement. **Step 4:** ctest PASS.
- [ ] **Step 5:** Commit `feat(core): rc_pad — stick shaping, spring-back, envelopes, keep, preset/patch stepping`.

### Task 2: Source — bends, freeze, kick, keep, shuffle, step procs

**Files:** Modify `src/obs/recur_source.c`, `src/obs/recur_presets.{c,h}` (entry gains `patch`), `data/patch/passes.effect` (+`uniform float rcHueKick;` and `rgb = rcHueKick != 0.0 ? hue_rotate(rgb, rcHueKick) : rgb;` in PSOutput before alpha), `data/patch/prelude.effect` (declare `rcHueKick` beside `rcAlpha`), `tools/recur_host_test.c`.

**Interfaces — Consumes:** Task 1. **Produces (for Task 4):**
- `void recur_pad(in string json)` — `{"lx":..,"ly":..,"rx":..,"ry":..,"smear":0|1,"flash":0|1,"pair":0..3}` already shaped (−1..1) by the caller; missing keys = 0 (an empty `{}` = released). Stored under `state_mutex`; tick follows with `rc_pad_follow`/`rc_pad_env`. Targets: lx→`rotate`, ly→`zoom`, ry→`macro(2·pair+1)`, rx→`macro(2·pair+2)`, smear→`decay` (+1), flash→`brightness` (+0.6). A bend is suppressed after keep until `rc_pad_recentred` on that stick.
- `void recur_keep(in string which)` — `"left" | "right" | "all"`: writes `rc_pad_keep` results to settings via the existing UI-thread settings task; zeroes those bends the same tick.
- `void recur_freeze(in bool on)`, `void recur_shuffle()` (used macros → uniform random in 0..1 as a 1 s morph target, written as settings), `void recur_hue_kick()`, `void recur_step(in int dpatch, in int dpreset)` (uses `recur_presets_list` + Task 1 stepping + a per-source "last preset per patch" map for L/R; applies through the existing preset-apply path with glide).
- `recur_state` gains `"pad":{"bend":{key:value…},"frozen":bool,"pair":n,"kick":f}` and each `presets[]` entry gains `"patch"`.
- Render: bends added in `rc_modulated` after LFO routes (via `rc_mod_apply`-style clamp, ints whole); freeze: skip generate+feedback passes (output pass still runs; LFO clock still steps); any preset apply ends freeze and zeroes bends; `rcHueKick` set each frame from the kick envelope.

- [ ] **Step 1: Host test `pad_bends`** (add to case list/header): default patch; `recur_pad {"ly":1}` → after 10 frames effective `zoom` > base and settings `zoom` unchanged; `recur_keep "left"` → settings `zoom` ≈ old effective (±1e-3) and next frame's effective within 1e-3 of the pre-keep effective; still holding `{"ly":1}` → no new bend until `{}` then `{"ly":1}` again; `{}` → effective back to base within 30 frames; `recur_freeze true` with no bends → two snaps 10 frames apart identical; `recur_step 0 1` → preset changes, frozen=false; `recur_shuffle` → edited=true; `recur_hue_kick` → state kick > 0 then < 0.02 after 90 frames; `presets[]` entries have `patch`. Run → FAIL.
- [ ] **Step 2:** Implement (presets list patch field first, then procs, tick, render, state).
- [ ] **Step 3:** `ctest` + `RECUR_NO_BUDGET=1 build/recur_host_test build/recur.plugin out/host` → all PASS (incl. `lfo_routes`, `presets_apply`, `all_patches`).
- [ ] **Step 4:** Commit `feat(source): controller bends, freeze, hue kick, keep, shuffle and patch/preset stepping procs`.

### Task 3: SDL3 build plumbing + `pad_probe` (parallel with Task 2)

**Files:** Modify `tools/fetch-deps.sh` (macOS: clone pinned SDL3 tag to `deps/SDL3-src`, build static into `deps/sdl3` with the Global Constraints flags, arm64, `CMAKE_OSX_DEPLOYMENT_TARGET` matching the plugin's), `CMakeLists.txt` (`option(RECUR_GAMEPAD ON)`; `find_package(SDL3 CONFIG PATHS deps/sdl3 NO_DEFAULT_PATH)`; if found define `RECUR_HAVE_SDL=1` for the dock library and link `SDL3::SDL3-static`; else message + off), create `tools/pad_probe.c` (SDL only: init gamepad, list pads with `SDL_GetGamepadName`/mapping/type, print button/axis events for 30 s or until Ctrl+C), `.github/workflows/*.yml` (Windows: build the same SDL3 tag static with MSVC in a cached step `deps\sdl3`, pass `-DSDL3_DIR`; build `pad_probe`), README Building sections.

- [ ] **Step 1:** fetch-deps + CMake; `sh tools/fetch-deps.sh && cmake -S . -B build && cmake --build build` → plugin + `build/pad_probe` build; `otool -L build/recur.plugin/Contents/MacOS/recur` shows no SDL dylib (static). With `-DRECUR_GAMEPAD=OFF` the build still succeeds.
- [ ] **Step 2:** `build/pad_probe` runs and prints "0 pads" (or lists a connected pad) and exits cleanly with `--seconds 2`.
- [ ] **Step 3:** Workflow edits (YAML only; verified when pushed in Task 5).
- [ ] **Step 4:** Commit `build: SDL3 (static, gamepad only) for macOS and Windows; tools/pad_probe`.

### Task 4: `RcGamepad` glue + dock feedback (after Tasks 2 & 3)

**Files:** Create `src/dock/rc_gamepad.{h,cpp}`; modify `src/dock/recur_dock.cpp` (create `RcGamepad` on `OBS_FRONTEND_EVENT_FINISHED_LOADING` regardless of dock visibility; expose the dock's bound source uuid; destroy on exit), `src/dock/rc_panel.{h,cpp}` (pad glyph in the bezel strip: hidden/unlit/lit; `FRZ` readout while frozen; pair marker on MACRO for macros `2·pair+1, 2·pair+2`; bends as second ticks via the existing modulated-tick path using `pad.bend`), `tools/pixel_test.cpp`, `tools/dock_fixtures/pad.json`, `data/locale/en-US.ini`, README (Controller section + manual checklist).

**Interfaces — Consumes:** Task 2 procs/state; Task 3 `RECUR_HAVE_SDL`. **Produces:** `class RcGamepad : public QObject { explicit RcGamepad(std::function<QString()> targetUuid); bool connected() const; QString name() const; std::function<void(bool)> onConnected; }`, `RcPanel::setPad(bool connected, bool active)`.

Behaviour: timer 8 ms while a pad is open, 500 ms otherwise (hotplug via `SDL_EVENT_GAMEPAD_ADDED/REMOVED` from `SDL_PollEvent`); first pad wins; each tick read axes (normalise −32768..32767, invert Y so up = +), shape with `rc_pad_shape`, send `recur_pad` only when the payload changed (and `{}` on disconnect); button edges → procs per the spec table (D-pad ▲▼ pair step locally + included in payload; ◀▶ `recur_step 0 ±1`; L/R `recur_step ±1 0`; A `recur_tap`; B `recur_revert`; X `recur_freeze !frozen`; Y `recur_hue_kick`; SELECT `recur_shuffle`; START `recur_keep all`; L3/R3 `recur_keep left/right`). Target source: in Studio Mode the program scene's Recur source (selected, else first); otherwise the dock's bound source. Log connect/disconnect with the pad name. Without `RECUR_HAVE_SDL`, `RcGamepad` compiles to a no-op.

- [ ] **Step 1: Failing pixel_test checks** with `pad.json`: glyph drawn when `setPad(true,false)`, lit when active; `FRZ` readout when `pad.frozen`; pair marker on MACRO; idle (pad connected, no bends) → no timer, empty `painted()`; bend on zoom → only zoom knob rect repaints.
- [ ] **Step 2:** run → FAIL. **Step 3:** implement panel + glue. **Step 4:** ctest + host test (NO_BUDGET) PASS; `sh tools/install.sh`.
- [ ] **Step 5:** Commit `feat(pad): SDL3 controller plays the program/dock source; dock shows pad, freeze and bends`.

### Task 5: Integration
- [ ] Merge to main; fresh-eyes review of the whole round (most capable model) → fix findings.
- [ ] Full `ctest` + host test with budget (OBS closed).
- [ ] Push; watch Windows CI to green (SDL3 static build, plugin, `pad_probe`, tests).
- [ ] Hand the user the README checklist: pair SN30 Pro (Switch mode: Start+Y; X-input: Start+X), run `pad_probe`, open OBS, push sticks.
- [ ] Update memory `project_recur.md`.
