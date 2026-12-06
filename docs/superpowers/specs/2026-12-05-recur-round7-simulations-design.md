# Recur round 7 — living simulations

Addendum to the round 2–6 specs (still binding: 8 ms/frame at 720p on the A18 Pro, D3D11 compiles every
patch, bold saturated colour by default, LFO motion and pad bends never write settings, dock idle = no
repaints, no Nintendo/Game Boy names in public material, READMEs say what things do).

## Intent and the why

The user asked for more patches, then: **"I want really sophisticated things"**, and picked **living
simulations** (option 1) over rendered 3D worlds and over doing both. Recur is played live in sets and on
streams; the 50 patches cover the obvious families. What's missing is behaviour that keeps surprising you
— real physics and emergent life that a single "last frame" shader can't hold. So this round is two
things: an engine extension that lets a patch keep real simulation state, and a batch of patches that
uses it to the full.

Success: each new patch looks like something *alive or physical* that holds attention for minutes, reacts
to the sticks / macros / audio / input in a way you can feel, and still costs ≤ 8 ms.

## Goals

### 1. Simulation patches (engine)

A patch may declare **state buffers** and an ordered list of **steps** that run every frame before
Generate. Existing patches are untouched (no declarations = today's pipeline, byte-identical output).

- **State buffers** — up to **4** per patch, declared by annotation, each with:
  - a name (used in the patch as `name(uv)` to sample and `nameTexel` for 1/size),
  - a size: a scale of the output (`0.25`–`1`) or a fixed `WxH` (for agent/particle tables, up to
    1024×1024),
  - a precision: half (RGBA16F, default) or full (RGBA32F, for positions).
- **Gather steps** — a function `vec4 <step>(vec2 uv)` that writes one buffer (ping-ponged, so it reads
  its own previous value), may read every buffer plus prev/input, and may repeat **×N per frame**
  (Jacobi pressure solves, several sim substeps). Up to **12** steps, at most **64 draws per frame**
  in total.
- **Scatter steps** — for agents and particles: one point per texel of a source buffer (a fixed-size table
  of agents), whose vertex stage reads the agent and places it, and whose pixel stage writes a
  colour/amount **added** into a target buffer (deposits, splats, density). The target is cleared first
  or accumulated, per declaration.
- **Feedback / output** can read every state buffer, so the visible picture is composed from the sim.
- **Lifecycle:** state is cleared on resize, fresh start and patch change (like the feedback buffer);
  kept across presets of the same patch and morphs (so a glide steers a living sim rather than resetting
  it). **Freeze** stops the steps too. The patch crossfade works unchanged.
- **Code editor:** user patches can use all of this; errors still map to the user's line numbers; a
  bad declaration is reported like a compile error.
- **Engine uniforms added:** `iStep` (substep index inside a repeated step), `iSeed` (random per fresh
  start).

### 2. The batch — 10 patches, 3+ presets each (one an LFO drift preset)

| id | What it is |
|---|---|
| **smoke** | Stable fluids (advect, vorticity confinement, buoyancy, Jacobi pressure projection) with coloured dye. Sticks stir: Zoom pushes outward/inward, Rotate swirls. Onsets puff dye from emitters. Macros: viscosity, curl, buoyancy, dye colours, emitters… |
| **liquefy** (input) | The camera image becomes the fluid's dye: it melts, curls and pools, continually refreshed from the live input at a rate on a macro. |
| **wake** (input) | Motion in the camera (frame difference → direction estimate) pushes a fluid: wave a hand and smoke trails behind it. With no input, slow invisible stirrers do it. |
| **physarum** | Slime mould: ~250k agents (scatter) that sense, turn and deposit; 3 species with separate colours that attract / repel each other into veined networks. |
| **murmuration** | ~100k particle birds flocking by a smoothed velocity/density field (alignment, cohesion, separation as field forces) plus curl noise; dark sky, birds as soft streaks. Onsets scatter the flock. |
| **turing** | Multi-scale Turing patterns (McCabe): several activator/inhibitor scales from a blur pyramid, each scale tinting its own colour; slow self-organising cells within cells. |
| **lenia** | Continuous cellular automaton (Lenia) with ring kernels: soft glowing creatures that glide, divide and die; reseeds when the field empties. |
| **erosion** | Hydraulic erosion: a terrain heightfield (+ water, sediment) is rained on and carved into river valleys in real time, lit as relief with a hypsometric palette; new uplift keeps it from going flat. |
| **snowflake** | Reiter's hexagonal crystal growth: ice dendrites grow from seeds on a hex grid, rendered as glassy refracting crystal; macros move through plates → stars → ferns. Regrows after a full flake. |
| **ripple** | Wave-tank physics (2D wave equation with lenses, slits and walls in the medium) lit by refraction so you see interference and caustic light on a coloured floor; onsets drop pebbles. |

All bold colour; all start looking good within ~2 s of a fresh start (seeded, not black); none settles
into a still picture or dies out.

### 3. Audio reactivity (user's pick "B": build it this round)

Recur has never listened: `iLevel/iBass/iMid/iHigh/iOnset` are hard-wired to 0 and no patch reads them.
This round makes Recur hear the set, for the new sims *and* the existing 50.

- **Analyser:** port Understory's `us_audio` (auto-gained bands, kick / snare / hat detection with
  envelopes and hit flags, flow springs, silence/active) into `src/core/rc_audio`, with its unit tests.
  Proven code from the user's own plugin; no new DSP invented.
- **Source:** a Recur source listens to one OBS audio source, chosen by name (default *Desktop Audio*),
  with **Sensitivity** and **Bass / Mid / High** gain. Picked in the source properties and on the dock's
  SETUP page. A per-scene setting like the input source — never stored in presets.
- **Shader uniforms:** the five existing ones get real values (auto-gained 0..1, onset = transient
  envelope), plus `iKick`, `iSnare`, `iHat` (hit envelopes), `iFlow` (smooth overall energy that glides,
  idles > 0 in silence) and `iAudio` (0..1, eases to 1 while sound is present). The 10 sims use them
  natively: smoke puffs on kicks, murmuration scatters on snares, ripple drops pebbles on hits, physarum
  agents speed up with flow, etc. (each patch's reaction is part of its design).
- **Audio as mod sources:** the route popup gains four audio sources beside LFO 1–4 — **LOW** (kick/bass
  envelope), **MID** (snare/mids), **HIGH** (hats/highs), **FLOW** (overall energy) — routed to any knob
  with an amount like an LFO (sources are 0..1, so +amount pushes up on a hit and returns). Same value
  sets, presets, morph and `rc_mod_apply` rule; still never written to settings. The route cap rises to
  24. The MOD page shows the four audio sources as live meters.
- **Existing patches:** no shipped preset changes. Each of the 50 gets one new **`<patch>-live`** preset
  with audio routes chosen for that patch (e.g. LOW → Zoom pulse, HIGH → a sparkle macro), so every
  patch has a sound-driven version one ◀ ▶ away. 
- **Silence:** with no audio (or the source missing) every audio value rests at 0 and every patch looks
  exactly as it does today.
- **Tests:** analyser unit tests (ported); host test gets a synthetic audio feed (`recur_audio_feed`
  proc or env, a 120 BPM kick/snare/hat pattern) and a case proving uniforms move, a LOW route moves the
  effective value and returns, and silence leaves the output identical to today.

### 4. Shipping

The 10 patches join the shipped table, contact sheet, README (a "Simulation patches" section explaining
state/steps/scatter for people writing their own; an "Audio" section: picking the source, the uniforms,
routing LOW/MID/HIGH/FLOW), and the presets list (≥ 30 sim presets + 50 `-live` presets).

## Non-goals
- Compute shaders, audio-rate sims, 3D (volume) simulations.
- Tempo detection from audio (TAP stays the tempo source), spectrum textures, per-band routing beyond
  the four sources.
- A UI for editing state declarations (it's annotations in the code, like `@range`).
- Changing any existing patch.

## Anti-goals
- A sim that blows up (NaN/inf → black or white screen) at any macro setting, pad bend or LFO extreme, at
  any frame rate. Unstable regimes are clamped out of the macro ranges.
- A sim that dies, freezes or goes uniform after minutes of running.
- Busting 8 ms, or a sim whose speed depends on the frame rate (steps follow real time).
- Any change to the look of the existing 50 patches or their shipped presets (in silence or with
  sound), or to their cost.
- Jittery audio motion: audio sources glide (attack/release), never step frame to frame.
- Breaking Windows (D3D11) or CI.

## Constraints
- OBS effect dialect via the prelude shim; must compile on GL and D3D11. Scatter needs texture reads in
  the vertex shader (`SampleLevel` / `Load`) on both backends.
- 16-bit float blending must work on both backends; 32-bit float targets are written without blending.
- Host test: every new patch within budget (`all_patches`), the motion and non-black checks, plus a
  stability run (many frames at macro extremes → no NaN, not uniform).

## Approaches considered (engine)
1. **Declared state buffers + gather/scatter steps in the existing effect (picked).** Same `.glsl` file,
   same shim, per-step techniques generated by `rc_patch_assemble`; the host drives the passes. One
   language for users, works with the code editor, D3D11-safe.
2. Pack everything into the existing single feedback buffer with tiling (patches like reaction/life
   today). No engine work, but no repeated solves, no agents, 4 channels total — can't reach
   "sophisticated".
3. Compute shaders. Not available through libobs' graphics API on GL; rules out the editor's dialect.

## Calls made (designer)
- Fluids treat **Zoom** as radial push and **Rotate** as swirl, so the left stick literally stirs the
  fluid; other sims keep Zoom/Rotate as a gentle drift of the visible layer, like `reaction` today.
- Physarum / murmuration agent counts are tuned per budget (aiming as stated); budgets win over counts.
- Sims step with a fixed internal time step and catch up to real time (capped at 2 ticks per frame), so
  speed never depends on frame rate. The 8 ms budget is per 1/60 s of sim time: at 30 fps a patch may
  spend up to 16 ms per frame. `all_patches` measures at 60 fps.
- If scatter works on only one backend, both backends use the same fallback (identical look), with
  fewer agents if the budget demands.
- Audio sources (LOW/MID/HIGH/FLOW) are distinct from LFOs in the value sets (`mod.low.<key>` etc.),
  so old presets load unchanged.

## Left to the builder
- Exact annotation syntax (e.g. `// @state velocity 0.5`, `// @step advect -> velocity x20`,
  `// @scatter deposit agents -> trail add`), names of the generated helpers, scatter vertex/pixel
  function signatures, where step techniques live in the assembled effect.
- Whether scatter uses `GS_POINTS` with a reusable vertex buffer of indices (expected) — **first task is
  a spike proving vertex-stage texture reads + additive 16F blending on GL and D3D11 (CI)**; if D3D11
  or GL refuses, fall back to a gather-based splat (each pixel looks up agents in a binned table) and say
  so.
- Sim constants, colours, macro sets, presets.
