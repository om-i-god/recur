/* rc_handheld — the handheld's chrome: shell, bezel strip, screen frame and text, D-pad and buttons, drawn
 * as one logical 160x260 image from a small description of what it shows. The panel (rc_panel.cpp) blits
 * it at an integer scale and puts the live controls (knobs, switches, swatches) on top. No Q_OBJECT. */
#pragma once

#include <QtCore/QRect>
#include <QtCore/QString>
#include <QtGui/QImage>

namespace rchh {

/* the buttons, in RcPanel::Button order */
enum Btn { Up, Down, Left, Right, A, B, Start, Select, BtnCount };
/* the screen pages, in RcPanel::Tab order */
enum Page { Feedback, Macros, Patch, Setup };

/* what the chrome shows; key() changes exactly when the image would */
struct Chrome {
	int tab = Feedback;
	bool empty = true;
	QString name;  /* preset name (the bar adds ◀ ▶ and the dot) */
	bool edited = false;
	QString source; /* bezel strip */
	QString readout;
	bool ledOn = true;
	int pressed = -1; /* Btn, or -1 */
	int page = 0, pages = 1;
	bool noControls = false; /* PATCH: the patch has none */
	QString patchName;       /* PATCH footer */
	QString sourceField, inputField; /* SETUP */
	/* the in-screen menu over the screen: a list (rows shown, 'h' header / 'r' row each) or a delete
	 * confirm for `confirmName` */
	enum MenuMode { NoMenu, List, Confirm };
	int menu = NoMenu;
	QStringList menuRows;
	QString menuKinds;
	int menuCursor = -1; /* index in menuRows, or -1 */
	bool moreAbove = false, moreBelow = false;
	bool canDelete = false; /* footer adds SEL:DEL (the cursor is on the current user preset) */
	QString confirmName;
	QString key() const;
	/* everything but the bezel strip (source, readout, LED): when only stripKey() changed, drawStrip()
	 * over the last image is the whole update */
	QString baseKey() const;
	QString stripKey() const;
};

QImage build(const Chrome &c);
/* repaints the bezel strip (stripRect()) of a built image */
void drawStrip(QImage &im, const Chrome &c);
QRect stripRect();

/* logical geometry (in the 160x260 handheld) */
QRect screen();
QRect nameBar();
QRect tabRect(int tab);
QPoint cellPos(int index); /* the 4x2 control grid, index 0..7 */
QPoint glidePos();
QRect sourceFieldRect(bool empty = false); /* the empty screen shows it higher */
QRect inputFieldRect();
int menuRows(); /* list rows that fit */
QRect menuRow(int i); /* the i-th shown row */
int menuArrowX();     /* the left edge of the ▲ ▼ column when a list scrolls */
QRect buttonRect(int btn);

} // namespace rchh
