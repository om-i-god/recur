/* rc_pixel — the pixel kit the handheld dock draws with: the four-green palette, two bitmap fonts, cached
 * knob/switch sprites and integer scaling. Everything draws at logical resolution into a QImage; the
 * caller scales by an integer with blit() (no smoothing). No Q_OBJECT, no moc. */
#pragma once

#include <QtCore/QSize>
#include <QtCore/QString>
#include <QtCore/QStringList>
#include <QtGui/QImage>
#include <QtGui/QPainter>
#include <QtGui/QRgb>

namespace rcpx {

enum Shade { Darkest, Dark, Light, Lightest };
QRgb shade(Shade s); /* #0f380f #306230 #8bac0f #9bbc0f */

constexpr QRgb kShell = 0xffc4c0b8;
constexpr QRgb kShellShadow = 0xff9d988f;
constexpr QRgb kBezel = 0xff4a4a5a;
constexpr QRgb kDpad = 0xff2c2c34;
constexpr QRgb kAB = 0xff9a2257;
constexpr QRgb kABShadow = 0xff5e1535;
constexpr QRgb kLed = 0xffe0304a;
constexpr QRgb kBezelText = 0xffc4c0b8;

constexpr int kHandheldW = 160;
constexpr int kHandheldH = 260;

/* Small = 3x5 glyphs in a 4x6 cell (M and W are 5 wide); Big = 5x7 glyphs in a 6x8 cell */
enum class Font { Small, Big };

QString fold(const QString &s); /* upper-case, near-ASCII; unknown -> '?' */
bool hasGlyph(Font f, QChar c); /* after fold */
int cellWidth(Font f); /* the usual advance (Small M and W take 2 px more) */
int lineHeight(Font f);
int textWidth(Font f, const QString &s); /* folded, in pixels: the advances less the last gap; 0 when empty */
void drawText(QImage &img, int x, int y, Font f, const QString &s, QRgb color);
/* folded, cut to maxWidth pixels (with a trailing '.' when `dot` and something was cut) */
QString fitWidth(Font f, const QString &s, int maxWidth, bool dot = true);
/* at most maxLines lines of at most maxWidth pixels, broken between words (see rc_pixel.cpp) */
QStringList wrap(Font f, const QString &s, int maxWidth, int maxLines);

int knobStep(double t); /* 0..31 */
constexpr int kFaceSize = 20; /* knob, switch and swatch faces are 20x20 */
const QImage &knobSprite(int step, bool dimmed); /* cached; value ring lit in Darkest (dimmed: Dark) */
const QImage &switchSprite(bool on, bool dimmed); /* cached */
/* a knob face's second tick: a 3 px radial mark from the disc out to the ring at `step` (0..31), the
 * position an LFO moves the knob to (Darkest; dimmed: Dark) */
void drawModTick(QImage &face, int step, bool dimmed);
/* a small dial (`size` px, odd): a rimmed disc with a pointer at t (0..1 over 270 degrees, as the knobs) */
void drawDial(QImage &img, int x, int y, int size, double t);

int scaleFor(QSize viewport);
void blit(QPainter &p, const QImage &img, QPoint dstDevice, int s);

} // namespace rcpx
