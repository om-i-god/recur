#include "rc_pixel.h"

#include <QtCore/QChar>
#include <QtCore/QRect>

#include <algorithm>
#include <cmath>

namespace rcpx {

QRgb shade(Shade s)
{
	static const QRgb k[4] = {0xff0f380f, 0xff306230, 0xff8bac0f, 0xff9bbc0f};
	return k[s < Darkest ? Darkest : (s > Lightest ? Lightest : s)];
}

namespace {

struct Glyph {
	char16_t ch;
	const char *rows; /* rows concatenated: '#' set, anything else clear */
};

/* 3x5 */
const Glyph kSmall[] = {
	{u'A', ".#." "#.#" "###" "#.#" "#.#"},
	{u'B', "##." "#.#" "##." "#.#" "##."},
	{u'C', ".##" "#.." "#.." "#.." ".##"},
	{u'D', "##." "#.#" "#.#" "#.#" "##."},
	{u'E', "###" "#.." "##." "#.." "###"},
	{u'F', "###" "#.." "##." "#.." "#.."},
	{u'G', ".##" "#.." "#.#" "#.#" ".##"},
	{u'H', "#.#" "#.#" "###" "#.#" "#.#"},
	{u'I', "###" ".#." ".#." ".#." "###"},
	{u'J', "..#" "..#" "..#" "#.#" ".#."},
	{u'K', "#.#" "#.#" "##." "#.#" "#.#"},
	{u'L', "#.." "#.." "#.." "#.." "###"},
	{u'M', "#.#" "###" "###" "#.#" "#.#"},
	{u'N', "##." "#.#" "#.#" "#.#" "#.#"},
	{u'O', ".#." "#.#" "#.#" "#.#" ".#."},
	{u'P', "##." "#.#" "##." "#.." "#.."},
	{u'Q', "###" "#.#" "#.#" "###" "..#"},
	{u'R', "##." "#.#" "##." "#.#" "#.#"},
	{u'S', ".##" "#.." ".#." "..#" "##."},
	{u'T', "###" ".#." ".#." ".#." ".#."},
	{u'U', "#.#" "#.#" "#.#" "#.#" "###"},
	{u'V', "#.#" "#.#" "#.#" "#.#" ".#."},
	{u'W', "#.#" "#.#" "###" "###" "#.#"},
	{u'X', "#.#" "#.#" ".#." "#.#" "#.#"},
	{u'Y', "#.#" "#.#" ".#." ".#." ".#."},
	{u'Z', "###" "..#" ".#." "#.." "###"},
	{u'0', "###" "#.#" "#.#" "#.#" "###"},
	{u'1', ".#." "##." ".#." ".#." "###"},
	{u'2', "##." "..#" ".#." "#.." "###"},
	{u'3', "###" "..#" ".##" "..#" "###"},
	{u'4', "#.#" "#.#" "###" "..#" "..#"},
	{u'5', "###" "#.." "##." "..#" "##."},
	{u'6', ".##" "#.." "###" "#.#" "###"},
	{u'7', "###" "..#" ".#." ".#." ".#."},
	{u'8', "###" "#.#" "###" "#.#" "###"},
	{u'9', "###" "#.#" "###" "..#" "##."},
	{u' ', "..." "..." "..." "..." "..."},
	{u'.', "..." "..." "..." "..." ".#."},
	{u',', "..." "..." "..." ".#." "#.."},
	{u':', "..." ".#." "..." ".#." "..."},
	{u';', "..." ".#." "..." ".#." "#.."},
	{u'!', ".#." ".#." ".#." "..." ".#."},
	{u'?', "##." "..#" ".#." "..." ".#."},
	{u'-', "..." "..." "###" "..." "..."},
	{u'+', "..." ".#." "###" ".#." "..."},
	{u'/', "..#" "..#" ".#." "#.." "#.."},
	{u'(', ".#." "#.." "#.." "#.." ".#."},
	{u')', ".#." "..#" "..#" "..#" ".#."},
	{u'\'', ".#." ".#." "..." "..." "..."},
	{u'"', "#.#" "#.#" "..." "..." "..."},
	{u'#', "#.#" "###" "#.#" "###" "#.#"},
	{u'%', "#.#" "..#" ".#." "#.." "#.#"},
	{u'&', ".#." "#.#" ".#." "#.#" ".##"},
	{u'*', "#.#" ".#." "###" ".#." "#.#"},
	{u'<', "..#" ".#." "#.." ".#." "..#"},
	{u'>', "#.." ".#." "..#" ".#." "#.."},
	{u'=', "..." "###" "..." "###" "..."},
	{u'_', "..." "..." "..." "..." "###"},
	{u'[', ".##" ".#." ".#." ".#." ".##"},
	{u']', "##." ".#." ".#." ".#." "##."},
	{u'•', "..." "..." ".#." "..." "..."},
	{u'▶', "#.." "##." "###" "##." "#.."},
	{u'◀', "..#" ".##" "###" ".##" "..#"},
	{u'▲', "..." ".#." "###" "..." "..."},
	{u'▼', "..." "..." "###" ".#." "..."},
};

/* 5x7 */
const Glyph kBig[] = {
	{u'A', ".###." "#...#" "#...#" "#####" "#...#" "#...#" "#...#"},
	{u'B', "####." "#...#" "#...#" "####." "#...#" "#...#" "####."},
	{u'C', ".###." "#...#" "#...." "#...." "#...." "#...#" ".###."},
	{u'D', "####." "#...#" "#...#" "#...#" "#...#" "#...#" "####."},
	{u'E', "#####" "#...." "#...." "####." "#...." "#...." "#####"},
	{u'F', "#####" "#...." "#...." "####." "#...." "#...." "#...."},
	{u'G', ".###." "#...#" "#...." "#.###" "#...#" "#...#" ".###."},
	{u'H', "#...#" "#...#" "#...#" "#####" "#...#" "#...#" "#...#"},
	{u'I', ".###." "..#.." "..#.." "..#.." "..#.." "..#.." ".###."},
	{u'J', "..###" "...#." "...#." "...#." "...#." "#..#." ".##.."},
	{u'K', "#...#" "#..#." "#.#.." "##..." "#.#.." "#..#." "#...#"},
	{u'L', "#...." "#...." "#...." "#...." "#...." "#...." "#####"},
	{u'M', "#...#" "##.##" "#.#.#" "#.#.#" "#...#" "#...#" "#...#"},
	{u'N', "#...#" "##..#" "#.#.#" "#..##" "#...#" "#...#" "#...#"},
	{u'O', ".###." "#...#" "#...#" "#...#" "#...#" "#...#" ".###."},
	{u'P', "####." "#...#" "#...#" "####." "#...." "#...." "#...."},
	{u'Q', ".###." "#...#" "#...#" "#...#" "#.#.#" "#..#." ".##.#"},
	{u'R', "####." "#...#" "#...#" "####." "#.#.." "#..#." "#...#"},
	{u'S', ".####" "#...." "#...." ".###." "....#" "....#" "####."},
	{u'T', "#####" "..#.." "..#.." "..#.." "..#.." "..#.." "..#.."},
	{u'U', "#...#" "#...#" "#...#" "#...#" "#...#" "#...#" ".###."},
	{u'V', "#...#" "#...#" "#...#" "#...#" "#...#" ".#.#." "..#.."},
	{u'W', "#...#" "#...#" "#...#" "#.#.#" "#.#.#" "##.##" "#...#"},
	{u'X', "#...#" "#...#" ".#.#." "..#.." ".#.#." "#...#" "#...#"},
	{u'Y', "#...#" "#...#" ".#.#." "..#.." "..#.." "..#.." "..#.."},
	{u'Z', "#####" "....#" "...#." "..#.." ".#..." "#...." "#####"},
	{u'0', ".###." "#...#" "#..##" "#.#.#" "##..#" "#...#" ".###."},
	{u'1', "..#.." ".##.." "..#.." "..#.." "..#.." "..#.." ".###."},
	{u'2', ".###." "#...#" "....#" "...#." "..#.." ".#..." "#####"},
	{u'3', "#####" "...#." "..#.." "...#." "....#" "#...#" ".###."},
	{u'4', "...#." "..##." ".#.#." "#..#." "#####" "...#." "...#."},
	{u'5', "#####" "#...." "####." "....#" "....#" "#...#" ".###."},
	{u'6', "..##." ".#..." "#...." "####." "#...#" "#...#" ".###."},
	{u'7', "#####" "....#" "...#." "..#.." ".#..." ".#..." ".#..."},
	{u'8', ".###." "#...#" "#...#" ".###." "#...#" "#...#" ".###."},
	{u'9', ".###." "#...#" "#...#" ".####" "....#" "...#." ".##.."},
	{u' ', "....." "....." "....." "....." "....." "....." "....."},
	{u'.', "....." "....." "....." "....." "....." ".##.." ".##.."},
	{u',', "....." "....." "....." "....." ".##.." "..#.." ".#..."},
	{u':', "....." ".##.." ".##.." "....." ".##.." ".##.." "....."},
	{u';', "....." ".##.." ".##.." "....." ".##.." "..#.." ".#..."},
	{u'!', "..#.." "..#.." "..#.." "..#.." "..#.." "....." "..#.."},
	{u'?', ".###." "#...#" "....#" "...#." "..#.." "....." "..#.."},
	{u'-', "....." "....." "....." "#####" "....." "....." "....."},
	{u'+', "....." "..#.." "..#.." "#####" "..#.." "..#.." "....."},
	{u'/', "....#" "....#" "...#." "..#.." ".#..." "#...." "#...."},
	{u'(', "...#." "..#.." ".#..." ".#..." ".#..." "..#.." "...#."},
	{u')', ".#..." "..#.." "...#." "...#." "...#." "..#.." ".#..."},
	{u'\'', "..#.." "..#.." ".#..." "....." "....." "....." "....."},
	{u'"', ".#.#." ".#.#." "....." "....." "....." "....." "....."},
	{u'#', ".#.#." ".#.#." "#####" ".#.#." "#####" ".#.#." ".#.#."},
	{u'%', "##..#" "##..#" "...#." "..#.." ".#..." "#..##" "#..##"},
	{u'&', ".##.." "#..#." "#.#.." ".#..." "#.#.#" "#..#." ".##.#"},
	{u'*', "....." "#.#.#" ".###." "#####" ".###." "#.#.#" "....."},
	{u'<', "...#." "..#.." ".#..." "#...." ".#..." "..#.." "...#."},
	{u'>', ".#..." "..#.." "...#." "....#" "...#." "..#.." ".#..."},
	{u'=', "....." "....." "#####" "....." "#####" "....." "....."},
	{u'_', "....." "....." "....." "....." "....." "....." "#####"},
	{u'[', ".###." ".#..." ".#..." ".#..." ".#..." ".#..." ".###."},
	{u']', ".###." "...#." "...#." "...#." "...#." "...#." ".###."},
	{u'•', "....." "....." ".###." ".###." ".###." "....." "....."},
	{u'▶', "#...." "##..." "###.." "####." "###.." "##..." "#...."},
	{u'◀', "....#" "...##" "..###" ".####" "..###" "...##" "....#"},
	{u'▲', "....." "....." "..#.." ".###." "#####" "....." "....."},
	{u'▼', "....." "....." "#####" ".###." "..#.." "....." "....."},
};

const char *findRows(Font f, QChar c)
{
	const Glyph *t = f == Font::Small ? kSmall : kBig;
	const size_t n = f == Font::Small ? sizeof(kSmall) / sizeof(kSmall[0]) : sizeof(kBig) / sizeof(kBig[0]);
	for (size_t i = 0; i < n; i++)
		if (t[i].ch == c.unicode())
			return t[i].rows;
	return nullptr;
}

int glyphW(Font f) { return f == Font::Small ? 3 : 5; }
int glyphH(Font f) { return f == Font::Small ? 5 : 7; }

} // namespace

bool hasGlyph(Font f, QChar c) { return findRows(f, c) != nullptr; }
int cellWidth(Font f) { return glyphW(f) + 1; }
int lineHeight(Font f) { return glyphH(f) + 1; }

QString fold(const QString &in)
{
	QString s;
	s.reserve(in.size());
	for (QChar c : in) {
		switch (c.unicode()) {
		case 0x2014: case 0x2013: s += QLatin1Char('-'); break;
		case 0x201C: case 0x201D: s += QLatin1Char('"'); break;
		case 0x2018: case 0x2019: s += QLatin1Char('\''); break;
		case 0x00B7: case 0x2022: s += QChar(0x2022); break;
		default: s += c; break;
		}
	}
	/* accented Latin -> base letter: decompose, drop combining marks */
	const QString d = s.normalized(QString::NormalizationForm_D);
	QString out;
	out.reserve(d.size());
	for (QChar c : d) {
		const QChar::Category cat = c.category();
		if (cat == QChar::Mark_NonSpacing || cat == QChar::Mark_SpacingCombining || cat == QChar::Mark_Enclosing)
			continue;
		out += c;
	}
	out = out.toUpper();
	for (QChar &c : out)
		if (!findRows(Font::Small, c))
			c = QLatin1Char('?');
	return out;
}

int textWidth(Font f, const QString &s)
{
	const int n = fold(s).size();
	return n ? n * cellWidth(f) - 1 : 0;
}

void drawText(QImage &img, int x, int y, Font f, const QString &s, QRgb color)
{
	const QString t = fold(s);
	const int gw = glyphW(f), gh = glyphH(f), cw = cellWidth(f);
	for (int i = 0; i < t.size(); i++) {
		const char *rows = findRows(f, t[i]);
		if (!rows)
			continue;
		for (int r = 0; r < gh; r++)
			for (int c = 0; c < gw; c++) {
				if (rows[r * gw + c] != '#')
					continue;
				const int px = x + i * cw + c, py = y + r;
				if (px >= 0 && py >= 0 && px < img.width() && py < img.height())
					img.setPixel(px, py, color);
			}
	}
}

QStringList wrap(Font f, const QString &s, int maxWidth, int maxLines)
{
	QStringList lines;
	const int maxChars = (maxWidth + 1) / cellWidth(f);
	if (maxChars < 1 || maxLines < 1)
		return lines;
	const QStringList words = fold(s).split(QLatin1Char(' '), Qt::SkipEmptyParts);
	QString cur;
	for (const QString &w : words) {
		if (w.size() > maxChars) {
			if (!cur.isEmpty())
				lines << cur;
			cur.clear();
			int i = 0;
			for (; w.size() - i > maxChars; i += maxChars)
				lines << w.mid(i, maxChars);
			cur = w.mid(i);
		} else if (cur.isEmpty()) {
			cur = w;
		} else if (cur.size() + 1 + w.size() <= maxChars) {
			cur += QLatin1Char(' ') + w;
		} else {
			lines << cur;
			cur = w;
		}
	}
	if (!cur.isEmpty())
		lines << cur;
	if (lines.size() > maxLines) {
		while (lines.size() > maxLines)
			lines.removeLast();
		QString &last = lines.last();
		if (last.size() >= maxChars)
			last.chop(last.size() - maxChars + 1);
		last += QLatin1Char('.');
	}
	return lines;
}

int knobStep(double t)
{
	if (!(t > 0.0))
		return 0;
	if (t >= 1.0)
		return 31;
	return (int)std::lround(t * 31.0);
}

namespace {

const double kPi = 3.14159265358979323846;

void put(QImage &im, int x, int y, QRgb c)
{
	if (x >= 0 && y >= 0 && x < im.width() && y < im.height())
		im.setPixel(x, y, c);
}

QImage buildKnob(int step, bool dimmed)
{
	QImage im(16, 16, QImage::Format_ARGB32);
	im.fill(Qt::transparent);
	const double t = step / 31.0;
	const QRgb unlit = shade(Dark);
	const QRgb lit = dimmed ? shade(Light) : shade(Lightest);
	const QRgb body = shade(Light);
	const QRgb rim = dimmed ? shade(Dark) : shade(Darkest);
	/* disc + darker rim */
	for (int y = 0; y < 16; y++)
		for (int x = 0; x < 16; x++) {
			const double d = std::hypot(x + 0.5 - 8.0, y + 0.5 - 8.0);
			if (d <= 4.7)
				put(im, x, y, d > 3.7 ? rim : body);
		}
	/* pointer */
	const double a = (135.0 + 270.0 * t) * kPi / 180.0;
	for (int k = 0; k <= 7; k++) {
		const double r = k * 0.5;
		put(im, (int)std::floor(8.0 + r * std::cos(a)), (int)std::floor(8.0 + r * std::sin(a)), rim);
	}
	/* 11-dot value ring over 270 degrees starting at 135 (lower left, clockwise over the top) */
	for (int i = 0; i < 11; i++) {
		const double ang = (135.0 + 270.0 * i / 10.0) * kPi / 180.0;
		const int px = (int)std::floor(8.0 + 6.9 * std::cos(ang));
		const int py = (int)std::floor(8.0 + 6.9 * std::sin(ang));
		put(im, px, py, (i <= t * 10.0 + 1e-9) ? lit : unlit);
	}
	return im;
}

QImage buildSwitch(bool on, bool dimmed)
{
	QImage im(16, 16, QImage::Format_ARGB32);
	im.fill(Qt::transparent);
	const QRgb outline = dimmed ? shade(Dark) : shade(Darkest);
	const QRgb inner = on ? shade(Light) : shade(Dark);
	const QRgb knob = dimmed ? (on ? shade(Dark) : shade(Light)) : shade(Lightest);
	for (int y = 4; y < 12; y++)
		for (int x = 2; x < 14; x++) {
			const bool edge = y == 4 || y == 11 || x == 2 || x == 13;
			put(im, x, y, edge ? outline : inner);
		}
	const int kx = on ? 8 : 3;
	for (int y = 5; y < 11; y++)
		for (int x = kx; x < kx + 5; x++)
			put(im, x, y, (y == 5 || y == 10 || x == kx || x == kx + 4) ? outline : knob);
	return im;
}

} // namespace

const QImage &knobSprite(int step, bool dimmed)
{
	static QImage cache[2][32];
	step = std::clamp(step, 0, 31);
	QImage &im = cache[dimmed ? 1 : 0][step];
	if (im.isNull())
		im = buildKnob(step, dimmed);
	return im;
}

const QImage &switchSprite(bool on, bool dimmed)
{
	static QImage cache[2][2];
	QImage &im = cache[dimmed ? 1 : 0][on ? 1 : 0];
	if (im.isNull())
		im = buildSwitch(on, dimmed);
	return im;
}

int scaleFor(QSize v)
{
	return std::max(1, std::min(v.width() / kHandheldW, v.height() / kHandheldH));
}

void blit(QPainter &p, const QImage &img, QPoint dst, int s)
{
	p.save();
	p.setRenderHint(QPainter::SmoothPixmapTransform, false);
	p.setRenderHint(QPainter::Antialiasing, false);
	p.drawImage(QRect(dst, img.size() * std::max(1, s)), img);
	p.restore();
}

} // namespace rcpx
