#include "rc_pixel.h"

#include <QtCore/QChar>
#include <QtCore/QRect>
#include <QtCore/QVector>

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
	int w = 0;        /* pixels wide; 0 = the font's usual width */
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
	{u'M', "#...#" "##.##" "#.#.#" "#...#" "#...#", 5}, /* M and W are 5 wide: at 3 they read as N and H */
	{u'N', "##." "#.#" "#.#" "#.#" "#.#"},
	{u'O', ".#." "#.#" "#.#" "#.#" ".#."},
	{u'P', "##." "#.#" "##." "#.." "#.."},
	{u'Q', "###" "#.#" "#.#" "###" "..#"},
	{u'R', "##." "#.#" "##." "#.#" "#.#"},
	{u'S', ".##" "#.." ".#." "..#" "##."},
	{u'T', "###" ".#." ".#." ".#." ".#."},
	{u'U', "#.#" "#.#" "#.#" "#.#" "###"},
	{u'V', "#.#" "#.#" "#.#" "#.#" ".#."},
	{u'W', "#...#" "#...#" "#.#.#" "##.##" "#...#", 5},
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

const Glyph *findGlyph(Font f, QChar c)
{
	const Glyph *t = f == Font::Small ? kSmall : kBig;
	const size_t n = f == Font::Small ? sizeof(kSmall) / sizeof(kSmall[0]) : sizeof(kBig) / sizeof(kBig[0]);
	for (size_t i = 0; i < n; i++)
		if (t[i].ch == c.unicode())
			return &t[i];
	return nullptr;
}

int glyphW(Font f) { return f == Font::Small ? 3 : 5; }
int glyphH(Font f) { return f == Font::Small ? 5 : 7; }

int widthOf(Font f, const Glyph *g) { return g && g->w ? g->w : glyphW(f); }

/* pixels from one glyph's left edge to the next one's (the glyph plus a 1 px gap); t is folded */
int advanceOf(Font f, QChar c) { return widthOf(f, findGlyph(f, c)) + 1; }

int foldedWidth(Font f, const QString &t)
{
	int w = 0;
	for (QChar c : t)
		w += advanceOf(f, c);
	return w ? w - 1 : 0;
}

} // namespace

bool hasGlyph(Font f, QChar c) { return findGlyph(f, c) != nullptr; }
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
		if (!findGlyph(Font::Small, c))
			c = QLatin1Char('?');
	return out;
}

int textWidth(Font f, const QString &s)
{
	return foldedWidth(f, fold(s));
}

void drawText(QImage &img, int x, int y, Font f, const QString &s, QRgb color)
{
	const QString t = fold(s);
	const int gh = glyphH(f);
	int at = x;
	for (QChar ch : t) {
		const Glyph *g = findGlyph(f, ch);
		const int gw = widthOf(f, g);
		if (g)
			for (int r = 0; r < gh; r++)
				for (int c = 0; c < gw; c++) {
					if (g->rows[r * gw + c] != '#')
						continue;
					const int px = at + c, py = y + r;
					if (px >= 0 && py >= 0 && px < img.width() && py < img.height())
						img.setPixel(px, py, color);
				}
		at += gw + 1;
	}
}

QString fitWidth(Font f, const QString &s, int maxWidth, bool dot)
{
	QString t = fold(s);
	if (foldedWidth(f, t) <= maxWidth)
		return t;
	const QString tail = dot ? QStringLiteral(".") : QString();
	while (!t.isEmpty() && foldedWidth(f, t + tail) > maxWidth)
		t.chop(1);
	return t.isEmpty() ? t : t + tail;
}

/* Lines break between words. A word wider than a line is split (no hyphen) only as a last resort.
 * When lines run out, a dropped whole word leaves no mark; a word cut mid-way ends in '.'. */
QStringList wrap(Font f, const QString &s, int maxWidth, int maxLines)
{
	QStringList lines;
	QVector<bool> midWord; /* line i ends inside a word that goes on in line i+1 */
	if (maxLines < 1 || maxWidth < foldedWidth(f, QStringLiteral("W")))
		return lines;
	const QStringList words = fold(s).split(QLatin1Char(' '), Qt::SkipEmptyParts);
	QString cur;
	auto push = [&](const QString &l, bool mid) {
		lines << l;
		midWord << mid;
	};
	for (const QString &w : words) {
		if (foldedWidth(f, w) > maxWidth) {
			if (!cur.isEmpty())
				push(cur, false);
			QString rest = w;
			while (foldedWidth(f, rest) > maxWidth) {
				int n = 1;
				while (n < rest.size() && foldedWidth(f, rest.left(n + 1)) <= maxWidth)
					n++;
				/* two pieces: split near the middle ("SYMM|ETRY", not "SYMMET|RY") */
				if (foldedWidth(f, rest.mid(n)) <= maxWidth) {
					int best = n;
					for (int k = n; k >= 1; k--) {
						if (foldedWidth(f, rest.mid(k)) > maxWidth)
							break;
						if (std::max(foldedWidth(f, rest.left(k)), foldedWidth(f, rest.mid(k))) <
						    std::max(foldedWidth(f, rest.left(best)), foldedWidth(f, rest.mid(best))))
							best = k;
					}
					n = best;
				}
				push(rest.left(n), true);
				rest = rest.mid(n);
			}
			cur = rest;
		} else if (cur.isEmpty()) {
			cur = w;
		} else if (foldedWidth(f, cur + QLatin1Char(' ') + w) <= maxWidth) {
			cur += QLatin1Char(' ') + w;
		} else {
			push(cur, false);
			cur = w;
		}
	}
	if (!cur.isEmpty())
		push(cur, false);
	if (lines.size() > maxLines) {
		const bool mid = midWord[maxLines - 1];
		while (lines.size() > maxLines)
			lines.removeLast();
		if (mid) {
			QString &last = lines.last();
			while (last.size() > 1 && foldedWidth(f, last + QLatin1Char('.')) > maxWidth)
				last.chop(1);
			last += QLatin1Char('.');
		}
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
constexpr int kFace = kFaceSize;
constexpr double kKnobC = 10.5; /* the disc's centre: the middle of pixel (10,10) */
constexpr double kRingR = 9.0;

void put(QImage &im, int x, int y, QRgb c)
{
	if (x >= 0 && y >= 0 && x < im.width() && y < im.height())
		im.setPixel(x, y, c);
}

/* the value ring: one pixel wide, 270 degrees from lower left clockwise over the top, in drawing order,
 * each pixel with the fraction of the sweep where it starts */
struct RingPx {
	int x, y;
	double at;
};

const QVector<RingPx> &ring()
{
	static const QVector<RingPx> pts = [] {
		QVector<RingPx> raw;
		for (int i = 0; i <= 1080; i++) {
			const double f = i / 1080.0;
			const double a = (135.0 + 270.0 * f) * kPi / 180.0;
			const int x = (int)std::floor(kKnobC + kRingR * std::cos(a)), y = (int)std::floor(kKnobC + kRingR * std::sin(a));
			if (raw.isEmpty() || raw.last().x != x || raw.last().y != y)
				raw.append({x, y, f});
		}
		/* thin the staircase: a pixel whose neighbours already touch is a corner, not the line */
		QVector<RingPx> out;
		for (int i = 0; i < raw.size(); i++) {
			if (!out.isEmpty() && i + 1 < raw.size() && std::abs(out.last().x - raw[i + 1].x) <= 1 &&
			    std::abs(out.last().y - raw[i + 1].y) <= 1)
				continue;
			out.append(raw[i]);
		}
		return out;
	}();
	return pts;
}

QImage buildKnob(int step, bool dimmed)
{
	QImage im(kFace, kFace, QImage::Format_ARGB32);
	im.fill(Qt::transparent);
	const double t = step / 31.0;
	/* lit = the value so far, in ink; unlit = the faint track. Dimmed knobs ink in Dark */
	const QRgb ink = dimmed ? shade(Dark) : shade(Darkest);
	const QRgb track = shade(Light);
	const QRgb body = shade(Light);
	/* an 11 px disc centred on pixel (10,10), with a 1 px rim */
	for (int y = 0; y < kFace; y++)
		for (int x = 0; x < kFace; x++) {
			const double d = std::hypot(x + 0.5 - kKnobC, y + 0.5 - kKnobC);
			if (d <= 5.5)
				put(im, x, y, d > 4.5 ? ink : body);
		}
	/* pointer: centre to rim */
	const double a = (135.0 + 270.0 * t) * kPi / 180.0;
	for (int k = 0; k <= 20; k++) {
		const double r = k * 0.25;
		put(im, (int)std::floor(kKnobC + r * std::cos(a)), (int)std::floor(kKnobC + r * std::sin(a)), ink);
	}
	for (const RingPx &p : ring())
		put(im, p.x, p.y, step > 0 && p.at <= t + 1e-9 ? ink : track);
	return im;
}

/* a 16x8 slide switch: on = a solid track with the thumb right; off = a pale track with the thumb left */
QImage buildSwitch(bool on, bool dimmed)
{
	QImage im(kFace, kFace, QImage::Format_ARGB32);
	im.fill(Qt::transparent);
	const QRgb ink = dimmed ? shade(Dark) : shade(Darkest);
	const int x0 = 2, y0 = 7, w = 16, h = 8;
	for (int y = y0; y < y0 + h; y++)
		for (int x = x0; x < x0 + w; x++) {
			const bool edge = y == y0 || y == y0 + h - 1 || x == x0 || x == x0 + w - 1;
			put(im, x, y, edge || on ? ink : shade(Light));
		}
	const int kx = on ? x0 + w - 8 : x0;
	for (int y = y0; y < y0 + h; y++)
		for (int x = kx; x < kx + 8; x++)
			put(im, x, y, (y == y0 || y == y0 + h - 1 || x == kx || x == kx + 7) ? ink : shade(Lightest));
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

void drawModTick(QImage &face, int step, bool dimmed)
{
	const double t = std::clamp(step, 0, 31) / 31.0;
	const double a = (135.0 + 270.0 * t) * kPi / 180.0;
	const QRgb ink = dimmed ? shade(Dark) : shade(Darkest);
	for (double r : {6.25, 7.25, 8.25})
		put(face, (int)std::floor(kKnobC + r * std::cos(a)), (int)std::floor(kKnobC + r * std::sin(a)), ink);
}

void drawDial(QImage &img, int x0, int y0, int size, double t)
{
	t = std::clamp(std::isfinite(t) ? t : 0.0, 0.0, 1.0);
	const double c = size / 2.0, r = size / 2.0;
	for (int y = 0; y < size; y++)
		for (int x = 0; x < size; x++) {
			const double d = std::hypot(x + 0.5 - c, y + 0.5 - c);
			if (d <= r)
				put(img, x0 + x, y0 + y, d > r - 1.0 ? shade(Darkest) : shade(Light));
		}
	const double a = (135.0 + 270.0 * t) * kPi / 180.0;
	for (int k = 0; k <= 16; k++) {
		const double rr = k * (r - 1.0) / 16.0;
		put(img, x0 + (int)std::floor(c + rr * std::cos(a)), y0 + (int)std::floor(c + rr * std::sin(a)), shade(Darkest));
	}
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
