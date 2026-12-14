/* Recur dock — the knob panel, drawn as a pixel-art handheld (rc_handheld.h) with the knobs on its screen,
 * built from a recur_state JSON string. Plain Qt (no OBS): the dock
 * (recur_dock.cpp) binds it to a source; tools/dock_preview.cpp renders it offscreen from canned JSON.
 * Every user action leaves through a callback; nothing here writes to a source. */
#pragma once

#include "dock/rc_knob.h"
#include "dock/rc_pad_view.h"

#include <QtCore/QElapsedTimer>
#include <QtCore/QHash>
#include <QtCore/QJsonObject>
#include <QtCore/QStringList>
#include <QtCore/QTimer>
#include <QtCore/QVariant>
#include <QtCore/QVector>
#include <QtGui/QImage>
#include <QtGui/QRegion>
#include <QtWidgets/QWidget>

#include <array>
#include <functional>

class QJsonArray;

class RcPanel : public QWidget {
public:
	enum Tab { TabFeedback, TabMacros, TabPatch, TabMod, TabPad, TabSetup, TabCount };
	enum Button { BtnUp, BtnDown, BtnLeft, BtnRight, BtnA, BtnB, BtnStart, BtnSelect };
	enum Menu { MenuNone, MenuPresets, MenuSources, MenuInputs, MenuConfirmDelete, MenuRoute, MenuAudio };
	/* the route sources, in RC_MOD_SOURCES order: LFO 1-4, then the audio sources */
	enum { kSources = 8 };

	explicit RcPanel(QWidget *parent = nullptr);

	/* Updates the panel from recur_state JSON: labels, ranges, dimming, presets, edited dot, readout and
	 * the controls' values (a control under the user's hand keeps its own). The patch section is rebuilt
	 * only when the patch's controls change. Returns true if any shown value moved (a glide is on). */
	bool applyState(const QByteArray &json);
	/* no source bound: the screen says so (`message` is its tooltip); SETUP still shows the source */
	void setEmpty(const QString &message);
	bool isEmpty() const { return m_empty; }

	/* the Recur sources (uuid, name) and the bound one */
	void setSources(const QVector<QPair<QString, QString>> &sources, const QString &currentUuid);
	/* input source names (besides "None") and the current one */
	void setInputs(const QStringList &names, const QString &current);
	/* OBS sources with audio (besides "(none)") and the audio_source setting ("" = none) */
	void setAudioSources(const QStringList &names, const QString &current);
	/* the selected preset's stored values (key -> 1 or 3 floats): double-click goes back to these;
	 * keys absent fall back to the control's default */
	void setPresetValues(const QHash<QString, QVector<double>> &values);
	/* OBS missed render frames lately: the readout shows a "dropping frames" warning */
	void setLagging(bool lagging);
	/* the game controller: `connected` shows its glyph in the bezel strip, lit while `active` (sticks or
	 * SMEAR/FLASH off rest) or while the state's "pad" reports a bend; on MACRO the right stick's pair is
	 * marked while one is connected. The state's bends show as second ticks and `frozen` as FRZ either way. */
	void setPad(bool connected, bool active);
	/* the controller plays Text Animation (Select + Start): TEXT in the strip, the PAD footer says what works */
	void setPadText(bool text);
	bool padText() const { return m_padText; }
	bool padConnected() const { return m_padConnected; }
	bool padLit() const { return m_padConnected && (m_padActive || !m_padBend.isEmpty()); }
	/* the state reports a non-zero bend (the dock polls faster while it does) */
	bool padBending() const { return !m_padBend.isEmpty(); }
	bool frozen() const { return m_frozen; }
	int padPair() const { return m_padPair; }
	/* PAD page: what the controller is doing (rc_gamepad's view) and its name. Repaints only the page,
	 * only while it is shown and only when something drawn moved. */
	void setPadView(const rcpad::View &v);
	void setPadName(const QString &name);
	rcpad::View padView() const { return m_padView; }
	/* the PAD page's footer: what the last control touched does */
	QString padFooter() const;
	/* how many times the PAD page's picture was rebuilt (a test hook for repaint economy) */
	int padBuilds() const { return m_padBuilds; }
	/* PAD page, where a control is drawn (widget coordinates) */
	QRect padControlRect(int ctl) const;
	/* PAD page's mouse: a button clicked (rcpad::Ctl; a stick clicked without a drag is its click), and a
	 * stick dragged / trigger held (all at rest when the mouse lets go) */
	std::function<void(int ctl)> onPadPress;
	std::function<void(const rcpad::View &v, bool lStick, bool rStick)> onPadVirtual;

	/* a control turned: key -> double (core, macros, float/int uniforms), bool (toggles) or
	 * qlonglong (colours, the settings' 0xAABBGGRR int) */
	std::function<void(const QString &key, const QVariant &value)> onSet;
	std::function<void(const QString &uuid)> onSource;
	std::function<void(const QString &id)> onPreset;
	std::function<void(const QString &name)> onInput;
	/* SETUP's audio field picked a source ("" = none); the gain knobs go through onSet (audio_sens,
	 * audio_bass, audio_mid, audio_high) */
	std::function<void(const QString &name)> onAudio;
	std::function<void()> onSave, onSaveAs, onRevert, onDelete, onEditCode;
	/* MOD's TAP cell: the dock calls recur_tap */
	std::function<void()> onTap;
	/* a picker is about to open: refresh its list */
	std::function<void()> onSourcesPopup, onInputsPopup, onAudioPopup;

	/* localised text (default: `fallback`); the dock points it at obs_module_text */
	static std::function<QString(const char *key, const char *fallback)> text;

	/* read-only views for the dock and the preview harness */
	QString presetId() const { return m_presetId; }
	QString presetName() const { return m_presetName; }
	QString patch() const { return m_patch; }
	bool edited() const { return m_edited; }
	bool presetIsUser() const;
	RcControl *control(const QString &key) const { return m_controls.value(key, nullptr); }
	int patchRebuilds() const { return m_patchRebuilds; }
	/* presets in list order (id) */
	QStringList presetOrder() const { return m_presetOrder; }
	/* the styles (patch files with >= 1 preset), alphabetically, as ◀ ▶ step them */
	QStringList styles() const;
	/* the patch a preset belongs to ("" when unknown) */
	QString presetPatch(const QString &id) const { return m_presetPatch.value(id); }
	/* ◀ ▶: the next / previous style, landing on the preset last picked there, else its first */
	void stepStyle(int dir);

	/* screen pages: FDBK (core knobs), MACRO, PATCH (8 controls a page), MOD (the four LFOs, BPM, TAP, the
	 * audio meters), PAD (the game controller, live, playable with the mouse), SETUP (source, input, audio
	 * source, glide, audio sensitivity and band gains) */
	int tab() const { return m_tab; }
	void setTab(int tab);
	int patchPage() const { return m_page; }
	int patchPages() const;
	/* a hardware button: the one path clicks and keys take. ◀ ▶ styles, ▲ ▼ tabs (PATCH pages first),
	 * A save (on SETUP: the source list), B revert (when edited), START save as, SELECT code; an open menu
	 * takes them all (see menu()) */
	void press(Button b);
	/* the in-screen menu: the name bar opens the presets (YOURS, SHIPPED), SETUP's fields (or A there) the
	 * source, input and audio lists. While one is open the buttons drive it: ▲ ▼ (and the wheel) move the cursor,
	 * ◀ ▶ page, A, Return or a click on a row picks, B / Escape close, SELECT / Delete on the current user preset
	 * asks to delete it (A = yes). menuItems() are the rows (section headers included; the cursor skips
	 * them), menuFirstRow() the top one shown. */
	int menu() const { return m_menu; }
	QStringList menuItems() const;
	bool menuRowIsHeader(int row) const;
	int menuCursor() const { return m_menuCursor; }
	int menuFirstRow() const { return m_menuFirst; }
	int menuRowsVisible() const;
	/* Routing. Right-click on a routable knob (a key in the state's "routable") opens the route popup
	 * (menu() == MenuRoute): eight source cells (LFO 1-4, LOW MID HIGH FLOW), one amount knob (-100..100 %)
	 * for the selected source, CLEAR. ◀ ▶ walk the eight sources, ▲ ▼ step the amount by 10, SELECT clears,
	 * A / B / Escape close. Writes go out as onSet("mod.<1-4|low|mid|high|flow>.<key>", amount -1..1).
	 * openRoute() does nothing for a key that is not routable. */
	void openRoute(const QString &key);
	QString routeKey() const { return m_routeKey; }
	int routeLfo() const { return m_routeSel; } /* the selected source, 0..7 */
	RcKnob *routeKnob() const { return m_routeKnob; }
	/* the amounts (-1..1) routed to `key` per source (all zero when none) */
	std::array<double, kSources> routes(const QString &key) const;
	/* LFO i's current output (-1..1), extrapolated from the last state with the LFO's parameters */
	double lfoValue(int i) const;
	/* audio source i (0 LOW, 1 MID, 2 HIGH, 3 FLOW): the last state's value, 0..1 (never extrapolated) */
	double audioValue(int i) const { return i >= 0 && i < 4 ? m_audio[i] : 0.0; }
	/* the state reports sound (active > 0 or a source above 0) and something shown follows it (MOD's meters,
	 * or a visible knob with an audio route): the dock polls faster while this holds */
	bool audioLive() const;
	/* the one animation timer (≤ 15 fps): runs only while the panel is visible, no menu is open and MOD is
	 * shown or a knob with an LFO route is; it repaints the scopes / those knobs only when what they show
	 * moved. Audio needs no timer: meters and audio-routed knobs repaint on the state that moved them. */
	bool animating() const { return m_anim.isActive(); }
	/* MOD's parts in widget coordinates (see rc_handheld.h): what = 0 shape, 1 rate, 2 sync, 3 scope,
	 * 4 route line (`line` 0/1), 5 BPM, 6 TAP, 9 audio meter `lfo` (0..3: LOW MID HIGH FLOW; the fill);
	 * route popup: 7 source cell `lfo` (0..7), 8 CLEAR */
	enum ModPart { PartShape, PartRate, PartSync, PartScope, PartRoute, PartBpm, PartTap, PartRouteLfo, PartRouteClear, PartMeter };
	QRect modRect(int part, int lfo = 0, int line = 0) const;

	/* where things are drawn, in widget coordinates; menuRowRect is empty for a row scrolled out of view */
	QRect nameBarRect() const;
	QRect sourceFieldRect() const;
	QRect inputFieldRect() const;
	QRect audioFieldRect() const;
	QRect menuRowRect(int row) const;
	/* where a button is drawn, in widget coordinates at the current scale */
	QRect buttonRect(Button b) const;
	/* the screen, in widget coordinates */
	QRect screenRect() const;
	/* the bezel strip (LED, wordmark, source, pad glyph, readout), in widget coordinates */
	QRect stripRect() const;
	int scale() const { return m_scale; }
	/* how many times the cached chrome image changed, and how many of those rebuilt it whole (the rest
	 * redrew only the bezel strip: readout, LED, source name) */
	int chromeBuilds() const { return m_chromeBuilds; }
	int chromeBaseBuilds() const { return m_chromeBaseBuilds; }
	/* what the panel itself has painted since resetPainted() (a test hook for repaint economy) */
	QRegion painted() const { return m_painted; }
	void resetPainted() { m_painted = QRegion(); }
	/* the bezel readout ("0.7MS", "DROP", "FRZ", "--") and whether the LED is blinking (never while hidden) */
	QString readoutText() const;
	bool blinking() const { return m_blink.isActive(); }

	QSize sizeHint() const override;
	QSize minimumSizeHint() const override;

protected:
	void paintEvent(QPaintEvent *e) override;
	void resizeEvent(QResizeEvent *e) override;
	void showEvent(QShowEvent *e) override;
	void hideEvent(QHideEvent *e) override;
	void mousePressEvent(QMouseEvent *e) override;
	void mouseMoveEvent(QMouseEvent *e) override;
	void mouseReleaseEvent(QMouseEvent *e) override;
	void mouseDoubleClickEvent(QMouseEvent *e) override;
	bool event(QEvent *e) override;
	void keyPressEvent(QKeyEvent *e) override;
	void wheelEvent(QWheelEvent *e) override;
	bool eventFilter(QObject *watched, QEvent *e) override;

private:
	void rebuildPresets(const QJsonArray &presets);
	void rebuildPatch(const QJsonArray &uniforms);
	void applyValues(const QJsonObject &values, bool *moved);
	RcKnob *makeKnob(const QString &key);
	void adopt(RcControl *c);
	void refreshDefaults();
	void updateWarning();
	/* re-place and show/hide the controls for the tab, page and scale */
	void layoutControls();
	/* rebuild the chrome image if what it shows changed, and repaint only what moved */
	void refreshChrome();
	QPoint origin() const;
	bool keyToButton(int key, Button *b) const;
	/* Escape / Delete while a menu is open, and the buttons' keys */
	bool handleKey(QKeyEvent *e);

	/* the menu */
	struct MenuRow {
		QString text, value;
		bool header = false, user = false;
	};
	void openMenu(int menu);
	void closeMenu();
	void rebuildMenuRows(); /* the rows for m_menu from the current lists; the cursor keeps its value */
	void menuPress(Button b);
	void moveMenuCursor(int delta);
	void scrollMenuBy(int dir);
	void menuPick(int row);
	void menuSelect(); /* SELECT / Delete in the preset list */
	void scrollMenuToCursor();
	QPoint toLogical(QPoint widgetPos) const;
	QRect toWidget(const QRect &logical) const;

	/* LFOs and routes (MOD page, route popup, modulated ticks) */
	struct Lfo {
		int shape = 0, sync = 0, div = 3;
		double rate = 0.1, phase = 0;
		double cycle = 0;  /* phase (no offset) at time t */
		double t = 0;      /* m_clock seconds the cycle / value hold at */
		double value = 0, prevValue = 0; /* random: eases prevValue -> value over the poll interval */
	};
	void applyMod(const QJsonObject &st);
	void applyPad(const QJsonObject &st);
	void applyAudio(const QJsonObject &st);
	int meterLevel(int i) const;
	bool refreshMeters(); /* MOD shown: repaint the meters whose level moved; true if any did */
	void updatePadMarks();
	void refreshPad();
	void padMouse(QPoint lp, bool release);
	double nowS() const;
	double cyclesPerSec(int i) const;
	double lfoCycleAt(int i, double t) const;
	double lfoValueAt(int i, double t) const;
	bool held(const QString &key) const;
	void hold(const QString &key);
	int markerFor(const QString &key) const;
	void updateModKnobs(bool visibleOnly);
	bool wantAnim() const;
	void updateAnim();
	void animTick();
	bool refreshScope(int i, double t, bool advance = false);
	void setLfoParam(int i, const char *name, double v);
	void setRouteAmount(int lfo, double amount);
	void clearRoute();
	void selectRouteLfo(int lfo);
	void jumpTo(const QString &key);
	QString rateText(int i) const;
	QString shortName(const QString &key) const;
	QStringList routeLines(int lfo, QStringList *keys = nullptr) const;
	int modPartAt(QPoint logical, int *lfo, int *line) const;
	void routePress(Button b);

	QElapsedTimer m_clock;
	Lfo m_lfo[4];
	double m_bpm = 120, m_beat = 0, m_beatT = 0, m_lastModT = -1, m_rndSpan = 0.25;
	QHash<QString, std::array<double, kSources>> m_routes; /* target key -> amount per source; only non-zero rows */
	QStringList m_routable;                         /* in state order */
	QHash<QString, QElapsedTimer> m_userHold;      /* settings keys the hand wrote lately: polls leave them */
	QTimer m_anim;
	QImage m_scope[4];
	QString m_scopeKey[4];
	QVector<int> m_rndHist[4]; /* random LFOs: the trace (scope rows) */
	bool m_beatOn = false;
	bool m_tapDown = false;
	RcKnob *m_routeKnob = nullptr;
	QString m_routeKey;
	int m_routeSel = 0;
	struct Drag {
		int part = -1, lfo = 0;
		double acc = 0;
		QPointF last;
	} m_drag;

	bool m_empty = true;
	int m_tab = TabFeedback;
	int m_page = 0;
	int m_scale = 1;
	QVector<RcKnob *> m_core, m_macros;
	RcKnob *m_glide = nullptr;
	RcKnob *m_gain[4] = {}; /* SETUP: audio_sens, audio_bass, audio_mid, audio_high */
	/* the state's "audio": LOW MID HIGH FLOW, active, whether the source is hooked */
	double m_audio[4] = {0, 0, 0, 0};
	double m_audioActive = 0;
	bool m_audioHooked = false;
	int m_meterShown[4] = {-1, -1, -1, -1}; /* the levels last painted */
	QStringList m_audioNames;
	QString m_audioCurrent;
	QStringList m_patchKeys; /* in page order */

	QImage m_chrome, m_chromeScaled;
	QString m_chromeKey, m_chromeBaseKey;
	int m_chromeBuilds = 0, m_chromeBaseBuilds = 0;
	int m_scaledFor = -1; /* m_chromeBuilds the scaled copy was made from */
	QRegion m_painted;
	int m_pressed = -1;
	QTimer m_pressTimer, m_blink;
	bool m_ledOn = true;

	QByteArray m_lastJson;
	QHash<QString, RcControl *> m_controls; /* by settings key */
	QHash<QString, QVector<double>> m_defs; /* annotation/core defaults (1 or 3 floats) */
	QHash<QString, QVector<double>> m_presetValues;
	QString m_patchSig, m_presetSig;
	QString m_presetId, m_presetName, m_patch;
	QStringList m_presetOrder;
	QHash<QString, bool> m_presetUser;
	QHash<QString, QString> m_presetPatch; /* id -> patch file */
	QHash<QString, QString> m_lastInStyle;  /* patch file -> the preset last current there */
	QString styleOf(const QString &id) const; /* its patch, or the id itself when unknown */
	void rememberStyle(const QString &id);
	bool m_edited = false;
	/* a preset picked here is shown until state reports it (the source applies it on its next tick) */
	void holdPreset(const QString &id);
	QString m_holdId;
	QElapsedTimer m_hold;
	QHash<QString, QString> m_presetNames;
	double m_gpuMs = 0;
	bool m_lagging = false;
	/* the game controller */
	bool m_padConnected = false, m_padActive = false, m_frozen = false, m_padText = false;
	int m_padPair = 0;
	QHash<QString, double> m_padBend; /* non-zero bends from the state, by settings key */
	rcpad::View m_padView;
	QString m_padName;
	int m_padLast = -1;   /* the control the footer explains */
	QImage m_padImg;
	QString m_padKey;
	int m_padBuilds = 0;
	int m_padDrag = -1;   /* the control under the mouse (rcpad::Ctl) */
	QPoint m_padFrom;     /* where a stick drag started (logical) */
	bool m_padMoved = false;
	rcpad::View m_padVirt; /* what the mouse holds */
	QStringList m_coreKeys;
	QString m_sourceName, m_sourceUuid;
	QVector<QPair<QString, QString>> m_sources;
	QStringList m_inputNames;
	QString m_inputCurrent;
	int m_patchRebuilds = 0;

	int m_menu = MenuNone;
	int m_menuCursor = -1;
	int m_menuFirst = 0;
	QVector<MenuRow> m_menuRows;
	QString m_confirmId;  /* the preset MenuConfirmDelete asks about */
	QString m_menuPickId; /* a preset SELECT picked while the list stayed open */
	int m_wheelAcc = 0;
};

/* the panel in a scroll area, as the dock shows it (scrolls only at scale 1) */
QWidget *rc_panel_wrap(RcPanel *panel, QWidget *parent = nullptr);
/* the settings' colour int (0xAABBGGRR) <-> QColor */
QColor rc_color_from_int(long long v);
long long rc_color_to_int(const QColor &c);
