/* rc_handheld — the handheld's chrome (see rc_handheld.h). */
#include "dock/rc_handheld.h"

#include "dock/rc_pixel.h"

#include <QtCore/QStringList>

#include <algorithm>
#include <cmath>

namespace rchh {

namespace {

using rcpx::Font;

constexpr QRgb kPill = 0xff8a8680; /* SELECT / START */
constexpr QRgb kClear = 0x00000000;

const QRect kShell(0, 0, rcpx::kHandheldW, rcpx::kHandheldH);
const QRect kBezelRect(8, 8, 144, 150);
const QRect kScreen(12, 22, 136, 120);
/* the screen's content runs x 13..146 (screen-relative 1..134): name bar, tabs, fields, menu rows */
const QRect kNameBar(13, 24, 134, 11);
constexpr int kTabsY = 37, kTabH = 9;
/* two rows of 32x40 cells: faces at screen y 27-46 / 67-86, labels 49-60 / 89-100 */
constexpr int kGridX = 13, kGridY = 49, kCellStepX = 34, kCellStepY = 40;
constexpr int kFooterY = 134;
/* SETUP: three fields, each with its label 6 px above; SOURCE and INPUT leave room for GLIDE at their
 * right, AUDIO runs full width under it; the four audio knobs fill the bottom row (their labels end at
 * 135, so the page has no footer). The empty screen shows the source field alone, full width. */
constexpr int kEmptySourceLabelY = 42;
const QRect kEmptySourceField(13, 49, 134, 11);
constexpr int kFieldLabelUp = 6;
const QRect kSourceField(13, 54, 101, 11);
const QRect kInputField(13, 72, 101, 11);
const QRect kAudioField(13, 90, 134, 11);
const QPoint kGlide(115, 47); /* its cell ends at 86, above the audio field */
constexpr int kGainY = 102;
constexpr int kMenuTop = 24, kMenuRowH = 10, kMenuRows = 10;
const QRect kMenuRow(13, kMenuTop, 134, kMenuRowH); /* row 0 */
constexpr int kMenuRowWArrows = 127;                 /* a row's highlight with the ▲ ▼ column shown */
const QRect kStrip(12, 11, 137, 10);                 /* the bezel's text strip: LED, wordmark, source, readout */
constexpr int kPadGlyphW = 11, kPadGlyphH = 6;       /* the game controller glyph in the strip */

const char *const kTabNames[] = {"FDBK", "MACRO", "PATCH", "MOD", "PAD", "SETUP"};

const QPoint kDpadC(34, 196); /* the cross: arms 10 wide, 30 across */
const QPoint kBCentre(103, 196), kACentre(122, 189);
constexpr int kABRadius = 7;
const QPoint kSelectC(60, 236), kStartC(100, 236);

QRgb g(rcpx::Shade s)
{
	return rcpx::shade(s);
}

void put(QImage &im, int x, int y, QRgb c)
{
	if (x >= 0 && y >= 0 && x < im.width() && y < im.height())
		im.setPixel(x, y, c);
}

void fill(QImage &im, const QRect &r, QRgb c)
{
	for (int y = r.top(); y <= r.bottom(); y++)
		for (int x = r.left(); x <= r.right(); x++)
			put(im, x, y, c);
}

void frame(QImage &im, const QRect &r, QRgb c)
{
	for (int x = r.left(); x <= r.right(); x++) {
		put(im, x, r.top(), c);
		put(im, x, r.bottom(), c);
	}
	for (int y = r.top(); y <= r.bottom(); y++) {
		put(im, r.left(), y, c);
		put(im, r.right(), y, c);
	}
}

/* inside a rectangle with per-corner radii (top-left, top-right, bottom-left, bottom-right) */
bool inRound(const QRect &r, int tl, int tr, int bl, int br, int x, int y)
{
	if (!r.contains(x, y))
		return false;
	const double px = x + 0.5, py = y + 0.5;
	const double l = r.left(), t = r.top(), rr = r.left() + r.width(), b = r.top() + r.height();
	auto corner = [&](double cx, double cy, int rad, bool hx, bool hy) {
		/* hx/hy: the pixel is past the corner's centre on that axis */
		if (!hx || !hy)
			return true;
		return std::hypot(px - cx, py - cy) <= rad;
	};
	return corner(l + tl, t + tl, tl, px < l + tl, py < t + tl) && corner(rr - tr, t + tr, tr, px > rr - tr, py < t + tr) &&
	       corner(l + bl, b - bl, bl, px < l + bl, py > b - bl) && corner(rr - br, b - br, br, px > rr - br, py > b - br);
}

void disc(QImage &im, QPoint c, int r, QRgb col)
{
	for (int y = c.y() - r; y <= c.y() + r; y++)
		for (int x = c.x() - r; x <= c.x() + r; x++)
			if (std::hypot(x + 0.5 - c.x(), y + 0.5 - c.y()) <= r)
				put(im, x, y, col);
}

/* a capsule around the segment a-b */
void capsule(QImage &im, QPointF a, QPointF b, double r, QRgb col, const QImage *mask = nullptr)
{
	const double dx = b.x() - a.x(), dy = b.y() - a.y(), len2 = dx * dx + dy * dy;
	const int x0 = (int)std::floor(std::min(a.x(), b.x()) - r), x1 = (int)std::ceil(std::max(a.x(), b.x()) + r);
	const int y0 = (int)std::floor(std::min(a.y(), b.y()) - r), y1 = (int)std::ceil(std::max(a.y(), b.y()) + r);
	for (int y = y0; y <= y1; y++)
		for (int x = x0; x <= x1; x++) {
			const double px = x + 0.5 - a.x(), py = y + 0.5 - a.y();
			const double t = len2 > 0 ? std::clamp((px * dx + py * dy) / len2, 0.0, 1.0) : 0.0;
			if (std::hypot(px - t * dx, py - t * dy) > r)
				continue;
			if (mask && (x < 0 || y < 0 || x >= mask->width() || y >= mask->height() || mask->pixel(x, y) != rcpx::kShell))
				continue;
			put(im, x, y, col);
		}
}

/* fold, then cut to `maxW` pixels with a trailing '.' */
QString fit(Font f, const QString &s, int maxW)
{
	return rcpx::fitWidth(f, s, maxW);
}

void textCentred(QImage &im, const QRect &r, int y, Font f, const QString &s, QRgb col)
{
	const QString t = fit(f, s, r.width());
	rcpx::drawText(im, r.left() + (r.width() - rcpx::textWidth(f, t)) / 2, y, f, t, col);
}

void textRight(QImage &im, int right, int y, Font f, const QString &s, QRgb col)
{
	rcpx::drawText(im, right - rcpx::textWidth(f, s) + 1, y, f, s, col);
}

/* ---------------------------------------------------------------------------------------- body parts */

void drawShell(QImage &im)
{
	for (int y = 0; y < im.height(); y++)
		for (int x = 0; x < im.width(); x++)
			if (inRound(kShell, 6, 6, 6, 20, x, y))
				im.setPixel(x, y, rcpx::kShell);
	/* a 1 px shadow along the right and bottom edges */
	QImage shape = im.copy();
	for (int y = 0; y < im.height(); y++)
		for (int x = 0; x < im.width(); x++) {
			if (shape.pixel(x, y) != rcpx::kShell)
				continue;
			const bool edgeR = x + 1 >= shape.width() || shape.pixel(x + 1, y) != rcpx::kShell;
			const bool edgeB = y + 1 >= shape.height() || shape.pixel(x, y + 1) != rcpx::kShell;
			if (edgeR || edgeB)
				im.setPixel(x, y, rcpx::kShellShadow);
		}
	/* the groove along the top, broken at both ends like the power-switch slots */
	for (int x = 6; x < 154; x++)
		if (x < 18 || x > 23)
			put(im, x, 3, rcpx::kShellShadow);
}

void drawBezel(QImage &im, const Chrome &c)
{
	for (int y = kBezelRect.top(); y <= kBezelRect.bottom(); y++)
		for (int x = kBezelRect.left(); x <= kBezelRect.right(); x++)
			if (inRound(kBezelRect, 4, 4, 4, 12, x, y))
				im.setPixel(x, y, rcpx::kBezel);
	drawStrip(im, c);
}

void drawField(QImage &im, const QString &label, int labelY, const QRect &r, const QString &value)
{
	rcpx::drawText(im, r.left(), labelY, Font::Small, label, g(rcpx::Dark));
	fill(im, r, g(rcpx::Light));
	frame(im, r, g(rcpx::Darkest));
	const int arrowX = r.right() - 6;
	/* the value may run to 2 px short of the ▼ (DISPLAY CAPTURE fits SETUP's short fields) */
	rcpx::drawText(im, r.left() + 3, r.top() + 2, Font::Big, fit(Font::Big, value, arrowX - 2 - (r.left() + 3)), g(rcpx::Darkest));
	rcpx::drawText(im, arrowX, r.top() + 2, Font::Big, QStringLiteral("▼"), g(rcpx::Darkest));
}

void drawNameBar(QImage &im, const Chrome &c)
{
	fill(im, kNameBar, g(rcpx::Darkest));
	const QRgb ink = g(rcpx::Lightest);
	const int y = kNameBar.top() + 2;
	rcpx::drawText(im, kNameBar.left() + 2, y, Font::Big, QStringLiteral("◀"), ink);
	rcpx::drawText(im, kNameBar.right() - 6, y, Font::Big, QStringLiteral("▶"), ink);
	/* "Kali — Deep Tunnel" -> "KALI-DEEP TUNNEL"; the edited dot (Big '•' inks columns 1..3) sits 3 px
	 * after the name, and name + dot are centred together */
	QString name = rcpx::fold(c.name).replace(QStringLiteral(" - "), QStringLiteral("-"));
	const QRect area(kNameBar.left() + 9, kNameBar.top(), kNameBar.width() - 18, kNameBar.height());
	const int dotW = c.edited ? 3 + 3 : 0; /* gap + the dot's ink */
	name = fit(Font::Big, name, area.width() - dotW);
	const int nameW = rcpx::textWidth(Font::Big, name);
	const int x = area.left() + (area.width() - nameW - dotW) / 2;
	rcpx::drawText(im, x, y, Font::Big, name, ink);
	if (c.edited)
		rcpx::drawText(im, x + nameW + 3 - 1, y, Font::Big, QStringLiteral("•"), ink);
}

void drawTabs(QImage &im, int active)
{
	for (int i = 0; i < PageCount; i++) {
		const QRect r = tabRect(i);
		const bool on = i == active;
		fill(im, r, g(on ? rcpx::Darkest : rcpx::Lightest));
		frame(im, r, g(rcpx::Darkest));
		textCentred(im, r, r.top() + 2, Font::Small, QLatin1String(kTabNames[i]), g(on ? rcpx::Lightest : rcpx::Darkest));
	}
}

/* "Kali — Deep Tunnel" -> "KALI-DEEP TUNNEL", as the name bar shows it */
QString shownName(const QString &s)
{
	return rcpx::fold(s).replace(QStringLiteral(" - "), QStringLiteral("-"));
}

void drawMenu(QImage &im, const Chrome &c)
{
	const QRgb ink = g(rcpx::Darkest);
	if (c.menu == Chrome::Confirm) {
		/* centred on the screen: a title bar and an answer bar, each with 2 px round its line of text,
		 * and the name centred between them */
		constexpr int kBoxH = 74, kBar = 11;
		const QRect box(kScreen.left() + 6, kScreen.top() + (kScreen.height() - kBoxH) / 2, kScreen.width() - 12, kBoxH);
		frame(im, box, ink);
		fill(im, QRect(box.left(), box.top(), box.width(), kBar), ink);
		textCentred(im, box, box.top() + 2, Font::Big, QStringLiteral("DELETE?"), g(rcpx::Lightest));
		const int divider = box.bottom() - kBar - 1;
		fill(im, QRect(box.left(), divider, box.width(), 1), ink);
		textCentred(im, box, divider + 3, Font::Big, QStringLiteral("A:YES B:NO"), ink);
		const QStringList lines = rcpx::wrap(Font::Big, shownName(c.confirmName), box.width() - 8, 3);
		const int top = box.top() + kBar, room = divider - top;
		const int y0 = top + (room - ((int)lines.size() * 10 - 3)) / 2;
		for (int i = 0; i < lines.size(); i++)
			textCentred(im, box, y0 + i * 10, Font::Big, lines[i], ink);
		return;
	}
	if (c.menuRows.isEmpty())
		textCentred(im, kScreen, kScreen.top() + 52, Font::Big, QStringLiteral("(EMPTY)"), g(rcpx::Dark));
	for (int i = 0; i < c.menuRows.size(); i++) {
		const QRect r = menuRow(i);
		if (i < c.menuKinds.size() && c.menuKinds[i] == QLatin1Char('h')) {
			rcpx::drawText(im, r.left() + 1, r.top() + 4, Font::Small, c.menuRows[i], g(rcpx::Dark));
			continue;
		}
		const bool on = i == c.menuCursor;
		const QRgb col = on ? g(rcpx::Lightest) : ink;
		if (on) {
			/* the highlight runs to the screen's content edge, or stops short of the ▲ ▼ column */
			fill(im, (c.moreAbove || c.moreBelow) ? QRect(r.left(), r.top(), kMenuRowWArrows, r.height()) : r, ink);
			rcpx::drawText(im, r.left() + 1, r.top() + 2, Font::Big, QStringLiteral("▶"), col);
		}
		const int x = r.left() + 8;
		const int right = r.left() + kMenuRowWArrows - 1;
		rcpx::drawText(im, x, r.top() + 2, Font::Big, fit(Font::Big, shownName(c.menuRows[i]), right - 1 - x), col);
	}
	const int gx = kMenuRow.left() + kMenuRowWArrows + 1;
	if (c.moreAbove)
		rcpx::drawText(im, gx, menuRow(0).top() + 1, Font::Big, QStringLiteral("▲"), ink);
	if (c.moreBelow)
		rcpx::drawText(im, gx, menuRow(kMenuRows - 1).top() + 1, Font::Big, QStringLiteral("▼"), ink);
	rcpx::drawText(im, kScreen.left() + 2, kFooterY, Font::Small, QStringLiteral("A:PICK B:BACK"), g(rcpx::Dark));
	if (c.canDelete)
		textRight(im, kScreen.right() - 2, kFooterY, Font::Small, QStringLiteral("SEL:DEL"), ink);
}

void drawMod(QImage &im, const Chrome &c)
{
	const QRgb ink = g(rcpx::Darkest);
	for (int i = 0; i < c.modRows.size() && i < 4; i++) {
		const Chrome::ModRow &r = c.modRows[i];
		const QRect row = modRow(i);
		/* the LFO's number, then a framed shape cell */
		rcpx::drawText(im, row.left() + 1, row.top() + 6, Font::Big, QString::number(i + 1), ink);
		const QRect sh = modShapeRect(i);
		frame(im, sh, ink);
		textCentred(im, sh, sh.top() + 4, Font::Small, r.shape, ink);
		/* rate: a dial and its value */
		const QRect rt = modRateRect(i);
		rcpx::drawDial(im, rt.left(), rt.top() + 1, 11, r.dial);
		rcpx::drawText(im, rt.left() + 13, rt.top() + 4, Font::Small, fit(Font::Small, r.rate, rt.width() - 13), ink);
		/* S: solid when synced to the BPM */
		const QRect sy = modSyncRect(i);
		if (r.sync)
			fill(im, sy, ink);
		frame(im, sy, ink);
		rcpx::drawText(im, sy.left() + 3, sy.top() + 3, Font::Small, QStringLiteral("S"), r.sync ? g(rcpx::Lightest) : ink);
		/* the scope's frame and zero line (the wave and its dot are the panel's) */
		const QRect sc = modScopeRect(i);
		frame(im, sc, ink);
		/* routes: two lines, or a dash */
		if (r.routes.isEmpty())
			rcpx::drawText(im, modRouteRect(i, 0).left() + 1, modRouteRect(i, 0).top() + 4, Font::Small, QStringLiteral("-"),
				       g(rcpx::Dark));
		for (int l = 0; l < r.routes.size() && l < 2; l++) {
			/* "NAME\tAMOUNT": the amount right-aligned, the name cut to what is left */
			const QRect rr = modRouteRect(i, l);
			const QString name = r.routes[l].section(QLatin1Char('\t'), 0, 0), amt = r.routes[l].section(QLatin1Char('\t'), 1);
			const int aw = amt.isEmpty() ? 0 : rcpx::textWidth(Font::Small, amt) + 3;
			rcpx::drawText(im, rr.left() + 1, rr.top() + 1, Font::Small, rcpx::fitWidth(Font::Small, name, rr.width() - 1 - aw, false), ink);
			if (!amt.isEmpty())
				textRight(im, rr.right(), rr.top() + 1, Font::Small, amt, ink);
		}
		/* a dotted rule between rows */
		if (i < 3)
			for (int x = row.left() + 1; x < row.right(); x += 2)
				put(im, x, row.bottom() + 1, g(rcpx::Light));
	}
	/* BPM (dial + value) and TAP */
	const QRect b = modBpmRect();
	rcpx::drawText(im, b.left() + 1, b.top() + 4, Font::Small, QStringLiteral("BPM"), ink);
	rcpx::drawDial(im, b.left() + 16, b.top() + 1, 11, c.bpmDial);
	rcpx::drawText(im, b.left() + 30, b.top() + 3, Font::Big, c.bpm, ink);
	/* the audio meters: a letter and a framed bar each (the fill is the panel's); light frames while
	 * nothing is heard from the audio source */
	static const char *letters[] = {"L", "M", "H", "F"};
	for (int i = 0; i < 4; i++) {
		const QRect m = modMeterRect(i);
		const QString l = QLatin1String(letters[i]);
		rcpx::drawText(im, m.left() - 7 + (5 - rcpx::textWidth(Font::Small, l)) / 2, b.top() + 4, Font::Small, l,
			       c.audioHooked ? ink : g(rcpx::Dark));
		frame(im, m, c.audioHooked ? ink : g(rcpx::Light));
	}
	const QRect tap = modTapRect();
	fill(im, tap, c.tapDown ? g(rcpx::Light) : ink);
	frame(im, tap, ink);
	textCentred(im, tap, tap.top() + 3, Font::Big, QStringLiteral("TAP"), c.tapDown ? ink : g(rcpx::Lightest));
}

void drawRoute(QImage &im, const Chrome &c)
{
	const QRgb ink = g(rcpx::Darkest);
	fill(im, kNameBar, ink);
	textCentred(im, kNameBar, kNameBar.top() + 2, Font::Big, QStringLiteral("ROUTE ") + shownName(c.routeTitle), g(rcpx::Lightest));
	/* two rows of source cells: LFO 1-4, then the audio sources (named in the small font, like the tabs) */
	rcpx::drawText(im, kScreen.left() + 2, routeLfoRect(0).top() + 4, Font::Small, QStringLiteral("LFO"), g(rcpx::Dark));
	rcpx::drawText(im, kScreen.left() + 2, routeLfoRect(4).top() + 4, Font::Small, QStringLiteral("AUDIO"), g(rcpx::Dark));
	static const char *audio[] = {"LOW", "MID", "HIGH", "FLOW"};
	for (int i = 0; i < 8; i++) {
		const QRect r = routeLfoRect(i);
		const bool lit = c.routeAmt[i] != 0;
		const QRgb tc = lit ? g(rcpx::Lightest) : ink;
		fill(im, r, lit ? ink : g(rcpx::Lightest));
		frame(im, r, ink);
		if (i < 4)
			textCentred(im, r, r.top() + 3, Font::Big, QString::number(i + 1), tc);
		else
			textCentred(im, r, r.top() + 4, Font::Small, QLatin1String(audio[i - 4]), tc);
		if (i == c.routeSel)
			fill(im, QRect(r.left(), r.bottom() + 2, r.width(), 2), ink);
	}
	const QRect cl = routeClearRect();
	const int tx = cl.left() - 1;
	rcpx::drawText(im, tx, routeKnobPos().y() + 3, Font::Big, c.routeAmount, ink);
	rcpx::drawText(im, tx, routeKnobPos().y() + 14, Font::Small, fit(Font::Small, c.routeInfo, kScreen.right() - 2 - tx), g(rcpx::Dark));
	frame(im, cl, ink);
	textCentred(im, cl, cl.top() + 3, Font::Big, QStringLiteral("CLEAR"), ink);
	rcpx::drawText(im, kScreen.left() + 2, kFooterY, Font::Small, QStringLiteral("◀▶ SOURCE ▲▼ AMOUNT"), g(rcpx::Dark));
	textRight(im, kScreen.right() - 2, kFooterY, Font::Small, QStringLiteral("B:DONE"), g(rcpx::Dark));
}

void drawScreen(QImage &im, const Chrome &c)
{
	fill(im, kScreen, g(rcpx::Lightest));
	if (c.menu == Chrome::Route) {
		drawRoute(im, c);
		return;
	}
	if (c.menu != Chrome::NoMenu) {
		drawMenu(im, c);
		return;
	}
	if (c.empty) {
		if (c.tab == Setup) {
			fill(im, kNameBar, g(rcpx::Darkest));
			textCentred(im, kNameBar, kNameBar.top() + 2, Font::Big, QStringLiteral("SETUP"), g(rcpx::Lightest));
			drawField(im, QStringLiteral("SOURCE"), kEmptySourceLabelY, sourceFieldRect(true), c.sourceField);
			rcpx::drawText(im, kScreen.left() + 2, kFooterY, Font::Small, QStringLiteral("▲ BACK"), g(rcpx::Dark));
			textRight(im, kScreen.right() - 2, kFooterY, Font::Small, QStringLiteral("A:SOURCE"), g(rcpx::Dark));
		} else {
			const QStringList lines = {QStringLiteral("NO RECUR SOURCE"), QStringLiteral("ADD ONE IN"), QStringLiteral("SOURCES")};
			for (int i = 0; i < lines.size(); i++)
				textCentred(im, kScreen, kScreen.top() + 34 + i * 12, Font::Big, lines[i], g(rcpx::Darkest));
			textCentred(im, kScreen, kFooterY, Font::Small, QStringLiteral("▼ SETUP"), g(rcpx::Dark));
		}
		return;
	}
	drawNameBar(im, c);
	drawTabs(im, c.tab);
	if (c.tab == Patch) {
		if (c.noControls)
			textCentred(im, kScreen, kScreen.top() + 52, Font::Big, QStringLiteral("NO CONTROLS"), g(rcpx::Dark));
		int right = kScreen.right() - 2;
		if (c.pages > 1) {
			const QString pg = QStringLiteral("PG %1/%2").arg(c.page + 1).arg(c.pages);
			textRight(im, right, kFooterY, Font::Small, pg, g(rcpx::Darkest));
			right -= rcpx::textWidth(Font::Small, pg) + 6;
		}
		rcpx::drawText(im, kScreen.left() + 2, kFooterY, Font::Small,
			       fit(Font::Small, c.patchName, right - (kScreen.left() + 2)), g(rcpx::Dark));
	} else if (c.tab == Mod) {
		drawMod(im, c);
	} else if (c.tab == Setup) {
		drawField(im, QStringLiteral("SOURCE"), kSourceField.top() - kFieldLabelUp, kSourceField, c.sourceField);
		drawField(im, QStringLiteral("INPUT"), kInputField.top() - kFieldLabelUp, kInputField, c.inputField);
		drawField(im, QStringLiteral("AUDIO"), kAudioField.top() - kFieldLabelUp, kAudioField, c.audioField);
	}
}

void drawDpad(QImage &im, int pressed)
{
	const QRect h(kDpadC.x() - 15, kDpadC.y() - 5, 30, 10), v(kDpadC.x() - 5, kDpadC.y() - 15, 10, 30);
	fill(im, h.translated(1, 1), rcpx::kShellShadow);
	fill(im, v.translated(1, 1), rcpx::kShellShadow);
	fill(im, h, rcpx::kDpad);
	fill(im, v, rcpx::kDpad);
	/* a small dimple in the middle */
	fill(im, QRect(kDpadC.x() - 1, kDpadC.y() - 1, 2, 2), rcpx::kBezel);
	for (int b = Up; b <= Right; b++) {
		const QRect r = buttonRect(b);
		const bool down = b == pressed;
		if (down)
			fill(im, r, rcpx::kBezel);
		const QRgb ink = down ? rcpx::kDpad : rcpx::kBezel;
		/* a 3-row arrow pointing out of the cross */
		for (int k = 0; k < 3; k++)
			for (int j = -k - 1; j <= k; j++) {
				int x = 0, y = 0;
				switch (b) {
				case Up: x = r.left() + 5 + j; y = r.top() + 3 + k; break;
				case Down: x = r.left() + 5 + j; y = r.bottom() - 3 - k; break;
				case Left: x = r.left() + 3 + k; y = r.top() + 5 + j; break;
				default: x = r.right() - 3 - k; y = r.top() + 5 + j; break;
				}
				put(im, x, y, ink);
			}
	}
}

void drawAB(QImage &im, int pressed)
{
	for (int b : {B, A}) {
		const QPoint c = b == A ? kACentre : kBCentre;
		const bool down = b == pressed;
		disc(im, c + QPoint(1, 1), kABRadius, rcpx::kABShadow);
		const QPoint at = down ? c + QPoint(1, 1) : c;
		disc(im, at, kABRadius, rcpx::kAB);
		rcpx::drawText(im, at.x() - 2, at.y() - 3, Font::Small, b == A ? QStringLiteral("A") : QStringLiteral("B"),
			       rcpx::kBezelText);
	}
}

void drawPills(QImage &im, int pressed)
{
	for (int b : {Select, Start}) {
		const QPoint c = b == Select ? kSelectC : kStartC;
		const bool down = b == pressed;
		const QPointF a(c.x() - 6, c.y() + 2), e(c.x() + 6, c.y() - 2);
		capsule(im, a + QPointF(0, 1), e + QPointF(0, 1), 2.0, rcpx::kShellShadow);
		const QPointF off = down ? QPointF(0, 1) : QPointF(0, 0);
		capsule(im, a + off, e + off, 2.0, down ? rcpx::kShellShadow : kPill);
		const QString label = b == Select ? QStringLiteral("SELECT") : QStringLiteral("START");
		const QString hint = b == Select ? QStringLiteral("CODE") : QStringLiteral("SAVE AS");
		rcpx::drawText(im, c.x() - rcpx::textWidth(Font::Small, label) / 2, c.y() + 7, Font::Small, label, rcpx::kBezel);
		rcpx::drawText(im, c.x() - rcpx::textWidth(Font::Small, hint) / 2, c.y() + 14, Font::Small, hint, rcpx::kBezel);
	}
}

void drawSpeaker(QImage &im, const QImage &shellOnly)
{
	for (int i = 0; i < 6; i++) {
		const QPointF c(119 + 6 * i, 237 - 2 * i);
		capsule(im, c + QPointF(3.5, -7), c + QPointF(-3.5, 7), 1.0, rcpx::kShellShadow, &shellOnly);
	}
}

} // namespace

QString Chrome::key() const
{
	return baseKey() + QLatin1Char('\x1d') + stripKey();
}

QString Chrome::stripKey() const
{
	return source + QLatin1Char('\x1f') + readout + QLatin1Char('\x1f') + QString::number(ledOn) + QLatin1Char('\x1f') +
	       QString::number(pad) + QLatin1Char(padText ? 'T' : '-');
}

QString Chrome::baseKey() const
{
	const QStringList parts = {QString::number(tab),     QString::number(empty),      name,
				   QString::number(edited),  QString::number(pressed),    QString::number(page),
				   QString::number(pages),   QString::number(noControls), patchName,
				   sourceField,              inputField,                  audioField,
				   QString::number(menu),    menuRows.join(QLatin1Char('\x1e')),
				   menuKinds,                QString::number(menuCursor),
				   QString::number(moreAbove * 2 + moreBelow), QString::number(canDelete),
				   confirmName};
	QString k = parts.join(QLatin1Char('\x1f'));
	if (tab == Mod)
		for (const ModRow &r : modRows)
			k += QStringLiteral("\x1e%1|%2|%3|%4|%5").arg(r.shape, r.rate).arg(rcpx::knobStep(r.dial)).arg(r.sync)
				     .arg(r.routes.join(QLatin1Char('|')));
	if (tab == Mod)
		k += QStringLiteral("\x1e") + bpm + QLatin1Char('|') + QString::number(rcpx::knobStep(bpmDial)) +
		     QLatin1Char('|') + QString::number(tapDown) + QLatin1Char('|') + QString::number(audioHooked);
	if (menu == Route) {
		k += QStringLiteral("\x1e%1|%2|%3|%4").arg(routeTitle, routeAmount, routeInfo).arg(routeSel);
		for (int a : routeAmt)
			k += QStringLiteral(",%1").arg(a);
	}
	return k;
}

QImage build(const Chrome &c)
{
	QImage im(rcpx::kHandheldW, rcpx::kHandheldH, QImage::Format_ARGB32);
	im.fill(kClear);
	drawShell(im);
	/* the shell's flat face (no shadow edge), so slots stay clear of the outline */
	QImage face = im.copy();
	drawSpeaker(im, face);
	drawBezel(im, c);
	drawScreen(im, c);
	drawDpad(im, c.pressed);
	drawAB(im, c.pressed);
	drawPills(im, c.pressed);
	return im;
}

void drawStrip(QImage &im, const Chrome &c)
{
	fill(im, kStrip, rcpx::kBezel);
	/* power LED (5x5 round), the RECUR wordmark in the Big font, then the source and the readout in Small,
	 * all on the wordmark's baseline */
	static const char *led = ".###." "#####" "#####" "#####" ".###.";
	const QRgb lc = c.ledOn ? rcpx::kLed : rcpx::kABShadow;
	for (int i = 0; i < 25; i++)
		if (led[i] == '#')
			put(im, 13 + i % 5, 13 + i / 5, lc);
	const QString mark = QStringLiteral("RECUR");
	rcpx::drawText(im, 21, 12, Font::Big, mark, rcpx::kBezelText);
	const int srcX = 21 + rcpx::textWidth(Font::Big, mark) + 5;
	const QString ro = rcpx::fold(c.readout);
	int roX = 148 - rcpx::textWidth(Font::Small, ro);
	textRight(im, 147, 14, Font::Small, ro, rcpx::kBezelText);
	/* the game controller, left of the readout: a pad in Dark green with Light buttons while connected,
	 * Lightest with Darkest buttons while it bends ('#' body, 'o' a button or the D-pad, ' ' clear) */
	if (c.pad) {
		static const char *glyph[kPadGlyphH] = {
			"  #######  ",
			" ######### ",
			"##o#####o##",
			"#ooo###o#o#",
			"##o#####o##",
			"###     ###",
		};
		const QRect r = padGlyphRect(c.readout);
		const QRgb body = c.pad == 2 ? g(rcpx::Lightest) : g(rcpx::Dark);
		const QRgb dot = c.pad == 2 ? g(rcpx::Darkest) : g(rcpx::Light);
		for (int y = 0; y < kPadGlyphH; y++)
			for (int x = 0; x < kPadGlyphW; x++)
				if (glyph[y][x] != ' ')
					put(im, r.left() + x, r.top() + y, glyph[y][x] == 'o' ? dot : body);
		roX = r.left();
		if (c.padText) { /* Select + Start handed it to Text Animation */
			const QString t = QStringLiteral("TEXT");
			roX = r.left() - 3 - rcpx::textWidth(Font::Small, t);
			rcpx::drawText(im, roX, 14, Font::Small, t, rcpx::kBezelText);
		}
	}
	if (roX - 5 > srcX)
		rcpx::drawText(im, srcX, 14, Font::Small, fit(Font::Small, c.source, roX - 5 - srcX), rcpx::kBezelText);
}

QRect stripRect() { return kStrip; }
QRect padGlyphRect(const QString &readout)
{
	const int roX = 148 - rcpx::textWidth(Font::Small, rcpx::fold(readout));
	return QRect(roX - 4 - kPadGlyphW, 13, kPadGlyphW, kPadGlyphH);
}
QRect screen() { return kScreen; }
QRect nameBar() { return kNameBar; }
/* six tabs 1 px apart across x 13..146, the screen's content width: each its name's width plus the
 * leftover shared out (the first ones take the odd pixels) */
QRect tabRect(int tab)
{
	static int x0[PageCount], w[PageCount];
	static bool made = false;
	if (!made) {
		int text = 0;
		for (int i = 0; i < PageCount; i++)
			text += rcpx::textWidth(Font::Small, QLatin1String(kTabNames[i]));
		const int spare = 134 - (PageCount - 1) - text;
		int x = kGridX;
		for (int i = 0; i < PageCount; i++) {
			w[i] = rcpx::textWidth(Font::Small, QLatin1String(kTabNames[i])) + spare / PageCount + (i < spare % PageCount);
			x0[i] = x;
			x += w[i] + 1;
		}
		made = true;
	}
	if (tab < 0 || tab >= PageCount)
		return QRect();
	return QRect(x0[tab], kTabsY, w[tab], kTabH);
}
QPoint cellPos(int index) { return QPoint(kGridX + kCellStepX * (index % 4), kGridY + kCellStepY * (index / 4)); }
QPoint glidePos() { return kGlide; }
QRect sourceFieldRect(bool empty) { return empty ? kEmptySourceField : kSourceField; }
QRect inputFieldRect() { return kInputField; }
QRect audioFieldRect() { return kAudioField; }
QPoint gainPos(int i) { return QPoint(kGridX + kCellStepX * i, kGainY); }
int menuRows() { return kMenuRows; }
int menuArrowX() { return kMenuRow.left() + kMenuRowWArrows; }
QRect menuRow(int i) { return kMenuRow.translated(0, i * kMenuRowH); }

/* MOD: four 19 px rows from y 47 (a dotted rule between), the BPM row at the bottom */
QRect modRow(int i) { return QRect(13, 47 + 20 * i, 134, 19); }
QRect modShapeRect(int i) { return QRect(21, modRow(i).top() + 3, 19, 13); }
QRect modRateRect(int i) { return QRect(42, modRow(i).top() + 3, 36, 13); }
QRect modSyncRect(int i) { return QRect(80, modRow(i).top() + 3, 9, 13); }
QRect modScopeRect(int i) { return QRect(91, modRow(i).top() + 1, 22, 17); }
QRect modScopeInner(int i) { return modScopeRect(i).adjusted(1, 1, -1, -1); }
QRect modRouteRect(int i, int line) { return QRect(114, modRow(i).top() + 3 + 7 * line, 33, 7); }
QRect modBpmRect() { return QRect(13, 128, 49, 13); }
QRect modTapRect() { return QRect(122, 129, 25, 12); }
QRect modBeatRect() { return QRect(117, 133, 3, 3); }
/* between the BPM and the beat lamp: a letter centred in 5 px, a 2 px gap, a 5x13 frame; 13 px a meter */
QRect modMeterRect(int i) { return QRect(70 + 13 * i, 128, 5, kMeterRows + 2); }
QRect modMeterInner(int i) { return modMeterRect(i).adjusted(1, 1, -1, -1); }

/* two rows of four 23x13 source cells, 27 apart; both end at x 145 */
QRect routeLfoRect(int i) { return QRect(41 + 27 * (i % 4), i < 4 ? 38 : 56, 23, 13); }
QRect routeClearRect() { return QRect(66, 110, 37, 13); }
QPoint routeKnobPos() { return QPoint(22, 76); }

QRect buttonRect(int btn)
{
	switch (btn) {
	case Up: return QRect(kDpadC.x() - 5, kDpadC.y() - 15, 10, 10);
	case Down: return QRect(kDpadC.x() - 5, kDpadC.y() + 5, 10, 10);
	case Left: return QRect(kDpadC.x() - 15, kDpadC.y() - 5, 10, 10);
	case Right: return QRect(kDpadC.x() + 5, kDpadC.y() - 5, 10, 10);
	case A: return QRect(kACentre.x() - kABRadius, kACentre.y() - kABRadius, 2 * kABRadius + 1, 2 * kABRadius + 1);
	case B: return QRect(kBCentre.x() - kABRadius, kBCentre.y() - kABRadius, 2 * kABRadius + 1, 2 * kABRadius + 1);
	case Select: return QRect(kSelectC.x() - 9, kSelectC.y() - 5, 18, 10);
	case Start: return QRect(kStartC.x() - 9, kStartC.y() - 5, 18, 10);
	default: return QRect();
	}
}

/* ------------------------------------------------------------------------------------------------ PAD */

namespace {

const QRect kPadArea(13, 46, 134, 95); /* under the tabs to the screen's bottom row */
const QRect kPadL2(14, 47, 30, 9), kPadR2(116, 47, 30, 9);
const QRect kPadL(14, 57, 30, 9), kPadR(116, 57, 30, 9);
const QRect kPadBody(15, 68, 130, 63); /* the controller's outline, behind the rest */
const QPoint kPadDpad(30, 83); /* arms 7 wide, 21 across */
const QPoint kPadFace[4] = {QPoint(136, 86), QPoint(124, 98), QPoint(124, 74), QPoint(112, 86)}; /* A B X Y */
constexpr int kPadFaceR = 8;
const char *const kPadFaceText[4] = {"TAP", "REV", "FRZ", "HUE"};
const QPoint kPadSelect(64, 82), kPadStart(88, 82);
const QPoint kPadStick[2] = {QPoint(58, 110), QPoint(103, 110)};
constexpr int kPadWell = 9;

QRect dpadArm(int c)
{
	switch (c) {
	case rcpad::Up: return QRect(kPadDpad.x() - 3, kPadDpad.y() - 10, 7, 7);
	case rcpad::Down: return QRect(kPadDpad.x() - 3, kPadDpad.y() + 4, 7, 7);
	case rcpad::Left: return QRect(kPadDpad.x() - 10, kPadDpad.y() - 3, 7, 7);
	default: return QRect(kPadDpad.x() + 4, kPadDpad.y() - 3, 7, 7);
	}
}

QRect pill(QPoint c)
{
	return QRect(c.x() - 5, c.y() - 2, 11, 5);
}

/* a box with its corners off: the face buttons, bumpers and pills */
void roundBox(QImage &im, const QRect &r, QRgb body, QRgb edge)
{
	fill(im, r, body);
	frame(im, r, edge);
	for (QPoint c : {r.topLeft(), r.topRight(), r.bottomLeft(), r.bottomRight()})
		put(im, c.x(), c.y(), g(rcpx::Lightest));
}

/* a trigger: its frame, filled from the outer edge as far as it is pulled, the name over it */
void trigger(QImage &im, const QRect &r, float v, bool held, bool fromRight, const char *name)
{
	frame(im, r, g(rcpx::Darkest));
	const QRect in = r.adjusted(1, 1, -1, -1);
	const int w = (int)std::lround(std::clamp(v, 0.0f, 1.0f) * in.width());
	fill(im, in, g(rcpx::Lightest));
	if (w > 0)
		fill(im, fromRight ? QRect(in.right() - w + 1, in.top(), w, in.height()) : QRect(in.left(), in.top(), w, in.height()),
		     g(held ? rcpx::Dark : rcpx::Light));
	textCentred(im, r, r.top() + 2, Font::Small, QLatin1String(name), g(held ? rcpx::Lightest : rcpx::Darkest));
}

} // namespace

QString PadPage::key() const
{
	return QStringLiteral("%1|%2|%3|%4|%5|%6|%7|%8|%9")
		.arg(view.held)
		.arg(QString::number(view.lx) + QLatin1Char(',') + QString::number(view.ly) + QLatin1Char(',') + QString::number(view.rx) +
		     QLatin1Char(',') + QString::number(view.ry))
		.arg(QString::number(view.l2) + QLatin1Char(',') + QString::number(view.r2))
		.arg(connected * 2 + frozen + 4 * text)
		.arg(padName)
		.arg(pair)
		.arg(pairUp, pairSide, footer);
}

QRect padArea() { return kPadArea; }
QPoint padStickCentre(int stick) { return kPadStick[stick == rcpad::RStick ? 1 : 0]; }

QImage buildPad(const PadPage &p)
{
	QImage im(rcpx::kHandheldW, rcpx::kHandheldH, QImage::Format_ARGB32);
	im.fill(kClear);
	fill(im, kPadArea, g(rcpx::Lightest));
	const unsigned h = p.view.held;
	auto on = [h](int c) { return (h & rcpad::bit(c)) != 0; };
	const QRgb ink = g(rcpx::Darkest), paper = g(rcpx::Lightest);

	/* the controller's outline: a rounded body, its grips a little lower at each end */
	for (int y = kPadBody.top(); y <= kPadBody.bottom(); y++)
		for (int x = kPadBody.left(); x <= kPadBody.right(); x++) {
			auto in = [&](int px, int py) {
				const QRect top(kPadBody.left(), kPadBody.top(), kPadBody.width(), kPadBody.height() - 12);
				const QRect gl(kPadBody.left(), kPadBody.top() + 20, 44, kPadBody.height() - 20);
				const QRect gr(kPadBody.right() - 43, kPadBody.top() + 20, 44, kPadBody.height() - 20);
				return inRound(top, 12, 12, 8, 8, px, py) || inRound(gl, 8, 8, 16, 16, px, py) || inRound(gr, 8, 8, 16, 16, px, py);
			};
			if (in(x, y) && (!in(x - 1, y) || !in(x + 1, y) || !in(x, y - 1) || !in(x, y + 1)))
				put(im, x, y, g(rcpx::Light));
		}

	/* shoulders: triggers above bumpers, each side */
	/* text mode (Select + Start): every label says what it does to Text Animation */
	trigger(im, kPadL2, p.view.l2, on(rcpad::L2), false, p.text ? "ECHO" : "SMEAR");
	trigger(im, kPadR2, p.view.r2, on(rcpad::R2), true, "FLASH");
	for (int c : {(int)rcpad::L, (int)rcpad::R}) {
		const QRect r = c == rcpad::L ? kPadL : kPadR;
		roundBox(im, r, on(c) ? ink : paper, ink);
		textCentred(im, r, r.top() + 2, Font::Small, c == rcpad::L ? (p.text ? QStringLiteral("◀LINE") : QStringLiteral("◀VARY"))
						: (p.text ? QStringLiteral("LINE▶") : QStringLiteral("VARY▶")),
			    on(c) ? paper : ink);
	}
	/* between them: the controller and the freeze */
	const QRect mid(kPadL.right() + 3, kPadL2.top(), kPadR.left() - kPadL.right() - 5, 18);
	textCentred(im, mid, mid.top() + 2, Font::Small, p.connected ? p.padName : QStringLiteral("NO PAD"), g(rcpx::Dark));
	if (p.text)
		textCentred(im, mid, mid.top() + 12, Font::Small, QStringLiteral("PLAYING TEXT"), ink);
	else if (p.frozen)
		textCentred(im, mid, mid.top() + 12, Font::Small, QStringLiteral("FROZEN"), ink);

	/* the D-pad: a cross, the held arm darkest; what it does underneath */
	fill(im, QRect(kPadDpad.x() - 10, kPadDpad.y() - 3, 21, 7), g(rcpx::Dark));
	fill(im, QRect(kPadDpad.x() - 3, kPadDpad.y() - 10, 7, 21), g(rcpx::Dark));
	for (int c = rcpad::Up; c <= rcpad::Right; c++) {
		const QRect r = dpadArm(c);
		if (on(c))
			fill(im, r, ink);
		static const char *const arrow[4] = {"▲", "▼", "◀", "▶"};
		const QString a = QString::fromUtf8(arrow[c - rcpad::Up]);
		rcpx::drawText(im, r.left() + 2, r.top() + (c == rcpad::Up ? 0 : c == rcpad::Down ? 0 : 1), Font::Small, a,
			       on(c) ? paper : g(rcpx::Lightest));
	}
	rcpx::drawText(im, 17, 97, Font::Small, QStringLiteral("◀▶STYLE"), g(rcpx::Dark));
	rcpx::drawText(im, 17, 103, Font::Small, p.text ? QStringLiteral("▲▼PRESET") : QStringLiteral("▲▼PAIR %1").arg(p.pair + 1),
		       g(rcpx::Dark));

	/* SELECT and START, what they do underneath */
	for (int c : {(int)rcpad::Select, (int)rcpad::Start}) {
		const QPoint at = c == rcpad::Select ? kPadSelect : kPadStart;
		roundBox(im, pill(at), on(c) ? ink : g(rcpx::Dark), on(c) ? ink : g(rcpx::Dark));
		const QString t = c == rcpad::Select ? (p.text ? QStringLiteral("ANY") : QStringLiteral("SHUF"))
						     : (p.text ? QStringLiteral("AUTO") : QStringLiteral("KEEP"));
		rcpx::drawText(im, at.x() - rcpx::textWidth(Font::Small, t) / 2, at.y() + 5, Font::Small, t, g(rcpx::Dark));
	}

	/* the face buttons, named by what they do; X stays half-lit while the picture is frozen */
	for (int i = 0; i < 4; i++) {
		const QPoint c = kPadFace[i];
		const bool down = on(rcpad::A + i);
		const bool lit = i == 2 && p.frozen && !p.text && !down;
		disc(im, c, kPadFaceR, ink);
		disc(im, c, kPadFaceR - 1, down ? ink : lit ? g(rcpx::Light) : paper);
		static const char *const textFace[4] = {"DRP", "HID", "HLD", "HUE"};
		const QString t = QLatin1String(p.text ? textFace[i] : kPadFaceText[i]);
		rcpx::drawText(im, c.x() - rcpx::textWidth(Font::Small, t) / 2, c.y() - 2, Font::Small, t, down ? paper : ink);
	}

	/* the sticks: a well, its centre cross, the dot where the stick is (the well fills while clicked) */
	for (int s = 0; s < 2; s++) {
		const QPoint c = kPadStick[s];
		const bool click = on(s ? rcpad::RStick : rcpad::LStick);
		disc(im, c, kPadWell, ink);
		disc(im, c, kPadWell - 1, click ? g(rcpx::Light) : paper);
		put(im, c.x(), c.y() - 4, g(rcpx::Light));
		put(im, c.x(), c.y() + 3, g(rcpx::Light));
		put(im, c.x() - 4, c.y(), g(rcpx::Light));
		put(im, c.x() + 3, c.y(), g(rcpx::Light));
		const float x = s ? p.view.rx : p.view.lx, y = s ? p.view.ry : p.view.ly;
		const float len = std::hypot(x, y), k = len > 1.0f ? 1.0f / len : 1.0f;
		const QPoint dot(c.x() + (int)std::lround(x * k * kPadTravel), c.y() - (int)std::lround(y * k * kPadTravel));
		disc(im, dot, 3, ink);
		const QString label = p.text ? (s ? QStringLiteral("HUE/TWIST") : QStringLiteral("TURN/TILT"))
				      : s ? rcpx::fitWidth(Font::Small, p.pairUp, 16, false) + QLatin1Char('/') +
						 rcpx::fitWidth(Font::Small, p.pairSide, 16, false)
					: QStringLiteral("ZOOM/TURN");
		const QRect lr(c.x() - 19, c.y() + kPadWell + 3, 39, 6);
		textCentred(im, lr, lr.top(), Font::Small, label, g(rcpx::Dark));
	}

	/* the footer: what the last control touched does */
	rcpx::drawText(im, kScreen.left() + 2, kFooterY, Font::Small, fit(Font::Small, p.footer, kScreen.width() - 4), ink);
	return im.copy(kPadArea);
}

int padHit(QPoint lp)
{
	if (!kPadArea.contains(lp))
		return -1;
	if (kPadL2.contains(lp))
		return rcpad::L2;
	if (kPadR2.contains(lp))
		return rcpad::R2;
	if (kPadL.contains(lp))
		return rcpad::L;
	if (kPadR.contains(lp))
		return rcpad::R;
	for (int c = rcpad::Up; c <= rcpad::Right; c++)
		if (dpadArm(c).adjusted(-1, -1, 1, 1).contains(lp))
			return c;
	for (int i = 0; i < 4; i++) {
		const QPoint d = lp - kPadFace[i];
		if (d.x() * d.x() + d.y() * d.y() <= (kPadFaceR + 1) * (kPadFaceR + 1))
			return rcpad::A + i;
	}
	if (pill(kPadSelect).adjusted(-2, -3, 2, 3).contains(lp))
		return rcpad::Select;
	if (pill(kPadStart).adjusted(-2, -3, 2, 3).contains(lp))
		return rcpad::Start;
	for (int s = 0; s < 2; s++) {
		const QPoint d = lp - kPadStick[s];
		if (d.x() * d.x() + d.y() * d.y() <= (kPadWell + 1) * (kPadWell + 1))
			return s ? rcpad::RStick : rcpad::LStick;
	}
	return -1;
}

} // namespace rchh
