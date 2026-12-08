/* pixel_test — checks the pixel kit (src/dock/rc_pixel.*): glyph coverage, folding, wrapping, sprites,
 * integer scale, crisp blit; and the panel's repaint economy under LFO routes (the animation timer runs
 * only while something on screen moves, and repaints only that), and the game controller's feedback (pad glyph,
 * FRZ, the right stick's macro pair, bends as second ticks; fixture pad.json), and audio's economy (the meters and
 * audio-routed knobs repaint only on a state that moved them, never on a timer; fixture audio.json). Writes <out>/fonts.png (both fonts,
 * x4), <out>/pad_strip.png (the bezel strip: no pad / pad / pad lit, x4), <out>/pad_macro.png (MACRO, x2) and
 * <out>/audio_meters.png (MOD's meters, x4 over the panel's scale).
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
	/* six pages: ▲ ▼ visit FDBK MACRO PATCH MOD PAD SETUP and wrap */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(withRoutes(mod, {}));
		QList<int> down, up;
		for (int i = 0; i < 6; i++) {
			p.press(P::BtnDown);
			down << p.tab();
		}
		for (int i = 0; i < 6; i++) {
			p.press(P::BtnUp);
			up << p.tab();
		}
		check(down == QList<int>({P::TabMacros, P::TabPatch, P::TabMod, P::TabPad, P::TabSetup, P::TabFeedback}) &&
			      up == QList<int>({P::TabSetup, P::TabPad, P::TabMod, P::TabPatch, P::TabMacros, P::TabFeedback}),
		      "six_tabs_cycle");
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


/* ------------------------------------------------------------------------------- panel: game controller */

/* pad.json with its "pad" object replaced (bend: key -> value) */
QByteArray withPad(const QByteArray &json, const QHash<QString, double> &bend, bool frozen, int pair)
{
	QJsonObject o = QJsonDocument::fromJson(withRoutes(json, {})).object();
	QJsonObject b;
	for (auto it = bend.cbegin(); it != bend.cend(); ++it)
		b[it.key()] = it.value();
	QJsonObject pad;
	pad[QLatin1String("bend")] = b;
	pad[QLatin1String("frozen")] = frozen;
	pad[QLatin1String("pair")] = pair;
	pad[QLatin1String("kick")] = 0.0;
	o[QLatin1String("pad")] = pad;
	return QJsonDocument(o).toJson();
}

/* the bezel strip as painted, at logical resolution */
QImage stripImage(RcPanel &p)
{
	const QImage all = p.grab().toImage().convertToFormat(QImage::Format_ARGB32);
	const QRect r = p.stripRect();
	const int s = p.scale();
	QImage out(r.width() / s, r.height() / s, QImage::Format_ARGB32);
	for (int y = 0; y < out.height(); y++)
		for (int x = 0; x < out.width(); x++)
			out.setPixel(x, y, all.pixel(r.left() + x * s, r.top() + y * s));
	return out;
}

int countColour(const QImage &im, QRgb c)
{
	int n = 0;
	for (int y = 0; y < im.height(); y++)
		for (int x = 0; x < im.width(); x++)
			n += im.pixel(x, y) == c;
	return n;
}

void savePng(const QImage &im, int s, const QString &path)
{
	QImage big(im.width() * s, im.height() * s, QImage::Format_ARGB32);
	{
		QPainter p(&big);
		blit(p, im, QPoint(0, 0), s);
	}
	check(big.save(path), "pad_png_written", path);
}

void panelPad(const QByteArray &pad, const QString &out)
{
	using P = RcPanel;
	/* the glyph: absent with no pad, drawn (Dark) when one is connected, lit (Lightest) while it bends */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(withPad(pad, {}, false, 0));
		pump(20);
		const QImage none = stripImage(p);
		p.setPad(true, false);
		pump(20);
		const QImage conn = stripImage(p);
		const bool connLit = p.padLit();
		p.setPad(true, true);
		pump(20);
		const QImage lit = stripImage(p);
		const QRgb dark = shade(Dark), lightest = shade(Lightest);
		check(countColour(none, dark) == 0 && countColour(none, lightest) == 0, "pad_glyph_absent_without_pad");
		check(countColour(conn, dark) > 10 && countColour(conn, lightest) == 0 && !connLit, "pad_glyph_connected",
		      QString("dark %1 lightest %2").arg(countColour(conn, dark)).arg(countColour(conn, lightest)));
		check(countColour(lit, lightest) > 10 && p.padLit(), "pad_glyph_lit",
		      QString("lightest %1").arg(countColour(lit, lightest)));
		/* a bend in the state lights it as well (the pad may be idle while a bend glides home) */
		p.setPad(true, false);
		p.applyState(withPad(pad, {{QStringLiteral("zoom"), 0.2}}, false, 0));
		check(p.padLit() && p.padBending(), "pad_glyph_lit_by_state_bend");
		p.setPad(false, false);
		check(!p.padLit(), "pad_glyph_gone_on_disconnect");
		/* the three, stacked, for a look */
		QImage sheet(none.width(), none.height() * 3 + 2, QImage::Format_ARGB32);
		sheet.fill(0xff000000);
		QPainter sp(&sheet);
		sp.drawImage(0, 0, none);
		sp.drawImage(0, none.height() + 1, conn);
		sp.drawImage(0, 2 * none.height() + 2, lit);
		sp.end();
		savePng(sheet, 4, out + QStringLiteral("/pad_strip.png"));
	}
	/* FRZ while frozen; DROP and the over-budget time still win */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(withPad(pad, {}, true, 0));
		const QString frz = p.readoutText();
		p.setLagging(true);
		const QString drop = p.readoutText();
		p.setLagging(false);
		QJsonObject o = QJsonDocument::fromJson(withPad(pad, {}, true, 0)).object();
		o[QLatin1String("gpu_ms")] = 9.5;
		p.applyState(QJsonDocument(o).toJson());
		const QString slow = p.readoutText();
		p.applyState(withPad(pad, {}, false, 0));
		const QString live = p.readoutText();
		check(frz == QLatin1String("FRZ") && drop == QLatin1String("DROP") && slow == QLatin1String("9.5MS") &&
			      live == QLatin1String("0.6MS"),
		      "readout_frz", QString("%1 %2 %3 %4").arg(frz, drop, slow, live));
		p.setPad(true, true);
		p.applyState(withPad(pad, {}, true, 0));
		pump(20);
		const QImage strip = stripImage(p);
		QImage sheet = strip;
		savePng(sheet, 4, out + QStringLiteral("/pad_strip_frz.png"));
	}
	/* MACRO: the right stick's pair is marked (first ↕, second ↔); bends show as the second tick */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.setPad(true, true);
		p.applyState(withPad(pad, {{QStringLiteral("macro3"), -0.4}, {QStringLiteral("zoom"), 0.5}}, false, 1));
		p.setTab(P::TabMacros);
		pump(30);
		QString marks;
		for (int m = 1; m <= 8; m++) {
			auto *k = dynamic_cast<RcKnob *>(p.control(QStringLiteral("macro%1").arg(m)));
			marks += QString::number(k ? k->padMark() : -1);
		}
		check(marks == QLatin1String("00120000"), "macro_pair_marked", marks);
		auto *m3 = dynamic_cast<RcKnob *>(p.control(QStringLiteral("macro3")));
		auto *m3img = m3 ? &m3->cellImage() : nullptr;
		check(m3img && m3img->pixel(RcControl::kCellW - 1, 0) == shade(Darkest), "macro_pair_mark_drawn");
		check(m3 && m3->modMarker() != 0 && m3->modValue() < m3->value() - 0.1, "bend_second_tick_down",
		      m3 ? QString("%1 %2").arg(m3->modValue()).arg(m3->value()) : QString());
		auto *z = dynamic_cast<RcKnob *>(p.control(QStringLiteral("zoom")));
		check(z && z->modMarker() != 0 && z->modValue() > z->value(), "bend_second_tick_up");
		savePng(p.grab().toImage().convertToFormat(QImage::Format_ARGB32), 1, out + QStringLiteral("/pad_macro.png"));
		/* the pair moves with the state */
		p.applyState(withPad(pad, {}, false, 3));
		auto *m7 = dynamic_cast<RcKnob *>(p.control(QStringLiteral("macro7")));
		check(m3 && m7 && m3->padMark() == 0 && m7->padMark() == 1 && m3->modMarker() == 0, "macro_pair_follows_state");
		/* no pad connected: no marks */
		p.setPad(false, false);
		check(m7 && m7->padMark() == 0, "macro_pair_gone_without_pad");
	}
	/* idle: a pad connected, nothing bent -> no timer, nothing painted */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.setPad(true, false);
		p.applyState(withPad(pad, {}, false, 0));
		p.setTab(P::TabFeedback);
		pump(100);
		p.resetPainted();
		pump(1000);
		check(!p.animating() && p.painted().isEmpty(), "pad_idle_no_timer_no_paint",
		      QString("timer %1 painted %2").arg(p.animating()).arg(p.painted().boundingRect().width()));
	}
	/* a bend on zoom moving: only the zoom knob repaints, and no timer runs for it */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.setPad(true, true);
		p.applyState(withPad(pad, {{QStringLiteral("zoom"), 0.3}}, false, 0));
		p.setTab(P::TabFeedback);
		pump(100);
		RcControl *zoom = p.control(QStringLiteral("zoom"));
		RcControl *rot = p.control(QStringLiteral("rotate"));
		const int z0 = zoom ? zoom->paints() : 0, r0 = rot ? rot->paints() : 0;
		p.resetPainted();
		p.applyState(withPad(pad, {{QStringLiteral("zoom"), 0.9}}, false, 0));
		pump(200);
		const QRegion painted = p.painted();
		const bool inside = zoom && QRegion(zoom->geometry()).united(painted) == QRegion(zoom->geometry());
		check(!p.animating() && zoom && zoom->paints() > z0 && rot && rot->paints() == r0 && inside,
		      "bend_repaints_only_its_knob",
		      QString("timer %1 zoom +%2 rotate +%3 inside %4").arg(p.animating()).arg(zoom ? zoom->paints() - z0 : -1)
			      .arg(rot ? rot->paints() - r0 : -1).arg(inside));
	}
}

/* ------------------------------------------------------------------------------- panel: audio */

/* audio.json with its audio values (and, when given, only the routes `routes`; gpu_ms to make a poll differ) */
QByteArray withAudio(const QByteArray &json, double low, double mid, double high, double flow, double active,
		     const QHash<QString, double> *routes = nullptr, double gpuMs = 0.6)
{
	QJsonObject o = QJsonDocument::fromJson(routes ? withRoutes(json, *routes) : json).object();
	QJsonObject a = o.value(QLatin1String("audio")).toObject();
	a[QLatin1String("low")] = low;
	a[QLatin1String("mid")] = mid;
	a[QLatin1String("high")] = high;
	a[QLatin1String("flow")] = flow;
	a[QLatin1String("active")] = active;
	o[QLatin1String("audio")] = a;
	o[QLatin1String("gpu_ms")] = gpuMs;
	return QJsonDocument(o).toJson();
}

bool touches(const QRegion &painted, const QRect &r)
{
	return painted.intersects(r);
}

void panelAudio(const QByteArray &audio, const QString &out)
{
	using P = RcPanel;
	auto meters = [](RcPanel &p) {
		QList<QRect> m;
		for (int i = 0; i < 4; i++)
			m << p.modRect(P::PartMeter, i);
		return m;
	};
	/* the meters draw the state's levels: LOW 0.82 fills ~9 of 11 rows, MID 0.35 ~4 */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(audio);
		p.setTab(P::TabMod);
		pump(50);
		const QImage im = p.grab().toImage().convertToFormat(QImage::Format_ARGB32);
		auto rows = [&](int i) {
			const QRect r = p.modRect(P::PartMeter, i);
			int n = 0;
			for (int y = r.top(); y <= r.bottom(); y += p.scale())
				n += im.pixel(r.center().x(), y) == shade(Dark);
			return n;
		};
		check(rows(0) == 9 && rows(1) == 4 && rows(2) == 7 && rows(3) == 5, "audio_meters_show_levels",
		      QString("%1 %2 %3 %4").arg(rows(0)).arg(rows(1)).arg(rows(2)).arg(rows(3)));
		const QRect all = meters(p).first().united(meters(p).last()).adjusted(-16, -4, 8, 4);
		QImage big = im.copy(all).scaled(all.size() * 4, Qt::IgnoreAspectRatio, Qt::FastTransformation);
		check(big.save(out + QStringLiteral("/audio_meters.png")), "audio_meters_png", out);
	}
	/* silence on MOD: polls that differ elsewhere (the readout) never repaint a meter; sound repaints only
	 * the meters that moved */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(withAudio(audio, 0, 0, 0, 0, 0));
		p.setTab(P::TabMod);
		pump(100);
		const bool idleLive = !p.audioLive();
		p.resetPainted();
		for (int i = 0; i < 5; i++) {
			p.applyState(withAudio(audio, 0, 0, 0, 0, 0, nullptr, 0.6 + 0.1 * (i + 1)));
			pump(20);
		}
		const QList<QRect> m = meters(p);
		bool none = true;
		for (const QRect &r : m)
			none = none && !touches(p.painted(), r);
		check(idleLive && none, "audio_meters_idle_no_repaint", QString("live %1 none %2").arg(!idleLive).arg(none));
		p.resetPainted();
		p.applyState(withAudio(audio, 0.8, 0, 0, 0, 1));
		pump(20);
		const bool low = touches(p.painted(), m[0]) && !touches(p.painted(), m[1]) && !touches(p.painted(), m[2]) &&
				 !touches(p.painted(), m[3]);
		check(low && p.audioLive(), "audio_meter_repaints_alone", QString("low %1 live %2").arg(low).arg(p.audioLive()));
		/* the same level again: nothing; MOD hidden or a menu open: not live */
		p.resetPainted();
		p.applyState(withAudio(audio, 0.8, 0, 0, 0, 1, nullptr, 2.0));
		pump(20);
		bool still = true;
		for (const QRect &r : m)
			still = still && !touches(p.painted(), r);
		p.hide();
		const bool hidden = !p.audioLive();
		check(still && hidden, "audio_meter_same_level_no_repaint", QString("%1 %2").arg(still).arg(hidden));
	}
	/* FDBK, LOW on zoom only: no timer (audio moves with the state), silence paints nothing for a second,
	 * sound repaints the zoom knob alone */
	{
		const QHash<QString, double> lowZoom = {{QStringLiteral("mod.low.zoom"), 0.5}};
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(withAudio(audio, 0, 0, 0, 0, 0, &lowZoom));
		p.setTab(P::TabFeedback);
		pump(100);
		p.resetPainted();
		pump(1000);
		check(!p.animating() && !p.audioLive() && p.painted().isEmpty(), "audio_route_idle_no_timer_no_paint",
		      QString("timer %1 live %2 painted %3").arg(p.animating()).arg(p.audioLive()).arg(p.painted().boundingRect().width()));
		RcControl *zoom = p.control(QStringLiteral("zoom"));
		RcControl *rot = p.control(QStringLiteral("rotate"));
		const int z0 = zoom ? zoom->paints() : 0, r0 = rot ? rot->paints() : 0;
		p.resetPainted();
		p.applyState(withAudio(audio, 0.9, 0, 0, 0, 1, &lowZoom));
		pump(200);
		const QRegion painted = p.painted();
		const bool inside = zoom && QRegion(zoom->geometry()).united(painted) == QRegion(zoom->geometry());
		check(!p.animating() && p.audioLive() && zoom && zoom->paints() > z0 && rot && rot->paints() == r0 && inside,
		      "audio_route_repaints_only_its_knob",
		      QString("timer %1 live %2 zoom +%3 rotate +%4 inside %5").arg(p.animating()).arg(p.audioLive())
			      .arg(zoom ? zoom->paints() - z0 : -1).arg(rot ? rot->paints() - r0 : -1).arg(inside));
		/* the routed knob off screen (MACRO): sound is not live there */
		p.setTab(P::TabMacros);
		check(!p.audioLive() && !p.animating(), "audio_not_live_without_routed_knob_shown");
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
	QFile pf(fixtures + QStringLiteral("/pad.json"));
	const QByteArray pad = pf.open(QIODevice::ReadOnly) ? pf.readAll() : QByteArray();
	check(!pad.isEmpty(), "pad_fixture_found", fixtures);
	if (!pad.isEmpty())
		panelPad(pad, out);
	QFile af(fixtures + QStringLiteral("/audio.json"));
	const QByteArray audio = af.open(QIODevice::ReadOnly) ? af.readAll() : QByteArray();
	check(!audio.isEmpty(), "audio_fixture_found", fixtures);
	if (!audio.isEmpty())
		panelAudio(audio, out);
	std::printf("%s\n", g_fail ? "FAILED" : "ALL PASSED");
	return g_fail ? 1 : 0;
}
