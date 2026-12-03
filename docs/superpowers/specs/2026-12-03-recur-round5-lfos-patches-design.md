# Recur round 5 — LFO routing + 30 new patches

Addendum to the round 2–4 specs (still binding for everything not restated here: 8 ms/frame at 720p,
bold saturated looks, dock idle = no repaints, every patch complete without an input, presets
reference patches by id, no Nintendo/Game Boy names in public material).

## Intent and the why

The user wants to "significantly improve recur": **way more patches, and unique ones** ("I want more
unique patches"), and **the LFOs working** ("yeah get the LFOs working"). The engine declares
`lfo1..4` and audio uniforms but has always fed them zero; the round-1 design promised "alive on its
own: LFOs routable to any control". Recur is played in live sets and left running on streams, so a
preset that moves by itself is worth more than one that sits still.

User picked (2026-12-03): **a routing page** (MOD page + per-knob routes, saved in presets) and
**30 new patches → 50 total**. "go" = build without further gates.

## Goals

### A. LFOs (engine)
1. **Four LFOs** in core (`src/core/rc_lfo.{c,h}`, plain C, unit-tested). Each: shape
   `sine | tri | saw | square | random` (random = smoothed sample-and-hold, a new random target each
   cycle, eased), rate, sync on/off, phase offset 0..1.
   - Free rate: 0.01–10 Hz (log-scaled knob). Synced rate: a division of the BPM —
     `8 bars, 4 bars, 2 bars, 1 bar, 1/2, 1/4, 1/8, 1/16` (bar = 4 beats), plus dotted/triplet not needed.
   - **BPM** per source, 40–240, default 120.
   - Phase accumulates on OBS's video clock (`f->time`), so a rate change never jumps the output.
     Synced LFOs derive phase from a shared beat clock, so they stay in step with each other.
   - Output bipolar −1..1. Also published to shaders as `lfo1..lfo4` (replacing the zeros). Audio
     uniforms stay zero (audio is a later round).
2. **Routes.** Up to 16 per source. A route = (LFO 1–4, target control key, amount −1..1).
   Targets: the 7 core controls, macros 1–8, and patch uniforms that are float/int and not
   macro-bound (macro-bound uniforms are moved by routing their macro). Not toggles, not colours.
   Effective value = base + Σ(lfo × amount × (max − min) / 2), clamped to the control's range;
   int controls round after modulation. Applied on the render path each frame, after morph, before
   `rc_controls_for_frame` (so dt scaling still applies to the modulated value). Settings/base values
   are never written by modulation (no save churn, no "edited" dot from motion).
3. **Storage.** All LFO params and routes are source settings (save with the scene). Keys go into the
   value set so presets and morph carry them with no new mechanism:
   `bpm`, `lfoN.shape` (STEP), `lfoN.rate`, `lfoN.sync` (STEP), `lfoN.div` (STEP), `lfoN.phase`,
   and one key per route `mod.N.<target key>` = amount. Morph: a route key missing on one side counts
   as amount 0 (so routes fade in/out over the glide rather than jump). The edited dot reacts to LFO
   and route changes like any other value.
4. **Preset JSON** keeps its schema: the new keys live in `values`. Old presets without them load
   with all LFOs at defaults and no routes. Default LFO params: LFO1 sine 0.1 Hz, LFO2 tri 1 bar
   synced, LFO3 random 0.5 Hz, LFO4 saw 1/4 synced; all amounts 0 → existing looks are unchanged.

### B. LFOs (dock)
5. **MOD page**, the fifth tab: `FDBK · MACRO · PATCH · MOD · SETUP` (▲ ▼ cycles five).
   ```
   MOD   1 [SIN] 0.10HZ  ~~~~   ▶ ZOOM +30  HUE +50
         2 [TRI] 1 BAR S ////   ▶ M3 +80
         3 [RND] 0.50HZ  _-‾_   ▶ —
         4 [SAW] 1/4   S /|/|   ▶ —
         BPM 120   [TAP]
   ```
   Per row: shape cell (click cycles), rate knob (Hz or division depending on sync), sync switch
   (`S`), a tiny live scope of that LFO, and a summary of its routes. BPM knob and a TAP cell
   (averages the last 4 taps; a gap over 2 s restarts). Phase offset is reachable but secondary
   (builder's call: e.g. Shift-drag on the scope).
6. **Route a knob:** right-click any routable knob (FDBK, MACRO, PATCH) → an in-screen pixel popup:
   `LFO 1 2 3 4`, an amount knob (−100..+100), `CLEAR`. B/Escape closes. A knob with routes shows a
   small marker (the LFO number) and a second tick showing its modulated position. Also from MOD:
   clicking a route summary jumps to that knob's page.
7. **CPU:** modulated ticks animate only while a page with routed knobs (or MOD's scopes) is visible,
   at ≤15 fps, repainting only those knobs' regions. LFO values for the animation are computed in the
   dock from the published state (params + a clock reference) — no extra polling. With no routes and
   not on MOD, the dock stays fully idle as now.
8. `rc_proc_state` JSON gains the LFO params, routes and clock reference; dock writes go through the
   existing settings path (echo-safe, undo-aware like other knob edits).

### C. 30 new patches
9. Each is one `data/patches/<id>.glsl` in the existing format: header comment (what it is, how core
   controls + Input Mix act, macro list), `@group`s, up to 8 macros at range midpoints. Each a visual
   family the library doesn't have. **Generative (22):**

   | id | look |
   |---|---|
   | `aurora` | rippling curtains of aurora over a starfield and dark ridge |
   | `caustics` | swimming pool-floor light caustics over tiles |
   | `lightning` | branching bolts that flash and leave glowing afterimages |
   | `dunes` | wind-carved sand dunes, sun-lit, with sand blowing off the crests |
   | `harmonograph` | a decaying pendulum pen drawing ever-changing looping curves |
   | `vector` | rotating 3D wireframe solids on a glowing vector display with phosphor trails |
   | `lattice` | raymarched flight through an infinite lit lattice of beams |
   | `hyperbolic` | a turning hyperbolic tiling in the Poincaré disk |
   | `moire` | interfering ring and line gratings beating into moiré |
   | `dither` | a low-res Bayer-dithered pixel landscape with drifting sky (limited palettes) |
   | `lavalamp` | glossy lava-lamp blobs rising, merging and splitting |
   | `galaxy` | a spiral galaxy turning, density-wave arms and star birth |
   | `topo` | a topographic map of drifting terrain: contour lines + hypsometric tint |
   | `circuit` | circuit traces growing across a board, pulses racing along them |
   | `waves` | a ripple tank: wave-equation sim, drops ringing and interfering, lit |
   | `life` | a cellular automaton (Life-like rules) with colourful age trails |
   | `fireworks` | bursts of sparks falling under gravity with glowing trails |
   | `bokeh` | out-of-focus city lights drifting and breathing |
   | `horizon` | a neon grid landscape scrolling toward a banded sun |
   | `frost` | ice crystals growing in dendrites across glass |
   | `branch` | a recursive tree swaying, growing and shedding leaves |
   | `ribbons` | silky 3D ribbons twisting and folding through space |

   **Input-processing (8)** (each has a built-in fallback picture so it is complete without input;
   Input Feed / Input Mix behave as in `datamosh` etc.):

   | id | look |
   |---|---|
   | `edgeglow` | the picture's edges traced in neon, smearing into trails |
   | `echo` | stroboscopic time echoes of the picture, each copy a new colour |
   | `thermal` | a thermal-camera palette with heat bloom |
   | `shatter` | the picture broken into glass shards that slip and refract |
   | `halftone` | risograph halftone: misregistered spot-colour dot screens |
   | `ascii` | the picture as text-mode characters (procedural bitmap glyphs) |
   | `rain` | rain running down a window over the picture (blurred, refracted) |
   | `prism` | the picture split through a turning prism into chromatic ghosts |

   The builder may swap an entry for a different family if it can't meet the budget or reads as a
   re-tint of an existing patch on the contact sheet; record any swap in the review log.
10. **Presets:** each new patch ships 2–3 presets (its defaults first), at least one with LFO routes.
    Each of the existing 20 patches gains one LFO-routed preset (`<patch>-drift` or a fitting name).
    Expected total ≈ 56 + 20 + 75 ≈ 150.

## Non-goals
- Audio reactivity, MIDI, MIDI learn, set list (later rounds; uniforms stay declared).
- LFO→LFO modulation, envelopes, per-route curves.
- Preset menu grouping/search (it scrolls; revisit if 150 entries feels long in use).

## Anti-goals
- Any patch over 8 ms at 720p on the user's A18 Pro, or failing D3D11 compile in CI.
- A new patch that looks muddy, grey or dark at defaults, or like a re-tint of another patch.
- LFO motion that writes settings (save churn, edited dot flicker, undo spam).
- A dock that repaints while idle or stutters the OBS preview.

## Constraints
- OBS effect dialect via the GLSL shim (`data/patch/prelude.effect`); must compile on GL (macOS)
  and D3D11 (Windows CI). One feedback pass per frame; stateful patches self-seed from an empty buffer.
- 16-bit float feedback buffer is the only state; patches that need a clock use the corner-texel trick
  (`ink`).
- Qt matches OBS.app's (6.11.1). Dock is pixel art at integer scale, four greens.

## Approaches considered
- **LFOs:** (1) routing page + per-knob routes, presets carry routes — *picked*; (2) shader-only
  `lfo1..4` — nothing moves unless code reads it; (3) a wobble per knob — hundreds of settings, no
  shared sync.
- **Patches:** 30 new unique families (50 total) — *picked*.

## Verification
- Core unit tests: LFO shapes and continuity across rate changes, sync phase vs BPM, random
  smoothing, route summing/clamping/int rounding, valueset keys round-trip through preset I/O, morph
  of routes absent on one side.
- Host test: `all_patches` covers all 50 within budget; new `lfo_routes` case renders a routed preset
  and checks the target moves while settings don't change; every shipped preset applies.
- Dock: `dock_preview` fixtures for the MOD page and the route popup; pixel test.
- Contact sheet regenerated for 50 patches + input row; each new patch reviewed on it.
- Windows CI green (D3D11 compile of every patch).

## Calls made after the builder check (designer's calls, not the user's)
- **Several LFOs per knob.** The route key is `mod.<lfo 1-4>.<target key>`; a knob may take any of the
  four LFOs at once (amounts sum). The popup's `LFO 1 2 3 4` selects which LFO's amount the knob edits
  (LFOs with a non-zero amount are highlighted); the marker shows the LFO number, or `+` when more than
  one drives the knob. "Up to 16 routes" counts non-zero amounts on targets the current patch has.
- **Clock: per source, TAP sets the downbeat.** Each source has its own beat clock (BPM is per source);
  all four synced LFOs of a source share it. The clock runs continuously from source creation; a BPM
  change keeps the current beat position (no jump); **TAP sets both tempo and downbeat** (the last tap
  becomes beat 1 of a bar), so bar-length LFOs can be lined up with the music by tapping. The state JSON
  publishes `beat` (beats since the clock's zero) and the source time it was sampled at, and the dock
  extrapolates.
- **Routes to a uniform the patch no longer has stay dormant.** Like other `u.*` values they remain in
  settings and do nothing, don't count toward the 16, and wake if a uniform of that name returns (code
  edit undone). Loading a preset replaces them like any value. No cleanup pass.

## Left to the builder
- LFO knob curves, scope drawing, marker pixel art, popup layout within the screen.
- Each patch's technique, controls and macros, and preset names.
- Order of work and parallel batching.
