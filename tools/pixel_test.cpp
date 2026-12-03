/* pixel_test — checks the pixel kit (src/dock/rc_pixel.*): glyph coverage, folding, wrapping, sprites,
 * integer scale, crisp blit; and the panel's repaint economy under LFO routes (the animation timer runs
 * only while something on screen moves, and repaints only that). Writes <out>/fonts.png (both fonts, x4).
 *   QT_QPA_PLATFORM=offscreen pixel_test [out dir] [dock fixtures dir]
 */
#include "dock/rc_panel.h"
#include "dock/rc_pixel.h"

#include <QtCore/QDir>
#include <QtCore/QElapsedTimer>
#include <QtCore/QFile>
#include <QtCore/QJsonDocument>
#include <QtCore/QJsonObject>
#include <QtGui/QMouseEvent>
#include <QtWidgets/QApplication>

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <set>

using namespace rcpx;

namespace {

int g_fail = 0;

void check(bool ok, const char *name, const QString &why = QString())
{
	if (ok) {
		std::printf("PASS %s\n", name);
	} else {
		std::printf("FAIL %s: %s\n", name, qPrintable(why));
		g_fail++;
	}
}

const QString kSet = QStringLiteral("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 .,:;!?-+/()'\"#%&*<>=_[]•▶◀▲▼");

QImage render(Font f, QChar c)
{
	QImage im(8, 9, QImage::Format_ARGB32);
	im.fill(Qt::transparent);
	drawText(im, 1, 1, f, QString(c), 0xffffffff);
	return im;
}

void glyphCoverage()
{
	QString why;
	for (Font f : {Font::Small, Font::Big})
		for (QChar c : kSet) {
			if (!hasGlyph(f, c)) {
				why += QString("missing %1 ").arg(c);
				continue;
			}
			if (c == QLatin1Char(' '))
				continue;
			if (render(f, c) == [] { QImage e(8, 9, QImage::Format_ARGB32); e.fill(Qt::transparent); return e; }())
				why += QString("blank %1 ").arg(c);
		}
	check(why.isEmpty(), "glyph_coverage", why);
}

void glyphsDistinct()
{
	QString why;
	for (int fi = 0; fi < 2; fi++) {
		const Font f = fi ? Font::Big : Font::Small;
		for (int i = 0; i < kSet.size(); i++)
			for (int j = i + 1; j < kSet.size(); j++)
				if (render(f, kSet[i]) == render(f, kSet[j]))
					why += QString("%1: %2=%3 ").arg(fi).arg(kSet[i]).arg(kSet[j]);
	}
	check(why.isEmpty(), "glyphs_distinct", why);
}

void foldAndWrap()
{
	check(fold(QString::fromUtf8("Kali \xe2\x80\x94 Deep Tunnel")) == "KALI - DEEP TUNNEL", "fold_emdash");
	check(fold(QString::fromUtf8("\xc3\xa9")) == "E", "fold_accent");
	check(fold(QString::fromUtf8("\xe2\x98\x83")) == "?", "fold_unknown");
	check(fold(QString::fromUtf8("a\xc2\xb7" "b")) == QString("A•B"), "fold_middot");

	/* the dock's label width: 30 px, so labels centred in 32 px cells 34 apart never touch */
	const int lw = 30;
	const QString in = "TRAIL HUE DRIFT";
	QStringList w = wrap(Font::Small, "Trail Hue Drift", lw, 2);
	bool ok = w.size() <= 2 && !w.isEmpty();
	for (const QString &l : w)
		ok = ok && textWidth(Font::Small, l) <= lw;
	QString joined = w.join(' ');
	ok = ok && in.startsWith(joined);
	check(ok, "wrap_words", w.join('|'));
	/* a whole word dropped leaves no '.' (it would read as an abbreviation: "TRAIL HUE.") */
	check(w == QStringList({"TRAIL", "HUE"}), "wrap_drop_word_no_dot", w.join('|'));

	w = wrap(Font::Small, "Supercalifragilistic", lw, 2);
	ok = w.size() == 2 && w[1].endsWith('.');
	for (const QString &l : w)
		ok = ok && textWidth(Font::Small, l) <= lw;
	QString j2 = w.join(QString());
	j2.chop(1);
	ok = ok && QString("SUPERCALIFRAGILISTIC").startsWith(j2);
	check(ok, "wrap_hard_split", w.join('|'));

	/* a word one line too long splits near its middle, only when it must, and loses nothing */
	w = wrap(Font::Small, "Symmetry", lw, 2);
	ok = w.size() == 2 && w.join(QString()) == "SYMMETRY" &&
	     std::abs(textWidth(Font::Small, w[0]) - textWidth(Font::Small, w[1])) <= 8;
	for (const QString &l : w)
		ok = ok && textWidth(Font::Small, l) <= lw;
	check(ok, "wrap_split_balanced", w.join('|'));
	w = wrap(Font::Small, "Ring Orbit", lw, 2);
	check(w == QStringList({"RING", "ORBIT"}), "wrap_prefers_word_breaks", w.join('|'));
	/* M and W are wider: wrap budgets by pixels, not characters */
	w = wrap(Font::Small, "MMMMMMM", lw, 2);
	ok = w.size() == 2;
	for (const QString &l : w)
		ok = ok && textWidth(Font::Small, l) <= lw;
	check(ok, "wrap_budgets_pixels", w.join('|'));
}

void textWidths()
{
	check(textWidth(Font::Small, "AB") == 7, "text_width_small");
	check(textWidth(Font::Big, "AB") == 11, "text_width_big");
	check(textWidth(Font::Small, "") == 0, "text_width_empty");
	/* Small M and W are 5 px wide (3 px read as N and H); everything else keeps the 4 px advance */
	check(textWidth(Font::Small, "M") == 5 && textWidth(Font::Small, "W") == 5 && textWidth(Font::Small, "MW") == 11 &&
		      textWidth(Font::Small, "AM") == 9 && textWidth(Font::Small, "0.7MS") == 21,
	      "text_width_m_w", QString("%1 %2 %3").arg(textWidth(Font::Small, "M")).arg(textWidth(Font::Small, "MW"))
				 .arg(textWidth(Font::Small, "0.7MS")));
	QImage im(16, 6, QImage::Format_ARGB32);
	im.fill(Qt::transparent);
	drawText(im, 0, 0, Font::Small, "MA", 0xffffffff);
	bool mOk = qAlpha(im.pixel(4, 0)) && !qAlpha(im.pixel(5, 0)) && qAlpha(im.pixel(6, 1)) && !qAlpha(im.pixel(9, 0));
	check(mOk, "draw_text_m_advance");
	QImage n = render(Font::Small, 'N'), m = render(Font::Small, 'M'), h = render(Font::Small, 'H'), ww = render(Font::Small, 'W');
	check(n != m && h != ww, "small_m_w_distinct");
}

void knobs()
{
	check(knobStep(0) == 0 && knobStep(1) == 31 && knobStep(-3) == 0 && knobStep(7) == 31, "knob_step_clamp");
	const int mid = knobStep(0.5);
	check(mid >= 15 && mid <= 16, "knob_step_mid");
	check(knobSprite(0, false) != knobSprite(31, false), "knob_sprites_differ");
	check(&knobSprite(7, false) == &knobSprite(7, false), "knob_cached");
	check(&knobSprite(7, false) != &knobSprite(7, true), "knob_dim_separate");
	QString why;
	std::set<QRgb> ok = {shade(Darkest), shade(Dark), shade(Light), shade(Lightest)};
	std::set<QRgb> dimOk = {shade(Dark), shade(Light)};
	for (int d = 0; d < 2; d++)
		for (int s = 0; s < 32; s++) {
			const QImage &im = knobSprite(s, d);
			if (im.size() != QSize(kFaceSize, kFaceSize))
				why += "size ";
			for (int y = 0; y < im.height(); y++)
				for (int x = 0; x < im.width(); x++) {
					const QRgb p = im.pixel(x, y);
					if (qAlpha(p) == 0)
						continue;
					if (!ok.count(p) || (d && !dimOk.count(p)))
						why += QString("bad px %1,%2 step %3 dim %4 ").arg(x).arg(y).arg(s).arg(d);
				}
		}
	check(why.isEmpty(), "knob_palette", why.left(200));

	/* the value ring (radius ~9 round the disc's centre): lit = Darkest (dimmed: Dark), unlit = Light for
	 * both; never Lightest, the screen's own colour */
	auto ringColours = [](const QImage &im) {
		std::set<QRgb> out;
		for (int y = 0; y < im.height(); y++)
			for (int x = 0; x < im.width(); x++) {
				const double d = std::hypot(x + 0.5 - 10.5, y + 0.5 - 10.5);
				if (d > 7.5 && qAlpha(im.pixel(x, y)))
					out.insert(im.pixel(x, y));
			}
		return out;
	};
	const auto full = ringColours(knobSprite(31, false)), fullDim = ringColours(knobSprite(31, true));
	const auto zero = ringColours(knobSprite(0, false)), zeroDim = ringColours(knobSprite(0, true));
	const auto half = ringColours(knobSprite(16, false));
	check(full == std::set<QRgb>{shade(Darkest)} && fullDim == std::set<QRgb>{shade(Dark)} &&
		      zero == std::set<QRgb>{shade(Light)} && zeroDim == std::set<QRgb>{shade(Light)} &&
		      half == std::set<QRgb>({shade(Darkest), shade(Light)}),
	      "knob_ring_lit_colour");
	/* the ring reads the value: more steps, more lit pixels */
	auto lit = [](int step) {
		int n = 0;
		const QImage &im = knobSprite(step, false);
		for (int y = 0; y < im.height(); y++)
			for (int x = 0; x < im.width(); x++)
				if (std::hypot(x + 0.5 - 10.5, y + 0.5 - 10.5) > 7.5 && im.pixel(x, y) == shade(Darkest))
					n++;
		return n;
	};
	bool mono = lit(0) == 0;
	for (int st = 1; st < 32; st++)
		mono = mono && lit(st) >= lit(st - 1);
	check(mono && lit(31) > 30, "knob_ring_reads_value", QString::number(lit(31)));
	check(switchSprite(true, false) != switchSprite(false, false) && switchSprite(true, true) != switchSprite(false, true),
	      "switch_sprites");
	check(&switchSprite(true, false) == &switchSprite(true, false), "switch_cached");
}

void scale()
{
	check(scaleFor({320, 600}) == 2 && scaleFor({480, 900}) == 3 && scaleFor({700, 2000}) == 4 &&
		      scaleFor({480, 300}) == 1 && scaleFor({100, 100}) == 1 && scaleFor({0, 0}) == 1,
	      "scale_for");
}

void blitCrisp()
{
	QImage src(2, 1, QImage::Format_ARGB32);
	src.setPixel(0, 0, shade(Darkest));
	src.setPixel(1, 0, shade(Lightest));
	QImage dst(6, 3, QImage::Format_ARGB32);
	dst.fill(Qt::black);
	{
		QPainter p(&dst);
		blit(p, src, QPoint(0, 0), 3);
	}
	bool ok = true;
	for (int y = 0; y < 3; y++)
		for (int x = 0; x < 6; x++)
			ok = ok && dst.pixel(x, y) == (x < 3 ? shade(Darkest) : shade(Lightest));
	check(ok, "blit_crisp");
}

void writeFonts(const QString &out)
{
	QDir().mkpath(out);
	const int cols = 16;
	const int rows = (kSet.size() + cols - 1) / cols;
	QImage im(cols * 8 + 2, rows * 22 + 2, QImage::Format_ARGB32);
	im.fill(shade(Light));
	for (int i = 0; i < kSet.size(); i++) {
		const int x = 2 + (i % cols) * 8, y = 2 + (i / cols) * 22;
		drawText(im, x, y, Font::Small, QString(kSet[i]), shade(Darkest));
		drawText(im, x, y + 8, Font::Big, QString(kSet[i]), shade(Darkest));
	}
	const QString line = "THE QUICK BROWN FOX JUMPS 0123456789 <>=+-";
	QImage wide(im.width() > 200 ? im.width() : 200, im.height() + 24, QImage::Format_ARGB32);
	wide.fill(shade(Light));
	for (int y = 0; y < im.height(); y++)
		for (int x = 0; x < im.width(); x++)
			wide.setPixel(x, y, im.pixel(x, y));
	drawText(wide, 2, im.height() + 2, Font::Small, line, shade(Darkest));
	drawText(wide, 2, im.height() + 10, Font::Big, line.left(30), shade(Darkest));
	QImage big(wide.width() * 4, wide.height() * 4, QImage::Format_ARGB32);
	{
		QPainter p(&big);
		blit(p, wide, QPoint(0, 0), 4);
	}
	const bool ok = big.save(out + "/fonts.png");
	check(ok, "fonts_png", out);
}

/* ------------------------------------------------------------------------------- panel: LFO animation */

void pump(int ms)
{
	QElapsedTimer t;
	t.start();
	while (t.elapsed() < ms)
		QApplication::processEvents(QEventLoop::AllEvents, 10);
}

/* the fixture with only the given routes (key -> amount); every other mod.* value dropped */
QByteArray withRoutes(const QByteArray &json, const QHash<QString, double> &routes)
{
	QJsonObject o = QJsonDocument::fromJson(json).object();
	QJsonObject v = o.value(QLatin1String("values")).toObject();
	for (const QString &k : v.keys())
		if (k.startsWith(QLatin1String("mod.")))
			v.remove(k);
	QJsonObject eff;
	for (auto it = routes.cbegin(); it != routes.cend(); ++it) {
		v[it.key()] = it.value();
		const QString target = it.key().section(QLatin1Char('.'), 2);
		eff[target] = v.value(target).toDouble();
	}
	o[QLatin1String("values")] = v;
	o[QLatin1String("effective")] = eff;
	return QJsonDocument(o).toJson();
}

void rightClick(QWidget *w)
{
	const QPointF c(w->width() / 2.0, w->height() / 4.0);
	QMouseEvent press(QEvent::MouseButtonPress, c, w->mapToGlobal(c), Qt::RightButton, Qt::RightButton, Qt::NoModifier);
	QApplication::sendEvent(w, &press);
	QMouseEvent rel(QEvent::MouseButtonRelease, c, w->mapToGlobal(c), Qt::RightButton, Qt::NoButton, Qt::NoModifier);
	QApplication::sendEvent(w, &rel);
}

void panelAnimation(const QByteArray &mod)
{
	using P = RcPanel;
	/* five pages: ▲ ▼ visit FDBK MACRO PATCH MOD SETUP and wrap */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(withRoutes(mod, {}));
		QList<int> down, up;
		for (int i = 0; i < 5; i++) {
			p.press(P::BtnDown);
			down << p.tab();
		}
		for (int i = 0; i < 5; i++) {
			p.press(P::BtnUp);
			up << p.tab();
		}
		check(down == QList<int>({P::TabMacros, P::TabPatch, P::TabMod, P::TabSetup, P::TabFeedback}) &&
			      up == QList<int>({P::TabSetup, P::TabMod, P::TabPatch, P::TabMacros, P::TabFeedback}),
		      "five_tabs_cycle");
	}
	/* no routes, FDBK: no timer, nothing painted for a second */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(withRoutes(mod, {}));
		p.setTab(P::TabFeedback);
		pump(100);
		p.resetPainted();
		const bool idle0 = !p.animating();
		pump(1000);
		check(idle0 && !p.animating() && p.painted().isEmpty(), "idle_no_routes_no_timer",
		      QString("timer %1 painted %2").arg(p.animating()).arg(p.painted().boundingRect().width()));
		/* MOD runs the scopes; leaving it (no routes) stops again; hidden never runs */
		p.setTab(P::TabMod);
		const bool onMod = p.animating();
		p.setTab(P::TabFeedback);
		const bool off = !p.animating();
		p.setTab(P::TabMod);
		p.hide();
		const bool hidden = !p.animating();
		check(onMod && off && hidden, "mod_page_timer_only_while_shown",
		      QString("%1 %2 %3").arg(onMod).arg(off).arg(hidden));
	}
	/* zoom routed: the timer runs on FDBK and repaints the zoom knob only */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(withRoutes(mod, {{QStringLiteral("mod.2.zoom"), 0.8}}));
		p.setTab(P::TabFeedback);
		pump(100);
		RcControl *zoom = p.control(QStringLiteral("zoom"));
		RcControl *rot = p.control(QStringLiteral("rotate"));
		const int z0 = zoom ? zoom->paints() : 0, r0 = rot ? rot->paints() : 0;
		p.resetPainted();
		pump(1000);
		const QRegion painted = p.painted();
		const bool inside = zoom && QRegion(zoom->geometry()).united(painted) == QRegion(zoom->geometry());
		check(p.animating() && zoom && zoom->paints() > z0 && rot && rot->paints() == r0 && inside,
		      "routed_knob_animates_alone",
		      QString("timer %1 zoom +%2 rotate +%3 inside %4").arg(p.animating()).arg(zoom ? zoom->paints() - z0 : -1)
			      .arg(rot ? rot->paints() - r0 : -1).arg(inside));
		/* on MACRO (nothing routed there) the timer stops */
		p.setTab(P::TabMacros);
		check(!p.animating(), "timer_stops_without_routed_knob_shown");
	}
	/* right-click: a routable knob opens the route popup; a toggle opens nothing */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(withRoutes(mod, {}));
		p.setTab(P::TabPatch);
		pump(20);
		RcControl *toggle = p.control(QStringLiteral("u.thirdRing"));
		if (toggle)
			rightClick(toggle);
		const bool none = toggle && p.routeKey().isEmpty() && p.menu() == P::MenuNone;
		RcControl *orbit = p.control(QStringLiteral("u.orbit"));
		if (orbit)
			rightClick(orbit);
		const bool opened = orbit && p.routeKey() == QLatin1String("u.orbit") && p.menu() == P::MenuRoute;
		check(none, "right_click_toggle_opens_nothing");
		check(opened, "right_click_knob_opens_route", p.routeKey());
	}
}

} // namespace

int main(int argc, char **argv)
{
	QApplication app(argc, argv);
	const QString out = argc > 1 ? QString::fromLocal8Bit(argv[1]) : QStringLiteral("pixel_test_png");
	const QString fixtures = argc > 2 ? QString::fromLocal8Bit(argv[2]) : QStringLiteral("tools/dock_fixtures");
	glyphCoverage();
	glyphsDistinct();
	foldAndWrap();
	textWidths();
	knobs();
	scale();
	blitCrisp();
	writeFonts(out);
	QFile mf(fixtures + QStringLiteral("/mod.json"));
	const QByteArray mod = mf.open(QIODevice::ReadOnly) ? mf.readAll() : QByteArray();
	check(!mod.isEmpty(), "mod_fixture_found", fixtures);
	if (!mod.isEmpty())
		panelAnimation(mod);
	std::printf("%s\n", g_fail ? "FAILED" : "ALL PASSED");
	return g_fail ? 1 : 0;
}
