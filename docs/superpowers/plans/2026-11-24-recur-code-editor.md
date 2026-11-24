# Recur Code Editor Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** SELECT opens a real GLSL code editor window styled like the handheld's screen, with live recompile, inline errors and source following; plus round 3's three leftovers.

**Architecture:** A plain-Qt `RcCodeEditor` (no OBS calls) in `src/dock/rc_code.*`, tested offscreen by a new `tools/code_preview.cpp` ctest. `RecurDock` (`src/dock/recur_dock.cpp`) owns one editor, feeds it from the source settings on its existing poll while the editor is visible, and routes edits to its existing `queueWrite`.

**Tech Stack:** C++17, Qt 6.11.1 widgets from OBS.app (no moc / no Q_OBJECT: std::function callbacks and lambdas only, as the rest of src/dock), CMake, ctest.

**Spec:** `docs/superpowers/specs/2026-11-24-recur-code-editor-design.md`

## Global Constraints

- No `Q_OBJECT`, no moc, no signals/slots declared by us; use `QObject::connect` with lambdas and `std::function` callbacks.
- Colours: `#0f380f #306230 #8bac0f #9bbc0f` (darkest→lightest), LED red `#e0304a`, shell `#c4c0b8`, shell shadow `#9d988f`, bezel `#4a4a5a`, D-pad dark `#2c2c34`.
- Editor font: `QFontDatabase::systemFont(QFontDatabase::FixedFont)`, pixel size 13.
- Typing debounce 250 ms (single-shot timer); "recent typing" window 1000 ms.
- No new timers other than the debounce; nothing runs while the editor is hidden.
- No Nintendo / Game Boy names in code, comments, strings or docs.
- Build: `cmake --build build` from the worktree; tests: `ctest --test-dir build --output-on-failure`. Every existing test stays green, zero new warnings.

## Review Focus

1. The user types while a poll brings the code they just sent back (or an older version): text, cursor and undo must not jump.
2. A preset change while the editor is open: new text appears, undo history reset, error marker cleared/updated.
3. Opening the editor must never write `code` (no empty or unchanged write on open / setCode).
4. An error line number past the end of the document, or `internal line N`, or a multi-line error: no crash, no stray marker.
5. Source unbound / removed while the editor is open: the editor shows nothing editable (read-only, status says no source) and writes nothing.

---

### Task 1: RcCodeEditor widget + code_preview test

**Files:**
- Create: `src/dock/rc_code.h`, `src/dock/rc_code.cpp`, `tools/code_preview.cpp`
- Modify: `CMakeLists.txt` (add `src/dock/rc_code.cpp` to the `recur` plugin sources and a `code_preview` executable + ctest beside `dock_preview`, same env, output dir `${CMAKE_BINARY_DIR}/code_preview_png`)

**Interfaces (Produces):**
```cpp
class RcCodeEditor : public QWidget {
public:
	explicit RcCodeEditor(QWidget *parent = nullptr); // a Qt::Window when parent is null or given
	void setCode(const QString &code);   // from the source; never fires onCodeEdited
	void setError(const QString &err);   // "" = OK
	void setTitle(const QString &presetName);
	void setBound(bool bound);           // false: read-only, status "NO RECUR SOURCE", no writes
	QString code() const;
	int errorLine() const;               // 1-based user line from the error, 0 = none
	QPlainTextEdit *textEdit() const;    // for tests
	std::function<void(const QString &)> onCodeEdited; // debounced 250 ms
	std::function<void()> onRevert, onSave, onSaveAs;
	static int parseErrorLine(const QString &err); // "line 12, col 5: x"/"line 3: x" -> 12/3; "internal line 9: x" -> 0; else 0
};
```

- [ ] **Step 1: Write the failing test `tools/code_preview.cpp`** (offscreen, PASS/FAIL lines like `tools/dock_preview.cpp`, exit non-zero on any FAIL). Checks:
  - `parseErrorLine("line 12, col 5: syntax error") == 12`, `("line 3: bad @range") == 3`, `("internal line 9: x") == 0`, `("") == 0`, `("oops") == 0`, multi-line error uses the first `line N`.
  - `setCode(text)` does not call `onCodeEdited`; `code() == text`.
  - Typing (QTest-free: send QKeyEvents to `textEdit()`, then pump the event loop ≥ 300 ms) calls `onCodeEdited` exactly once with the new text.
  - Echo protection: after typing, `setCode(<the edited text>)` within 1 s leaves text, cursor position and `document()->isUndoAvailable()` unchanged; `setCode(<older text>)` within 1 s is ignored; `setCode(<different text>)` after 1 s of no typing replaces the text and clears undo (`!isUndoAvailable()`).
  - `setError("line 2, col 1: x")` → `errorLine() == 2`; `setError("line 999: x")` on a 5-line doc → no crash, `errorLine() == 999` but no gutter marker drawn past the end; `setError("")` → `errorLine() == 0`.
  - Highlighter: in `"uniform float a = 1.0; // @range 0 1\nvec4 generate(vec2 uv) { return hsv2rgb(vec3(a)); }"`, the format at `uniform`, `vec4`, `generate`, `hsv2rgb`, `1.0`, the comment and `@range` differ from plain text as the spec's goal 3 says (compare `QTextLayout::formats()` of each block).
  - Enter after a line indented with a tab produces a new line starting with a tab; Tab inserts `\t`; Ctrl+/ (`Qt::ControlModifier`, `Qt::Key_Slash`) on a 2-line selection prefixes both with `// `, again removes it.
  - `setBound(false)` → `textEdit()->isReadOnly()`, typing fires nothing.
  - Clicking Revert/Save/Save as buttons calls the callbacks (find buttons by `objectName` `revert`/`save`/`saveAs`).
  - Writes `code_ok.png` and `code_error.png` (a patch from `data/patches/cells.glsl`, path passed as argv[1] or found relative to the fixtures path) at 900×600 via `grab()`.
- [ ] **Step 2: Build; run `ctest --test-dir build -R code_preview --output-on-failure`; expect FAIL (no rc_code yet).**
- [ ] **Step 3: Implement `rc_code.h/.cpp`.** QPlainTextEdit subclass with gutter (the standard line-number-area pattern, no moc: connect `blockCountChanged`/`updateRequest` with lambdas), current-line band, error band `#5e1535`-ish dark red on the error line and a red `#e0304a` gutter marker; QSyntaxHighlighter subclass (keywords, GLSL + HLSL types `float2..4 float3x3 vec2..4 mat2..4 int bool void sampler2D texture2d`, numbers, `//` and `/* */` comments, annotations `@\w+` inside comments, built-ins from `data/patch/prelude.effect`: `iTime iResolution iHuePhase prev gen rc_input luma rot hsv2rgb rgb2hsv hue_rotate rc_hash noise palette` plus any other `uniform`/function names declared there, pass entry points `generate feedback output`); status strip (QLabel-like, clickable → jump to error line); bottom row with Revert / Save / Save as buttons styled shell/bezel; window title `Recur code — <name>`; stylesheet only on this window. Debounce with one `QTimer` member.
- [ ] **Step 4: Run code_preview + full ctest; all PASS, zero warnings. Look at the two PNGs yourself.**
- [ ] **Step 5: Commit** `feat(dock): RcCodeEditor — handheld-green GLSL editor with gutter, errors and echo-safe sync`.

### Task 2: Wire the editor into the dock; stop polling when tabbed away

**Files:** Modify `src/dock/recur_dock.cpp`, `README.md` (code editor section, replaces any "SELECT opens Properties" wording).

**Interfaces (Consumes):** Task 1's `RcCodeEditor`. Existing in `RecurDock`: `queueWrite(key, QVariant)`, `poll()`, `source()`, `save()`, `saveAs()`, `revert()`, `m_panel->presetName()`, `bind/unbind`.

- [ ] **Step 1:** `onEditCode` creates (once, parent = the OBS main window via `obs_frontend_get_main_window()`, `Qt::Window`) / shows / raises / activates the editor, then immediately feeds it (code, `last_error`, preset name, bound) — never writes. `onCodeEdited` → `queueWrite("code", text)`; Revert/Save/SaveAs → `revert()/save()/saveAs()`.
- [ ] **Step 2:** In `poll()`, when the editor exists and is visible: read the source settings `code` and `last_error` (UI thread, `obs_source_get_settings`), call `setCode`/`setError`/`setTitle` only when the string differs from what was last fed (keep `m_fedCode`, `m_fedError`, `m_fedTitle`). The dock's poll must also run while the editor is visible even if the dock itself is hidden: the poll runs when `dockOnScreen || editorVisible`.
- [ ] **Step 3:** On `unbind`, `setBound(false)`; on `bind`, `setBound(true)` and clear the fed cache so the next poll feeds the new source. On `shutdown`, close and delete the editor.
- [ ] **Step 4:** Tabbed-away polling: find the enclosing `QDockWidget` after `obs_frontend_add_dock_by_id` (walk parents as `showDock` does) and connect `QDockWidget::visibilityChanged(bool)` to start/stop the poll with the same rules as `showEvent`/`hideEvent` (factor them into `setOnScreen(bool)`), keeping the editor rule from Step 2.
- [ ] **Step 5:** Build, install with `tools/install.sh`, run full ctest + the host test as the project does (see README "Testing"). Smoke in OBS if the screen is unlocked: open OBS (`open -a OBS`), check the log for `[recur] dock ready`, quit. Commit `feat(dock): SELECT opens the code editor; polls stop when the dock is tabbed away`.

### Task 3: Round 3 leftovers in the panel

**Files:** Modify `src/dock/rc_knob.cpp` (swatch), `src/dock/rc_panel.cpp` (menu click), `tools/dock_preview.cpp` (checks).

- [ ] **Step 1: Failing checks in dock_preview:** (a) the swatch's colour patch is centred: in the swatch face image at scale 1, left margin == right margin and top == bottom margin of the real-colour pixels within the cell's knob area; (b) a click in the preset menu's arrow column on the top/bottom row scrolls the list (first visible item changes, cursor row stays on a real item, no `onPreset` call) instead of picking.
- [ ] **Step 2:** Run, expect FAIL. **Step 3:** Fix. **Step 4:** Full ctest green; regenerate `docs/dock.png` with `RECUR_WRITE_DOC_PNG=1` only if it changed visibly. **Step 5:** Commit `fix(dock): centred colour swatch; menu arrow column scrolls`.
