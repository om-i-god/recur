# Recur round 2 — looks, presets, knob dock

Addendum to `2026-11-21-recur-design.md` (still the binding spec for everything not restated here).
Round 2 pulls the dock, presets and starter library forward ahead of modulation and MIDI.

## Intent and the why

The user opened plan 1 in OBS and found it works but feels like "a bunch of sliders we scroll
down". They want the **next time they open Recur to feel like a substantial improvement**:
many more distinct looks first, then saved variations, and a panel played with **knobs**, not a
scrolling slider list. Used for live sets and streaming, so it must stay fast (≤ 8 ms/frame at
720p on the A18 Pro) and immediately good-looking.

## Goals

1. **Sixteen new patches**, each a genuinely different visual family (not re-tints of kali/warp/
   mirror), each bold and saturated from its defaults with core knobs neutral, each ≤ 8 ms mean
   at 720p in the host test. Total library: 20 patches.
2. **Presets as saved variations:** 2–3 named presets per patch (~45 shipped). Save / Save-as /
   Delete for the user's own. Switching glides (morph).
3. **The Recur dock:** a dockable native Qt panel with preset browsing, a knob grid for the core
   controls and macros, the patch's own controls as knobs, the input picker, and a GPU-time
   readout. The properties list shrinks to the essentials.

## Non-goals (this round)

- Code-editor upgrade (syntax highlighting, inline errors, error-line mapping) — next round. The
  dock gets a collapsed "Code" section that opens the existing editing path; no new editor.
- MIDI, modulation, audio reactivity, set list — later rounds. Knob widgets should not preclude a
  later MIDI-learn affordance, but none is built now.
- Windows build of the dock — later round (Windows CI is plan 4).

## Anti-goals

- A patch that looks muddy, grey or dark at defaults, or only looks good after fiddling.
- Any shipped patch over budget, or a dock that stutters the OBS preview while knobs turn.
- Losing work: a user preset or edited value vanishing on restart; Save silently overwriting a
  shipped preset (Save on a factory preset acts as Save-as).
- The dock crashing OBS when the selected source is removed, renamed, or a scene changes.

## Approaches (user picked A)

- **A. Native Qt dock with custom-painted knobs (picked).** Instant response, offline, and the
  same panel later hosts MIDI-learn and the editor. Cost: new build plumbing — none of the user's
  other OBS plugins uses Qt; the dock must build against Qt headers matching the Qt bundled in
  the installed OBS (33.0.1). First task proves this loads in real OBS before anything depends on it.
- B. Web control page via browser dock + obs-websocket — rejected: setup burden, latency, a second
  program to keep in sync.
- C. Tidy the properties list — rejected: OBS properties cannot draw knobs.

## Design

### New patches (looks first)

Each is one `.glsl` file in `data/patches/`, same format and built-ins as plan 1, declaring at
least 4 macros (`@macro 1..8`; unused macro slots are dimmed in the dock) and its own groups. Families:

| id | look | notes |
|---|---|---|
| `reaction` | Gray-Scott reaction-diffusion, coloured coral/labyrinth | state lives in the feedback buffer (chemicals in channels), `output` colours it; one sim step per frame |
| `marble` | domain-warped fbm marble with flowing veins | |
| `truchet` | animated Truchet / hex tiling that morphs | |
| `cells` | Voronoi cells melting and re-forming | |
| `plasma` | plasma moiré interference | |
| `tunnel` | polar texture tunnel with feedback trails | |
| `flame` | IFS fractal-flame style glow | cheap: few iterations per pixel, feedback accumulates density |
| `julia` | escape-time Julia, orbit-trapped colour | bounded iteration count |
| `datamosh` | glitch/datamosh smear of the input (or generated blocks with no input) | block-offset feedback |
| `slitscan` | slit-scan time smear | the feedback buffer acts as the time history |
| `ink` | ink blooms diffusing in water | |
| `pixelsort` | pixel-sort shimmer | approximated by luma-thresholded directional streaks; no true sort |
| `hyperspace` | starfield / hyperspace streaks | |
| `chrome` | liquid chrome / mercury with env colour | |
| `crt` | CRT scanline bleed, phosphor glow, rolling | |
| `mandala` | breathing radial mandala | |

Patches that use the input (`datamosh`, `slitscan`, `pixelsort`, `crt`) must still look good with
no input selected.

### Presets

- **Schema** (JSON, one file per preset): `name`, `patch` (patch id), `values` (core keys, macros,
  and `u.<name>` uniform values), optional `code` (only when the user saved edited code), optional
  `tags`. A shipped preset references its patch by id so patch fixes propagate.
- **Shipped presets** live in `data/presets/`; **user presets** in OBS's plugin config folder
  (`obs_module_config_path`), surviving restarts. Names are unique within each set; a user preset
  may shadow nothing — both are listed, user ones marked.
- **Every patch's defaults are also its first preset**, so the list is never empty.
- **Morph (default 2 s):** same patch → all numeric values interpolate. Different patch → the last
  output frame is snapshotted and crossfaded over the new patch's output (cheap: one extra texture,
  no second engine running). Morph time is a setting (0 = instant).
- Selecting a preset is a source setting (`preset`), so it works from the properties list too and
  is saved with the scene.

### The Recur dock

Registered via `obs-frontend-api`; a small C++/Qt target in `src/dock/`. The C engine stays C.

```
┌ Recur ─────────────────────────────────────────┐
│ Source: [Recur 1 ▾]                    4.4 ms  │
│ ◀ [ Kali — Tunnel        ▾]  ▶   Save  Save as │
│ ┌──────┬──────┬──────┬──────┐ ┌ macros ──────┐ │
│ │ (◔)  │ (◑)  │ (◕)  │ (◔)  │ │ (◔)(◑)(◕)(◔) │ │
│ │ zoom │rotate│decay │ hue  │ │ (◑)(◔)(◕)(◑) │ │
│ ├──────┼──────┼──────┼──────┤ └──────────────┘ │
│ │ sat  │ mix  │bright│      │  Input: [Cam ▾]  │
│ └──────┴──────┴──────┴──────┘                  │
│ ▾ Patch: Kali  (fold, offset, …)   [knobs]     │
│ ▸ Code                                         │
└────────────────────────────────────────────────┘
```

- **Knob widget:** custom-painted arc knob. Drag up/down to turn (Shift = fine), scroll wheel
  nudges, double-click resets to the preset's value, value shown under the label while turning.
  Toggles are switches, `@color` uniforms are swatches opening a colour picker, `@int` knobs snap.
- **Macros** show the current patch's macro labels (e.g. "Fold Scale"), unlabeled macros dimmed.
- **Patch controls** regenerate when the patch changes, grouped by `@group`, as knob rows that
  wrap to the dock width.
- **Source picker** follows OBS's selected Recur source; picker lists all Recur sources. Holds a
  weak reference; a removed source empties the dock, never crashes it.
- **Dock ↔ source:** the dock writes values through `obs_source_update` (so they save with the
  scene and undo-free state matches the properties list) and reads control metadata (labels,
  ranges, groups, macro labels, GPU time) from the source through a proc-handler call. Knob turns
  are throttled to the frame rate.
- **GPU time readout** shows the source's mean frame cost; turns amber over 8 ms.
- **Properties list** keeps: preset, input source, internal resolution, alpha mode, morph time,
  and a short "Open the Recur dock (Docks menu)" note. The per-control sliders leave it.

### Testing

- Host test `all_patches` covers all 20 patches against the 8 ms budget; a new case loads every
  shipped preset and checks it applies (patch compiles, values within range).
- Unit tests for preset JSON load/save/round-trip, schema errors, morph interpolation.
- Contact sheet regenerated for all 20 patches so looks are reviewed visually before merge.
- The dock has no headless test; a load smoke check in real OBS (log line + dock present) plus the
  user's hands-on check.

## Settled details

- **Macros vs uniforms (as plan 1 already works):** a `@macro n` uniform is driven by macro *n*
  (macro 0–1 maps across the uniform's range); the macro value is the source of truth. Presets
  store macro values; a stored `u.<name>` for a macro-bound uniform is ignored. In the dock a
  macro-bound uniform does not get its own knob — its macro knob carries its label.
- **Preset state:** the source stores `preset` (an id) plus all current values, saved with the
  scene. Turning any knob marks the preset *edited* (a dot after its name) but keeps it selected;
  values persist across restarts; double-click resets one knob to the preset's stored value; a
  "Revert" button resets all. Plan-1 scenes with no `preset` load untouched and show "(custom)".
  Save on a user preset overwrites it; Save on a shipped preset acts as Save-as; Save embeds the
  code only if it differs from the patch file.
- **Preset ids:** `factory/<file>` and `user/<file>`; the dock lists the two in separate sections,
  so equal names are allowed. The `preset` setting stores the id.
- **Core knobs a patch ignores:** if a patch's code never references a core control (e.g.
  `zoom`), the dock dims that knob.
- **Stateful patches:** one feedback pass per frame stays the rule. `reaction` scales its sim rate
  by `dt` within stability limits and self-seeds from `generate` (so an empty buffer, a patch
  switch, or a resolution change all recover). `slitscan` approximates a time history with the
  single feedback buffer; a true frame history is not required.
- **Morph rules:** floats and colours (RGB) interpolate; `@int` and toggles switch at the halfway
  point; macros interpolate as floats. A target preset with different code than the current one
  is treated as a patch change: snapshot crossfade, and the new patch starts from an empty
  feedback buffer under the snapshot.
- **Budget gate:** the host test's ≤ 8 ms mean at 720p (best of 3) is the gate, as in plan 1. The
  dock's readout is informational — the source's own render time averaged over the last second.
- **Look review:** every patch and preset is reviewed on the regenerated contact sheet (and a
  short moving capture) by a fresh reviewer against "bold, saturated, distinct from its
  neighbours at defaults"; failures are reworked before merge. The user's eye is final.

## Calls made by Claude (correct if wrong)

- Shipped presets reference patches by id; user presets embed code only if edited.
- Patch-change morph = snapshot crossfade, not two engines running at once (performance).
- Code editor upgrade waits for the next round; the dock only links to code.
- Dock is macOS-only this round.
- Patch ids/names above are working names.

## Left to the builder

- How to obtain Qt headers matching OBS 33.0.1's bundled Qt (obs-deps prebuilt vs other).
- Exact JSON field formats, proc-handler call names and payload format.
- Knob painting details, dock layout spacing, colour palette of the dock.
- Each patch's shader approach within budget.
