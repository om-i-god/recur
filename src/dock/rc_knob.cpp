/* Recur dock — custom-painted controls (see rc_knob.h). */
#include "dock/rc_knob.h"

#include <QtCore/QRegularExpression>
#include <QtCore/QTimer>
#include <QtGui/QMouseEvent>
#include <QtGui/QPainter>
#include <QtGui/QPainterPath>
#include <QtGui/QWheelEvent>
#include <QtWidgets/QApplication>
#include <QtWidgets/QColorDialog>

#include <algorithm>
#include <cmath>

namespace {

constexpr int kBusyMs = 700;   /* a poll leaves a control alone this long after the hand moved it */
constexpr int kValueMs = 900;  /* the value text lingers this long after a turn */
constexpr double kArcStart = 225.0; /* degrees, Qt's (counter-clockwise from 3 o'clock) */
constexpr double kArcSpan = 270.0;  /* clockwise sweep */

const QColor kText(0xe6, 0xe7, 0xee);
const QColor kTextDim(0x76, 0x78, 0x86);
const QColor kTrack(0x3a, 0x3d, 0x4c);
const QColor kBodyHi(0x3a, 0x3d, 0x4b);
const QColor kBodyLo(0x1a, 0x1b, 0x22);

QFont smallFont(const QWidget *w, int px, bool bold = false)
{
	QFont f = w->font();
	f.setPixelSize(px);
	f.setBold(bold);
	return f;
}

} // namespace

/* ------------------------------------------------------------------------------------------ RcControl */

RcControl::RcControl(QWidget *parent) : QWidget(parent)
{
	setFixedSize(kWidth, kHeight);
	setAttribute(Qt::WA_Hover, true);
	setFocusPolicy(Qt::NoFocus);
}

QSize RcControl::sizeHint() const
{
	return QSize(kWidth, height());
}

void RcControl::setLabel(const QString &label)
{
	if (label == m_label)
		return;
	m_label = label;
	setToolTip(label);
	m_lines = layoutLabel(label, font(), kWidth);
	const int h = std::max(kHeight, kFace + 6 + labelHeight(m_lines, font()) + 2);
	if (h != height()) {
		setFixedHeight(h);
		updateGeometry();
	}
	update();
}

void RcControl::setAccent(const QColor &c)
{
	m_accent = c;
	update();
}

void RcControl::setDimmed(bool dimmed)
{
	if (dimmed == m_dimmed)
		return;
	m_dimmed = dimmed;
	update();
}

bool RcControl::busy() const
{
	return m_pressed || (m_lastUser.isValid() && m_lastUser.elapsed() < kBusyMs);
}

void RcControl::enterEvent(QEnterEvent *e)
{
	m_hover = true;
	update();
	QWidget::enterEvent(e);
}

void RcControl::leaveEvent(QEvent *e)
{
	m_hover = false;
	update();
	QWidget::leaveEvent(e);
}

void RcControl::touched()
{
	m_lastUser.start();
	update();
	/* repaint once the value text should fade back to the label */
	QTimer::singleShot(kValueMs + 20, this, [this] { update(); });
}

QColor RcControl::accent() const
{
	if (!m_dimmed)
		return m_accent;
	QColor g = QColor::fromHsvF(m_accent.hsvHueF() < 0 ? 0 : m_accent.hsvHueF(), 0.12f, 0.42f);
	return g;
}

bool RcControl::showingValue() const
{
	return m_pressed || (m_lastUser.isValid() && m_lastUser.elapsed() < kValueMs);
}

QRectF RcControl::faceRect() const
{
	return QRectF((width() - kFace) / 2.0, 3.0, kFace, kFace);
}

/* greedy word wrap of `text` into lines no wider than `w` (a word wider than `w` gets its own line);
 * a hyphenated word may break after its hyphen */
static QStringList wrapWords(const QString &text, const QFontMetrics &fm, int w)
{
	QStringList lines;
	QString cur;
	for (const QString &word : text.split(QLatin1Char(' '), Qt::SkipEmptyParts)) {
		QStringList parts = word.split(QLatin1Char('-'));
		for (int i = 0; i + 1 < parts.size(); i++)
			parts[i] += QLatin1Char('-');
		for (int i = 0; i < parts.size(); i++) {
			if (parts[i].isEmpty())
				continue;
			const QString glue = (i == 0 && !cur.isEmpty()) ? QStringLiteral(" ") : QString();
			const QString next = cur + glue + parts[i];
			if (!cur.isEmpty() && fm.horizontalAdvance(next) > w) {
				lines.append(cur);
				cur = parts[i];
			} else {
				cur = next;
			}
		}
	}
	if (!cur.isEmpty())
		lines.append(cur);
	return lines;
}

namespace {
constexpr int kSubPx = 8;
constexpr int kSlack = 3; /* elidedText measures a hair wider than horizontalAdvance */

bool linesFit(const QStringList &lines, const QFontMetrics &fm, int w, int maxLines)
{
	if (lines.size() > maxLines)
		return false;
	for (const QString &l : lines)
		if (fm.horizontalAdvance(l) > w)
			return false;
	return true;
}

/* at most `maxLines`: the overflow joins the last line, then every line is elided to `w` */
QStringList clampLines(QStringList lines, const QFontMetrics &fm, int w, int maxLines)
{
	if (lines.size() > maxLines) {
		const QString rest = QStringList(lines.mid(maxLines - 1)).join(QLatin1Char(' '));
		lines = lines.mid(0, maxLines - 1);
		lines.append(rest);
	}
	for (QString &l : lines)
		l = fm.elidedText(l, Qt::ElideRight, w + kSlack);
	return lines;
}
} // namespace

RcControl::LabelLines RcControl::layoutLabel(const QString &label, const QFont &base, int width)
{
	LabelLines out;
	const int w = width - kSlack;
	/* "Name (explanation)": the explanation goes small underneath */
	QString main = label.trimmed(), sub;
	static const QRegularExpression paren(QStringLiteral("^(.+?)\\s*\\((.+)\\)$"));
	const QRegularExpressionMatch m = paren.match(main);
	if (m.hasMatch()) {
		main = m.captured(1).trimmed();
		sub = m.captured(2).trimmed();
	}
	static const int tries[][2] = {{10, 100}, {9, 100}, {9, 88}};
	for (const auto &t : tries) {
		QFont f = base;
		f.setPixelSize(t[0]);
		f.setLetterSpacing(QFont::PercentageSpacing, t[1]);
		QFontMetrics fm(f);
		out.mainPx = t[0];
		out.mainStretch = t[1];
		out.main = wrapWords(main, fm, w);
		if (linesFit(out.main, fm, w, 2))
			break;
	}
	QFont mf = base;
	mf.setPixelSize(out.mainPx);
	mf.setLetterSpacing(QFont::PercentageSpacing, out.mainStretch);
	out.main = clampLines(out.main, QFontMetrics(mf), w, 2);
	if (!sub.isEmpty()) {
		QFont sf = base;
		sf.setPixelSize(kSubPx);
		QFontMetrics fm(sf);
		out.sub = clampLines(wrapWords(sub, fm, w), fm, w, 4);
	}
	return out;
}

int RcControl::labelHeight(const LabelLines &l, const QFont &base)
{
	QFont mf = base, sf = base;
	mf.setPixelSize(l.mainPx);
	sf.setPixelSize(kSubPx);
	return (int)l.main.size() * QFontMetrics(mf).lineSpacing() + (int)l.sub.size() * QFontMetrics(sf).lineSpacing();
}

void RcControl::paintLabel(QPainter &p, const QString &alt) const
{
	const bool value = !alt.isEmpty();
	QColor c = value ? m_accent.lighter(130) : (m_dimmed ? kTextDim : kText);
	if (!value && m_hover && !m_dimmed)
		c = Qt::white;
	p.setPen(c);
	QRect r(0, kFace + 6, width(), height() - kFace - 6);
	if (value) {
		p.setFont(smallFont(this, 11, true));
		p.drawText(r, Qt::AlignHCenter | Qt::AlignTop, QFontMetrics(p.font()).elidedText(alt, Qt::ElideRight, r.width()));
		return;
	}
	QFont mf = smallFont(this, m_lines.mainPx);
	mf.setLetterSpacing(QFont::PercentageSpacing, m_lines.mainStretch);
	p.setFont(mf);
	const int ml = QFontMetrics(p.font()).lineSpacing();
	for (const QString &l : m_lines.main) {
		p.drawText(QRect(r.x(), r.y(), r.width(), ml), Qt::AlignHCenter | Qt::AlignTop, l);
		r.setTop(r.top() + ml);
	}
	if (m_lines.sub.isEmpty())
		return;
	p.setFont(smallFont(this, kSubPx));
	QColor sc = m_dimmed ? kTextDim : QColor(0xa4, 0xa7, 0xb6);
	p.setPen(sc);
	const int sl = QFontMetrics(p.font()).lineSpacing();
	for (const QString &l : m_lines.sub) {
		p.drawText(QRect(r.x(), r.y(), r.width(), sl), Qt::AlignHCenter | Qt::AlignTop, l);
		r.setTop(r.top() + sl);
	}
}

/* --------------------------------------------------------------------------------------------- RcKnob */

RcKnob::RcKnob(QWidget *parent) : RcControl(parent)
{
	setCursor(Qt::SizeVerCursor);
}

void RcKnob::setRange(double min, double max, double step, bool isInt)
{
	if (!(max > min))
		max = min + 1.0;
	m_min = min;
	m_max = max;
	m_step = step > 0 ? step : 0;
	m_int = isInt;
	m_value = std::clamp(m_value, m_min, m_max);
	update();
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
	update();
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

void RcKnob::paintEvent(QPaintEvent *)
{
	QPainter p(this);
	p.setRenderHint(QPainter::Antialiasing, true);
	const QRectF face = faceRect();
	const QColor acc = accent();
	const double t = (m_value - m_min) / (m_max - m_min);
	/* bipolar ranges grow the arc from zero */
	const double zeroT = (m_min < 0 && m_max > 0) ? (0 - m_min) / (m_max - m_min) : 0.0;

	/* hover/turn glow */
	if ((m_hover || m_pressed) && !m_dimmed) {
		QRadialGradient g(face.center(), face.width() * 0.62);
		QColor a = acc;
		a.setAlpha(m_pressed ? 70 : 40);
		g.setColorAt(0.6, a);
		a.setAlpha(0);
		g.setColorAt(1.0, a);
		p.setPen(Qt::NoPen);
		p.setBrush(g);
		p.drawEllipse(face.adjusted(-5, -5, 5, 5));
	}

	/* track + value arc */
	const QRectF arcR = face.adjusted(3, 3, -3, -3);
	QPen track(kTrack, 4.0, Qt::SolidLine, Qt::RoundCap);
	p.setPen(track);
	p.setBrush(Qt::NoBrush);
	p.drawArc(arcR, (int)(kArcStart * 16), (int)(-kArcSpan * 16));
	const double a0 = kArcStart - zeroT * kArcSpan;
	const double a1 = kArcStart - t * kArcSpan;
	if (std::fabs(a1 - a0) > 0.01) {
		QPen arc(acc, 4.0, Qt::SolidLine, Qt::FlatCap);
		p.setPen(arc);
		p.drawArc(arcR, (int)(a0 * 16), (int)((a1 - a0) * 16));
	}

	/* body */
	const QRectF body = face.adjusted(9, 9, -9, -9);
	QLinearGradient bg(body.topLeft(), body.bottomLeft());
	bg.setColorAt(0, m_dimmed ? kBodyHi.darker(130) : kBodyHi);
	bg.setColorAt(1, kBodyLo);
	p.setPen(QPen(QColor(0, 0, 0, 160), 1.0));
	p.setBrush(bg);
	p.drawEllipse(body);

	/* pointer */
	const double rad = a1 * M_PI / 180.0;
	const QPointF c = face.center();
	const double r0 = body.width() * 0.5 * 0.25, r1 = body.width() * 0.5 - 2.0;
	const QPointF d(std::cos(rad), -std::sin(rad));
	p.setPen(QPen(m_dimmed ? kTextDim : QColor(Qt::white), 2.2, Qt::SolidLine, Qt::RoundCap));
	p.drawLine(c + d * r0, c + d * r1);
	/* the arc's tip */
	if (!m_dimmed) {
		const double rt = arcR.width() / 2.0;
		p.setPen(Qt::NoPen);
		p.setBrush(acc.lighter(140));
		p.drawEllipse(c + QPointF(std::cos(rad), -std::sin(rad)) * rt, 2.6, 2.6);
	}

	paintLabel(p, showingValue() ? valueText() : QString());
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
	update();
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

void RcSwitch::paintEvent(QPaintEvent *)
{
	QPainter p(this);
	p.setRenderHint(QPainter::Antialiasing, true);
	const QRectF face = faceRect();
	const QRectF pill(face.center().x() - 18, face.center().y() - 10, 36, 20);
	const QColor acc = accent();
	p.setPen(QPen(QColor(0, 0, 0, 150), 1.0));
	p.setBrush(m_on ? acc : kTrack);
	p.drawRoundedRect(pill, 10, 10);
	const QRectF thumb = m_on ? QRectF(pill.right() - 18, pill.top() + 2, 16, 16)
				  : QRectF(pill.left() + 2, pill.top() + 2, 16, 16);
	p.setBrush(m_on ? QColor(Qt::white) : QColor(0xb8, 0xba, 0xc6));
	p.drawEllipse(thumb);
	paintLabel(p, showingValue() ? (m_on ? QStringLiteral("on") : QStringLiteral("off")) : QString());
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
	update();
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

void RcSwatch::paintEvent(QPaintEvent *)
{
	QPainter p(this);
	p.setRenderHint(QPainter::Antialiasing, true);
	const QRectF face = faceRect().adjusted(7, 7, -7, -7);
	p.setPen(QPen(m_hover && !m_dimmed ? accent() : kTrack, 3.0));
	p.setBrush(m_color);
	p.drawRoundedRect(face, 7, 7);
	paintLabel(p, showingValue() ? m_color.name() : QString());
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
