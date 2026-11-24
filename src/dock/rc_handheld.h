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
	QString key() const;
};

QImage build(const Chrome &c);

/* logical geometry (in the 160x260 handheld) */
QRect screen();
QRect nameBar();
QRect tabRect(int tab);
QPoint cellPos(int index); /* the 4x2 control grid, index 0..7 */
QPoint glidePos();
QRect sourceFieldRect();
QRect inputFieldRect();
QRect buttonRect(int btn);

} // namespace rchh
