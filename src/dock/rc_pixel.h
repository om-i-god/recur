/* rc_pixel — the pixel kit the handheld dock draws with: Game Boy palette, two bitmap fonts, cached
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

/* Small = 3x5 glyph in a 4x6 cell; Big = 5x7 glyph in a 6x8 cell */
enum class Font { Small, Big };

QString fold(const QString &s); /* upper-case, near-ASCII; unknown -> '?' */
bool hasGlyph(Font f, QChar c); /* after fold */
int cellWidth(Font f);
int lineHeight(Font f);
int textWidth(Font f, const QString &s); /* folded; chars*cell - 1; 0 when empty */
void drawText(QImage &img, int x, int y, Font f, const QString &s, QRgb color);
QStringList wrap(Font f, const QString &s, int maxWidth, int maxLines);

int knobStep(double t); /* 0..31 */
const QImage &knobSprite(int step, bool dimmed); /* 16x16 ARGB32, cached */
const QImage &switchSprite(bool on, bool dimmed); /* 16x16 ARGB32, cached */

int scaleFor(QSize viewport);
void blit(QPainter &p, const QImage &img, QPoint dstDevice, int s);

} // namespace rcpx
