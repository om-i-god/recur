# Recur — design

*Working name; rename freely.* Date: 2026-11-21.

## Intent

A native OBS plugin that is a **GPU video-feedback instrument** in the spirit of Hydra and live GLSL:
each frame is fed back into the next, warped, recoloured and layered, so the image grows and evolves
on its own. It is played through **presets, knobs and sliders** (like Understory), and its shader
code can be **viewed and edited live** — the code is a layer you can open, not the front door.

It is used in two settings, equally:
- **Live visual sets** (e.g. River Pulse–style shows) — hands on a MIDI controller.
- **Streaming / recording** — set it up, let it run, react to audio.

### Why this, and what it learns from before

- **Cyclic** (`~/dev/cyclic`, WebGL2 browser app) proved the visual idea but ran "like molasses":
  full Retina resolution (4× pixels), a 70-step raymarched Mandelbulb, and a fixed-timestep clock
  that can run several feedback passes per frame to catch up. Recur must not repeat any of those.
- **obs-shaderfilter** (exeldro) was tried and was not user-friendly: a code box with
  auto-sliders. Recur is an instrument with code underneath, not a code box.
- **OBS-Weave-Filter** (`~/dev/obs-weave-filter`) is the closest technical precedent: GPU rendering
  via `gs_effect` + `gs_texrender`, effect files in `data/effects`, macOS + Windows CI. Build on
  its patterns. Understory (`~/dev/understory`) is the precedent for audio capture from an OBS
  source (`obs_source_add_audio_capture_callback`) and for the core-lib-plus-tests layout.

## Goals

1. **Smooth.** 60 fps on the user's Mac — an **Apple A18 Pro with a 5-core GPU** (a modest GPU;
   this is also part of why Cyclic crawled) — at 720p internal resolution with GPU headroom left
   for the rest of an OBS scene, and 1080p for lighter presets. Never a catch-up loop.
2. **Playable without code.** Pick a preset and it looks great immediately — saturated, bold
   colour by default (the user finds muted palettes dull).
3. **Hands-on.** Labelled, grouped controls; MIDI learn on every control; MIDI preset switching.
4. **Alive on its own.** LFOs and audio reactivity routable to any control.
5. **Openable.** A real code editor where edits recompile live, errors never blank the output,
   and uniforms declared in code become controls automatically.
6. **Both inputs.** Generates its own imagery; optionally pulls any OBS source into the loop.

## Non-goals (v1)

- A Hydra-style chaining language / text-based live-coding DSL. Code is GLSL-style shader code.
- Full GLSL compatibility (see Approaches — option B deferred).
- Linux builds.
- Video recording/export inside the plugin (OBS already does this).
- Multi-pass node graphs beyond the fixed generate → feedback → output pipeline.

## Anti-goals (failure even if it "works")

- Sluggish frame rate, or frame drops in OBS when Recur is in the scene.
- Black/blank output while editing code or after a typo, mid-set.
- A UI that is a text box with sliders (the shaderfilter experience).
- Washed-out, grey, muddy feedback as the default look.
- Losing work: an edited shader or a tweaked preset vanishing on OBS restart.

## Constraints

- **Platforms:** macOS (Apple Silicon, primary, the user's machine) and Windows x64 (built by CI,
  same pattern as Understory/Weave).
- **OBS rendering:** must go through libobs graphics (`gs_*`), which takes OBS's HLSL-dialect
  effect language and translates it per backend (D3D11 on Windows, OpenGL on macOS). Raw GLSL is
  not accepted by OBS.
- **Editor UI** needs Qt6 + `obs-frontend-api` (dockable panel). Qt headers must match the Qt that
  ships inside the installed OBS; the C engine stays plain C, the dock is a small C++ target.
- **Repo hygiene:** no device names, LAN IPs or personal paths committed. README describes what
  it does and how to use it (no "what it won't do" sections).

## Approaches

Considered:

1. **Native OBS plugin, GPU via libobs, built on the Weave/Understory base** — **chosen.** Fast,
   cross-platform through OBS's own renderer, can read other OBS sources, reuses existing CI.
2. *Browser source running WebGL (Cyclic-style)* — rejected: the molasses problem again, and a
   browser source can't see other OBS sources, so the input loop is impossible.
3. *Standalone app → OBS via Syphon/Spout* — rejected: not an OBS plugin, one OS per transport,
   pulling OBS sources back in is awkward.

Shader language for the code view (user picked **A**):

- **A. OBS effect dialect + GLSL shim — chosen.** The editor accepts GLSL-style code; a shim
  provides GLSL names (`vec2/3/4`, `mat2/3/4`, `mix`, `fract`, `mod` with GLSL semantics, `atan(y,x)`,
  `iTime`, `iResolution`, `texture(...)`→sampler helper, etc.). Robust: it only adds names and
  helpers. What it can't handle produces a clear inline error.
- **B. Real GLSL via glslang + SPIRV-Cross** — deferred. Heavy dependency; converted HLSL may not
  pass OBS's strict effect parser. Revisit only behind a spike, if A's limits bite.

## Design

### The pipeline (fixed, three stages per OBS frame)

```
 [generator] ──► gen tex ─┐
 [OBS input source] ──────┼──► [feedback] ──► fb tex (ping-pong, 16-bit float) ──► [output] ──► OBS
              prev fb tex ┘          ▲__________________________________________|
```

- **Exactly one feedback step per rendered frame.** Time-dependent amounts (zoom/rotate/decay) are
  scaled by the frame's `dt` so speed is frame-rate-independent without catch-up loops.
- **Internal resolution** is a setting (540p / 720p / 1080p / match canvas / custom), independent
  of the source's output size; OBS scales. **Default 720p** (sized to the A18 Pro's 5-core GPU).
- Feedback targets are 16-bit float (`GS_RGBA16F`) for smooth, non-banding trails.
- The input source is rendered via `gs_texrender` each frame (like Weave). If none is chosen, the
  `input` sampler returns transparent black.

### A "patch" = one shader file

A patch is a single GLSL-style file that defines up to three functions; missing ones fall back to
built-in defaults:

```glsl
// @group Feedback
uniform float zoom   = 1.01;  // @range 0.95 1.05  @label "Zoom"
uniform float rotate = 0.0;   // @range -0.05 0.05 @label "Rotate"
uniform float decay  = 0.97;  // @range 0.8 1.0
uniform vec3  tint   = vec3(1.0, 0.4, 0.8); // @color

vec4 generate(vec2 uv) { ... }          // the patch's own imagery
vec4 feedback(vec2 uv) {                // combine prev frame, gen, input
    vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
    return max(prev(p) * decay, gen(uv)) + input(uv) * inputMix;
}
vec4 output(vec2 uv)   { ... }          // grade / tonemap / vignette
```

- **Built-ins** always available: `iTime`, `iDelta`, `iResolution`, `iFrame`; audio
  `iLevel, iBass, iMid, iHigh, iOnset`; LFO values; samplers via `prev(uv)`, `gen(uv)`, `input(uv)`;
  small helper library (rotation, hsv↔rgb, noise, palette).
- The plugin wraps the file into a real OBS `.effect` (three techniques), applies the shim, and
  compiles it with `gs_effect_create`.
- **Uniform → control:** each `uniform` with an annotation comment becomes a control. Annotations:
  `@range min max`, `@label`, `@group`, `@color`, `@toggle`, `@int`, `@step`. Unannotated floats
  get a sensible default range. Declaration order = display order.

### Controls: shared core + 8 macros (user's choice)

Every patch, whatever its code, exposes the **same core controls**, built into the engine and
passed to the patch as uniforms (`zoom, rotate, decay, hueShift, saturation, inputMix,
brightness`, plus `macro1..macro8` in 0–1). The default `feedback()` / `output()` use the core
controls; custom ones should too, so core knobs mean the same thing in every preset.

Each patch maps its own most expressive parameters onto **Macro 1–8** with an annotation, e.g.
`uniform float warp = 0.3; // @range 0 2 @macro 1 @label "Warp"` — macro *n*'s 0–1 value drives
that uniform across its range. A macro can drive several uniforms. Macro labels come from the
patch, so the dock shows what Macro 1 does in the current preset.

MIDI learn binds to **core controls and macros** (global, stable across the whole set). Patch
uniforms without `@macro` are still adjustable in the dock and modulatable, but are not MIDI
targets — that's what macros are for.

#### Control panel

Grouped panels: **Source** (generator params, input mix), **Feedback**, **Colour**, **Output**,
plus whatever groups the patch declares. Knobs for continuous values, toggles, colour pickers.
Every control shows its *effective* (modulated) value as well as its base value.

### Modulation

- **4 LFOs** (sine / triangle / saw / square / random), rate free or synced to an OBS-independent BPM field.
- **Audio** from any chosen OBS audio source (Understory's capture path): level, bass, mid, high,
  onset — smoothed, with a gain/sensitivity control.
- **Routes:** source → control with amount (bipolar). `effective = clamp(base + Σ amount·range·source)`
  (Cyclic's formula). Routes are saved in presets.

### MIDI

- **MIDI learn** on core controls, Macro 1–8, LFO rates and route amounts: right-click/“Learn”,
  move a CC, linked.
- **Preset switching** by Program Change and by learnable note/CC "next/previous" buttons.
- MIDI mappings are **global** (belong to the user's controller), not per preset; stored in the
  plugin's config folder.
- Input from all MIDI ports by default, filterable by port/channel.

### Presets

- A preset = patch code + control values + modulation routes (+ name, tags). Stored as JSON files in
  the plugin's user config folder, so they survive OBS restarts and are easy to back up/share.
- **Ships with a starter library** of ~20 vibrant presets covering: kaleidoscopic IFS, escape-time
  (Julia-style), domain-warp, tunnels/zoom, input-processing looks (camera smear, kaleido-mirror of
  the input, datamosh-ish trails). Ports of Cyclic's generators are welcome but must be cheap
  (no 70-step raymarching; strict per-pixel budget).
- **Morph:** switching presets glides over a configurable time (default 2 s). Same patch → control
  values interpolate. Different patch → the new patch starts rendering while the output crossfades
  from old to new, then the old one is dropped.
- User edits never overwrite a shipped preset silently: "Save" on a factory preset forces
  "Save as".

### The Recur dock (Qt, dockable)

One dock per OBS instance, attached to the currently selected Recur source (with a picker if there
are several). Tabs/sections:

1. **Presets** — browse, search/tags, load (morph), save, save-as, duplicate, delete.
2. **Controls** — the grouped knobs/sliders above, with MIDI-learn affordances.
3. **Modulation** — LFOs, audio meters, route editor.
4. **Code** — editor with GLSL syntax highlighting, line numbers; recompiles ~300 ms after typing
   stops; on error the **last good shader keeps rendering**, and errors are shown inline at the
   right line (mapped back through the shim). A "revert to preset" button.

The standard OBS properties panel still exposes the essentials (preset, input source, audio
source, internal resolution) so the source works even with the dock closed.

### Performance guardrails

- One feedback step per frame; internal resolution cap; 16-bit float targets only where needed.
- A visible GPU-time readout (per source) in the dock, so heavy patches are obvious.
- Shipped presets each verified to hold 60 fps at 720p on the user's A18 Pro Mac (GPU-time readout
  under ~8 ms per frame for the Recur source); presets that also hold 1080p are tagged.

### Code organisation & testing

- `src/core/` — plain C, no OBS: GLSL shim/translator, annotation parser, mod matrix, LFOs, audio
  analysis, preset JSON I/O, morph, MIDI mapping table. Unit-tested (as Understory's `us_tests`).
- `src/obs/` — source registration, rendering, audio capture, MIDI input.
- `src/dock/` — C++/Qt dock.
- `data/` — effect template, helper library, shipped presets, locale.
- A host test that compiles every shipped preset through the shim + OBS effect parser (Weave has a
  `weave_host_test.c` precedent).

## Decided by the user

- Feedback-instrument concept (Hydra/GLSL spirit), played via sliders/knobs/presets with viewable,
  editable code.
- Inputs: **both** — self-generating and an optional OBS source in the loop.
- Used for **both** live sets and streaming.
- Native OBS plugin; shader language **option A** (OBS dialect + GLSL shim).
- More than a code box — a full instrument.
- MIDI stays stable across presets: **shared core controls + 8 per-patch macros** (option A).

## Proposed by Claude (correct if wrong)

- Name "Recur"; repo at `~/dev/recur`.
- Code layer lives in a dockable Qt panel, not the properties box.
- Patch format (one file, `generate`/`feedback`/`output`), annotation syntax, built-in uniforms.
- Modulation design carried over from Cyclic; audio reactivity on by default in presets.
- MIDI learn + program-change preset switching; MIDI maps global.
- Preset morphing, starter library of ~20, JSON storage in user config folder.
- Default internal resolution 720p, 16-bit float feedback, one step per frame.
- **Output is opaque by default**, with an optional "transparency" setting on the source
  (alpha from luminance, with threshold/softness) so Recur can sit over other sources. Patches
  never handle alpha themselves; the feedback buffer is treated as opaque RGB.
- **Program Change → Set list:** the dock has an ordered set list; PC *n* loads set-list slot *n*.
  Adding presets to the library never renumbers it. Next/prev buttons walk the set list.
- **Several Recur sources:** each source has a MIDI channel setting (default: all channels).
  Incoming MIDI goes to every source listening on that channel, so two layers can be split by
  channel or driven together.

## Left to the builder

- MIDI library choice (e.g. vendored libremidi/RtMidi vs native CoreMIDI + WinMM).
- Exact shim coverage beyond the listed names, and how GLSL scalar-splat constructors
  (`vec3(1.0)`) and `m * v` matrix order are handled (rewrite vs clear error).
- Syntax-highlighter implementation; dock layout details; knob widget.
- Preset JSON schema details; config folder location per OS.
- How the crossfade between patches is scheduled to keep the 2× cost brief.
- Phase breakdown (suggested: engine + one patch → shim + annotations → controls/dock →
  modulation + audio → MIDI → presets/morph + starter library → Windows CI).
