# Recur Handheld Dock Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Redraw the Recur dock as a pixel-art grey handheld with a four-green screen, paged knobs, D-pad/A/B/START/SELECT, pixel menus — cheaper to paint than today's dock — and make the dock findable.

**Architecture:** A pixel kit (`src/dock/rc_pixel.*`: palette, two code-drawn bitmap fonts, cached sprites, integer scaling) underlies everything. `RcKnob`/`RcSwitch`/`RcSwatch` keep their interaction code and repaint as pixel sprites at the panel's scale. `RcPanel` keeps its public API but becomes the handheld: it paints the shell/bezel/screen chrome into a cached logical-resolution image, positions the controls on a logical grid per page, and handles D-pad/buttons/keys and an in-screen menu. The C source gains `morph` in its state JSON, a Properties button that opens the dock, and auto-show once.

**Tech Stack:** C (libobs), C++17 + Qt 6.11.1 Widgets (no moc, no Q_OBJECT), CMake, offscreen `dock_preview` harness.

**Spec:** `docs/superpowers/specs/2026-11-24-recur-handheld-dock-design.md` (round-3 addendum; round-2 spec `2026-11-23-recur-round2-design.md` still binds the rest).

## Global Constraints

- No Q_OBJECT / moc: lambdas, `std::function` callbacks and overridden virtuals only.
- Screen pixels use only `#0f380f #306230 #8bac0f #9bbc0f` (exception: a colour swatch's 8×8 real-colour patch). Shell `#c4c0b8`, shell shadow `#9d988f`, bezel `#4a4a5a`, D-pad `#2c2c34`, A/B `#9a2257` / shadow `#5e1535`, LED `#e0304a`, bezel text `#c4c0b8`.
- All drawing happens at logical resolution and is scaled by an integer `s` with no smoothing (`QPainter::SmoothPixmapTransform` off, `Qt::FastTransformation`). No anti-aliased text anywhere in the dock; no `QFont` text drawing in the handheld.
- Handheld logical width 160, height ≈ 260; screen 136×120 logical. `s = max(1, min(floor(w/160), floor(h/260)))` from the dock viewport size.
- No Nintendo / Game Boy logo or wordmark; the bezel label reads `RECUR`.
- Every round-2 dock behaviour survives: all existing `dock_preview` checks keep passing unchanged in intent (a check may only be edited where it referenced a removed widget, and must test the same behaviour through the new path).
- `RcPanel` public API (applyState, setEmpty, setSources, setInputs, setPresetValues, setLagging, all callbacks, `control(key)`, `presetOrder`, `stepPreset`, the read-only views, `rc_panel_wrap`, `rc_color_*`) keeps its names and semantics.
- An `applyState` whose JSON equals the previous call's does no layout and no repaint.
- Build: 0 warnings (`-Wall -Wextra`) in the dock targets; `ctest` all green; host tests unaffected except the new `morph` check.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Narrow / short docks** (dock 200 px wide, or 300 px tall): s = 1, nothing overlaps or clips, the handheld scrolls; nothing crashes at 0×0. → Task 3 test `scale_and_fit`.
2. **Long labels and non-ASCII names** ("Trail Hue Drift", "Kali — Deep Tunnel", "é"): fold/wrap/truncate never overlaps a neighbour cell. → Task 1 test `fold_and_wrap`, Task 2 test `label_fits_cell`.
3. **Patch with 0 or >16 own controls**: PATCH page shows `NO CONTROLS` or pages correctly, ▲ ▼ never gets stuck. → Task 3 test `patch_paging`.
4. **Menu and focus state across a state change** (patch changes / source removed while the preset menu or delete confirm is open): menu closes cleanly, no stale delete fires. → Task 4 test `menu_survives_state_change`.
5. **Keys while a knob is being dragged or the colour dialog is open**: keys don't double-fire or steal; ◀ ▶ during a drag still step presets without the drag writing afterwards. → Task 3 test `keys_and_drag`.

---

### Task 1: Pixel kit

**Files:**
- Create: `src/dock/rc_pixel.h`, `src/dock/rc_pixel.cpp`
- Create: `tools/pixel_test.cpp`
- Modify: `CMakeLists.txt` (add `rc_pixel.cpp` to the dock plugin sources and `dock_preview`; add `pixel_test` executable + ctest, same Qt link/env setup as `dock_preview`)

**Interfaces:**
- Produces (namespace `rcpx`):
  - `enum Shade { Darkest, Dark, Light, Lightest }; QRgb shade(Shade);` and `constexpr QRgb` constants for shell/shellShadow/bezel/dpad/ab/abShadow/led/bezelText.
  - `enum class Font { Small, Big };` Small = 3×5 glyph in 4×6 cell; Big = 5×7 in 6×8 cell.
  - `QString fold(const QString &s);` upper-cases; maps `—–`→`-`, `“”`→`"`, `‘’`→`'`, accented Latin letters to base letters, `·`/`•`→`•`; anything else without a glyph → `?`.
  - `bool hasGlyph(Font f, QChar c);` (after fold) covers A–Z 0–9 space and ``.,:;!?-+/()'"#%&*<>=_[]•▶◀▲▼``.
  - `int cellWidth(Font)`, `int lineHeight(Font)`, `int textWidth(Font, const QString &)` (folded, `chars*cell - 1`, 0 for empty).
  - `void drawText(QImage &img, int x, int y, Font, const QString &, QRgb color);` (folds; 1 px per glyph pixel; clips to image).
  - `QStringList wrap(Font, const QString &, int maxWidth, int maxLines);` word-wrap; a word longer than a line is hard-split; overflow on the last line is cut and ends in `.` (fits maxWidth).
  - `int knobStep(double t);` → 0..31 (clamped).
  - `const QImage &knobSprite(int step, bool dimmed);` 16×16 ARGB32, cached (built once per (step, dimmed)); disc + rim + pointer + 11-dot ring over 270° from 135°; dimmed uses only Dark/Light.
  - `const QImage &switchSprite(bool on, bool dimmed);` 16×16 cached.
  - `int scaleFor(QSize viewport);` = `max(1, min(w/160, h/260))`; `constexpr int kHandheldW = 160, kHandheldH = 260;`
  - `void blit(QPainter &p, const QImage &img, QPoint dstDevice, int s);` draws scaled by `s` with no smoothing.

- [ ] **Step 1: Write `tools/pixel_test.cpp`** (plain `QGuiApplication`, offscreen, `check(ok, name)` style like dock_preview, exit 1 on any failure) with tests:
  - `glyph_coverage`: every char of `"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 .,:;!?-+/()'\"#%&*<>=_[]•▶◀▲▼"` has a glyph in both fonts, and each glyph (except space) sets ≥1 pixel when drawn.
  - `glyphs_distinct`: in each font, no two glyphs of the set render identical bitmaps.
  - `fold_and_wrap`: `fold("Kali — Deep Tunnel") == "KALI - DEEP TUNNEL"`; `fold("é") == "E"`; `fold("☃") == "?"`; for `wrap(Small, "Trail Hue Drift", 31, 2)`: every returned line has `textWidth ≤ 31`, ≤ 2 lines, and the joined text minus a trailing `.` is a prefix of the folded input with spaces collapsed; `wrap(Small, "Supercalifragilistic", 31, 2)` hard-splits into 2 lines, the second ending in `.`.
  - `text_width`: `textWidth(Small,"AB") == 7`, `textWidth(Big,"AB") == 11`, `textWidth(Small,"") == 0`.
  - `knob_steps`: `knobStep(0)==0`, `knobStep(1)==31`, `knobStep(-3)==0`, `knobStep(0.5)` in 15..16; sprites for step 0 and 31 differ; `&knobSprite(7,false) == &knobSprite(7,false)` (cached); every pixel of every knob sprite is transparent or one of the four greens.
  - `scale_for`: `{320,600}`→2, `{480,900}`→3, `{700,2000}`→4, `{480,300}`→1, `{100,100}`→1, `{0,0}`→1.
  - `blit_crisp`: blit a 2×1 image (Darkest, Lightest) at s=3 into a 6×3 image: left 3×3 all Darkest, right 3×3 all Lightest.
- [ ] **Step 2:** Build; run `ctest -R pixel_test --output-on-failure` → FAIL (missing symbols/files).
- [ ] **Step 3:** Implement `rc_pixel.h/.cpp`. Glyphs are hand-made bitmaps in code (one row-mask table per font); keep them readable (Small: classic 3×5 forms; Big: classic 5×7 forms).
- [ ] **Step 4:** `ctest -R pixel_test --output-on-failure` → PASS; full build 0 warnings.
- [ ] **Step 5:** Also write `build/pixel_test_png/fonts.png` from the test (both fonts' full set, scaled ×4) for the visual reviewer. Commit `feat(dock): pixel kit — palette, bitmap fonts, cached sprites, integer scale`.

### Task 2: Pixel controls

**Files:**
- Modify: `src/dock/rc_knob.h`, `src/dock/rc_knob.cpp`
- Modify: `tools/dock_preview.cpp` (new checks only)

**Interfaces:**
- Consumes: Task 1 `rcpx::*`.
- Produces on `RcControl`: `void setScale(int s); int scale() const;` logical cell `kCellW = 32`, `kCellH = 30` (16×16 face at (8,0), label area from y=18: up to 2 Small lines, 6 px each); `sizeHint() == QSize(32*s, 30*s)`; `setAccent` stays (ignored for drawing; kept for API). Old `kWidth/kHeight/kFace` removed or redefined — update every user.
- While busy (`showingValue()`), the label area shows `valueText()` (folded, truncated to fit) instead of the label.
- `RcSwatch`: face = Darkest 12×12 frame with the real colour 8×8 inside; click/double-click/dialog behaviour unchanged.
- Paint path: build the cell into a logical `QImage` (cached per widget, rebuilt only when value step / label / dimmed / busy / pressed changes), then `rcpx::blit`. Hover: draw nothing extra (no hover repaint).

- [ ] **Step 1:** Add dock_preview checks: `knob_size_scaled` (setScale(3) → sizeHint 96×90); `label_fits_cell` (knob labelled "Trail Hue Drift (how fast trails change colour)" at scale 1: the rendered cell's label rows contain no pixel outside x∈[0,31]); `knob_pixels_on_palette` (grab a knob at s=2 → every pixel is one of the four greens or the panel's screen background — i.e. Lightest); `knob_repaints_on_step_only` (setValue changing within one step does not rebuild the cell image — expose `int cellBuilds() const` on RcControl).
- [ ] **Step 2:** Run dock_preview → new checks FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** dock_preview → all checks PASS (including every round-2 check: drag, Shift fine, wheel, momentum, double-click, busy, swatch, int snap…). 0 warnings.
- [ ] **Step 5:** Commit `feat(dock): knobs, switches and swatches drawn as pixel sprites`.

### Task 3: The handheld panel

**Files:**
- Modify: `src/dock/rc_panel.h`, `src/dock/rc_panel.cpp` (replace the internals; keep the public API)
- Modify: `tools/dock_preview.cpp` (new checks; PNGs per page)
- Modify: `src/dock/recur_dock.cpp` only if needed for `rc_panel_wrap` sizing/focus.

**Interfaces:**
- Consumes: Tasks 1–2.
- Produces on `RcPanel`:
  - `enum Tab { TabFeedback, TabMacros, TabPatch, TabSetup };` `int tab() const; void setTab(int);`
  - `int patchPage() const; int patchPages() const;` (8 controls per page; 0 controls → 1 page showing `NO CONTROLS`)
  - `enum Button { BtnUp, BtnDown, BtnLeft, BtnRight, BtnA, BtnB, BtnStart, BtnSelect };` `void press(Button);` (the one path that clicks and keys use) and `QRect buttonRect(Button) const;` (widget coords at the current scale, for click tests)
  - `int scale() const;` `int chromeBuilds() const;` (how many times the cached chrome image was rebuilt)
  - New callback use: `onSet("morph", double)` from SETUP's GLIDE knob (range 0–10 s, step 0.1; value from state JSON key `morph`, default 2 when absent).
- Layout (logical): shell 160×260 rounded per mockup (bottom-right corner larger radius) with 1 px shadow; bezel at (8,8) 144×150 with the LED + `RECUR` + source name + readout strip at its top (Small font, bezel text colour); screen 136×120 at (12,22). In the screen: name bar (Big font, inverted Darkest bar, `◀ NAME• ▶`, edited dot `•`), tabs row `FDBK MACRO PATCH SETUP` (Small, active inverted), then the page's controls on a 4-column grid of 32×30 cells with 2 px gaps, two rows. Below the bezel: D-pad (centre ~ (34,196)), B/A pair tilted per mockup (around (112,192)), SELECT/START pills (around (60,236) and (100,236)) labelled in Small `SELECT` `START`.
- Pages: FDBK = 7 core knobs in core order; MACRO = macros 1–8; PATCH = patch uniforms in state order, grouped order kept, 8 per page, `PG n/m` bottom-right; SETUP = `SOURCE` field, `INPUT` field (Task 4 makes them open menus; in this task they display the current names), GLIDE knob.
- Buttons: Left/Right → `stepPreset(-1/+1)`; Up/Down → previous/next tab, on PATCH stepping pages first (Down on last page → SETUP; Up on page 1 → MACRO); wrap around FDBK↔SETUP; A → onSave; B → onRevert (only when edited — else no-op); Start → onSaveAs; Select → onEditCode. Keys (panel `Qt::StrongFocus`, focus on click): arrows, X=A, Z=B, Return/Enter=Start, Backspace=Select. Pressed button draws its pressed sprite for 120 ms.
- Bezel readout: `0.7MS` (one decimal) ; `--` when no source. Lagging or > 8 ms: LED blinks 2 Hz (a QTimer that runs only while warning) and the readout shows `DROP` when lagging.
- Empty state (`setEmpty`): screen shows `NO RECUR SOURCE` / `ADD ONE IN` / `SOURCES` (Big font, centred); tabs hidden; SETUP reachable via Up/Down so the source picker works.
- Scaling: `rc_panel_wrap` keeps a scroll area; the panel computes `s = rcpx::scaleFor(viewport size)` on resize, re-lays controls (`setScale` + move), centres the handheld; `sizeHint` = 160·s × 260·s.
- Repaint economy: the chrome image is rebuilt only when tab/page/name/edited/readout/LED/pressed/empty/scale changes; identical `applyState` JSON returns early before any widget work.

- [ ] **Step 1: Write dock_preview checks:** `tabs_by_buttons` (press Down ×4 cycles FDBK→MACRO→PATCH→SETUP→FDBK; Up reverses); `tabs_by_keys` (Key_Down/Key_Up via `QKeyEvent` to the panel do the same); `controls_on_tab` (on FDBK, `control("zoom")->isVisible()` and `control("u.tunnel")` hidden; on PATCH the reverse); `patch_paging` (a fixture with 10 own controls: PATCH has 2 pages, Down on page 1 → page 2, Down → SETUP, Up → page 2; a fixture with 0 uniforms shows 1 page); `ab_start_select` (press A/Start/Select fire onSave/onSaveAs/onEditCode once each; B fires onRevert only when edited); `click_buttons` (a synthesized click at `buttonRect(BtnRight).center()` steps the preset); `dpad_steps_preset` (Left/Right equal old prev/next checks); `glide_knob` (SETUP has `control("morph")`, value from state `morph`, turning it calls onSet("morph", double)); `scale_and_fit` (wrap at 320×600 → scale 2, 480×900 → 3, 200×300 → 1 and nothing crashes at 0×0; at each, every visible control's geometry lies inside the screen rect); `no_repaint_on_same_state` (applyState same JSON twice → chromeBuilds unchanged and returns false); `empty_state` (setEmpty → `tab()` usable, no controls visible, png); `keys_and_drag` (start a drag on zoom, send Key_Right mid-drag → preset steps; release → no extra onSet for zoom after the release beyond the drag's own). Write PNGs `<fixture>_<tab>_<width>.png` for widths 320 and 480 and all four tabs, plus `empty_320.png`.
- [ ] **Step 2:** Run → new checks FAIL.
- [ ] **Step 3:** Implement. Remove the old QComboBox/QPushButton/QToolButton chrome; keep hidden-field state the old tests read (presetId, presetName, edited…). Remove `darkTheme` dependency if no longer needed (harmless to keep).
- [ ] **Step 4:** dock_preview → all PASS; 0 warnings. Look at the PNGs yourself; fix anything clipped or overlapping.
- [ ] **Step 5:** Commit `feat(dock): the handheld — shell, screen pages, D-pad and buttons`.

### Task 4: In-screen menus (presets, source, input, delete)

**Files:**
- Modify: `src/dock/rc_panel.h`, `src/dock/rc_panel.cpp`, `src/dock/recur_dock.cpp` (drop the QMessageBox delete confirm — the panel confirms now), `tools/dock_preview.cpp`

**Interfaces:**
- Produces on `RcPanel`: `enum Menu { MenuNone, MenuPresets, MenuSources, MenuInputs, MenuConfirmDelete };` `int menu() const; QStringList menuItems() const; int menuCursor() const;` (`menuItems` = the visible row texts incl. section headers `YOURS`/`SHIPPED`; headers are skipped by the cursor).
- Opening: clicking the name bar → MenuPresets with the cursor on the current preset. On SETUP, clicking the `SOURCE` or `INPUT` field calls `onSourcesPopup`/`onInputsPopup` first, then opens MenuSources/MenuInputs. Ruling: on SETUP, A opens the SOURCE menu instead of Save (a Small hint `A:SOURCE` on the page); Save works on the other tabs.
- In a menu: Up/Down (and wheel) move the cursor, list scrolls to keep it visible (`▲`/`▼` markers when more), A/click on a row picks (presets → onPreset(id) via the existing hold logic; sources → onSource(uuid); inputs → onInput(name), "NONE" first), B/Escape closes, Left/Right page by a screenful. Footer line (Small): `A:PICK B:BACK`, plus `SEL:DEL` when the cursor is on a user preset.
- Delete (onDelete acts on the current preset): in MenuPresets, Select or the Delete key on the **current** user preset → MenuConfirmDelete showing `DELETE?` / the name / `A=YES B=NO`; A → onDelete() once, B → back to the list. Select/Delete on a user preset that is not current picks it (onPreset) and stays in the menu; on a shipped preset it does nothing.
- Any `applyState` that changes the patch, or `setEmpty`, closes an open menu/confirm (no stale delete).

- [ ] **Step 1: Checks:** `preset_menu_open_pick` (click name bar → menu()==MenuPresets, cursor on current; Down then A → onPreset with the next id, menu closed); `menu_sections` (user fixture: items start with `YOURS`, contain `SHIPPED`; cursor never lands on a header); `menu_scrolls` (with > rows than fit, moving to the end keeps the cursor row visible — expose via `menuFirstRow()` or check the rendered PNG row count); `menu_close` (B and Escape close; nothing fires); `delete_confirm` (user fixture, current user preset: open menu, Select → MenuConfirmDelete; B → back, no onDelete; Select, A → onDelete once); `no_delete_factory` (Select on a shipped preset never confirms and never fires onDelete); `source_menu` (SETUP, click SOURCE field → onSourcesPopup fired, items list the sources, A → onSource(uuid)); `input_menu` (same with inputs, `NONE` first → onInput("")... use whatever the old combo sent for None — read the old code and match it); `menu_survives_state_change` (open confirm, then applyState a different patch → menu()==MenuNone, A does nothing to onDelete). PNGs: `menu_presets_320.png`, `menu_confirm_320.png`, `menu_sources_320.png`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement; in `recur_dock.cpp` `deletePreset()` drop the QMessageBox (keep the user-preset guard). **Step 4:** All PASS, 0 warnings, PNGs inspected. **Step 5:** Commit `feat(dock): pixel menus for presets, source and input, in-screen delete confirm`.

### Task 5: Findability and the source side

**Files:**
- Modify: `src/obs/recur_source.c` (state JSON `morph`; Properties: remove `morph` slider, add button), `src/dock/rc_dock_api.h`, `src/dock/recur_dock.cpp`, `data/locale/en-US.ini`, `tools/recur_host_test.c`, `README.md`

**Interfaces:**
- `rc_dock_api.h`: `void recur_dock_show(void);` — shows and raises the Recur dock (the QDockWidget is the panel widget's `parentWidget()` chain up to the first `QDockWidget`; `show()`, `raise()`, and if floating `activateWindow()`); safe no-op without a frontend/dock. Callable from the UI thread only.
- The source module calls it through a weak link: `recur_source.c` must still build/run in the host test without the dock → declare a function pointer `void (*rc_dock_show_hook)(void)` in the source module that `recur_dock_register()` sets; the Properties button callback calls it if non-NULL (returns false: no properties refresh).
- Properties: first item becomes `obs_properties_add_button(props, "open_dock", T_("OpenDock"), cb)` ("Open the Recur panel"); `dock_info` text stays (reworded: "Knobs, presets and pages live in the Recur panel (Docks menu → Recur)."); `morph` slider removed (setting and default remain).
- State JSON: `"morph": <seconds>` (from settings) after `snapshots`.
- Auto-show once: on FINISHED_LOADING (after adding the dock) if any Recur source exists, and on `source_create` of a Recur source (queued to the UI thread), if the module config flag `dock_shown_once` is false → `recur_dock_show()` and set the flag. Storage: `obs_module_config_path("dock.json")` via `obs_data_create_from_json_file_safe` / `obs_data_save_json_safe`; create the directory with `os_mkdirs` first.

- [ ] **Step 1:** Host test: extend an existing state-JSON case (the one that reads `recur_state`) to assert `morph` is present and equals the setting (set morph 3.5 → 3.5); add `properties_open_dock` (properties contain `open_dock` button, no `morph` property). Run → FAIL.
- [ ] **Step 2:** Implement; host test non-timing cases PASS; build 0 warnings; ctest green.
- [ ] **Step 3:** Install into OBS (`tools/install.sh`), quit OBS if running (`osascript -e 'quit app "OBS"'`, wait for exit), relaunch (`open -a OBS`), wait 15 s, check the newest log has `[recur] dock ready` and no new `[recur]` warnings; take `screencapture -x` and confirm the handheld is visible on screen (the dock auto-shows the first time). Leave OBS running.
- [ ] **Step 4:** README: replace the dock section with the handheld (pages, buttons, keys, menus, Docks menu / Properties button). Commit `feat: open the Recur panel from Properties, show it once automatically, glide lives in SETUP`.

### Task 6: Look review pass

**Files:** whatever the review finds in `src/dock/*`; `docs/dock.png` (new: a 480-px composite of the four pages + preset menu, made by dock_preview or ImageMagick-free Qt code in dock_preview writing `docs/dock.png` only when `RECUR_WRITE_DOC_PNG=1`).

- [ ] **Step 1:** A fresh reviewer (not the implementer) inspects every PNG from dock_preview and pixel_test against: reads as a handheld at a glance; crisp integer pixels; four greens only on the screen; text legible at 320 px; no clipping/overlap; dimmed knobs readable as dimmed; edited dot visible; consistent spacing. Findings fixed by the implementer, re-rendered, re-inspected (max 2 rounds).
- [ ] **Step 2:** Generate `docs/dock.png`, reference it in README. Commit `docs: dock screenshot`.
