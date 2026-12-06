/* Recur dock — pixel-sprite controls (see rc_knob.h). */
#include "dock/rc_knob.h"

#include "dock/rc_pixel.h"

#include <QtCore/QRegularExpression>
#include <QtCore/QTimer>
#include <QtGui/QMouseEvent>
#include <QtGui/QPainter>
#include <QtGui/QWheelEvent>
#include <QtWidgets/QApplication>
#include <QtWidgets/QColorDialog>

#include <algorithm>
#include <cmath>

namespace {

constexpr int kBusyMs = 700;  /* a poll leaves a control alone this long after the hand moved it */
constexpr int kValueMs = 900; /* the value text lingers this long after a turn */
constexpr int kFaceX = (RcControl::kCellW - rcpx::kFaceSize) / 2; /* the 20x20 face, top centre */
constexpr int kLabelY = rcpx::kFaceSize + 2; /* label rows: up to two Small lines of 6 px */

} // namespace

/* ------------------------------------------------------------------------------------------ RcControl */

RcControl::RcControl(QWidget *parent) : QWidget(parent)
{
	setFixedSize(kCellW, kCellH);
	setFocusPolicy(Qt::NoFocus);
	m_fade.setSingleShot(true);
	m_fade.setInterval(kValueMs + 20);
	QObject::connect(&m_fade, &QTimer::timeout, this, [this] { update(); });
}

void RcControl::setScale(int s)
{
	s = std::max(1, s);
	if (s == m_scale)
		return;
	m_scale = s;
	setFixedSize(kCellW * s, kCellH * s);
	updateGeometry();
	update();
}

QSize RcControl::sizeHint() const
{
	return QSize(kCellW * m_scale, kCellH * m_scale);
}

void RcControl::setLabel(const QString &label)
{
	if (label == m_label)
		return;
	m_label = label;
	setToolTip(label);
	/* the name only: a trailing "(explanation)" lives in the tooltip */
	static const QRegularExpression paren(QStringLiteral("^(.+?)\\s*\\(.+\\)$"));
	const QRegularExpressionMatch m = paren.match(label.trimmed());
	const QString name = m.hasMatch() ? m.captured(1) : label;
	/* words on one line that nearly fill the cell would sit a word-space from the next label ("MACRO 5
	 * MACRO 6"): when the words break cleanly onto two lines a little narrower, take that */
	const QStringList narrow = rcpx::wrap(rcpx::Font::Small, name, kLabelW - 4, 3);
	if (narrow.size() == 2 && narrow.join(QLatin1Char(' ')) == rcpx::fold(name).simplified())
		m_lines = narrow;
	else
		m_lines = rcpx::wrap(rcpx::Font::Small, name, kLabelW, 2);
	refresh();
}

void RcControl::setAccent(const QColor &c)
{
	m_accent = c; /* the handheld palette has no accent; kept for the API */
}

void RcControl::setDimmed(bool dimmed)
{
	if (dimmed == m_dimmed)
		return;
	m_dimmed = dimmed;
	refresh();
}

bool RcControl::busy() const
{
	return m_pressed || (m_lastUser.isValid() && m_lastUser.elapsed() < kBusyMs);
}

void RcControl::touched()
{
	m_lastUser.start();
	update();
	/* repaint once the value text should fade back to the label (a drag restarts the one timer) */
	m_fade.start();
}

bool RcControl::showingValue() const
{
	return m_pressed || (m_lastUser.isValid() && m_lastUser.elapsed() < kValueMs);
}

/* the logical 32x40 cell, rebuilt only when something it shows changed */
QString RcControl::cellKey(QString *valueText) const
{
	const bool value = showingValue();
	const QString text = value ? rcpx::fitWidth(rcpx::Font::Small, valueLabel(), kLabelW, false) : QString();
	if (valueText)
		*valueText = text;
	return QStringLiteral("%1|%2|%3%4%5")
		.arg(faceKey(), value ? text : m_label, value ? QStringLiteral("v") : QStringLiteral("l"),
		     m_dimmed ? QStringLiteral("d") : QStringLiteral("-"), m_pressed ? QStringLiteral("p") : QStringLiteral("-"));
}

void RcControl::refresh()
{
	if (m_cell.isNull() || cellKey() != m_cellKey)
		update();
}

const QImage &RcControl::cellImage() const
{
	const bool value = showingValue();
	QString text;
	const QString key = cellKey(&text);
	if (!m_cell.isNull() && key == m_cellKey)
		return m_cell;
	m_cellKey = key;
	m_builds++;
	m_cell = QImage(kCellW, kCellH, QImage::Format_ARGB32);
	m_cell.fill(rcpx::shade(rcpx::Lightest));
	QPainter p(&m_cell);
	p.drawImage(kFaceX, m_pressed ? 1 : 0, faceImage());
	p.end();
	decorate(m_cell);
	const QRgb ink = rcpx::shade(m_dimmed ? rcpx::Dark : rcpx::Darkest);
	const rcpx::Font f = rcpx::Font::Small;
	if (value) {
		rcpx::drawText(m_cell, (kCellW - rcpx::textWidth(f, text)) / 2, kLabelY, f, text, ink);
	} else {
		int y = kLabelY;
		for (const QString &l : m_lines) {
			rcpx::drawText(m_cell, (kCellW - rcpx::textWidth(f, l)) / 2, y, f, l, ink);
			y += rcpx::lineHeight(f);
		}
	}
	return m_cell;
}

void RcControl::paintEvent(QPaintEvent *)
{
	m_paints++;
	QPainter p(this);
	rcpx::blit(p, cellImage(), QPoint(0, 0), m_scale);
}

void RcControl::hideEvent(QHideEvent *e)
{
	QWidget::hideEvent(e);
	if (m_pressed && !holdsPress()) {
		m_pressed = false;
		touched(); /* busy a moment longer, as after a release */
	}
}



RcKnob::RcKnob(QWidget *parent) : RcControl(parent)
{
	setCursor(Qt::SizeVerCursor);
}

void RcKnob::setRange(double min, double max, double step, bool isInt)
{
	if (!(max > min))
		max = min + 1.0;
	step = step > 0 ? step : 0;
	/* every poll restates the core ranges: unchanged, nothing to do */
	if (min == m_min && max == m_max && step == m_step && isInt == m_int)
		return;
	m_min = min;
	m_max = max;
	m_step = step;
	m_int = isInt;
	m_value = std::clamp(m_value, m_min, m_max);
	refresh();
}

double RcKnob::snap(double v) const
{
	if (!std::isfinite(v))
		v = m_min;
	v = std::clamp(v, m_min, m_max);
	if (m_int)
		v = std::round(v);
	else if (m_step > 0)
		v = m_min + std::round((v - m_min) / m_step) * m_step;
	return std::clamp(v, m_min, m_max);
}

double RcKnob::nudge() const
{
	if (m_int)
		return 1.0;
	return m_step > 0 ? m_step : (m_max - m_min) / 100.0;
}

void RcKnob::setValue(double v)
{
	if (!std::isfinite(v))
		return;
	v = std::clamp(v, m_min, m_max);
	if (v == m_value)
		return;
	m_value = v;
	refresh(); /* a move within one face step, not showing its value, paints nothing */
}

void RcKnob::setFromUser(double v)
{
	v = snap(v);
	touched();
	if (v == m_value)
		return;
	m_value = v;
	update();
	if (onChange)
		onChange(m_value);
}

QString RcKnob::valueText() const
{
	if (m_int)
		return QString::number((long long)std::llround(m_value));
	const double q = m_step > 0 ? m_step : (m_max - m_min) / 200.0;
	int digits = (int)std::ceil(-std::log10(q > 0 ? q : 0.01));
	digits = std::clamp(digits, 0, 3);
	if (std::fabs(m_value) >= 100)
		digits = std::min(digits, 1);
	return QString::number(m_value, 'f', digits);
}

void RcKnob::setMod(double modulated, int marker)
{
	marker = std::clamp(marker, 0, 10);
	if (std::isfinite(modulated))
		m_mod = std::clamp(modulated, m_min, m_max);
	m_marker = marker;
	refresh(); /* a move within one tick step paints nothing */
}

int RcKnob::modStep() const
{
	return m_marker ? rcpx::knobStep((m_mod - m_min) / (m_max - m_min)) : -1;
}

QString RcKnob::faceKey() const
{
	QString k = QString::number(rcpx::knobStep((m_value - m_min) / (m_max - m_min)));
	if (m_marker)
		k += QStringLiteral("m%1.%2").arg(m_marker).arg(modStep());
	if (m_padMark)
		k += QStringLiteral("s%1").arg(m_padMark);
	return k;
}

QImage RcKnob::faceImage() const
{
	QImage im = rcpx::knobSprite(rcpx::knobStep((m_value - m_min) / (m_max - m_min)), m_dimmed);
	if (m_marker)
		rcpx::drawModTick(im, modStep(), m_dimmed);
	return im;
}

/* the route marker: a 5x7 tag (7x7 for M) in the cell's top-left corner, the LFO number, '+' or the audio
 * source's letter knocked out of it */
void RcKnob::setPadMark(int mark)
{
	mark = std::clamp(mark, 0, 2);
	if (mark == m_padMark)
		return;
	m_padMark = mark;
	refresh();
}

void RcKnob::decorate(QImage &cell) const
{
	const QRgb ink = rcpx::shade(m_dimmed ? rcpx::Dark : rcpx::Darkest);
	/* the right stick's pair: a 5x7 (↕) or 7x5 (↔) tag in the top-right corner, the arrow knocked out */
	if (m_padMark) {
		static const char *up[7] = {"#####", "##.##", "#...#", "##.##", "#...#", "##.##", "#####"};
		static const char *side[5] = {"#######", "##.#.##", "#.....#", "##.#.##", "#######"};
		const bool v = m_padMark == 1;
		const int w = v ? 5 : 7, h = v ? 7 : 5;
		for (int y = 0; y < h; y++)
			for (int x = 0; x < w; x++)
				cell.setPixel(kCellW - w + x, y, (v ? up[y][x] : side[y][x]) == '#' ? ink : rcpx::shade(rcpx::Lightest));
	}
	if (!m_marker || m_marker == 6)
		return;
	/* the LFO's number, '+' for several, or the audio source's letter (L M H F) */
	static const char *audio[] = {"L", "M", "H", "F"};
	const QString t = m_marker == 5 ? QStringLiteral("+") : m_marker > 6 ? QString(QLatin1String(audio[m_marker - 7]))
									      : QString::number(m_marker);
	const int w = rcpx::textWidth(rcpx::Font::Small, t) + 2;
	for (int y = 0; y < 7; y++)
		for (int x = 0; x < w; x++)
			cell.setPixel(x, y, ink);
	rcpx::drawText(cell, 1, 1, rcpx::Font::Small, t, rcpx::shade(rcpx::Lightest));
}


void RcKnob::mousePressEvent(QMouseEvent *e)
{
	if (e->button() != Qt::LeftButton) {
		e->ignore();
		return;
	}
	m_pressed = true;
	m_dragAcc = m_value;
	m_lastY = e->position().y();
	touched();
	e->accept();
}

void RcKnob::mouseMoveEvent(QMouseEvent *e)
{
	if (!m_pressed)
		return;
	const double y = e->position().y();
	const double fine = (e->modifiers() & Qt::ShiftModifier) ? 10.0 : 1.0;
	m_dragAcc += (m_lastY - y) * (m_max - m_min) / (kDragSpan * fine);
	m_dragAcc = std::clamp(m_dragAcc, m_min, m_max);
	m_lastY = y;
	setFromUser(m_dragAcc);
	e->accept();
}

void RcKnob::mouseReleaseEvent(QMouseEvent *e)
{
	if (m_pressed) {
		m_pressed = false;
		touched();
	}
	e->accept();
}

void RcKnob::mouseDoubleClickEvent(QMouseEvent *e)
{
	if (e->button() == Qt::LeftButton) {
		setFromUser(m_def);
		e->accept();
	}
}

void RcKnob::wheelEvent(QWheelEvent *e)
{
	/* a trackpad keeps scrolling after the finger lifts: that coasting must not turn the knob */
	if (e->phase() == Qt::ScrollMomentum) {
		e->accept();
		return;
	}
	/* Shift turns a mouse wheel horizontal on macOS: take whichever axis moved */
	const QPoint a = e->angleDelta();
	const int d = a.y() ? a.y() : a.x();
	if (!d) {
		e->ignore();
		return;
	}
	/* a trackpad sends small deltas: turn by whole notches, one step each */
	m_wheelAcc += d / 120.0;
	const double notches = std::trunc(m_wheelAcc);
	if (notches != 0.0) {
		m_wheelAcc -= notches;
		setFromUser(m_value + notches * nudge());
	}
	e->accept();
}

/* ------------------------------------------------------------------------------------------- RcSwitch */

RcSwitch::RcSwitch(QWidget *parent) : RcControl(parent)
{
	setCursor(Qt::PointingHandCursor);
}

void RcSwitch::setChecked(bool on)
{
	if (on == m_on)
		return;
	m_on = on;
	refresh();
}

void RcSwitch::setFromUser(bool on)
{
	touched();
	if (on == m_on)
		return;
	m_on = on;
	update();
	if (onChange)
		onChange(m_on);
}

QString RcSwitch::faceKey() const
{
	return m_on ? QStringLiteral("1") : QStringLiteral("0");
}

QImage RcSwitch::faceImage() const
{
	return rcpx::switchSprite(m_on, m_dimmed);
}

QString RcSwitch::valueLabel() const
{
	return m_on ? QStringLiteral("on") : QStringLiteral("off");
}


void RcSwitch::mousePressEvent(QMouseEvent *e)
{
	if (e->button() == Qt::LeftButton) {
		m_pressed = true;
		e->accept();
	}
}

void RcSwitch::mouseReleaseEvent(QMouseEvent *e)
{
	if (m_pressed && e->button() == Qt::LeftButton) {
		m_pressed = false;
		if (rect().contains(e->position().toPoint()))
			setFromUser(!m_on);
	}
	e->accept();
}

void RcSwitch::mouseDoubleClickEvent(QMouseEvent *e)
{
	/* the first click already toggled; a double-click lands on the default */
	if (e->button() == Qt::LeftButton) {
		setFromUser(m_def);
		e->accept();
	}
}

/* ------------------------------------------------------------------------------------------- RcSwatch */

RcSwatch::RcSwatch(QWidget *parent) : RcControl(parent)
{
	setCursor(Qt::PointingHandCursor);
}

RcSwatch::~RcSwatch()
{
	/* the dialog belongs to the window, not to us: a patch rebuild takes it down with the swatch */
	if (m_dialog)
		m_dialog->deleteLater();
}

void RcSwatch::openPicker()
{
	if (pick) {
		setFromUser(pick(m_color, window(), m_label));
		return;
	}
	if (m_dialog) {
		m_dialog->raise();
		m_dialog->activateWindow();
		return;
	}
	auto *dlg = new QColorDialog(m_color, window());
	dlg->setWindowTitle(m_label);
	dlg->setAttribute(Qt::WA_DeleteOnClose);
	const QColor orig = m_color;
	/* `this` as context: a swatch deleted meanwhile drops these connections */
	QObject::connect(dlg, &QColorDialog::currentColorChanged, this, [this](const QColor &c) { setFromUser(c); });
	QObject::connect(dlg, &QDialog::rejected, this, [this, orig] { setFromUser(orig); });
	QObject::connect(dlg, &QDialog::finished, this, [this] {
		m_pressed = false;
		touched();
	});
	m_pressed = true; /* busy while the picker is open: polls leave the colour alone */
	m_dialog = dlg;
	dlg->open();
}

void RcSwatch::setColor(const QColor &c)
{
	if (!c.isValid() || c == m_color)
		return;
	m_color = c;
	refresh();
}

void RcSwatch::setFromUser(const QColor &c)
{
	touched();
	if (!c.isValid() || c == m_color)
		return;
	m_color = c;
	update();
	if (onChange)
		onChange(m_color);
}

QString RcSwatch::faceKey() const
{
	return QString::number(m_color.rgb(), 16);
}

/* a 14x14 frame (Darkest, or Dark when dimmed) around the real colour in an 8x8 patch, centred on the
 * face's centre like a knob's disc (even 20 px face, even patch: whole-pixel margins 6|6) */
QImage RcSwatch::faceImage() const
{
	QImage im(rcpx::kFaceSize, rcpx::kFaceSize, QImage::Format_ARGB32);
	im.fill(Qt::transparent);
	QPainter p(&im);
	p.fillRect(3, 3, 14, 14, QColor::fromRgb(rcpx::shade(m_dimmed ? rcpx::Dark : rcpx::Darkest)));
	p.fillRect(6, 6, 8, 8, QColor(m_color.rgb()));
	return im;
}

QString RcSwatch::valueLabel() const
{
	return m_color.name();
}


void RcSwatch::mouseReleaseEvent(QMouseEvent *e)
{
	if (e->button() != Qt::LeftButton || !rect().contains(e->position().toPoint()))
		return;
	openPicker();
	e->accept();
}

void RcSwatch::mouseDoubleClickEvent(QMouseEvent *e)
{
	/* the first click opened the picker; a double-click restores the default (in the picker too) */
	if (e->button() == Qt::LeftButton) {
		if (m_dialog)
			m_dialog->setCurrentColor(m_def);
		setFromUser(m_def);
		e->accept();
	}
}
