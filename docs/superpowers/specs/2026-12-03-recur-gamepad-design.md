# Recur round 6 — play the visuals with a game controller

Addendum to the round 2–5 specs (still binding: 8 ms/frame at 720p, dock idle = no repaints, bold
looks, LFO motion never writes settings, no Nintendo/Game Boy names in public material, READMEs say
what things do).

## Intent and the why

The user wants to **"modify parameters of the visuals intuitively with the controller rather than just
having it interface with the existing UI"**, using their **8BitDo SN30 Pro over Bluetooth**, and
**"I'll need windows for sure"**. Recur is played in live sets and on streams: the pad is an
instrument — pushing a stick bends the image like a whammy bar — not a cursor for the dock.

User approved (2026-12-03): the layout below ("sounds dope!"), **"bend and spring back with click
lock"**. The input layer (SDL3) is the designer's call; the user left the how to us.

## Goals

1. **Layout** (SN30 Pro names; L2/R2 are digital on this pad, so treated as buttons):

   | Control | Does |
   |---|---|
   | Left stick ↕ | bends **Zoom** (push up = fly in) |
   | Left stick ↔ | bends **Rotate** (right = clockwise) |
   | Right stick ↕ / ↔ | bend the current **macro pair** (↕ = first of the pair, ↔ = second) |
   | D-pad ▲ ▼ | choose the right stick's macro pair: 1-2, 3-4, 5-6, 7-8 (wraps) |
   | D-pad ◀ ▶ | previous / next preset **within the current patch** (glides) |
   | L / R | previous / next **patch** (lands on the preset of that patch last picked this session, else its first preset; glides) |
   | L2 (hold) | **SMEAR**: Decay bends toward its maximum (long trails) while held |
   | R2 (hold) | **FLASH**: Brightness bends up while held |
   | X | **FREEZE** toggle: the picture holds still (feedback and generate stop stepping; output keeps showing the held frame). Any preset change ends a freeze |
   | A | **tap tempo** (same as the dock's TAP) |
   | B | **revert** to the preset (same as the dock's B) |
   | Y | **hue kick**: a one-shot quarter turn of hue that eases back over ~1 s |
   | SELECT | **shuffle** the patch's used macros to random values (as a 1 s glide; an edit, so the edited dot lights) |
   | START | **keep all**: lock both sticks' current bends (as two stick-clicks) |
   | L3 / R3 (stick click) | **keep**: write that stick's current bend into the knobs |

2. **Bend, spring back, click to keep.**
   - A stick's deflection (after a 0.12 radial dead zone, rescaled to 0..1, response curve
     `sign·|x|^1.6` for fine control near centre) sets a **bend** of −1..1 on its target.
   - Effective value = (value after LFOs) + bend × (control's max − min) / 2, clamped to the range
     (same rule and helper as LFO routes, `rc_mod_apply`).
   - The bend follows the stick through a smoother (time constant ~40 ms, so Bluetooth jitter never
     shows); on release it glides back to 0 over ~0.25 s.
   - SMEAR/FLASH are bends driven by the button: target +1 while held (Decay, Brightness), easing in
     ~0.1 s and out ~0.3 s. FLASH's amount is +0.6 (not blinding).
   - **Keep (L3/R3/START):** the target's base value becomes base + bend × halfrange (clamped), written
     as an ordinary knob edit (settings + edited dot, exactly like turning the knob in the dock), and that bend resets to 0 in the same tick
     so the picture doesn't jump. The stick must return to centre before it bends again (no
     re-application of the held push).
   - Bends are **transient**: never written to settings or presets, gone on disconnect (they glide
     to 0), reset on preset change.
3. **Which source:** the Recur source the dock follows (current scene's selected Recur source,
   else the first in the scene — the dock's existing rule). It works with the dock closed or hidden,
   as long as OBS's frontend is running.
4. **Platforms:** macOS (arm64) and Windows x64, one implementation: **SDL3's gamepad API**, linked
   statically into the plugin with only the joystick/gamepad/HIDAPI subsystems. SDL's controller
   database covers the SN30 Pro in Switch, X-input and D-input pairing modes. Events are pumped from
   the Qt UI thread (a timer: ~120 Hz while a pad is connected, otherwise only SDL's hotplug check
   at ~2 Hz); `SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS=1` because OBS is not an SDL window.
   First connected pad wins; a second is ignored until the first disconnects.
5. **Feedback (no output overlay):** nothing is ever drawn on the source's output. The dock shows
   bends like LFO motion (the knob's second tick), a small pad glyph in the bezel strip when a pad
   is connected (lit while any bend is non-zero), `FRZ` in the readout while frozen, and on the
   MACRO page the right stick's current pair is marked. Repaint economy as in round 5: animation
   only while something visible moves.
6. **Diagnostics:** `tools/pad_probe` (built with the plugin's SDL) prints connected pads, their SDL
   names/mapping and live button/axis events — for "my pad does nothing" support. The OBS log
   records pad connect/disconnect with its name.

## Non-goals
- Rumble, gyro, LEDs, analog triggers, custom remapping UI (fixed layout in v1).
- Controller support without the OBS frontend (headless host test has no pad).
- Linux.

## Anti-goals
- A stick nudge that permanently changes a look without a click (bends must always spring back).
- Any overlay on the output.
- Input lag: a stick push must show within one or two frames.
- The dock or the pad loop costing CPU while no pad is connected (only the 2 Hz hotplug check).
- Breaking the Windows build or CI.

## Constraints
- C11 core, C++17/Qt 6.11.1 dock, OBS 33; host test + ctest style; SDL3 fetched/built by
  `tools/fetch-deps.sh` (macOS) and the Windows CI job, same pinned release on both.
- The engine API between the pad glue and the source is procs (like `recur_tap`), so the source stays
  testable headless: e.g. `recur_pad(in string json)` carrying bends/holds at the pad rate, plus
  `recur_keep(in string which)`, `recur_freeze(in bool on)`, `recur_shuffle()`, `recur_hue_kick()`.
- Patch-level preset/patch stepping needs each preset's patch id in `recur_state`'s `presets` list.

## Approaches considered
1. **SDL3 gamepad, static, pumped on the UI thread** — *picked* (one code path, controller DB knows the
   SN30 Pro in every mode; cost: a dependency built in CI).
2. Native APIs (GameController on macOS, Windows.Gaming.Input/XInput on Windows) — two
   implementations; XInput only sees X-input mode.
3. Raw HID + own tables — fragile across modes/firmware.

Bend behaviour: **bend and spring back with click to keep** — *user's pick* over "steer and stay".

## Verification
- Core unit tests: dead zone + curve, smoother/spring timing, keep arithmetic (base + bend clamped,
  ints whole), SMEAR/FLASH envelopes, macro-pair cycling, preset-within-patch / next-patch stepping
  over a preset list (incl. patches with one preset, user presets, wrap).
- Host test `pad_bends`: proc bends zoom → effective moves, settings unchanged; keep → settings take
  base + bend, effective unchanged across the keep tick; release → glides back; freeze holds the
  frame (two snaps identical) and a preset change ends it; shuffle marks edited.
- Dock: pixel_test for the pad glyph/FRZ/second ticks and idle economy (fake pad state, no SDL).
- `pad_probe` builds on both platforms in CI; Windows CI green.
- Manual (user): SN30 Pro on macOS and Windows, a short checklist in the README.

## Calls made after the builder check (designer's calls)
- **Freeze** stops the generate and feedback passes only; the output pass keeps running with live
  values, so FLASH, Saturation, output-stage macros, bends and LFOs still play on the held frame (the
  LFO clock keeps running). The host test's "identical snaps" check runs with no bends or LFOs moving.
- **Hue kick** is a host-side final hue rotation (in the engine's own final pass in
  `data/patch/passes.effect`, where transparency is already applied), driven by a decaying envelope:
  +0.25 turn, easing back to 0 over ~1 s. No patch changes. Repeated kicks add (capped at 1 turn).
- **Studio Mode:** the pad plays the **program** scene's Recur source (what the audience sees); the
  dock keeps following the preview. Outside Studio Mode both follow the current scene.
- **Stepping order:** a preset's group is its `patch` (user presets included, even with embedded
  code). L / R step patches in alphabetical order of patch id, over the patches that have at least one
  preset; ◀ ▶ step presets of the current patch in the preset list's order (shipped then yours),
  wrapping. From "(custom)" or an edited preset, ◀ ▶ start from the current patch's first preset and
  L / R from the current patch. `recur_state`'s `presets` entries gain `"patch"`.

## Left to the builder
- Exact smoothing constants within the stated feel, glyph pixel art, proc payload format,
  where the SDL glue lives (dock library is the natural home: it already owns the frontend hooks).
