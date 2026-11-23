# Recur — Round 2: Looks, Presets, Knob Dock — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Sixteen new distinct patches (20 total), ~45 shipped presets with save/save-as/revert and morphing, and a dockable Qt "Recur" panel played with knobs, replacing the scrolling slider list.

**Architecture:** The C engine gains a pure preset/morph model in `rc_core` (unit-tested) and preset loading, morph, snapshot crossfade and a proc-handler API in `recur_source.c` (host-tested). A small C++/Qt target (`src/dock/`, no `Q_OBJECT`/moc) built into the same `recur.plugin` registers a dock through `obs-frontend-api` and talks to the selected source only through `obs_source_update` and the proc handler. New patches are plain `.glsl` files plus preset JSON in `data/`.

**Tech Stack:** C11 + C++17, CMake ≥ 3.20, libobs 33.0.1, obs-frontend-api, Qt 6 Widgets (headers matching the Qt bundled in `/Applications/OBS.app`), simde.

**Spec:** `docs/superpowers/specs/2026-11-23-recur-round2-design.md` (addendum; base spec `docs/superpowers/specs/2026-11-21-recur-design.md`).

Builds on branch `plan1-engine` (plan 1 complete). Run everything from the repo root.

## Global Constraints

- Budget: each shipped patch ≤ **8 ms mean per frame at 720p** in the host test `all_patches` (best of 3), with and without an input for input-processing patches.
- Exactly one feedback pass per rendered frame; `dt` clamped `[0, 0.1]`; feedback targets `GS_RGBA16F`; last good shader keeps rendering on compile error.
- Patches look **bold and saturated at their defaults** with core controls at their defaults; never muddy/grey/dark.
- Every patch declares **≥ 4 macros** (`@macro 1..8`); unused macro slots are dimmed in the dock.
- A `@macro n` uniform is driven by macro *n* (0–1 across its range); presets store macro values, and a stored `u.<name>` for a macro-bound uniform is ignored.
- Preset ids: `factory/<file stem>` (from `data/presets/*.json`) and `user/<file stem>` (from `obs_module_config_path("presets")`). The `preset` source setting stores the id.
- Default morph time **2 s** (setting `morph`, seconds, 0 = instant). Floats and colours (RGB) lerp; `@int` and toggles switch at the halfway point; a target with different code = patch change → snapshot crossfade, new patch starts from an empty feedback buffer.
- Save on a factory preset acts as Save-as; Save embeds `code` only if it differs from the patch file. User presets survive restarts.
- `src/core` stays plain C, no OBS/Qt, Windows-buildable. The dock is macOS-only this round and must not break the headless host test (no frontend present there).
- The dock never crashes OBS when its source is removed/renamed or scenes change (weak reference).
- No device names, LAN IPs or personal paths committed. README describes what it does (no "what it won't do").
- Module id `wtf.omigod.recur`; log prefix `[recur]`.
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Plan-1 scene loaded after the upgrade** (settings have `patch`/`code`/values but no `preset`) → loads untouched, shows "(custom)", nothing reset (Task 3 host case `legacy_scene`).
2. **Rapid preset stepping mid-morph** (next, next, next within 2 s) → morph retargets from the current blended state, no jump to black, no leaked snapshot textures (Task 3 host case `morph_retarget`).
3. **Saving a user preset whose name already exists / contains `/` or `..`** → no file escapes the presets folder; Save-as with an existing name asks via error string, never silently overwrites another file (Task 3 host case `preset_save`).
4. **Recur source deleted while the dock shows it** → dock empties, OBS keeps running (Task 8 manual check step + weak-ref code review).
5. **Input-processing patch with no input selected** → still bold, non-blank (Tasks 6 host `all_patches` runs input patches both with and without an input).

---

## File Structure

```
src/core/rc_preset.[ch]     value-set model, morph lerp rules, differs/edited, core-usage scan   (new)
tests/test_preset.c         unit tests for the above                                             (new)
src/obs/recur_source.c      preset load/apply, morph + crossfade, procs, gpu time, slim props    (modify)
src/obs/recur_presets.[ch]  preset file discovery, JSON <-> rc_preset via obs_data, save/delete  (new)
src/obs/recur_module.c      dock registration hook                                               (modify)
src/dock/recur_dock.cpp     dock widget: source picker, preset bar, knob grids, input picker     (new)
src/dock/rc_knob.[h|cpp]    custom-painted knob widget                                           (new)
src/dock/rc_dock_api.h      extern "C" entry: recur_dock_register()                              (new)
data/patch/passes.effect    + Crossfade technique                                                (modify)
data/patches/*.glsl         16 new patches                                                       (new)
data/presets/*.json         ~45 factory presets                                                  (new)
data/locale/en-US.ini       new strings                                                          (modify)
tools/fetch-deps.sh         + frontend-api headers, Qt headers                                   (modify)
tools/recur_host_test.c     new cases; all_patches covers 20 patches + input variants            (modify)
tools/contact.sh            contact sheet from host snaps                                        (new)
CMakeLists.txt              CXX, Qt, dock sources, rc_test(preset)                               (modify)
README.md, docs/contact.png                                                                      (modify)
```

### Preset JSON (factory and user)

```json
{
  "name": "Kali — Deep Tunnel",
  "patch": "kali.glsl",
  "values": { "zoom": 1.012, "decay": 0.96, "macro1": 0.35, "macro2": 0.6, "u.tunnel": 1.01, "u.tint": [1.0, 0.4, 0.8] },
  "tags": ["fractal"],
  "code": "optional — only for user presets with edited code"
}
```

Keys absent from `values` take the patch/core defaults. Colours are `[r, g, b]` floats 0–1.

### Source ↔ dock proc API (registered on the source's proc handler)

| proc | signature | behaviour |
|---|---|---|
| `recur_state` | `(out string json)` | JSON: `preset`, `preset_name`, `edited` (bool), `patch`, `gpu_ms`, `core` [{key,label,min,max,def,used}], `macros` [{n,label,used}], `uniforms` [{key,label,group,type,min,max,step,def}] (macro-bound uniforms excluded), `presets` [{id,name,user}] |
| `recur_save` | `(in string name, in bool overwrite, out string id, out string error)` | writes a user preset from current values; refuses factory ids and name collisions unless `overwrite` |
| `recur_delete` | `(in string id)` | deletes a `user/` preset only |
| `recur_revert` | `()` | re-applies the selected preset's values (instant) |

---

### Task 1: Qt dock plumbing — an empty Recur dock loads in real OBS

**Files:** Modify `CMakeLists.txt`, `tools/fetch-deps.sh`, `src/obs/recur_module.c`, `tools/install.sh`. Create `src/dock/rc_dock_api.h`, `src/dock/recur_dock.cpp`.

**Interfaces:**
- Produces: `extern "C" void recur_dock_register(void);` called from `obs_module_post_load()`; the dock is created on `OBS_FRONTEND_EVENT_FINISHED_LOADING` and added with `obs_frontend_add_dock_by_id("recur_dock", "Recur", widget)`. CMake option `RECUR_BUILD_DOCK` (default ON on macOS).

- [ ] **Step 1:** Find the Qt version bundled in `/Applications/OBS.app` (e.g. `otool -L` / Info.plist of `QtCore.framework`) and obtain matching Qt 6 headers. Preferred source: the obs-deps `macos-deps-qt6` release used by OBS 33.0.1; fallback: any Qt 6 install with the same major.minor. Extend `tools/fetch-deps.sh` to fetch them into `deps/qt6` and add `frontend/api` (or `UI/obs-frontend-api`, whichever exists at tag 33.0.1) to the obs-studio sparse checkout. Record the chosen version in the script.
- [ ] **Step 2:** CMake: enable CXX (C++17); when `RECUR_BUILD_DOCK`, add `src/dock/*.cpp` to the `recur` module, include Qt + frontend-api headers, link `-framework QtCore QtGui QtWidgets` from `${OBS_APP}/Contents/Frameworks` and `obs-frontend-api.dylib` from the same folder. No `Q_OBJECT`, no moc: signals via lambdas, behaviour via overridden virtuals.
- [ ] **Step 3:** `recur_dock.cpp`: a `QWidget` with a single label "Recur" registered as above; log `[recur] dock ready`. `recur_module.c` calls `recur_dock_register()` behind `#ifdef RECUR_DOCK`.
- [ ] **Step 4:** Run `cmake --build build && ctest --test-dir build --output-on-failure && ./build/recur_host_test build/recur.plugin out/host` → all PASS (the headless host must not be affected by the dock).
- [ ] **Step 5:** Gate — run `sh tools/install.sh`, quit OBS if running only if the user is not live (ask), launch OBS, confirm the newest log in `~/Library/Application Support/obs-studio/logs/` contains `[recur] dock ready` and no Qt symbol/version errors, and the Docks menu lists "Recur". If this gate fails and cannot be fixed, stop and report BLOCKED — the dock tasks depend on it.
- [ ] **Step 6:** Commit `feat(dock): Qt build plumbing and empty Recur dock`.

### Task 2: Preset model in rc_core

**Files:** Create `src/core/rc_preset.h`, `src/core/rc_preset.c`, `tests/test_preset.c`. Modify `CMakeLists.txt` (`rc_test(preset)`).

**Interfaces:**
- Consumes: `rc_uniform`, `rc_uniform_list` (rc_annot.h); `rc_control_def_get`, `RC_C_COUNT` (rc_controls.h).
- Produces:
  ```c
  typedef enum { RC_LERP_FLOAT, RC_LERP_STEP } rc_lerp_kind;
  typedef struct { char key[64]; int n; float v[3]; rc_lerp_kind kind; } rc_value;   /* n = 1 or 3 (colour) */
  typedef struct { rc_value *items; size_t count, cap; } rc_valueset;
  void rc_valueset_set(rc_valueset *s, const char *key, int n, const float *v, rc_lerp_kind kind);
  const rc_value *rc_valueset_get(const rc_valueset *s, const char *key);
  void rc_valueset_free(rc_valueset *s);
  /* out = a→b at t in [0,1]; keys only in b take b's value; STEP switches at t >= 0.5 */
  void rc_valueset_lerp(const rc_valueset *a, const rc_valueset *b, float t, rc_valueset *out);
  /* 1 if any key of preset differs from cur by more than eps (1e-4 relative to range when known) */
  int rc_valueset_differs(const rc_valueset *preset, const rc_valueset *cur, float eps);
  /* bitmask over rc_control_id: bit set if `code` references that core control as an identifier */
  unsigned rc_core_usage(const char *code);
  /* stem -> safe file stem: [a-z0-9-] only, lowercased, spaces to '-', max 48, never empty ("preset") */
  void rc_preset_slug(const char *name, char *out, size_t outn);
  ```

- [ ] **Step 1: Write failing tests** in `tests/test_preset.c`:
  - `lerp_float_midpoint`: a{zoom=1.0}, b{zoom=1.02}, t=0.5 → 1.01.
  - `lerp_colour_rgb`: a{u.tint=[1,0,0]}, b{[0,0,1]}, t=0.5 → [0.5,0,0.5].
  - `lerp_step_switches_at_half`: STEP 2→5: t=0.49 → 2, t=0.5 → 5.
  - `lerp_key_only_in_b`: b-only key at t=0.1 → b's value.
  - `differs_detects_edit` / `differs_ignores_noise`: 0.97 vs 0.9700001 → 0; 0.97 vs 0.95 → 1.
  - `core_usage`: code using `zoom` and `decay` but `zoomFactor` as another name → only ZOOM and DECAY bits; a mention in a `//` comment does not count.
  - `slug_safe`: `"Kali — Deep/../Tunnel"` → `"kali-deep-tunnel"`; `""` → `"preset"`.
- [ ] **Step 2:** `ctest --test-dir build -R preset` → FAIL (not built).
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `ctest --test-dir build --output-on-failure` → all pass, zero warnings.
- [ ] **Step 5:** Commit `feat(core): preset value sets, morph lerp, core-usage scan`.

### Task 3: Presets, morph and the proc API in the source

**Files:** Create `src/obs/recur_presets.h`, `src/obs/recur_presets.c`. Modify `src/obs/recur_source.c`, `data/patch/passes.effect`, `data/locale/en-US.ini`, `CMakeLists.txt` (add recur_presets.c to the module), `tools/recur_host_test.c`. Create factory presets `data/presets/{default,kali,warp,mirror}.json` (each patch's defaults, `name` = patch display name) plus one variation each (`kali-deep-tunnel.json` etc.).

**Interfaces:**
- Consumes: Task 2 API; existing `rc_update`, `rc_read_values`, `rc_queue_settings` (UI-thread settings writes with token settling), `rc_render`.
- Produces: settings keys `preset` (string id, default `factory/default`), `morph` (double, default 2.0); the proc API table above; `recur_presets_list(...)`, `recur_preset_load(id, rc_valueset*, char **patch, char **code, char **name)`, `recur_preset_save(...)` in `recur_presets.h`.

Behaviour (spec "Presets" + "Settled details"):
- Changing `preset` loads the file, writes its patch/code/values into settings through the existing UI-thread task path, and morphs: same code → values glide over `morph` s from the current blended values; different code → snapshot the last output into a texture and crossfade it out over `morph` s (new `Crossfade` technique) while the new patch renders from a cleared feedback buffer. A new preset mid-morph retargets from the current blended values / keeps one snapshot.
- Knob/value changes that are not preset changes apply instantly (no morph).
- `edited` = `rc_valueset_differs(preset values, current values)` or code differs from the preset's code/patch file; computed, never stored.
- Missing preset file / bad JSON → log a warning, keep current state, `recur_state` reports `preset_name` = "(missing)".
- A scene with no `preset` key (plan-1 scene) keeps its values/code and reports `preset_name` "(custom)".
- `gpu_ms` = mean of the source's render time over the last 1 s (`gs_timer_*` if available in libobs 33, else CPU time around `rc_render`'s passes).
- Properties list keeps: preset (list, factory + user), input source, resolution (+custom w/h), transparency group, morph time, code box, shader error, and an info line "Play it from the Recur dock (Docks menu)". Core-control, macro and patch-control sliders are removed from the properties list.

- [ ] **Step 1: Write failing host cases** in `tools/recur_host_test.c` (add to the case table and header comment):
  - `presets_apply`: every `data/presets/*.json` selected in turn → compiles, renders non-blank, every value within its control's range, `recur_state.edited == false`.
  - `preset_edited`: select `factory/kali`, change `zoom` via `obs_source_update` → `edited == true`; `recur_revert` → `false`.
  - `morph_same_patch`: kali → kali-deep-tunnel with morph 2 s; after 1 s of frames a morphed value is strictly between the two presets'.
  - `morph_retarget`: three preset changes within 0.5 s → no blank frame, ≤ 1 snapshot texture alive (expose a debug counter via `recur_state` field `snapshots`).
  - `preset_save`: `recur_save("My Look", false)` → id `user/my-look`, file exists in the throwaway config's presets dir; same name again without overwrite → `error` non-empty; `"../../evil"` → stays inside the presets dir; `recur_save` on a factory id with overwrite → saved as user preset, factory file untouched; `recur_delete` of a factory id → refused.
  - `legacy_scene`: create the source from settings with `patch=warp.glsl`, edited `code`, `zoom=1.02`, no `preset` → renders that code, zoom stays 1.02, `preset_name == "(custom)"`.
- [ ] **Step 2:** Build and run `./build/recur_host_test build/recur.plugin out/host <case>` for each → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `ctest --test-dir build --output-on-failure && ./build/recur_host_test build/recur.plugin out/host` → all cases PASS (old and new), zero warnings.
- [ ] **Step 5:** Commit `feat: presets, morph with snapshot crossfade, dock proc API`.

### Tasks 4–7: New patches (four per task)

Each task is the same shape; tasks touch disjoint files and may run in parallel worktrees (merge order 4→7).

| Task | Patches |
|---|---|
| 4 | `reaction`, `marble`, `truchet`, `cells` |
| 5 | `plasma`, `tunnel`, `flame`, `julia` |
| 6 | `datamosh`, `slitscan`, `pixelsort`, `crt` (input-processing) |
| 7 | `ink`, `hyperspace`, `chrome`, `mandala` |

Per-patch requirements (spec "New patches" table for the look of each; notes there are binding — e.g. `reaction` keeps chemicals in the feedback buffer, self-seeds from `generate`, scales its sim rate by `dt` within stability; `pixelsort` approximates with luma-thresholded streaks; `slitscan` uses the single feedback buffer as history):
- Header comment: what it looks like, what each macro does (as plan-1 patches).
- ≥ 4 `@macro` uniforms with `@label`s that say what they do; own `@group`s.
- Bold and saturated at defaults; distinct from all other patches (look at the contact sheet of the existing ones first).
- Presets: `data/presets/<patch>.json` (defaults, `name` = display name) + 1–2 variations `data/presets/<patch>-<slug>.json` that look clearly different (palette/structure, not a nudge).

- [ ] **Step 1:** Add the task's patches to the `shipped` list in `case_all_patches`; Task 6 also adds its four patches to the input-variant run (timed and snapped with the test picture as input, like `mirror`).
- [ ] **Step 2:** Run `./build/recur_host_test build/recur.plugin out/host all_patches` → FAIL (missing files).
- [ ] **Step 3:** Write the patches and presets.
- [ ] **Step 4:** Run `RECUR_FRAME_MS=1 ./build/recur_host_test build/recur.plugin out/host all_patches` and `... presets_apply` → PASS, each new patch ≤ 8 ms mean. Look at each snap in `out/host/` (convert ppm → png to view); rework any patch that is dark, grey or resembles another.
- [ ] **Step 5:** Commit `feat(patches): <names>`.

### Task 8: The Recur dock — knobs, presets, binding

**Files:** Create `src/dock/rc_knob.h`, `src/dock/rc_knob.cpp`. Modify `src/dock/recur_dock.cpp`, `data/locale/en-US.ini`.

**Interfaces:**
- Consumes: Task 1 dock shell; Task 3 proc API + settings keys (`preset`, core keys, `macroN`, `u.<name>`, `input_source`).
- Produces: `class RcKnob : public QWidget` — `setRange(min,max,step,isInt)`, `setValue(double)`, `setDefault(double)`, `setLabel(QString)`, `setDimmed(bool)`, `std::function<void(double)> onChange`. Drag up/down (Shift = 10× finer), wheel nudges one step, double-click → default, value text shown while turning, arc + pointer painted with `QPainter`, saturated accent colour.

Layout (spec mock-up): source picker + GPU readout (amber > 8 ms); preset bar ◀ combo ▶ with factory/user sections, edited dot, Save / Save as / Revert / Delete (user only); core knob grid (7) with unused ones dimmed (`core[].used`); macro grid (8) labelled from `macros[]`, unused dimmed; collapsible "Patch" section of knob rows per `@group` wrapping to dock width (toggles = switches, colours = swatch → `QColorDialog`); input source combo; collapsible "Code" section with a button "Edit code in Properties" that opens the source's properties.

Binding: follows the selected Recur source (`OBS_FRONTEND_EVENT_SCENE_CHANGED` / preview selection + picker of all `recur_source` sources); holds an `obs_weak_source_t`; on `source_destroy`/`remove` signal or failed weak-ref upgrade → empty state. Knob changes write the single key via `obs_source_update` throttled to ≤ 60 Hz; `recur_state` polled every 250 ms (and after each change) to refresh edited dot, GPU readout and rebuild patch knobs when the patch changes. Save as → `QInputDialog` name → `recur_save`; collision error → confirm overwrite.

- [ ] **Step 1:** Build, install, launch OBS (Task 1 gate procedure) and verify by hand, writing each result into the task report: dock shows knobs for the selected Recur source; turning zoom changes the picture live without stutter; ◀ ▶ step presets with a visible glide; edited dot appears after a knob turn and clears on Revert; Save as creates a user preset that survives an OBS restart; macro labels match the patch; patch section rebuilds on patch change; deleting the Recur source empties the dock without a crash; two Recur sources switch via the picker.
- [ ] **Step 2:** `ctest` + full host test still PASS.
- [ ] **Step 3:** Commit `feat(dock): knob panel with presets and source binding`.

### Task 9: Factory-preset fill-out, look review, docs

**Files:** Modify `data/presets/*.json` (as needed), `README.md`, `docs/contact.png`. Create `tools/contact.sh`.

- [ ] **Step 1:** Ensure ≥ 2 presets per patch for all 20 (~45 total); `presets_apply` PASS.
- [ ] **Step 2:** `tools/contact.sh out/host docs/contact.png` — tiles every patch snap (5 columns, labelled) with ffmpeg; run it.
- [ ] **Step 3:** Look review by a fresh reviewer against "bold, saturated, distinct from neighbours at defaults"; rework failures, re-run `all_patches` budget.
- [ ] **Step 4:** README: the dock (knobs, presets, morph, save/revert), preset files location, the 20 patches with one line each, updated contact sheet. Positive framing only.
- [ ] **Step 5:** Full verification: zero-warning build, `ctest`, full host test, install + OBS log shows `[recur] loaded` and `[recur] dock ready`.
- [ ] **Step 6:** Commit `docs: round 2 README and contact sheet`.
