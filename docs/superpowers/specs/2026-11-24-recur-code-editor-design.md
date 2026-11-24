# Recur round 4 — the code editor

Addendum to `2026-11-21-recur-design.md` (goal 5, "Openable") and `2026-11-24-recur-handheld-dock-design.md`
(still binding for everything not restated here).

## Intent and the why

The user approved the handheld dock ("looks good. keep working on it!"). The original brief asked for
"way more than a box to paste code in", and the design promised "a real code editor where edits
recompile live, errors never blank the output". Today SELECT opens OBS's Properties window: a plain
multi-line text box plus an error line. This round replaces that with a real editor that matches the
handheld, and clears round 3's small leftovers.

What already exists (engine, unchanged): writing the `code` setting recompiles it once it rests 0.3 s;
a failed compile keeps the last good shader rendering; the error is written to the `last_error`
setting, mapped to the user's lines (`line 12, col 5: …`, annotation errors `line 3: …`, assembly
errors `internal line N: …`).

## Goals

1. **SELECT (and Backspace) opens the code editor**, a separate non-modal window (one per dock, raised
   if already open), titled `Recur code — <preset name>`. It edits the bound source's `code`.
   Properties keeps its own code box (unchanged) so the source still works without the dock.
2. **Looks like the handheld's screen, reads like an editor.** Background darkest green `#0f380f`,
   text lightest `#9bbc0f`, line-number gutter `#306230` background with `#8bac0f` numbers, current
   line a slightly lighter band. A real monospace font (the system fixed font, 13 px) — pixel fonts
   are for the handheld only. The window frame around it uses the shell/bezel colours.
3. **GLSL highlighting** in the four greens plus weight/italics: keywords and types bold lightest;
   numbers `#8bac0f`; comments italic `#8bac0f` at reduced brightness; Recur annotations
   (`@range @macro @label @group @step @int @color @toggle`, whatever the parser accepts) bold;
   built-ins (`iTime iResolution` and the shim's helpers such as `hsv2rgb`, read from the shim/helper
   source list, not guessed) underlined-free bold `#8bac0f`; the pass entry points
   `generate feedback output` bold.
4. **Live recompile.** Typing writes `code` through the dock's existing write path after 250 ms of no
   typing (the engine then rests its own 0.3 s). No compile button.
5. **Errors inline.** A status strip under the text: `OK` (lightest on dark) when `last_error` is
   empty, else the error's first line in LED red `#e0304a` text with `(last good shader still
   running)`. The error's line (parsed from `line N`) gets a red marker in the gutter and a dark-red
   line band; clicking the strip jumps to it. `internal line` errors show without a marker.
6. **Follows the source.** When the code changes from outside (preset change, Revert, another
   editor), the editor takes the new text — unless the user typed in the last 1 s and the incoming
   text is what the editor itself last sent. A preset change resets undo history. Cursor and scroll
   position are kept when the text is the same length region (best effort: keep the line number).
7. **Buttons/keys:** `Revert` (same as B: back to the stored preset, code included), `Save` (A),
   `Save as` (START) wired to the dock's existing actions; Cmd/Ctrl+S = Save; Tab inserts a tab;
   Enter keeps the line's indentation; Cmd/Ctrl+/ toggles `//` on the selected lines.
8. **Cheap.** The editor reads `code`/`last_error` from the settings only while it is visible, on the
   dock's existing poll (no new timers besides the 250 ms typing debounce); an unchanged read does
   nothing (no re-highlight, no setPlainText).
9. **Leftovers from round 3:** (a) a dock tabbed behind another dock stops polling (follow
   `QDockWidget::visibilityChanged`, in addition to show/hide); (b) the colour swatch is centred on
   whole pixels; (c) a click in the preset menu's arrow column scrolls rather than picking the edge row.

## Non-goals

- Code completion, multiple files, search/replace beyond what QPlainTextEdit gives, a minimap.
- Changing the engine's compile, shim or error mapping.
- Editing shipped patch files on disk (Save writes a user preset with embedded code, as now).
- MIDI/modulation (next round).

## Anti-goals

- Typing lag or dropped frames while editing (no per-keystroke compile, no full re-highlight per poll).
- The editor clobbering what the user is typing with a stale poll.
- Blank output while editing (engine guarantees it; the editor must not, e.g., write empty code on open).
- Nintendo/Game Boy names anywhere.

## Approach

A new `src/dock/rc_code.h/.cpp`: `RcCodeEditor` (QWidget window: QPlainTextEdit subclass with a gutter
widget, a QSyntaxHighlighter subclass, a status strip, three buttons). Plain-Qt, no OBS calls, so
`tools/dock_preview` can drive it offscreen. API:
`setCode(QString)`, `setError(QString)`, `setTitle(QString)`, `code()`, callbacks `onCodeEdited(QString)`
(debounced), `onRevert`, `onSave`, `onSaveAs`. `RecurDock` owns it, opens it from `onEditCode`, feeds it
in `poll()` (settings `code`, `last_error`, preset name) while it is visible, and routes
`onCodeEdited` to `queueWrite("code", …)`. Rejected: putting the editor inside the dock (the 160 px
handheld can't hold code); QScintilla (new dependency, not in obs-deps).

## Rulings (Claude's calls)

- **E1** Separate window, not a dock tab — code needs width; the handheld stays the instrument.
- **E2** System fixed font 13 px rather than a pixel font — legibility for real code.
- **E3** 250 ms debounce in the dock, on top of the engine's 0.3 s rest.
- **E4** "User typed in the last 1 s" protects against clobbering; after that the source wins.
- **E5** Revert/Save/Save as reuse the dock's actions; no editor-only "revert code" (Cmd+Z covers it).
