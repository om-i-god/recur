# Recur — Plan 1: Engine Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A working Recur source in OBS: a GPU feedback loop (generate → feedback → output) driven by a GLSL-style patch file, with core controls, 8 macros, patch-declared controls, an optional OBS input source, and four starter patches, all playable from the OBS properties panel.

**Architecture:** Plain-C core library `rc_core` (no OBS: shim, annotation parser, patch assembler, controls) unit-tested with ctest; an OBS module `recur` that loads patch text, assembles it into an OBS `.effect` string, compiles it with `gs_effect_create`, and renders three passes per frame into `gs_texrender` targets (feedback ping-pong in `GS_RGBA16F`). A headless host test loads the real plugin into libobs and checks every shipped patch compiles, renders, evolves, and stays in budget.

**Tech Stack:** C11, CMake ≥3.20, libobs 33 (headers via `tools/fetch-deps.sh`, link against `/Applications/OBS.app`), simde. Same build pattern as `~/dev/obs-weave-filter`.

**Spec:** `docs/superpowers/specs/2026-11-21-recur-design.md`

This is plan 1 of 4. Later plans: (2) Qt dock + code editor, (3) modulation + audio + MIDI, (4) presets/morph/set list + starter library to ~20 + Windows CI.

## Global Constraints

- Platforms: macOS Apple Silicon primary (user's machine: Apple A18 Pro, 5-core GPU); Windows x64 must stay buildable (no macOS-only APIs in `src/core`, MSVC flags as in Weave).
- Render through libobs `gs_*` only. Shader language = OBS effect dialect + GLSL shim (spec option A).
- Exactly one feedback step per rendered frame. Never a catch-up loop. `dt` clamped to `[0, 0.1]` s.
- Default internal resolution **720p** (1280×720). Options: 540p (960×540), 720p, 1080p (1920×1080), match canvas, custom.
- Feedback targets `GS_RGBA16F`.
- On a compile error the **last good shader keeps rendering**; output never blanks.
- Default look saturated and bold (user finds muted palettes dull).
- Performance budget: each shipped patch ≤ 8 ms per frame for the Recur source at 720p on the user's Mac.
- No device names, LAN IPs or personal paths committed. README describes what it does (no "what it won't do" sections).
- Module/bundle id `wtf.omigod.recur`; log prefix `[recur]`.
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Typo in patch code mid-set** → last good shader keeps rendering, error names the user's line number (Task 6 host test `broken_code`).
2. **Input source deleted while Recur is using it** → `input(uv)` reads black, no crash, output stays non-blank (Task 7 host test `input_removed`).
3. **Resolution changed while running** → targets recreated at new size, no garbage/crash, source reports new size (Task 6 host test `resize`).
4. **OBS hitch (one frame takes 1 s)** → feedback doesn't jump/explode; dt clamped to 0.1 (Task 4 unit test `dt_spike_clamped`).
5. **Patch declares a uniform that collides with a built-in (`uniform float zoom;`)** → clear error, not a mysterious shader failure (Task 2 unit test `builtin_name_rejected`).

---

## File Structure

```
CMakeLists.txt               build: rc_core lib, unit tests, recur module, host test (Weave pattern)
.gitignore                   build/ build-*/ deps/ out/ .DS_Store
tools/fetch-deps.sh          obs-studio headers (OBS_VERSION default 33.0.1) + simde
tools/install.sh             build + install recur.plugin for current user
tools/recur_host_test.c      headless libobs test of the real plugin
src/core/rc_str.[ch]         growable string buffer + file read
src/core/rc_annot.[ch]       parse `uniform ... // @annotations` into control descriptors
src/core/rc_shim.[ch]        GLSL-style → OBS effect dialect rewrite (line count preserved)
src/core/rc_patch.[ch]       assemble full .effect text; detect user stages; map error lines
src/core/rc_controls.[ch]    core control table, dt scaling, macro → uniform values
src/obs/recur_module.c       module entry, registers the source
src/obs/recur_source.c       the Recur source: settings, properties, render pipeline
src/obs/Info.plist.in        bundle plist (copy Weave's)
data/patch/prelude.effect    #defines, engine uniforms, samplers, helpers (prev/gen/input, rot, hsv, noise, palette)
data/patch/default_generate.effect / default_feedback.effect / default_output.effect
data/patch/passes.effect     vertex shader, 3 pixel-shader wrappers, techniques Generate/Feedback/Output
data/patches/*.glsl          shipped patches: default, kali, warp, mirror
data/locale/en-US.ini
tests/check.h                CHECK macro + read_data(path) helper
tests/test_str.c test_annot.c test_shim.c test_controls.c test_patch.c
README.md
```

---

### Task 1: Scaffold + string buffer

**Files:**
- Create: `CMakeLists.txt`, `.gitignore`, `tools/fetch-deps.sh`, `src/core/rc_str.h`, `src/core/rc_str.c`, `tests/check.h`, `tests/test_str.c`

**Interfaces:**
- Produces:
  ```c
  typedef struct { char *s; size_t len, cap; } rc_buf;   /* s always NUL-terminated after init */
  void rc_buf_init(rc_buf *b);
  void rc_buf_free(rc_buf *b);
  void rc_buf_append(rc_buf *b, const char *s);
  void rc_buf_appendn(rc_buf *b, const char *s, size_t n);
  void rc_buf_printf(rc_buf *b, const char *fmt, ...);
  char *rc_buf_take(rc_buf *b);          /* returns s, leaves b empty+valid */
  char *rc_read_file(const char *path);  /* malloc'd NUL-terminated, NULL on failure */
  int rc_count_lines(const char *s);     /* number of '\n' + 1; "" -> 1 */
  ```
  `tests/check.h`: `CHECK(cond, fmt, ...)` as in Weave's `tests/test_strings.c`, a `static int fails;`, and `char *read_data(const char *rel)` that reads `RC_DATA_DIR "/" rel` (CMake passes `-DRC_DATA_DIR="${CMAKE_SOURCE_DIR}/data"` to test targets). Each test `main` returns `fails ? 1 : 0` and prints `ok` on success.
  CMake: copy `~/dev/obs-weave-filter/CMakeLists.txt` structure, renaming `fl_core`→`rc_core` (glob `src/core/*.c`), `WEAVE_BUILD_PLUGIN`→`RECUR_BUILD_PLUGIN`, `fl_obs_module`→`rc_obs_module`, module `recur` from `src/obs/recur_module.c src/obs/recur_source.c` (guard with `if(EXISTS ...)` until Task 6 creates them), host test `recur_host_test`. A helper `rc_test(name)` adds `tests/test_${name}.c` as an executable + `add_test`.

- [ ] **Step 1: Write `tests/test_str.c`**: `append_grows` (append 10 000 × "ab" → len 20000, last chars "ab"), `printf_formats` (`rc_buf_printf(&b,"%d-%s",7,"x")` → "7-x"), `take_resets` (after take, `b.len==0` and `b.s[0]==0`), `count_lines` ("" → 1, "a\nb" → 2, "a\n" → 2), `read_missing_is_null`.
- [ ] **Step 2: Configure + build; expect failure** — `cmake -S . -B build && cmake --build build` fails: `rc_str.h` not found.
- [ ] **Step 3: Implement `rc_str.c`**, fetch-deps.sh (copy Weave's, `OBS_VERSION` default `33.0.1`), `.gitignore`.
- [ ] **Step 4: Run** `cmake --build build && ctest --test-dir build --output-on-failure` → `str` passes.
- [ ] **Step 5: Commit** `git add -A && git commit -m "Scaffold: CMake, deps script, rc_str"`

---

### Task 2: Annotation parser

**Files:**
- Create: `src/core/rc_annot.h`, `src/core/rc_annot.c`, `tests/test_annot.c`

**Interfaces:**
- Produces:
  ```c
  typedef enum { RC_U_FLOAT, RC_U_INT, RC_U_BOOL, RC_U_COLOR } rc_utype;
  #define RC_MAX_UNIFORMS 32
  typedef struct {
      char name[32], label[48], group[32];
      rc_utype type;
      float def[3];          /* COLOR uses 3, others def[0] (BOOL: 0/1) */
      float min, max, step;
      int macro;             /* 0 none, 1..8 */
      int line;              /* 1-based line in user code */
  } rc_uniform;
  typedef struct { rc_uniform u[RC_MAX_UNIFORMS]; int count; char error[256]; } rc_uniform_list;
  int rc_annot_parse(const char *code, rc_uniform_list *out);  /* 0 ok; -1 error, out->error = "line N: msg" */
  int rc_is_builtin_name(const char *name);
  ```
- Rules (pin these):
  - A declaration is a line whose first token is `uniform`; types `float`, `int`, `bool`, `vec3` (`vec3` requires `@color`, else error `"vec3 uniforms need @color"`). Other types → error `"unsupported uniform type"`.
  - Optional initializer `= <number>`, `= true|false`, or `= vec3(a, b, c)`. No initializer → 0 / false / (1,1,1).
  - Annotations in a trailing `//` comment: `@range a b`, `@label "text"`, `@group Name`, `@color`, `@toggle` (float behaves as bool), `@int`, `@step s`, `@macro n`. The most recent `// @group X` line on its own sets the group for following uniforms; default group `"Patch"`.
  - Defaults: label = name; no `@range` → `min = fminf(0, 2*def)`, `max = fmaxf(1, 2*def)`; INT without range → 0..10; step = INT ? 1 : (max-min)/1000.
  - Built-in names (reject with `"'<name>' is a built-in"`): `zoom rotate decay hueShift saturation inputMix brightness macro1`…`macro8 iTime iDelta iResolution iFrame iLevel iBass iMid iHigh iOnset lfo1`…`lfo4 ViewProj prevTex genTex inputTex rcAlpha rcAlphaThreshold rcAlphaSoftness`.
  - Errors: duplicate name, `@macro` outside 1..8, more than 32 uniforms.

- [ ] **Step 1: Write `tests/test_annot.c`**:
  - `parses_full`: code from the spec example (`zoomish` renamed: `uniform float warp = 0.3; // @range 0 2 @macro 1 @label "Warp"` under `// @group Shape`) → count 1, name "warp", def 0.3, min 0, max 2, macro 1, label "Warp", group "Shape", line 2.
  - `color_parsed`: `uniform vec3 tint = vec3(1.0, 0.4, 0.8); // @color` → type COLOR, def {1,0.4,0.8}.
  - `default_range`: `uniform float a = 3.0;` → min 0, max 6; `uniform float b = 0.2;` → 0..1.
  - `order_preserved`: three uniforms come back in declaration order.
  - `builtin_name_rejected`: `uniform float zoom;` → -1, error contains `"line 1"` and `"'zoom' is a built-in"`.
  - `bad_macro_rejected` (`@macro 9`), `duplicate_rejected`, `vec3_without_color_rejected`.
  - `ignores_commented_out`: `// uniform float x;` and a `/* ... uniform float y; ... */` block → count 0.
- [ ] **Step 2: Run** `ctest --test-dir build -R annot` → FAIL (not built / undefined).
- [ ] **Step 3: Implement `rc_annot.c`** — line scanner that tracks `/* */` block state; `strtof` for numbers.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `"Core: uniform annotation parser"`

---

### Task 3: GLSL shim

**Files:**
- Create: `src/core/rc_shim.h`, `src/core/rc_shim.c`, `tests/test_shim.c`

**Interfaces:**
- Produces: `char *rc_shim_translate(const char *code);` — malloc'd; **output has exactly the same number of lines as input** (so error lines map 1:1).
- Rewrites performed by the shim (token-aware; never inside `//`, `/* */`, or string literals):
  1. `vecN(<one top-level arg>)` (N=2,3,4) → `((floatN)(<arg>))` — covers scalar splat and truncation (`vec3(v4)`). OBS's effect parser looks functions up by name, so overloaded helpers are not an option.
  2. `atan(<a>, <b>)` (two top-level args) → `atan2(<a>, <b>)`.
  3. `mod(` → `rc_mod(` (GLSL semantics `x - y*floor(x/y)`, defined in prelude).
  4. Uniform lines: strip the initializer (`uniform float a = 0.3; // @...` → `uniform float a; // @...`); `vec3` uniform type → `float3`. The engine sets every value each frame.
  - Everything else is handled by `#define`s in `prelude.effect` (Task 5): `vec2/3/4→float2/3/4`, `mat2/3/4→float2x2/3x3/4x4`, `mix→lerp`, `fract→frac`, `inversesqrt→rsqrt`, `dFdx→ddx`, `dFdy→ddy`.
  - Known limitation (documented in README, not handled): matrix·vector must be written `mul(m, v)`.

- [ ] **Step 1: Write `tests/test_shim.c`**:
  - `splat`: `vec3 c = vec3(1.0);` → `vec3 c = ((float3)(1.0));`
  - `multi_arg_untouched`: `vec3(1.0, 0.0, a)` unchanged.
  - `nested_args`: `vec2(sin(t * 2.0))` → `((float2)(sin(t * 2.0)))`; `vec3(f(a, b))` (one top-level arg) → `((float3)(f(a, b)))`.
  - `atan2`: `atan(p.y, p.x)` → `atan2(p.y, p.x)`; `atan(x)` unchanged.
  - `mod`: `mod(a, 2.0)` → `rc_mod(a, 2.0)`; `model(x)` unchanged (identifier boundary).
  - `uniform_init_stripped`: `uniform float a = 0.3; // @range 0 1` → `uniform float a; // @range 0 1`; `uniform vec3 t = vec3(1,0,0); // @color` → `uniform float3 t; // @color`.
  - `comments_untouched`: `// vec3(1.0)` and `/* mod(a,b) */` unchanged.
  - `line_count_preserved`: a 40-line sample with multi-line block comments → `rc_count_lines(in) == rc_count_lines(out)`.
- [ ] **Step 2: Run** `ctest -R shim` → FAIL.
- [ ] **Step 3: Implement** — single pass with a small tokenizer (identifier / number / punct / comment / string), paren-depth arg counting for rewrites 1–2.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `"Core: GLSL-style shim"`

---

### Task 4: Core controls

**Files:**
- Create: `src/core/rc_controls.h`, `src/core/rc_controls.c`, `tests/test_controls.c`

**Interfaces:**
- Consumes: `rc_uniform` (Task 2).
- Produces:
  ```c
  typedef enum { RC_C_ZOOM, RC_C_ROTATE, RC_C_DECAY, RC_C_HUESHIFT, RC_C_SATURATION,
                 RC_C_INPUTMIX, RC_C_BRIGHTNESS, RC_C_MACRO1, /* … */ RC_C_MACRO8 = RC_C_MACRO1 + 7,
                 RC_C_COUNT } rc_control_id;
  typedef struct { const char *key, *label, *group; float def, min, max; } rc_control_def;
  const rc_control_def *rc_control_def_get(rc_control_id id);
  typedef struct { float zoom, rotate, decay, hue_shift, saturation, input_mix, brightness, macro[8]; } rc_frame_controls;
  rc_frame_controls rc_controls_for_frame(const float base[RC_C_COUNT], float dt);
  float rc_uniform_value(const rc_uniform *u, float base, const float macro[8]);
  ```
- Table (key = uniform name in the shader; group): `zoom` 1.01 [0.95,1.05] Feedback · `rotate` 0 [-0.05,0.05] Feedback · `decay` 0.97 [0.8,1.0] Feedback · `hueShift` 0 [-0.05,0.05] Colour · `saturation` 1 [0,2] Colour · `inputMix` 0 [0,1] Source · `brightness` 1 [0,2] Output · `macro1..8` 0.5 [0,1] Macros (labels "Macro 1".."Macro 8").
- Frame scaling: `zoom`, `decay` are per-1/60 s factors → `powf(v, dt*60)`; `rotate`, `hueShift` per-1/60 s amounts → `v*dt*60`; others unscaled. `dt` clamped to `[0, 0.1]` first.
- `rc_uniform_value`: if `u->macro`, `u->min + macro[u->macro-1]*(u->max-u->min)`; else `base`.

- [ ] **Step 1: Write `tests/test_controls.c`**: `defaults_match_table` (zoom def 1.01, decay range 0.8..1.0, macro3 label "Macro 3"); `dt_60_identity` (dt=1/60 → zoom 1.01, rotate = base); `dt_30_squares` (dt=1/30 → zoom ≈ 1.01², rotate ≈ 2×base, within 1e-5); `dt_spike_clamped` (dt=1.0 → zoom ≈ 1.01⁶, rotate ≈ 6×base); `unscaled_pass_through` (saturation 1.3 at dt=1/30 → 1.3); `macro_drives_uniform` (u range 0..2, macro 1, macro[0]=0.25 → 0.5); `no_macro_uses_base`.
- [ ] **Step 2: Run** `ctest -R controls` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `"Core: core controls, dt scaling, macros"`

---

### Task 5: Effect data files + patch assembler

**Files:**
- Create: `data/patch/prelude.effect`, `data/patch/default_generate.effect`, `data/patch/default_feedback.effect`, `data/patch/default_output.effect`, `data/patch/passes.effect`, `src/core/rc_patch.h`, `src/core/rc_patch.c`, `tests/test_patch.c`

**Interfaces:**
- Consumes: `rc_shim_translate`, `rc_buf`, `rc_count_lines`.
- Produces:
  ```c
  typedef struct {
      const char *prelude, *def_generate, *def_feedback, *def_output, *passes;
  } rc_patch_parts;                         /* contents of the data/patch files */
  typedef struct { int has_generate, has_feedback, has_output; int user_line0; int user_lines; } rc_patch_info;
  char *rc_patch_assemble(const char *user_code, const rc_patch_parts *parts, rc_patch_info *info);
  char *rc_patch_map_error(const rc_patch_info *info, const char *err);  /* malloc'd */
  ```
- Assembly order: `prelude` · shimmed user code · each missing default stage · `passes`. `user_line0` = assembled line number where user line 1 sits.
- Stage detection (after shim, outside comments): a function definition named `generate`, `feedback`, `output` with return type `vec4` or `float4`.
- `prelude.effect` contains: the `#define`s from Task 3; `uniform float4x4 ViewProj;` `uniform texture2d prevTex, genTex, inputTex;` (one per line); every built-in uniform from Task 2's list as `float` except `iResolution` (`float2`) and `iFrame` (`float`); a `sampler_state rcSampler` (Linear, Clamp); helpers `float4 prev(float2 uv)`, `float4 gen(float2 uv)`, `float4 input(float2 uv)`, `rc_mod` as a **function-like macro** `#define rc_mod(x, y) ((x) - (y) * floor((x) / (y)))` (so it works on floats and vectors — OBS can't overload functions), `float2 rot(float2 p, float a)`, `float3 hsv2rgb(float3 c)`, `float3 rgb2hsv(float3 c)`, `float3 hue_rotate(float3 c, float turns)`, `float noise(float2 p)` (value noise), `float3 palette(float t)` (vivid cosine palette).
- Defaults: `generate` = three slowly orbiting saturated soft blobs (uses `iTime`, `macro1` = size, `macro2` = speed). `feedback` = `p = rot(uv-0.5, rotate)/zoom + 0.5`; `c = prev(p).rgb*decay`; `c = hue_rotate(c, hueShift)`; `c = max(c, gen(uv).rgb)`; `c = lerp(c, input(uv).rgb, inputMix*input(uv).a)`. `output` = saturation around luma by `saturation`, × `brightness`, soft clip `c/(1+c*0.25)` then ×1.25. Stage signature in all: `float4 <stage>(float2 uv)`.
- `passes.effect`: vertex shader as in Weave; pixel shaders `PSGenerate/PSFeedback/PSOutput` call the stage with `v_in.uv` and return `float4(rgb, 1)`, except `PSOutput` returns alpha `lerp(1, smoothstep(rcAlphaThreshold, rcAlphaThreshold + rcAlphaSoftness, luma(rgb)), rcAlpha)` (prelude also declares `uniform float rcAlpha, rcAlphaThreshold, rcAlphaSoftness;` one per line, and `float luma(float3)`); techniques `Generate`, `Feedback`, `Output`.
- `rc_patch_map_error`: rewrite each `<file> (R, C): msg` (libobs `util/lexer.c` format) to `line R-user_line0+1, col C: msg` when R is inside user code, else `internal line R: msg`. Unrecognised text passes through.

- [ ] **Step 1: Write `tests/test_patch.c`** (loads parts via `read_data("patch/…")`):
  - `defaults_inserted`: user code with only `generate` → `has_generate=1`, others 0; assembled text contains `float4 feedback(` and `float4 output(` exactly once each.
  - `user_stage_not_duplicated`: user defines all three → assembled contains `float4 feedback(` exactly once.
  - `commented_stage_ignored`: `// vec4 output(vec2 uv) {}` → `has_output=0`.
  - `user_line0_correct`: line `user_line0` of the assembled text equals the first line of the user code.
  - `techniques_present`: contains `technique Generate`, `technique Feedback`, `technique Output`.
  - `map_error_user`: with `user_line0=120`, `"patch (122, 5): Unexpected token"` → contains `"line 3, col 5: Unexpected token"`.
  - `map_error_internal`: `"patch (10, 1): x"` → `"internal line 10: x"`.
- [ ] **Step 2: Run** `ctest -R patch` → FAIL.
- [ ] **Step 3: Write the five data files and implement `rc_patch.c`.**
- [ ] **Step 4: Run** → PASS (the effect-dialect validity of the data files is proved in Task 6).
- [ ] **Step 5: Commit** `"Core: patch assembler + effect templates"`

---

### Task 6: Recur source — render pipeline + host test

**Files:**
- Create: `src/obs/recur_module.c`, `src/obs/recur_source.c`, `src/obs/Info.plist.in` (copy Weave's), `data/locale/en-US.ini`, `data/patches/default.glsl`, `tools/recur_host_test.c`
- Modify: `CMakeLists.txt` (drop the `if(EXISTS)` guards from Task 1)

**Interfaces:**
- Consumes: `rc_patch_assemble`, `rc_patch_map_error`, `rc_annot_parse`, `rc_controls_for_frame`, `rc_uniform_value`, `rc_control_def_get`.
- Produces (OBS source id `recur_source`, display name "Recur"; settings keys later plans rely on):
  - `code` (string) — the patch text currently running.
  - `patch` (string) — shipped patch filename, e.g. `default.glsl`.
  - `res` (int: 540, 720, 1080, 0 = match canvas, -1 = custom), `res_w`, `res_h` (ints, custom only).
  - `input_source` (string, source name; "" = none).
  - core controls under their table keys (`zoom`, …, `macro8`) as doubles.
  - patch uniforms as `u.<name>` (double; COLOR as int in OBS colour format; BOOL as bool).
  - `last_error` (string, mapped; "" when the current code compiled).
  - Log line on failure: `[recur] compile failed: <mapped error>`; on success `[recur] compiled <patch>`.
- Pipeline in `video_render` (one feedback step): clamp dt; compute `rc_controls_for_frame`; set all uniforms; render `Generate` into `gen_tr` (GS_RGBA); render input source (if set and alive) into `in_tr` at internal res, else clear transparent; render `Feedback` into `fb[w]` reading `fb[r]` (both `GS_RGBA16F`), swap; draw `Output` to the current target at internal res. `get_width/get_height` return the internal resolution. Recreate texrenders when resolution changes. Compile in `update` (graphics context) when `code` changes; on failure keep the previous `gs_effect_t` and set `last_error`.
- `default.glsl`: a short patch that defines nothing but declares `// @group Patch` with no uniforms — proves defaults work.
- Host test (model on `~/dev/obs-weave-filter/tools/weave_host_test.c`: same startup, data paths, PPM snap): `recur_host_test <recur.plugin> <out_dir> [case]`, cases run in order when none given, each prints `PASS <case>` or `FAIL <case>: why`, exit non-zero on any FAIL:
  - `default_runs`: create source with `default.glsl`, render 120 frames at 720p, snap frames 30 and 120 → no compile-failed log, both non-blank, the two frames differ (sum of abs diff > 1% of max).
  - `broken_code`: after `default_runs` state, set `code` to default + a line 3 `vec3 x = ;` → compile-failed log contains `line 3`; next 30 frames still non-blank.
  - `resize`: switch `res` 720 → 1080 → 540, 20 frames each → `obs_source_get_width` = 1920 then 960; frames non-blank.

- [ ] **Step 1: Write `tools/recur_host_test.c`** with the three cases.
- [ ] **Step 2: Build + run** `sh tools/fetch-deps.sh && cmake -S . -B build && cmake --build build && build/recur_host_test build/recur.plugin out/host` → FAIL (module missing).
- [ ] **Step 3: Implement `recur_module.c`, `recur_source.c`, locale, `default.glsl`.** Properties in this task: patch list, resolution, the core controls as float sliders grouped (Feedback / Colour / Source / Output / Macros). If the macOS GL backend rejects a construct in the data files, fix the data files, not the test.
- [ ] **Step 4: Run** host test → `PASS default_runs`, `PASS broken_code`, `PASS resize`. Look at `out/host/*.ppm` (convert with `sips -s format png`) — saturated colour, visible trails.
- [ ] **Step 5: Commit** `"OBS: Recur source with 3-pass feedback pipeline + host test"`

---

### Task 7: Properties — input source, patch uniforms, error display

**Files:**
- Modify: `src/obs/recur_source.c`, `data/locale/en-US.ini`, `tools/recur_host_test.c`

**Interfaces:**
- Consumes: settings keys from Task 6; `rc_uniform_list`.
- Produces: properties panel showing, in order: Patch (list, from `data/patches/*.glsl`; selecting loads the file into `code` and refreshes), Resolution (+ custom w/h visible only when custom), Input source (list of video sources excluding itself and other Recur sources; "None"), core control groups, then one group per patch `@group`, each uniform as slider / int slider / checkbox / colour per its type with its label and range; macro-driven uniforms shown disabled with label suffix " (Macro n)"; Transparency (checkbox `alpha`, default off; when on, sliders `alpha_threshold` 0.1 [0,1] and `alpha_softness` 0.2 [0.01,1] — feeds `rcAlpha*` uniforms; patches never handle alpha); Code (multiline text, `code`); Shader error (`OBS_TEXT_INFO`, shows `last_error`, hidden when empty).
- Input source is held by weak reference; resolved each frame. Missing/destroyed → treat as none.

- [ ] **Step 1: Add host test cases**:
  - `uniforms_exposed`: set `code` to default + `uniform float warp = 0.3; // @range 0 2 @macro 1 @label "Warp"` → `obs_source_properties` contains property `u.warp`.
  - `input_used`: create a `color_source_v3` (solid magenta, 1280×720) named `in`; set `input_source="in"`, `inputMix=1`; after 30 frames centre pixel of snap is magenta-dominant (R>150, B>150, G<100).
  - `input_removed`: `obs_source_remove` + release `in` while running; 30 more frames → no crash, non-blank.
  - `alpha_mode`: default patch, `alpha=true`, `alpha_threshold=0.9`, `alpha_softness=0.05` → after 60 frames, at least 20% of snapped pixels have alpha < 50 (snap must keep the alpha channel for this case); with `alpha=false` every pixel's alpha is 255.
- [ ] **Step 2: Run** host test → the new cases FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** host test → all cases PASS.
- [ ] **Step 5: Commit** `"OBS: input source, patch-declared controls, transparency, error display"`

---

### Task 8: Starter patches + performance budget

**Files:**
- Create: `data/patches/kali.glsl`, `data/patches/warp.glsl`, `data/patches/mirror.glsl`
- Modify: `tools/recur_host_test.c`

**Interfaces:**
- Consumes: patch format (Task 5 built-ins/helpers), annotation syntax (Task 2).
- Each patch: header comment saying what it is; every uniform annotated; Macros 1–4 at least assigned; saturated colour at defaults. Written GLSL-style (exercise the shim: use `vec3(x)` splats, `mix`, `fract`, `mod`).
  - `kali.glsl` — kaleidoscopic IFS in `generate`, ≤ 11 iterations (Cyclic's `kali.frag.glsl` is the reference; port its iteration, not its cost). Macros: fold scale, offset, colour cycle, symmetry.
  - `warp.glsl` — domain-warped fbm, ≤ 4 octaves, in `generate`; custom `feedback` that displaces `prev` by the warp field. Macros: warp amount, scale, speed, trail swirl.
  - `mirror.glsl` — input-processing look: custom `feedback` with N-fold kaleidoscope of `input(uv)` mixed into the trails (works with no input too via a faint `generate`). Macros: segments, spin, smear, input glow.

- [ ] **Step 1: Add host test case `all_patches`**: for every `data/patches/*.glsl`, load at 720p, render 120 frames; FAIL on compile-failed log, blank or static frame (as `default_runs`), or mean frame time > 8 ms (wall time of render + stagesurface map per frame, averaged over frames 21–120). Print each patch's mean ms. Snap frame 120 of each to `out/host/<patch>.ppm`.
- [ ] **Step 2: Run** → FAIL (patches missing).
- [ ] **Step 3: Write the three patches.**
- [ ] **Step 4: Run** → `PASS all_patches` with every mean ≤ 8 ms; view the snaps and adjust until each is vivid and distinct.
- [ ] **Step 5: Commit** `"Patches: kali, warp, mirror"`

---

### Task 9: Install script + README

**Files:**
- Create: `tools/install.sh` (Weave's, target `recur`, message "restart OBS, then Sources > + > Recur"), `README.md`

- [ ] **Step 1: Write README**: what Recur is; install (`sh tools/install.sh`); adding the source; controls (core groups, macros, patch controls, input source, resolution guidance: 720p default, 1080p for lighter patches); writing patches (stages, built-ins, helpers, annotation syntax table, GLSL shim notes incl. `mul(m, v)` for matrices); a contact sheet image built from the host snaps (`out/host/*.ppm` → `docs/contact.png` with ffmpeg tile).
- [ ] **Step 2: Run** `sh tools/install.sh` → prints installed path; `ctest --test-dir build` and `build/recur_host_test build/recur.plugin out/host` both pass.
- [ ] **Step 3: Commit** `"Install script + README"`
