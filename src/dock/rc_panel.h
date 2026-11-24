/* Recur dock — the knob panel, drawn as a pixel-art handheld (rc_handheld.h) with the knobs on its screen,
 * built from a recur_state JSON string. Plain Qt (no OBS): the dock
 * (recur_dock.cpp) binds it to a source; tools/dock_preview.cpp renders it offscreen from canned JSON.
 * Every user action leaves through a callback; nothing here writes to a source. */
#pragma once

#include "dock/rc_knob.h"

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

#include <functional>

class QJsonArray;

class RcPanel : public QWidget {
public:
	enum Tab { TabFeedback, TabMacros, TabPatch, TabSetup };
	enum Button { BtnUp, BtnDown, BtnLeft, BtnRight, BtnA, BtnB, BtnStart, BtnSelect };
	enum Menu { MenuNone, MenuPresets, MenuSources, MenuInputs, MenuConfirmDelete };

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
	/* the selected preset's stored values (key -> 1 or 3 floats): double-click goes back to these;
	 * keys absent fall back to the control's default */
	void setPresetValues(const QHash<QString, QVector<double>> &values);
	/* OBS missed render frames lately: the readout shows a "dropping frames" warning */
	void setLagging(bool lagging);

	/* a control turned: key -> double (core, macros, float/int uniforms), bool (toggles) or
	 * qlonglong (colours, the settings' 0xAABBGGRR int) */
	std::function<void(const QString &key, const QVariant &value)> onSet;
	std::function<void(const QString &uuid)> onSource;
	std::function<void(const QString &id)> onPreset;
	std::function<void(const QString &name)> onInput;
	std::function<void()> onSave, onSaveAs, onRevert, onDelete, onEditCode;
	/* a picker is about to open: refresh its list */
	std::function<void()> onSourcesPopup, onInputsPopup;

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
	/* presets in list order (id), as ◀ ▶ step them */
	QStringList presetOrder() const { return m_presetOrder; }
	void stepPreset(int dir);

	/* screen pages: FDBK (core knobs), MACRO, PATCH (8 controls a page), SETUP (source, input, glide) */
	int tab() const { return m_tab; }
	void setTab(int tab);
	int patchPage() const { return m_page; }
	int patchPages() const;
	/* a hardware button: the one path clicks and keys take. ◀ ▶ presets, ▲ ▼ tabs (PATCH pages first),
	 * A save (on SETUP: the source list), B revert (when edited), START save as, SELECT code; an open menu
	 * takes them all (see menu()) */
	void press(Button b);
	/* the in-screen menu: the name bar opens the presets (YOURS, SHIPPED), SETUP's fields (or A there) the
	 * source and input lists. While one is open the buttons drive it: ▲ ▼ (and the wheel) move the cursor,
	 * ◀ ▶ page, A, Return or a click on a row picks, B / Escape close, SELECT / Delete on the current user preset
	 * asks to delete it (A = yes). menuItems() are the rows (section headers included; the cursor skips
	 * them), menuFirstRow() the top one shown. */
	int menu() const { return m_menu; }
	QStringList menuItems() const;
	int menuCursor() const { return m_menuCursor; }
	int menuFirstRow() const { return m_menuFirst; }
	int menuRowsVisible() const;
	/* where things are drawn, in widget coordinates; menuRowRect is empty for a row scrolled out of view */
	QRect nameBarRect() const;
	QRect sourceFieldRect() const;
	QRect inputFieldRect() const;
	QRect menuRowRect(int row) const;
	/* where a button is drawn, in widget coordinates at the current scale */
	QRect buttonRect(Button b) const;
	/* the screen, in widget coordinates */
	QRect screenRect() const;
	int scale() const { return m_scale; }
	/* how many times the cached chrome image changed, and how many of those rebuilt it whole (the rest
	 * redrew only the bezel strip: readout, LED, source name) */
	int chromeBuilds() const { return m_chromeBuilds; }
	int chromeBaseBuilds() const { return m_chromeBaseBuilds; }
	/* what the panel itself has painted since resetPainted() (a test hook for repaint economy) */
	QRegion painted() const { return m_painted; }
	void resetPainted() { m_painted = QRegion(); }
	/* the bezel readout ("0.7MS", "DROP", "--") and whether the LED is blinking (never while hidden) */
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

	bool m_empty = true;
	int m_tab = TabFeedback;
	int m_page = 0;
	int m_scale = 1;
	QVector<RcKnob *> m_core, m_macros;
	RcKnob *m_glide = nullptr;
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
	bool m_edited = false;
	/* a preset picked here is shown until state reports it (the source applies it on its next tick) */
	void holdPreset(const QString &id);
	QString m_holdId;
	QElapsedTimer m_hold;
	QHash<QString, QString> m_presetNames;
	double m_gpuMs = 0;
	bool m_lagging = false;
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
