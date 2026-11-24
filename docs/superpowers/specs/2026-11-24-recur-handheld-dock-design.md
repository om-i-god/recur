# Recur round 3 — the handheld dock

Addendum to `2026-11-23-recur-round2-design.md` (still binding for everything not restated here).

## Intent and the why

The user opened round 2 and said the UI "is still just sliders" and "looks really generic". Two
causes: (1) OBS hides a newly added dock, so they only found the Properties window (still sliders);
(2) the dock itself is a stock dark Qt theme with thin coloured arcs — it could be any plugin.
They want it to **feel like a Game Boy, but easier on CPU**. From three mockups they picked **B,
the handheld itself**, and approved the four-page layout as shown (mockups:
`.superpowers/brainstorm/*/content/handheld-pages.html`). Then: "get it done" (overnight, autonomous).

They also reported dropped frames. Investigation (OBS profiler + `sample`): `tick_sources` median
8.8 ms/frame, ~100 % of it the **Filament Weave** filter's CPU string sim, enabled on the user's
Recur source; Recur's own tick < 1 % of the thread, render ~1 ms. Not a Recur bug; out of scope
here (reported to the user; their scene is left untouched).

## Goals

1. **The dock is a grey handheld with a four-shade green screen.** Everything (shell, bezel,
   screen, knobs, text, buttons, menus) is pixel art drawn at a low logical resolution and blown up
   by a whole-number factor to fit the dock width — never smoothed, never fractional.
2. **Screen pages via tabs** `FDBK` (7 core knobs) · `MACRO` (8 macro knobs) · `PATCH` (the patch's
   own controls; more than 8 → pages `PG 1/2`…) · `SETUP` (source picker, input picker, glide time).
   The preset name bar sits on top of the screen on every page, with the edited dot.
3. **Hardware controls:** D-pad ◀ ▶ = previous/next preset (glides, as now); ▲ ▼ = previous/next
   tab (on PATCH, ▲ ▼ step patch pages before leaving the tab — Ruling R3); A = Save; B = Revert;
   START = Save as; SELECT = Code. Keyboard with the dock focused: arrows, Z = B, X = A,
   Enter = START, Shift = SELECT (Ruling R4: Backspace = SELECT, since Shift is the fine-drag
   modifier).
4. **Knobs keep every round-2 behaviour:** drag up/down (Shift fine), wheel nudge with trackpad-
   momentum rejection, double-click → preset value, busy-guard against polls, `@int` snaps, toggles
   are pixel switches, `@color` swatches open the colour picker, unused core/macro knobs dimmed.
   While turning, the knob's label shows its value.
5. **Preset menu:** clicking the name bar opens a full-screen pixel list (▶ cursor) — `YOURS`
   then `SHIPPED`; arrows/wheel scroll, click/A picks, B closes. Delete a user preset: with the menu
   cursor on it, the Delete key or SELECT (the menu footer says `SEL:DEL`), confirmed in-screen (`DELETE? A=YES B=NO`).
6. **Bezel strip:** red power LED, source name, and the readout (`0.7MS`). Over 8 ms or OBS
   dropping frames → LED blinks and the readout says `DROP` / shows the ms (Ruling R5: blink at
   2 Hz, only while the condition holds).
7. **Empty state:** screen shows `NO RECUR SOURCE` / `ADD ONE IN SOURCES`; SETUP's source picker
   still works.
8. **Easier on CPU:** sprites (knob faces per quantised position, glyphs, shell) are built once and
   cached; the dock repaints only regions whose state changed; an unchanged state poll causes no
   repaint; no timers run while nothing changes except the existing state poll (250 ms) and the
   LED blink while warning.
9. **Findability:** the dock is shown automatically the first time OBS loads with a Recur source,
   or the first time one is created (once, remembered in the module config); Properties gets an
   "Open the Recur panel" button at the top; the `morph` slider leaves Properties (now SETUP's
   GLIDE knob; still a source setting, still saved with the scene; the state JSON gains `morph`).

## Non-goals

- Live video thumbnail on the screen (GPU→CPU readback every frame; user asked for lighter).
- Speeding up Filament Weave (separate repo).
- Code editor upgrade, MIDI, modulation (later rounds). Windows build of the dock.
- D-pad-driven knob selection/nudging (the mouse turns knobs).

## Anti-goals

- Blurry or fractionally scaled pixels; anti-aliased text; any colour on the screen outside the
  four greens (the shell/bezel/buttons use their own small fixed palette).
- Any round-2 behaviour lost (writes, busy guard, presets, Save/Save as/Revert/Delete, colour
  picker, hold-on-pick, glide polling, lag warning, source removal safety).
- Recognisable trademarked artwork: no Nintendo/Game Boy logo or wordmark anywhere; the label on
  the bezel reads `RECUR`.
- Text that does not fit: every label must fit its cell (wrap to 2 lines, then truncate with no
  overlap) at every scale.

## Approach (one sensible way)

Keep `RcPanel`'s public API (applyState, setSources, setInputs, setPresetValues, setLagging,
callbacks, `control(key)`, `stepPreset`) so `recur_dock.cpp` and `tools/dock_preview.cpp` keep
working; replace its insides. Keep `RcKnob`/`RcSwitch`/`RcSwatch` as widgets (their interaction
logic is tested) but repaint them in pixel style at the panel's scale and place them on the
handheld's logical grid. A new pixel kit (`src/dock/rc_pixel.*`) owns the palette, two hand-made
bitmap fonts, sprite drawing and caching, and the integer scale. Rejected: Qt stylesheets on the
old widgets (cannot make a handheld or pixel text); QML (heavy, needs moc/QML runtime the plugin
does not ship).

## Settled details (Claude's calls — rulings)

- **R1 Logical size:** handheld 160 px wide; screen 136×120 logical inside the bezel; total height
  ≈ 260 logical. Scale `s = max(1, min(floor(dockWidth / 160), floor(dockHeight / 260)))` so the whole handheld fits
  without scrolling where possible (scrolls only at s = 1), handheld centred, letterbox in the
  dock background (dark shell shadow colour). On Retina, Qt's device-pixel-ratio doubles it again.
- **R2 Fonts:** two bitmap fonts drawn in code: `small` 3×5 glyphs on a 4×6 cell (knob labels,
  tabs) and `big` 5×7 on a 6×8 cell (name bar, menus, empty state). Glyphs for A–Z, 0–9, space and
  `.,:;!?-+/()'"#%&*<>=_[]•▶◀▲▼`; lower case renders as upper case; anything else (é, —) maps to a
  near ASCII (`—`→`-`) or `?`. Knob labels wrap to 2 lines of 8 small chars, then truncate.
- **R3** ▲ ▼ on PATCH first step patch pages, then leave the tab.
- **R4** Keyboard SELECT = Backspace.
- **R5** LED blink 2 Hz while over budget or dropping.
- **R6 Screen palette** `#0f380f #306230 #8bac0f #9bbc0f` (darkest→lightest). Shell `#c4c0b8`
  with shadow `#9d988f`; bezel `#4a4a5a`; D-pad `#2c2c34`; A/B `#9a2257` with shadow `#5e1535`;
  LED `#e0304a`; bezel text `#c4c0b8`. Colour swatches are the one exception on screen: an 8×8
  patch of the real colour inside a darkest-green frame.
- **R7 Knob sprite:** 16×16: filled disc, darker rim, pointer, 11-dot value ring over 270°, value
  quantised to 32 positions for the cache; dimmed = mid-greens only.
- **R8 Auto-show:** config key `dock_shown_once` in `obs_module_config_path("recur.json")` — or the
  existing module config mechanism if one exists.
- **R9** Save as still uses the system name dialog; the colour picker stays the system dialog.

## Testing

- `dock_preview` keeps every existing check (they test behaviour via `control(key)` and callbacks)
  and adds: tab switching (▲ ▼ and keys), PATCH paging, preset menu open/pick/close, delete
  confirm flow, A/B/START/SELECT callbacks, integer scaling at 320/480/700 px (scale 2/3/4),
  glyph coverage for every fixture label, no repaint on an identical state, empty state. It writes
  PNGs of every page at 320 and 480 px for a fresh visual reviewer.
- Host tests unchanged except `morph` in the state JSON. Real-OBS smoke: `[recur] dock ready`,
  dock visible after first load.
