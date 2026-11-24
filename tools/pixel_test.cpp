/* pixel_test — checks the pixel kit (src/dock/rc_pixel.*): glyph coverage, folding, wrapping, sprites,
 * integer scale, crisp blit. Writes <out>/fonts.png (both fonts, x4) for visual review.
 *   QT_QPA_PLATFORM=offscreen pixel_test [out dir]
 */
#include "dock/rc_pixel.h"

#include <QtCore/QDir>
#include <QtGui/QGuiApplication>

#include <cstdio>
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

	const QString in = "TRAIL HUE DRIFT";
	QStringList w = wrap(Font::Small, "Trail Hue Drift", 31, 2);
	bool ok = w.size() <= 2 && !w.isEmpty();
	for (const QString &l : w)
		ok = ok && textWidth(Font::Small, l) <= 31;
	QString joined = w.join(' ');
	if (joined.endsWith('.'))
		joined.chop(1);
	ok = ok && in.startsWith(joined);
	check(ok, "wrap_words", w.join('|'));

	w = wrap(Font::Small, "Supercalifragilistic", 31, 2);
	ok = w.size() == 2 && w[1].endsWith('.');
	for (const QString &l : w)
		ok = ok && textWidth(Font::Small, l) <= 31;
	QString j2 = w.join(QString());
	j2.chop(1);
	ok = ok && QString("SUPERCALIFRAGILISTIC").startsWith(j2);
	check(ok, "wrap_hard_split", w.join('|'));
}

void textWidths()
{
	check(textWidth(Font::Small, "AB") == 7, "text_width_small");
	check(textWidth(Font::Big, "AB") == 11, "text_width_big");
	check(textWidth(Font::Small, "") == 0, "text_width_empty");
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
			if (im.size() != QSize(16, 16))
				why += "size ";
			for (int y = 0; y < 16; y++)
				for (int x = 0; x < 16; x++) {
					const QRgb p = im.pixel(x, y);
					if (qAlpha(p) == 0)
						continue;
					if (!ok.count(p) || (d && !dimOk.count(p)))
						why += QString("bad px %1,%2 step %3 dim %4 ").arg(x).arg(y).arg(s).arg(d);
				}
		}
	check(why.isEmpty(), "knob_palette", why.left(200));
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
	const QString line = "THE QUICK BROWN FOX 0123456789 <>=+-";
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

} // namespace

int main(int argc, char **argv)
{
	QGuiApplication app(argc, argv);
	const QString out = argc > 1 ? QString::fromLocal8Bit(argv[1]) : QStringLiteral("pixel_test_png");
	glyphCoverage();
	glyphsDistinct();
	foldAndWrap();
	textWidths();
	knobs();
	scale();
	blitCrisp();
	writeFonts(out);
	std::printf("%s\n", g_fail ? "FAILED" : "ALL PASSED");
	return g_fail ? 1 : 0;
}
