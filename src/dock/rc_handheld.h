/* rc_handheld — the handheld's chrome: shell, bezel strip, screen frame and text, D-pad and buttons, drawn
 * as one logical 160x260 image from a small description of what it shows. The panel (rc_panel.cpp) blits
 * it at an integer scale and puts the live controls (knobs, switches, swatches) on top. No Q_OBJECT. */
#pragma once

#include <QtCore/QRect>
#include <QtCore/QString>
#include <QtCore/QStringList>
#include <QtCore/QVector>
#include <QtGui/QImage>

#include "dock/rc_pad_view.h"

namespace rchh {

/* the buttons, in RcPanel::Button order */
enum Btn { Up, Down, Left, Right, A, B, Start, Select, BtnCount };
/* the screen pages, in RcPanel::Tab order */
enum Page { Feedback, Macros, Patch, Mod, Pad, Setup, PageCount };

/* what the chrome shows; key() changes exactly when the image would */
struct Chrome {
	int tab = Feedback;
	bool empty = true;
	QString name;  /* preset name (the bar adds ◀ ▶ and the dot) */
	bool edited = false;
	QString source; /* bezel strip */
	QString readout;
	bool ledOn = true;
	int pad = 0; /* the game controller's glyph in the strip: 0 none, 1 connected, 2 lit (bending) */
	bool padText = false; /* the controller plays Text Animation: TEXT beside the glyph */
	int pressed = -1; /* Btn, or -1 */
	int page = 0, pages = 1;
	bool noControls = false; /* PATCH: the patch has none */
	QString patchName;       /* PATCH footer */
	QString sourceField, inputField, audioField; /* SETUP */
	/* the in-screen menu over the screen: a list (rows shown, 'h' header / 'r' row each) or a delete
	 * confirm for `confirmName` */
	enum MenuMode { NoMenu, List, Confirm, Route };
	int menu = NoMenu;
	QStringList menuRows;
	QString menuKinds;
	int menuCursor = -1; /* index in menuRows, or -1 */
	bool moreAbove = false, moreBelow = false;
	bool canDelete = false; /* footer adds SEL:DEL (the cursor is on the current user preset) */
	QString confirmName;
	/* MOD: one row per LFO (the scopes are the panel's, drawn over the chrome), the BPM */
	struct ModRow {
		QString shape, rate; /* "SIN", "0.25HZ" / "1 BAR" */
		double dial = 0;     /* the rate dial, 0..1 */
		bool sync = false;
		QStringList routes; /* at most two lines, already shortened ("ZOOM+30", "+2 MORE") */
	};
	QVector<ModRow> modRows;
	QString bpm;
	double bpmDial = 0;
	bool tapDown = false; /* TAP shows pressed */
	bool audioHooked = false; /* MOD: the audio meters' frames solid (hooked) or light (nothing heard from) */
	/* the route popup (menu == Route): the control's name, each source's amount in percent (LFO 1-4, then
	 * LOW MID HIGH FLOW), the selected source (0..7), the amount text and a line about the selected source
	 * ("LFO 1: SIN 0.25HZ", "LOW: KICK + BASS") */
	QString routeTitle, routeAmount, routeInfo;
	int routeAmt[8] = {0, 0, 0, 0, 0, 0, 0, 0};
	int routeSel = 0;
	QString key() const;
	/* everything but the bezel strip (source, readout, LED): when only stripKey() changed, drawStrip()
	 * over the last image is the whole update */
	QString baseKey() const;
	QString stripKey() const;
};

QImage build(const Chrome &c);

/* PAD: the game controller drawn on the screen under the tabs (the panel draws it over the chrome, which
 * leaves that area blank): triggers filling as they are pulled, bumpers, D-pad, the four face buttons
 * named by what they do, SELECT / START, both sticks with their dot where the stick is, and a footer */
struct PadPage {
	rcpad::View view;
	bool connected = false, frozen = false;
	bool text = false;      /* the controller plays Text Animation: Text Animation's labels */
	QString padName;        /* the controller's name, shown above the D-pad row ("" = none connected) */
	int pair = 0;           /* the right stick's macro pair, 0..3 */
	QString pairUp, pairSide; /* that pair's macro names (up/down, left/right) */
	QString footer;
	QString key() const;
};
QRect padArea();
/* the page, padArea().size() */
QImage buildPad(const PadPage &p);
/* the control at a logical point on the page (rcpad::Ctl), or -1 */
int padHit(QPoint logical);
/* a stick's well: centre and the radius its dot travels */
QPoint padStickCentre(int stick); /* rcpad::LStick / RStick */
constexpr int kPadTravel = 6;
/* repaints the bezel strip (stripRect()) of a built image */
void drawStrip(QImage &im, const Chrome &c);
QRect stripRect();
/* where the pad glyph sits in the strip (left of the readout) */
QRect padGlyphRect(const QString &readout);

/* logical geometry (in the 160x260 handheld) */
QRect screen();
QRect nameBar();
QRect tabRect(int tab);
QPoint cellPos(int index); /* the 4x2 control grid, index 0..7 */
QPoint glidePos();
QRect sourceFieldRect(bool empty = false); /* the empty screen shows it full width, label above */
QRect inputFieldRect();
QRect audioFieldRect();
QPoint gainPos(int i); /* SETUP's audio knobs: 0 sensitivity, 1 bass, 2 mid, 3 high */
int menuRows(); /* list rows that fit */
QRect menuRow(int i); /* the i-th shown row */
int menuArrowX();     /* the left edge of the ▲ ▼ column when a list scrolls */
QRect buttonRect(int btn);

/* MOD page (logical): LFO i's row (0..3) and its parts; a route line (0, 1) of its summary */
QRect modRow(int i);
QRect modShapeRect(int i);
QRect modRateRect(int i); /* dial + value: drag here */
QRect modSyncRect(int i);
QRect modScopeRect(int i); /* the frame; scopeInner() is what the panel draws into */
QRect modScopeInner(int i);
QRect modRouteRect(int i, int line);
QRect modBpmRect(); /* dial + value: drag here */
QRect modTapRect();
QRect modBeatRect(); /* the beat lamp beside TAP (the panel's) */
/* the audio meters along the bottom (0 LOW, 1 MID, 2 HIGH, 3 FLOW): the frame with its letter; inner is
 * what the panel fills (kMeterRows high) */
QRect modMeterRect(int i);
QRect modMeterInner(int i);
constexpr int kMeterRows = 11;

/* the route popup: source cell i (0..3 LFO 1-4 on the first row, 4..7 LOW MID HIGH FLOW on the second) */
QRect routeLfoRect(int i);
QRect routeClearRect();
QPoint routeKnobPos();

} // namespace rchh
