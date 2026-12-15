/* Recur dock — the knob panel as a pixel-art handheld (see rc_panel.h, rc_handheld.h). */
#include "dock/rc_panel.h"

#include "dock/rc_handheld.h"
#include "dock/rc_pixel.h"

#include <QtCore/QJsonArray>
#include <QtCore/QJsonDocument>
#include <QtGui/QKeyEvent>
#include <QtGui/QMouseEvent>
#include <QtGui/QPaintEvent>
#include <QtGui/QPainter>
#include <QtGui/QWheelEvent>
#include <QtWidgets/QScrollArea>
#include <QtWidgets/QToolTip>

extern "C" {
#include "core/rc_lfo.h"
#include "core/rc_pad.h"
#include "core/rc_preset.h"
}

#include <algorithm>
#include <cmath>
#include <type_traits>

std::function<QString(const char *, const char *)> RcPanel::text = [](const char *, const char *fallback) {
	return QString::fromUtf8(fallback);
};

namespace {

#define T_(k, f) RcPanel::text(k, f)

constexpr int kPresetHoldMs = 500;
constexpr int kPressMs = 120;    /* a pressed button shows pressed this long */
constexpr int kBlinkMs = 250;    /* LED toggles: 2 Hz */
constexpr double kSlowMs = 8.0;  /* over this the LED blinks */
QString padTip(int c, bool text); /* PAD: what a control does (defined with the page); text: in text mode */
constexpr int kPerPage = 8;      /* PATCH controls per page */
constexpr double kGlideDef = 2.0;
constexpr int kAnimMs = 67;      /* the LFO animation: 15 fps */
constexpr int kHoldMs = 700;     /* a poll leaves a setting the hand just wrote alone this long */
constexpr int kScopeRows = 15;   /* the scope's inner height */
constexpr int kScopeCols = 20;   /* and width */

const char *kShapeNames[] = {"SIN", "TRI", "SAW", "SQR", "RND"};
const char *kDivNames[] = {"8 BARS", "4 BARS", "2 BARS", "1 BAR", "1/2", "1/4", "1/8", "1/16"};
/* the audio sources as the route popup and the meters' tooltip name them */
const char *kAudioInfo[] = {"LOW: KICK + BASS", "MID: SNARE + MIDS", "HIGH: HATS + HIGHS", "FLOW: ALL ENERGY"};
/* SETUP's audio knobs: settings keys, labels (0..2, 1 = as heard) */
const char *kGainKeys[] = {"audio_sens", "audio_bass", "audio_mid", "audio_high"};
const char *kGainLabels[] = {"SENS", "BASS", "MID", "HIGH"};
const char *kGainJson[] = {"sens", "bass", "mid", "high"};
/* spec defaults: L1 sine 0.1 Hz, L2 tri 1 bar synced, L3 random 0.5 Hz, L4 saw 1/4 synced */
const double kRateDef[] = {0.1, 1.0, 0.5, 1.0};

/* the free rate's dial position: log over 0.01..10 Hz */
double rateToT(double hz)
{
	return std::log(std::clamp(hz, (double)RC_LFO_RATE_MIN, (double)RC_LFO_RATE_MAX) / RC_LFO_RATE_MIN) /
	       std::log((double)RC_LFO_RATE_MAX / RC_LFO_RATE_MIN);
}

double tToRate(double t)
{
	const double hz = RC_LFO_RATE_MIN * std::pow((double)RC_LFO_RATE_MAX / RC_LFO_RATE_MIN, std::clamp(t, 0.0, 1.0));
	/* two significant figures under 1 Hz is plenty to read and to set */
	const double q = hz < 0.1 ? 0.001 : hz < 1.0 ? 0.01 : 0.05;
	return std::clamp(std::round(hz / q) * q, (double)RC_LFO_RATE_MIN, (double)RC_LFO_RATE_MAX);
}

/* the core knobs' short names on the screen (the state's long label stays the tooltip) */
QString coreShortLabel(const QString &key, const QString &label)
{
	static const QHash<QString, QString> names = {
		{QStringLiteral("zoom"), QStringLiteral("ZOOM")},     {QStringLiteral("rotate"), QStringLiteral("ROTATE")},
		{QStringLiteral("decay"), QStringLiteral("DECAY")},   {QStringLiteral("hueShift"), QStringLiteral("HUE")},
		{QStringLiteral("saturation"), QStringLiteral("SAT")}, {QStringLiteral("inputMix"), QStringLiteral("MIX")},
		{QStringLiteral("brightness"), QStringLiteral("BRIGHT")},
	};
	return names.value(key, label);
}

QString patchDisplayName(const QString &file)
{
	QString n = file;
	if (n.endsWith(QLatin1String(".glsl")))
		n.chop(5);
	if (!n.isEmpty())
		n[0] = n[0].toUpper();
	return n;
}

QVector<double> jsonNums(const QJsonValue &v)
{
	QVector<double> out;
	if (v.isArray()) {
		for (const QJsonValue &x : v.toArray())
			out.append(x.toDouble());
	} else if (v.isDouble()) {
		out.append(v.toDouble());
	} else if (v.isBool()) {
		out.append(v.toBool() ? 1.0 : 0.0);
	}
	return out;
}

QColor colorFromNums(const QVector<double> &v)
{
	if (v.size() < 3)
		return QColor();
	auto ch = [](double x) { return std::clamp(x, 0.0, 1.0); };
	return QColor::fromRgbF((float)ch(v[0]), (float)ch(v[1]), (float)ch(v[2]));
}

} // namespace

QColor rc_color_from_int(long long v)
{
	return QColor((int)(v & 0xFF), (int)((v >> 8) & 0xFF), (int)((v >> 16) & 0xFF));
}

long long rc_color_to_int(const QColor &c)
{
	return 0xFF000000LL | (long long)c.red() | ((long long)c.green() << 8) | ((long long)c.blue() << 16);
}

QWidget *rc_panel_wrap(RcPanel *panel, QWidget *parent)
{
	/* the panel never asks for less than the handheld at scale 1, so the area scrolls only then; above
	 * that the panel is the viewport's size and picks its scale from it (no feedback loop) */
	auto *scroll = new QScrollArea(parent);
	scroll->setWidgetResizable(true);
	scroll->setFrameShape(QFrame::NoFrame);
	scroll->setWidget(panel);
	return scroll;
}

/* ------------------------------------------------------------------------------------------------ build */

RcPanel::RcPanel(QWidget *parent) : QWidget(parent)
{
	setFocusPolicy(Qt::StrongFocus);
	setAttribute(Qt::WA_OpaquePaintEvent);
	m_pressTimer.setSingleShot(true);
	m_pressTimer.setInterval(kPressMs);
	QObject::connect(&m_pressTimer, &QTimer::timeout, this, [this] {
		m_pressed = -1;
		m_tapDown = false;
		refreshChrome();
	});
	m_blink.setInterval(kBlinkMs);
	QObject::connect(&m_blink, &QTimer::timeout, this, [this] {
		m_ledOn = !m_ledOn;
		refreshChrome();
	});

	for (int m = 1; m <= 8; m++) {
		const QString key = QStringLiteral("macro%1").arg(m);
		RcKnob *k = makeKnob(key);
		k->setRange(0.0, 1.0, 0.0, false);
		k->setLabel(QStringLiteral("Macro %1").arg(m));
		m_macros.append(k);
		m_defs[key] = {0.5};
	}
	m_glide = makeKnob(QStringLiteral("morph"));
	m_glide->setRange(0.0, 10.0, 0.1, false);
	m_glide->setValue(kGlideDef);
	m_glide->setLabel(QStringLiteral("GLIDE"));
	m_glide->setToolTip(T_("Dock.GlideTip", "Glide: seconds a preset change takes to morph"));
	m_defs[QStringLiteral("morph")] = {kGlideDef};
	const char *gainTips[] = {
		"Sensitivity: how strongly Recur hears the audio source (1 = as it is)",
		"Bass gain: how much the lows (and LOW) respond (1 = as they are)",
		"Mid gain: how much the mids (and MID) respond (1 = as they are)",
		"High gain: how much the highs (and HIGH) respond (1 = as they are)",
	};
	const char *gainTipKeys[] = {"Dock.AudioSensTip", "Dock.AudioBassTip", "Dock.AudioMidTip", "Dock.AudioHighTip"};
	for (int i = 0; i < 4; i++) {
		const QString key = QLatin1String(kGainKeys[i]);
		m_gain[i] = makeKnob(key);
		m_gain[i]->setRange(0.0, 2.0, 0.01, false);
		m_gain[i]->setValue(1.0);
		m_gain[i]->setLabel(QLatin1String(kGainLabels[i]));
		m_gain[i]->setToolTip(T_(gainTipKeys[i], gainTips[i]));
		/* a setting, not a value: a poll in the next moment leaves the hand's value alone */
		m_gain[i]->onChange = [this, key](double v) {
			hold(key);
			if (onSet)
				onSet(key, QVariant(v));
		};
		m_defs[key] = {1.0};
	}

	m_clock.start();
	m_anim.setInterval(kAnimMs);
	QObject::connect(&m_anim, &QTimer::timeout, this, [this] { animTick(); });
	m_routeKnob = new RcKnob(this);
	m_routeKnob->setRange(-100.0, 100.0, 1.0, true);
	m_routeKnob->setDefault(0.0);
	m_routeKnob->setLabel(QStringLiteral("AMOUNT"));
	m_routeKnob->setToolTip(T_("Dock.RouteAmountTip", "How far the source swings this knob, either way (-100..100 %)"));
	m_routeKnob->onChange = [this](double v) { setRouteAmount(m_routeSel, v / 100.0); };
	adopt(m_routeKnob);

	setEmpty(T_("Dock.NoSource", "No Recur source. Add one to a scene (Sources → + → Recur)."));
}

RcKnob *RcPanel::makeKnob(const QString &key)
{
	auto *k = new RcKnob(this);
	k->onChange = [this, key](double v) {
		if (onSet)
			onSet(key, QVariant(v));
	};
	m_controls.insert(key, k);
	adopt(k);
	return k;
}

void RcPanel::adopt(RcControl *c)
{
	c->setScale(m_scale);
	c->installEventFilter(this);
	c->hide();
}

QSize RcPanel::sizeHint() const
{
	return QSize(rcpx::kHandheldW * m_scale, rcpx::kHandheldH * m_scale);
}

QSize RcPanel::minimumSizeHint() const
{
	return QSize(rcpx::kHandheldW, rcpx::kHandheldH);
}

QPoint RcPanel::origin() const
{
	return QPoint(std::max(0, (width() - rcpx::kHandheldW * m_scale) / 2),
		      std::max(0, (height() - rcpx::kHandheldH * m_scale) / 2));
}

QRect RcPanel::toWidget(const QRect &r) const
{
	return QRect(origin() + r.topLeft() * m_scale, r.size() * m_scale);
}

QPoint RcPanel::toLogical(QPoint pos) const
{
	const QPoint d = pos - origin();
	/* floor, so a click just left of / above the handheld does not land on its first column / row */
	auto fl = [this](int v) { return v >= 0 ? v / m_scale : -((-v + m_scale - 1) / m_scale); };
	return QPoint(fl(d.x()), fl(d.y()));
}

QRect RcPanel::screenRect() const { return toWidget(rchh::screen()); }
QRect RcPanel::stripRect() const { return toWidget(rchh::stripRect()); }
QRect RcPanel::buttonRect(Button b) const { return toWidget(rchh::buttonRect(b)); }
QRect RcPanel::nameBarRect() const { return toWidget(rchh::nameBar()); }
QRect RcPanel::sourceFieldRect() const { return toWidget(rchh::sourceFieldRect(m_empty)); }
QRect RcPanel::inputFieldRect() const { return toWidget(rchh::inputFieldRect()); }
QRect RcPanel::audioFieldRect() const { return toWidget(rchh::audioFieldRect()); }

int RcPanel::menuRowsVisible() const { return rchh::menuRows(); }

QRect RcPanel::menuRowRect(int row) const
{
	if (m_menu == MenuNone || m_menu == MenuConfirmDelete || row < m_menuFirst || row >= m_menuFirst + rchh::menuRows() ||
	    row >= m_menuRows.size())
		return QRect();
	return toWidget(rchh::menuRow(row - m_menuFirst));
}

int RcPanel::patchPages() const
{
	return std::max(1, ((int)m_patchKeys.size() + kPerPage - 1) / kPerPage);
}

/* ------------------------------------------------------------------------------------------------ input */

void RcPanel::setTab(int tab)
{
	tab = std::clamp(tab, (int)TabFeedback, (int)TabCount - 1);
	if (tab == m_tab)
		return;
	m_tab = tab;
	m_page = 0;
	layoutControls();
	refreshChrome();
	refreshPad();
}

void RcPanel::press(Button b)
{
	m_pressed = b;
	m_pressTimer.start();
	if (m_menu == MenuRoute) {
		routePress(b);
		return;
	}
	if (m_menu != MenuNone) {
		menuPress(b);
		return;
	}
	const bool bound = !m_empty;
	if (b == BtnUp || b == BtnDown) {
		const int dir = b == BtnDown ? 1 : -1;
		if (m_empty) {
			m_tab = m_tab == TabSetup ? TabFeedback : TabSetup; /* the message, or the source picker */
		} else if (m_tab == TabPatch && m_page + dir >= 0 && m_page + dir < patchPages()) {
			m_page += dir;
		} else {
			m_tab = (m_tab + dir + TabCount) % TabCount;
			m_page = m_tab == TabPatch && dir < 0 ? patchPages() - 1 : 0;
		}
		layoutControls();
	}
	refreshChrome();
	refreshPad();
	switch (b) {
	case BtnLeft:
	case BtnRight:
		if (bound)
			stepStyle(b == BtnRight ? 1 : -1);
		break;
	case BtnA:
		/* on SETUP, A opens the source list (the page says so); elsewhere it saves */
		if (m_tab == TabSetup)
			openMenu(MenuSources);
		else if (bound && onSave)
			onSave();
		break;
	case BtnB:
		if (bound && !m_presetId.isEmpty() && m_edited && onRevert)
			onRevert();
		break;
	case BtnStart:
		if (bound && onSaveAs)
			onSaveAs();
		break;
	case BtnSelect:
		if (bound && onEditCode)
			onEditCode();
		break;
	default:
		break;
	}
}

bool RcPanel::keyToButton(int key, Button *b) const
{
	switch (key) {
	case Qt::Key_Up: *b = BtnUp; return true;
	case Qt::Key_Down: *b = BtnDown; return true;
	case Qt::Key_Left: *b = BtnLeft; return true;
	case Qt::Key_Right: *b = BtnRight; return true;
	case Qt::Key_X: *b = BtnA; return true;
	case Qt::Key_Z: *b = BtnB; return true;
	case Qt::Key_Return:
	case Qt::Key_Enter: *b = BtnStart; return true;
	case Qt::Key_Backspace: *b = BtnSelect; return true;
	default: return false;
	}
}

bool RcPanel::handleKey(QKeyEvent *e)
{
	/* Shift is left alone (it is the knobs' fine-drag modifier); shortcuts with Ctrl/Alt/Cmd pass by */
	if (e->modifiers() & (Qt::ControlModifier | Qt::AltModifier | Qt::MetaModifier))
		return false;
	if (m_menu != MenuNone && e->key() == Qt::Key_Escape) {
		menuPress(BtnB);
		return true;
	}
	/* Return in a list picks the row, as A does; in the delete confirm it stays START (ignored): only A deletes */
	if (m_menu != MenuNone && m_menu != MenuConfirmDelete &&
	    (e->key() == Qt::Key_Return || e->key() == Qt::Key_Enter)) {
		press(BtnA);
		return true;
	}
	Button b;
	if (m_menu != MenuNone && e->key() == Qt::Key_Delete) {
		press(BtnSelect);
		return true;
	}
	if (keyToButton(e->key(), &b)) {
		press(b);
		return true;
	}
	return false;
}

void RcPanel::keyPressEvent(QKeyEvent *e)
{
	if (handleKey(e)) {
		e->accept();
		return;
	}
	QWidget::keyPressEvent(e);
}

void RcPanel::wheelEvent(QWheelEvent *e)
{
	if (m_menu == MenuNone && !m_empty && m_tab == TabMod) {
		int lfo = 0, line = 0;
		const int part = modPartAt(toLogical(e->position().toPoint()), &lfo, &line);
		const int d = e->angleDelta().y() ? e->angleDelta().y() : e->angleDelta().x();
		if ((part == PartRate || part == PartBpm) && d && e->phase() != Qt::ScrollMomentum) {
			m_wheelAcc += d;
			const int notches = m_wheelAcc / 120;
			m_wheelAcc -= notches * 120;
			if (notches && part == PartBpm) {
				setLfoParam(-1, "bpm", std::clamp(std::round(m_bpm) + notches, (double)RC_BPM_MIN, (double)RC_BPM_MAX));
			} else if (notches && m_lfo[lfo].sync) {
				setLfoParam(lfo, "div", std::clamp(m_lfo[lfo].div + notches, 0, RC_LFO_DIVS - 1));
			} else if (notches) {
				setLfoParam(lfo, "rate", tToRate(rateToT(m_lfo[lfo].rate) + notches / 60.0));
			}
			e->accept();
			return;
		}
	}
	if (m_menu == MenuNone || m_menu == MenuConfirmDelete || m_menu == MenuRoute) {
		if (m_menu == MenuConfirmDelete || m_menu == MenuRoute)
			e->accept(); /* the confirm holds the screen: the dock does not scroll under it */
		else
			QWidget::wheelEvent(e);
		return;
	}
	e->accept();
	/* a trackpad's coast after the finger lifts is not the user's (as with the knobs) */
	if (e->phase() == Qt::ScrollMomentum)
		return;
	m_wheelAcc += e->angleDelta().y();
	while (m_wheelAcc >= 120) {
		m_wheelAcc -= 120;
		moveMenuCursor(-1);
	}
	while (m_wheelAcc <= -120) {
		m_wheelAcc += 120;
		moveMenuCursor(1);
	}
	if (e->phase() == Qt::ScrollEnd)
		m_wheelAcc = 0;
	refreshChrome();
}

void RcPanel::mousePressEvent(QMouseEvent *e)
{
	setFocus(Qt::MouseFocusReason);
	if (e->button() != Qt::LeftButton)
		return QWidget::mousePressEvent(e);
	const QPoint lp = toLogical(e->position().toPoint());
	for (int b = BtnUp; b <= BtnSelect; b++)
		if (rchh::buttonRect(b).contains(lp)) {
			press((Button)b);
			return;
		}
	if (m_menu == MenuRoute) {
		for (int i = 0; i < kSources; i++)
			if (rchh::routeLfoRect(i).contains(lp)) {
				selectRouteLfo(i);
				return;
			}
		if (rchh::routeClearRect().contains(lp))
			clearRoute();
		return;
	}
	if (m_menu != MenuNone) {
		/* a row picks; anywhere else on (or off) the screen does nothing */
		if (m_menu == MenuConfirmDelete)
			return;
		const int n = rchh::menuRows();
		const bool more = m_menuFirst > 0 || m_menuFirst + n < m_menuRows.size();
		if (more && lp.x() >= rchh::menuArrowX()) {
			/* the arrow column: ▲ on the top row, ▼ on the bottom row scroll a row; nothing picks there */
			const bool top = rchh::menuRow(0).contains(lp), bottom = rchh::menuRow(n - 1).contains(lp);
			if (top || bottom) {
				scrollMenuBy(top ? -1 : 1);
				return;
			}
		}
		for (int i = 0; i < n; i++) {
			const int row = m_menuFirst + i;
			if (row < m_menuRows.size() && !m_menuRows[row].header && rchh::menuRow(i).contains(lp)) {
				m_menuCursor = row;
				menuPick(row);
				return;
			}
		}
		return;
	}
	if (!m_empty && rchh::nameBar().contains(lp)) {
		openMenu(MenuPresets);
		return;
	}
	if (m_tab == TabSetup) {
		if (rchh::sourceFieldRect(m_empty).contains(lp)) {
			openMenu(MenuSources);
			return;
		}
		if (!m_empty && rchh::inputFieldRect().contains(lp)) {
			openMenu(MenuInputs);
			return;
		}
		if (!m_empty && rchh::audioFieldRect().contains(lp)) {
			openMenu(MenuAudio);
			return;
		}
	}
	if (!m_empty)
		for (int t = TabFeedback; t < TabCount; t++)
			if (rchh::tabRect(t).contains(lp)) {
				setTab(t);
				return;
			}
	if (!m_empty && m_tab == TabPad) {
		padMouse(lp, false);
		return;
	}
	if (!m_empty && m_tab == TabMod) {
		int lfo = 0, line = 0;
		const int part = modPartAt(lp, &lfo, &line);
		switch (part) {
		case PartShape:
			setLfoParam(lfo, "shape", (m_lfo[lfo].shape + 1) % RC_LFO_SHAPES);
			break;
		case PartSync:
			setLfoParam(lfo, "sync", m_lfo[lfo].sync ? 0 : 1);
			break;
		case PartRate:
		case PartBpm:
			m_drag = {part, lfo, part == PartBpm ? m_bpm : m_lfo[lfo].sync ? (double)m_lfo[lfo].div : rateToT(m_lfo[lfo].rate),
				  e->position()};
			break;
		case PartScope:
			/* Shift-drag sideways: the phase offset */
			if (e->modifiers() & Qt::ShiftModifier)
				m_drag = {part, lfo, m_lfo[lfo].phase, e->position()};
			break;
		case PartRoute: {
			QStringList keys;
			routeLines(lfo, &keys);
			if (line < keys.size())
				jumpTo(keys[line]);
			break;
		}
		case PartTap:
			m_tapDown = true;
			m_pressTimer.start();
			refreshChrome();
			if (onTap)
				onTap();
			break;
		default:
			break;
		}
	}
}

void RcPanel::mouseMoveEvent(QMouseEvent *e)
{
	if (m_padDrag >= 0) {
		padMouse(toLogical(e->position().toPoint()), false);
		e->accept();
		return;
	}
	if (m_drag.part < 0 || m_tab != TabMod || m_menu != MenuNone || m_empty) {
		QWidget::mouseMoveEvent(e);
		return;
	}
	const QPointF d = (e->position() - m_drag.last) / std::max(1, m_scale);
	m_drag.last = e->position();
	const double fine = (e->modifiers() & Qt::ShiftModifier) && m_drag.part != PartScope ? 10.0 : 1.0;
	const int i = m_drag.lfo;
	switch (m_drag.part) {
	case PartBpm:
		/* 0.5 BPM a logical pixel; Shift: 0.05, kept to tenths */
		m_drag.acc = std::clamp(m_drag.acc - d.y() * 0.5 / fine, (double)RC_BPM_MIN, (double)RC_BPM_MAX);
		setLfoParam(-1, "bpm", fine > 1 ? std::round(m_drag.acc * 10.0) / 10.0 : std::round(m_drag.acc));
		break;
	case PartRate:
		if (m_lfo[i].sync) {
			/* a division every 8 logical pixels; up = faster */
			m_drag.acc = std::clamp(m_drag.acc - d.y() / (8.0 * fine), 0.0, (double)RC_LFO_DIVS - 1);
			setLfoParam(i, "div", std::round(m_drag.acc));
		} else {
			/* the whole 0.01..10 Hz span in 100 logical pixels (a knob's kDragSpan at scale 2) */
			m_drag.acc = std::clamp(m_drag.acc - d.y() / (100.0 * fine), 0.0, 1.0);
			setLfoParam(i, "rate", tToRate(m_drag.acc));
		}
		break;
	case PartScope: {
		/* one cycle per two scope widths */
		m_drag.acc += d.x() / (2.0 * kScopeCols);
		const double ph = m_drag.acc - std::floor(m_drag.acc);
		setLfoParam(i, "phase", std::round(ph * 100.0) / 100.0);
		break;
	}
	default:
		break;
	}
	e->accept();
}

void RcPanel::mouseReleaseEvent(QMouseEvent *e)
{
	if (m_padDrag >= 0)
		padMouse(toLogical(e->position().toPoint()), true);
	m_drag = Drag();
	QWidget::mouseReleaseEvent(e);
}

void RcPanel::mouseDoubleClickEvent(QMouseEvent *e)
{
	/* MOD: a double-click on a rate or the BPM puts it back to its default */
	if (e->button() == Qt::LeftButton && !m_empty && m_menu == MenuNone && m_tab == TabMod) {
		int lfo = 0, line = 0;
		const int part = modPartAt(toLogical(e->position().toPoint()), &lfo, &line);
		if (part == PartBpm) {
			setLfoParam(-1, "bpm", 120.0);
			return;
		}
		if (part == PartRate) {
			if (m_lfo[lfo].sync)
				setLfoParam(lfo, "div", lfo == 3 ? 5 : 3);
			else
				setLfoParam(lfo, "rate", kRateDef[lfo]);
			return;
		}
	}
	mousePressEvent(e);
}

bool RcPanel::event(QEvent *e)
{
	/* the strip: the pad glyph, and the readout while frozen */
	if (e->type() == QEvent::ToolTip && !m_empty) {
		auto *he = static_cast<QHelpEvent *>(e);
		const QPoint lp = toLogical(he->pos());
		const QRect glyph = rchh::padGlyphRect(readoutText());
		const QRect readout(glyph.right() + 4, rchh::stripRect().top(), 148 - glyph.right() - 4, rchh::stripRect().height());
		QString tip;
		if (m_padConnected && glyph.adjusted(-1, -2, 1, 2).contains(lp))
			tip = T_("Dock.PadTip", "A game controller is playing Recur: the sticks bend, their clicks keep the bend. "
						"Lit while something is bent");
		else if (m_frozen && readoutText() == QLatin1String("FRZ") && readout.contains(lp))
			tip = T_("Dock.FrozenTip", "Frozen: the picture holds still (the controller's X, or any preset change, ends it)");
		if (!tip.isEmpty()) {
			QToolTip::showText(he->globalPos(), tip, this);
			return true;
		}
	}
	if (e->type() == QEvent::ToolTip && !m_empty && m_menu == MenuNone && m_tab == TabPad) {
		auto *he = static_cast<QHelpEvent *>(e);
		const QString tip = padTip(rchh::padHit(toLogical(he->pos())), m_padText && m_padConnected);
		if (tip.isEmpty())
			QToolTip::hideText();
		else
			QToolTip::showText(he->globalPos(), tip, this);
		return true;
	}
	if (e->type() == QEvent::ToolTip && !m_empty && m_menu == MenuNone && m_tab == TabMod) {
		auto *he = static_cast<QHelpEvent *>(e);
		int lfo = 0, line = 0;
		QString tip;
		switch (modPartAt(toLogical(he->pos()), &lfo, &line)) {
		case PartShape: tip = T_("Dock.ModShapeTip", "LFO shape: click for the next (sine, triangle, saw, square, random)"); break;
		case PartRate:
			tip = T_("Dock.ModRateTip", "Rate: drag up or down (Shift: fine), double-click to reset. Hz when free, a "
						    "length in bars when synced");
			break;
		case PartSync: tip = T_("Dock.ModSyncTip", "S: sync this LFO to the BPM"); break;
		case PartScope:
			tip = T_("Dock.ModScopeTip", "The LFO's wave and where it is now. Shift-drag sideways: phase offset");
			break;
		case PartRoute:
			tip = T_("Dock.ModRoutesTip", "What this LFO moves: click a line to go to that knob. Right-click any "
						      "knob to route an LFO to it");
			break;
		case PartBpm: tip = T_("Dock.ModBpmTip", "Tempo for synced LFOs: drag up or down (Shift: fine)"); break;
		case PartTap:
			tip = T_("Dock.ModTapTip", "Tap the beat: sets the BPM, and the last tap becomes beat 1 of a bar");
			break;
		case PartMeter:
			tip = T_("Dock.ModMeterTip", "What Recur hears: LOW (kick + bass), MID (snare + mids), HIGH (hats + highs), "
						     "FLOW (all energy). Right-click any knob to route one to it");
			if (!m_audioHooked)
				tip += T_("Dock.ModMeterOffTip", ". Nothing heard yet: pick the audio source on SETUP");
			break;
		default: break;
		}
		if (tip.isEmpty())
			QToolTip::hideText();
		else
			QToolTip::showText(he->globalPos(), tip, this);
		return true;
	}
	return QWidget::event(e);
}

bool RcPanel::eventFilter(QObject *watched, QEvent *e)
{
	/* the controls: a click on one focuses the panel; keys reach the panel whoever holds them */
	if (watched != this && dynamic_cast<RcControl *>(watched)) {
		/* right-click: a routable knob opens its route popup; any other control ignores it */
		if ((e->type() == QEvent::MouseButtonPress || e->type() == QEvent::MouseButtonDblClick) &&
		    static_cast<QMouseEvent *>(e)->button() == Qt::RightButton) {
			setFocus(Qt::MouseFocusReason);
			if (watched != m_routeKnob && m_menu == MenuNone)
				openRoute(m_controls.key(static_cast<RcControl *>(watched)));
			return true;
		}
		if (e->type() == QEvent::ContextMenu)
			return true;
		if (e->type() == QEvent::MouseButtonPress || e->type() == QEvent::MouseButtonDblClick) {
			setFocus(Qt::MouseFocusReason);
		} else if (e->type() == QEvent::KeyPress) {
			if (handleKey(static_cast<QKeyEvent *>(e)))
				return true;
		}
	}
	return QWidget::eventFilter(watched, e);
}

/* ------------------------------------------------------------------------------------------------ paint */

void RcPanel::resizeEvent(QResizeEvent *e)
{
	QWidget::resizeEvent(e);
	const int s = rcpx::scaleFor(size());
	if (s != m_scale) {
		m_scale = s;
		m_scaledFor = -1;
		updateGeometry();
	}
	layoutControls();
	update();
}

void RcPanel::layoutControls()
{
	QHash<RcControl *, QPoint> at;
	/* a menu covers the screen: every control hides (one mid-drag lets go, see RcControl::hideEvent) */
	if (!m_empty && m_menu == MenuNone) {
		switch (m_tab) {
		case TabFeedback:
			for (int i = 0; i < m_core.size() && i < kPerPage; i++)
				at.insert(m_core[i], rchh::cellPos(i));
			break;
		case TabMacros:
			for (int i = 0; i < m_macros.size() && i < kPerPage; i++)
				at.insert(m_macros[i], rchh::cellPos(i));
			break;
		case TabPatch:
			m_page = std::clamp(m_page, 0, patchPages() - 1);
			for (int i = m_page * kPerPage; i < m_patchKeys.size() && i < (m_page + 1) * kPerPage; i++)
				if (RcControl *c = m_controls.value(m_patchKeys[i], nullptr))
					at.insert(c, rchh::cellPos(i % kPerPage));
			break;
		case TabMod:
		case TabPad:
			break;
		default:
			at.insert(m_glide, rchh::glidePos());
			for (int i = 0; i < 4; i++)
				at.insert(m_gain[i], rchh::gainPos(i));
			break;
		}
	}
	const QPoint o = origin();
	m_routeKnob->setScale(m_scale);
	if (!m_empty && m_menu == MenuRoute) {
		m_routeKnob->move(o + rchh::routeKnobPos() * m_scale);
		m_routeKnob->setVisible(true);
	} else {
		m_routeKnob->setVisible(false);
	}
	for (RcControl *c : std::as_const(m_controls)) {
		c->setScale(m_scale);
		const auto it = at.constFind(c);
		if (it == at.constEnd()) {
			c->setVisible(false);
			continue;
		}
		c->move(o + it.value() * m_scale);
		c->setVisible(true);
	}
	updateAnim();
	refreshMeters();
}

void RcPanel::refreshChrome()
{
	rchh::Chrome c;
	c.tab = m_tab;
	c.empty = m_empty;
	c.name = m_presetId.isEmpty() ? T_("Preset.Custom", "(custom)") : m_presetName;
	c.edited = !m_presetId.isEmpty() && m_edited;
	c.source = m_sourceName;
	c.readout = readoutText();
	c.ledOn = m_ledOn;
	c.pad = !m_padConnected ? 0 : padLit() ? 2 : 1;
	c.padText = m_padConnected && m_padText;
	c.pressed = m_pressed;
	c.page = m_page;
	c.pages = patchPages();
	c.noControls = m_patchKeys.isEmpty();
	c.patchName = patchDisplayName(m_patch);
	c.sourceField = m_sourceName.isEmpty() ? T_("Dock.Pick", "(pick a source)") : m_sourceName;
	c.inputField = m_inputCurrent.isEmpty() ? T_("InputSource.None", "None") : m_inputCurrent;
	c.audioField = m_audioCurrent.isEmpty() ? T_("AudioSource.None", "(none)") : m_audioCurrent;
	if (m_tab == TabMod && !m_empty) {
		for (int i = 0; i < 4; i++) {
			rchh::Chrome::ModRow r;
			r.shape = QLatin1String(kShapeNames[std::clamp(m_lfo[i].shape, 0, 4)]);
			r.rate = rateText(i);
			r.sync = m_lfo[i].sync != 0;
			r.dial = r.sync ? m_lfo[i].div / (double)(RC_LFO_DIVS - 1) : rateToT(m_lfo[i].rate);
			r.routes = routeLines(i);
			c.modRows.append(r);
		}
		c.bpm = std::fabs(m_bpm - std::round(m_bpm)) < 0.05 ? QString::number((int)std::round(m_bpm))
								    : QString::number(m_bpm, 'f', 1);
		c.bpmDial = (m_bpm - RC_BPM_MIN) / (RC_BPM_MAX - RC_BPM_MIN);
		c.tapDown = m_tapDown;
		c.audioHooked = m_audioHooked;
	}
	if (m_menu == MenuRoute) {
		c.menu = rchh::Chrome::Route;
		c.routeTitle = shortName(m_routeKey);
		const auto amt = routes(m_routeKey);
		for (int i = 0; i < kSources; i++)
			c.routeAmt[i] = (int)std::lround(amt[i] * 100.0);
		c.routeSel = m_routeSel;
		const int a = c.routeAmt[m_routeSel];
		c.routeAmount = (a > 0 ? QStringLiteral("+") : QString()) + QString::number(a) + QStringLiteral("%");
		if (m_routeSel < 4)
			c.routeInfo = QStringLiteral("LFO %1: %2 %3")
					      .arg(m_routeSel + 1)
					      .arg(QLatin1String(kShapeNames[std::clamp(m_lfo[m_routeSel].shape, 0, 4)]), rateText(m_routeSel));
		else
			c.routeInfo = QLatin1String(kAudioInfo[m_routeSel - 4]);
	} else if (m_menu == MenuConfirmDelete) {
		c.menu = rchh::Chrome::Confirm;
		c.confirmName = m_presetNames.value(m_confirmId);
	} else if (m_menu != MenuNone) {
		c.menu = rchh::Chrome::List;
		const int n = rchh::menuRows();
		for (int i = m_menuFirst; i < m_menuRows.size() && i < m_menuFirst + n; i++) {
			c.menuRows << m_menuRows[i].text;
			c.menuKinds += m_menuRows[i].header ? QLatin1Char('h') : QLatin1Char('r');
		}
		c.menuCursor = m_menuCursor >= m_menuFirst && m_menuCursor < m_menuFirst + n ? m_menuCursor - m_menuFirst : -1;
		c.moreAbove = m_menuFirst > 0;
		c.moreBelow = m_menuFirst + n < m_menuRows.size();
		/* SELECT deletes only the current user preset (on another user row it picks): say so only there */
		c.canDelete = m_menu == MenuPresets && m_menuCursor >= 0 && m_menuRows.value(m_menuCursor).user &&
			      m_menuRows.value(m_menuCursor).value == m_presetId;
	}
	const QString key = c.key();
	if (key == m_chromeKey && !m_chrome.isNull())
		return;
	m_chromeKey = key;
	const QString baseKey = c.baseKey();
	if (baseKey == m_chromeBaseKey && !m_chrome.isNull()) {
		/* only the bezel strip (readout, LED, source name) changed: redraw it, in the scaled copy too */
		const bool scaledCurrent = m_scaledFor == m_chromeBuilds;
		rchh::drawStrip(m_chrome, c);
		m_chromeBuilds++;
		const QRect strip = rchh::stripRect();
		if (scaledCurrent) {
			QPainter sp(&m_chromeScaled);
			sp.setCompositionMode(QPainter::CompositionMode_Source);
			sp.setRenderHint(QPainter::SmoothPixmapTransform, false);
			sp.drawImage(QRect(strip.topLeft() * m_scale, strip.size() * m_scale), m_chrome, strip);
			m_scaledFor = m_chromeBuilds;
		}
		update(QRect(origin() + strip.topLeft() * m_scale, strip.size() * m_scale));
		return;
	}
	m_chromeBaseKey = baseKey;
	const QImage img = rchh::build(c);
	m_chromeBuilds++;
	m_chromeBaseBuilds++;
	/* repaint only the pixels that changed */
	QRect changed;
	if (m_chrome.size() != img.size()) {
		changed = img.rect();
	} else {
		int x0 = img.width(), y0 = img.height(), x1 = -1, y1 = -1;
		for (int y = 0; y < img.height(); y++) {
			const QRgb *a = reinterpret_cast<const QRgb *>(img.constScanLine(y));
			const QRgb *b = reinterpret_cast<const QRgb *>(m_chrome.constScanLine(y));
			for (int x = 0; x < img.width(); x++)
				if (a[x] != b[x]) {
					x0 = std::min(x0, x);
					x1 = std::max(x1, x);
					y0 = std::min(y0, y);
					y1 = std::max(y1, y);
				}
		}
		if (x1 >= 0)
			changed = QRect(QPoint(x0, y0), QPoint(x1, y1));
	}
	m_chrome = img;
	if (!changed.isEmpty())
		update(QRect(origin() + changed.topLeft() * m_scale, changed.size() * m_scale));
}

void RcPanel::paintEvent(QPaintEvent *e)
{
	m_painted += e->region();
	QPainter p(this);
	/* the dock around the handheld: a dark neutral the shell's rounded corners blend into */
	p.fillRect(e->rect(), QColor::fromRgb(rcpx::kDpad));
	if (m_chrome.isNull())
		return;
	if (m_scaledFor != m_chromeBuilds) {
		m_chromeScaled = m_chrome.scaled(m_chrome.size() * m_scale, Qt::IgnoreAspectRatio, Qt::FastTransformation);
		m_scaledFor = m_chromeBuilds;
	}
	const QPoint o = origin();
	const QRect r = e->rect() & QRect(o, m_chromeScaled.size());
	if (!r.isEmpty())
		p.drawImage(r.topLeft(), m_chromeScaled, r.translated(-o));
	/* PAD: the controller, over the chrome's blank screen */
	if (!m_empty && m_menu == MenuNone && m_tab == TabPad) {
		const QRect pr = toWidget(rchh::padArea());
		if (e->rect().intersects(pr)) {
			if (m_padImg.isNull())
				refreshPad();
			if (!m_padImg.isNull())
				rcpx::blit(p, m_padImg, pr.topLeft(), m_scale);
		}
	}
	/* MOD: the scopes and the beat lamp, over the chrome */
	if (!m_empty && m_menu == MenuNone && m_tab == TabMod) {
		const double t = nowS();
		for (int i = 0; i < 4; i++) {
			const QRect sr = toWidget(rchh::modScopeInner(i));
			if (!e->rect().intersects(sr))
				continue;
			if (m_scope[i].isNull())
				refreshScope(i, t);
			rcpx::blit(p, m_scope[i], sr.topLeft(), m_scale);
		}
		const QRect br = toWidget(rchh::modBeatRect());
		if (e->rect().intersects(br))
			p.fillRect(br, QColor::fromRgb(rcpx::shade(m_beatOn ? rcpx::Darkest : rcpx::Light)));
		/* the audio meters: the latest level of each, filled up from the bottom */
		for (int i = 0; i < 4; i++) {
			const QRect in = rchh::modMeterInner(i);
			const QRect mr = toWidget(in);
			if (!e->rect().intersects(mr))
				continue;
			const int lvl = meterLevel(i);
			m_meterShown[i] = lvl;
			p.fillRect(mr, QColor::fromRgb(rcpx::shade(rcpx::Lightest)));
			if (lvl > 0)
				p.fillRect(toWidget(QRect(in.left(), in.bottom() - lvl + 1, in.width(), lvl)),
					   QColor::fromRgb(rcpx::shade(rcpx::Dark)));
		}
	}
}

/* ------------------------------------------------------------------------------------------------ state */

QString RcPanel::readoutText() const
{
	if (m_empty)
		return QStringLiteral("--");
	if (m_lagging)
		return QStringLiteral("DROP");
	/* frozen by the controller's X; an over-budget time (the LED blinks) still shows */
	if (m_frozen && m_gpuMs <= kSlowMs)
		return QStringLiteral("FRZ");
	return QString::number(m_gpuMs, 'f', 1) + QStringLiteral("MS");
}

void RcPanel::showEvent(QShowEvent *e)
{
	QWidget::showEvent(e);
	updateWarning();
	updateAnim();
	refreshPad();
}

void RcPanel::hideEvent(QHideEvent *e)
{
	QWidget::hideEvent(e);
	updateWarning(); /* hidden: the LED timer stops */
	updateAnim();    /* and so does the LFO animation */
}

void RcPanel::updateWarning()
{
	/* the LED blinks only where it can be seen: a hidden dock runs no timer */
	const bool warn = !m_empty && (m_lagging || m_gpuMs > kSlowMs) && isVisible();
	if (warn && !m_blink.isActive()) {
		m_blink.start();
	} else if (!warn && m_blink.isActive()) {
		m_blink.stop();
		m_ledOn = true;
	}
	refreshChrome();
}

void RcPanel::setEmpty(const QString &message)
{
	setAccessibleDescription(message);
	m_empty = true;
	m_lastJson.clear();
	m_presetId.clear();
	m_presetName.clear();
	m_patch.clear();
	m_patchSig.clear();
	m_presetSig.clear();
	m_presetValues.clear();
	m_edited = false;
	m_holdId.clear();
	m_routeKey.clear();
	m_routes.clear();
	m_routable.clear();
	m_padBend.clear();
	m_frozen = false;
	m_padPair = 0;
	for (int i = 0; i < 4; i++) {
		m_audio[i] = 0.0;
		m_meterShown[i] = -1;
	}
	m_audioActive = 0.0;
	m_audioHooked = false;
	updatePadMarks();
	if (m_menu != MenuNone) {
		m_menu = MenuNone;
		m_menuRows.clear();
		m_menuCursor = -1;
		m_confirmId.clear();
		m_menuPickId.clear();
	}
	if (m_tab != TabSetup)
		m_tab = TabFeedback;
	m_page = 0;
	layoutControls();
	updateWarning();
}

void RcPanel::setSources(const QVector<QPair<QString, QString>> &sources, const QString &currentUuid)
{
	QString name;
	for (const auto &s : sources)
		if (s.first == currentUuid)
			name = s.second;
	if (sources == m_sources && currentUuid == m_sourceUuid && name == m_sourceName)
		return;
	m_sources = sources;
	m_sourceUuid = currentUuid;
	m_sourceName = name;
	if (m_menu == MenuSources)
		rebuildMenuRows();
	refreshChrome();
}

void RcPanel::setInputs(const QStringList &names, const QString &current)
{
	if (names == m_inputNames && current == m_inputCurrent)
		return;
	m_inputNames = names;
	m_inputCurrent = current;
	if (m_menu == MenuInputs)
		rebuildMenuRows();
	refreshChrome();
}

void RcPanel::setAudioSources(const QStringList &names, const QString &current)
{
	if (names == m_audioNames && current == m_audioCurrent)
		return;
	m_audioNames = names;
	m_audioCurrent = current;
	if (m_menu == MenuAudio)
		rebuildMenuRows();
	refreshChrome();
}

void RcPanel::setPresetValues(const QHash<QString, QVector<double>> &values)
{
	m_presetValues = values;
	refreshDefaults();
}

void RcPanel::setPad(bool connected, bool active)
{
	if (connected == m_padConnected && active == m_padActive)
		return;
	m_padConnected = connected;
	m_padActive = connected && active;
	updatePadMarks();
	refreshChrome();
	refreshPad();
}

void RcPanel::setPadText(bool text)
{
	if (text == m_padText)
		return;
	m_padText = text;
	m_padLast = -1; /* the footer starts on what the mode is */
	refreshChrome();
	refreshPad();
}

/* the state's "pad": bends per core key, freeze, the right stick's macro pair */
void RcPanel::applyPad(const QJsonObject &st)
{
	const QJsonObject pad = st.value(QLatin1String("pad")).toObject();
	QHash<QString, double> bend;
	const QJsonObject b = pad.value(QLatin1String("bend")).toObject();
	for (auto it = b.constBegin(); it != b.constEnd(); ++it) {
		const double v = it.value().toDouble();
		if (std::isfinite(v) && v != 0.0)
			bend.insert(it.key(), std::clamp(v, -1.0, 1.0));
	}
	m_padBend = bend;
	m_frozen = pad.value(QLatin1String("frozen")).toBool();
	m_padPair = std::clamp(pad.value(QLatin1String("pair")).toInt(), 0, 3);
	updatePadMarks();
	refreshPad();
}

/* MACRO: the right stick's pair (↕ the first, ↔ the second), while a pad is connected */
void RcPanel::updatePadMarks()
{
	for (int i = 0; i < m_macros.size(); i++) {
		int mark = 0;
		if (m_padConnected && !m_empty)
			mark = i == 2 * m_padPair ? 1 : i == 2 * m_padPair + 1 ? 2 : 0;
		m_macros[i]->setPadMark(mark);
	}
}

/* ------------------------------------------------------------------------------------------------ PAD */

namespace {

/* what each control does, as the PAD page's footer says it (pixel font: plain words, 33 columns) */
const char *padWhat(int c)
{
	switch (c) {
	case rcpad::A: return "A: TAP THE TEMPO";
	case rcpad::B: return "B: BACK TO THE PRESET";
	case rcpad::X: return "X: FREEZE ON / OFF";
	case rcpad::Y: return "Y: HUE KICK";
	case rcpad::Select: return "SELECT: SHUFFLE. +START = TEXT";
	case rcpad::Start: return "START: KEEP ALL. +SELECT = TEXT";
	case rcpad::LStick: return "L STICK: ZOOM + TURN. CLICK KEEPS";
	case rcpad::RStick: return "R STICK: MACRO PAIR. CLICK KEEPS";
	case rcpad::L: return "L: PREVIOUS VARIATION";
	case rcpad::R: return "R: NEXT VARIATION";
	case rcpad::Up:
	case rcpad::Down: return "▲▼: WHICH MACROS THE R STICK BENDS";
	case rcpad::Left:
	case rcpad::Right: return "◀▶: A NEW STYLE";
	case rcpad::L2: return "L2 HOLD: SMEAR (LONG TRAILS)";
	case rcpad::R2: return "R2 HOLD: FLASH";
	default: return nullptr;
	}
}

/* text mode (Select + Start): what each control does to Text Animation */
const char *padWhatText(int c)
{
	switch (c) {
	case rcpad::A: return "A: DROP NOW";
	case rcpad::B: return "B: HIDE / SHOW THE TEXT";
	case rcpad::X: return "X: HOLD THE MOTION / LET GO";
	case rcpad::Y: return "Y: COLOURS A QUARTER TURN ON";
	case rcpad::Select: return "SELECT: ANY STYLE. +START = RECUR";
	case rcpad::Start: return "START: AUTO ON/OFF. +SELECT=RECUR";
	case rcpad::LStick: return "L STICK: TURN, TILT. CLICK RESETS";
	case rcpad::RStick: return "R STICK: HUE, TWIST. CLICK RESETS";
	case rcpad::L: return "L: PREVIOUS PHRASE";
	case rcpad::R: return "R: NEXT PHRASE";
	case rcpad::Up:
	case rcpad::Down: return "▲▼: PREVIOUS / NEXT PRESET";
	case rcpad::Left:
	case rcpad::Right: return "◀▶: PREVIOUS / NEXT STYLE";
	case rcpad::L2: return "L2 HOLD: ECHO (COLOUR TRAILS)";
	case rcpad::R2: return "R2 HOLD: FLASH";
	default: return nullptr;
	}
}

/* the same for the tooltip, in sentences */
QString padTip(int c, bool text)
{
	if (text) {
		switch (c) {
		case rcpad::A: return T_("Dock.PadTextA", "A: a drop now (flash, the phrase decoded big)");
		case rcpad::B: return T_("Dock.PadTextB", "B: fade the text out, again to bring it back");
		case rcpad::X: return T_("Dock.PadTextX", "X: ease the motion to a stop, again to let it go");
		case rcpad::Y: return T_("Dock.PadTextY", "Y: the colours glide a quarter turn on, and stay");
		case rcpad::Select: return T_("Dock.PadTextSelect", "SELECT: any other style. With START: back to Recur");
		case rcpad::Start: return T_("Dock.PadTextStart", "START: Auto, again for the style it left. With SELECT: back to Recur");
		case rcpad::LStick:
			return T_("Dock.PadTextLStick", "Left stick: left/right turns the figure, up/down tilts it. Click: back to the look");
		case rcpad::RStick:
			return T_("Dock.PadTextRStick", "Right stick: left/right turns the colours, up/down twists. Click: back to the look");
		case rcpad::L: return T_("Dock.PadTextL", "L: the previous phrase");
		case rcpad::R: return T_("Dock.PadTextR", "R: the next phrase");
		case rcpad::Up:
		case rcpad::Down: return T_("Dock.PadTextUpDown", "D-pad up/down: the previous / next preset");
		case rcpad::Left:
		case rcpad::Right: return T_("Dock.PadTextLeftRight", "D-pad left/right: the previous / next style");
		case rcpad::L2: return T_("Dock.PadTextL2", "L2: hold for the echo (trails that cycle colour)");
		case rcpad::R2: return T_("Dock.PadTextR2", "R2: hold to flash brighter");
		default: return QString();
		}
	}
	switch (c) {
	case rcpad::A: return T_("Dock.PadA", "A: tap the tempo (sets the BPM; the last tap is beat 1)");
	case rcpad::B: return T_("Dock.PadB", "B: back to the preset as saved");
	case rcpad::X: return T_("Dock.PadX", "X: freeze the picture, again to let go");
	case rcpad::Y: return T_("Dock.PadY", "Y: hue kick (a quarter turn of colour that eases back)");
	case rcpad::Select: return T_("Dock.PadSelect", "SELECT: shuffle the patch's controls (on release). With START: the controller plays Text Animation");
	case rcpad::Start: return T_("Dock.PadStart", "START: keep every bend as the new values (on release). With SELECT: the controller plays Text Animation");
	case rcpad::LStick:
		return T_("Dock.PadLStick", "Left stick: up/down zoom, left/right turn; springs back. Drag it here; click it to keep the bend");
	case rcpad::RStick:
		return T_("Dock.PadRStick", "Right stick: bends the macro pair (up/down the first, left/right the second). Drag it here; "
					    "click it to keep the bend");
	case rcpad::L: return T_("Dock.PadL", "L: the previous variation of this style");
	case rcpad::R: return T_("Dock.PadR", "R: the next variation of this style");
	case rcpad::Up:
	case rcpad::Down: return T_("Dock.PadUpDown", "D-pad up/down: which macro pair the right stick bends");
	case rcpad::Left:
	case rcpad::Right: return T_("Dock.PadLeftRight", "D-pad left/right: the previous / next style");
	case rcpad::L2: return T_("Dock.PadL2", "L2: hold for SMEAR (long trails)");
	case rcpad::R2: return T_("Dock.PadR2", "R2: hold for FLASH");
	default: return QString();
	}
}

} // namespace

QString RcPanel::padFooter() const
{
	if (m_padText && m_padConnected) {
		if (const char *w = padWhatText(m_padLast))
			return QString::fromUtf8(w);
		return QStringLiteral("TEXT: ◀▶ STYLE ▲▼ PRESET");
	}
	if (const char *w = padWhat(m_padLast))
		return QLatin1String(w);
	return m_padConnected ? QStringLiteral("PRESS A BUTTON TO SEE ITS JOB") : QStringLiteral("NO PAD: CLICK AND DRAG TO PLAY");
}

void RcPanel::setPadName(const QString &name)
{
	if (name == m_padName)
		return;
	m_padName = name;
	refreshPad();
}

void RcPanel::setPadView(const rcpad::View &v)
{
	const unsigned fresh = v.held & ~m_padView.held;
	if (fresh) {
		for (int c = 0; c < rcpad::CtlCount; c++)
			if (fresh & rcpad::bit(c)) {
				m_padLast = c;
				break;
			}
	} else if (std::hypot(v.rx, v.ry) > 0.5f && std::hypot(m_padView.rx, m_padView.ry) <= 0.5f) {
		m_padLast = rcpad::RStick;
	} else if (std::hypot(v.lx, v.ly) > 0.5f && std::hypot(m_padView.lx, m_padView.ly) <= 0.5f) {
		m_padLast = rcpad::LStick;
	}
	m_padView = v;
	refreshPad();
}

/* rebuild the page's picture if what it shows changed, and repaint only it */
void RcPanel::refreshPad()
{
	if (m_empty || m_menu != MenuNone || m_tab != TabPad)
		return;
	if (!isVisible()) {
		m_padKey.clear(); /* rebuilt when shown */
		return;
	}
	rchh::PadPage pg;
	pg.view = m_padView;
	pg.connected = m_padConnected;
	pg.text = m_padConnected && m_padText;
	pg.frozen = m_frozen;
	pg.padName = m_padName;
	pg.pair = m_padPair;
	if (2 * m_padPair + 1 < m_macros.size()) {
		pg.pairUp = m_macros[2 * m_padPair]->label();
		pg.pairSide = m_macros[2 * m_padPair + 1]->label();
	}
	pg.footer = padFooter();
	const QString key = pg.key();
	if (key == m_padKey && !m_padImg.isNull())
		return;
	m_padKey = key;
	m_padImg = rchh::buildPad(pg);
	m_padBuilds++;
	update(toWidget(rchh::padArea()));
}

QRect RcPanel::padControlRect(int ctl) const
{
	QRect r;
	const QRect a = rchh::padArea();
	for (int y = a.top(); y <= a.bottom(); y++)
		for (int x = a.left(); x <= a.right(); x++)
			if (rchh::padHit(QPoint(x, y)) == ctl)
				r |= QRect(x, y, 1, 1);
	return r.isEmpty() ? QRect() : toWidget(r);
}

/* the page's mouse at logical `lp`: a press (m_padDrag < 0), a drag, or the release */
void RcPanel::padMouse(QPoint lp, bool release)
{
	const bool stick = m_padDrag == rcpad::LStick || m_padDrag == rcpad::RStick;
	if (m_padDrag < 0 && !release) {
		const int c = rchh::padHit(lp);
		if (c < 0)
			return;
		m_padDrag = c;
		m_padLast = c;
		m_padFrom = lp;
		m_padMoved = false;
		m_padVirt = rcpad::View();
		if (c == rcpad::L2)
			m_padVirt.l2 = 1.0f;
		else if (c == rcpad::R2)
			m_padVirt.r2 = 1.0f;
		else if (c != rcpad::LStick && c != rcpad::RStick)
			m_padVirt.held = rcpad::bit(c);
		if (onPadVirtual && (m_padVirt.l2 > 0 || m_padVirt.r2 > 0 || m_padVirt.held))
			onPadVirtual(m_padVirt, false, false);
		if (c != rcpad::LStick && c != rcpad::RStick && c != rcpad::L2 && c != rcpad::R2 && onPadPress)
			onPadPress(c);
		refreshPad();
		return;
	}
	if (m_padDrag < 0)
		return;
	if (release) {
		const int c = m_padDrag;
		m_padDrag = -1;
		if (stick && !m_padMoved && onPadPress)
			onPadPress(c); /* a click on the stick is its click: keep */
		m_padVirt = rcpad::View();
		if (onPadVirtual)
			onPadVirtual(m_padVirt, false, false);
		return;
	}
	if (!stick)
		return;
	/* full tilt 2 travels from where the drag started; y up */
	const QPoint d = lp - m_padFrom;
	if (std::abs(d.x()) + std::abs(d.y()) >= 2)
		m_padMoved = true;
	if (!m_padMoved)
		return;
	float x = d.x() / (2.0f * rchh::kPadTravel), y = -d.y() / (2.0f * rchh::kPadTravel);
	const float len = std::hypot(x, y);
	if (len > 1.0f) {
		x /= len;
		y /= len;
	}
	const bool left = m_padDrag == rcpad::LStick;
	(left ? m_padVirt.lx : m_padVirt.rx) = x;
	(left ? m_padVirt.ly : m_padVirt.ry) = y;
	if (onPadVirtual)
		onPadVirtual(m_padVirt, left, !left);
}

void RcPanel::setLagging(bool lagging)
{
	if (lagging == m_lagging)
		return;
	m_lagging = lagging;
	updateWarning();
}

bool RcPanel::presetIsUser() const
{
	return m_presetUser.value(m_presetId, false);
}

void RcPanel::refreshDefaults()
{
	for (auto it = m_controls.cbegin(); it != m_controls.cend(); ++it) {
		QVector<double> d = m_presetValues.value(it.key());
		if (d.isEmpty())
			d = m_defs.value(it.key());
		if (d.isEmpty())
			continue;
		if (auto *k = dynamic_cast<RcKnob *>(it.value()))
			k->setDefault(d[0]);
		else if (auto *s = dynamic_cast<RcSwitch *>(it.value()))
			s->setDefault(d[0] != 0.0);
		else if (auto *c = dynamic_cast<RcSwatch *>(it.value()))
			c->setDefault(colorFromNums(d));
	}
}

bool RcPanel::applyState(const QByteArray &json)
{
	/* the poll repeats itself most of the time: nothing to do (unless a pick is waiting to be confirmed) */
	if (!m_empty && m_holdId.isEmpty() && json == m_lastJson)
		return false;
	QJsonParseError err;
	const QJsonDocument doc = QJsonDocument::fromJson(json, &err);
	if (err.error != QJsonParseError::NoError || !doc.isObject())
		return false;
	m_lastJson = json;
	const QJsonObject st = doc.object();
	bool relayout = m_empty;
	m_empty = false;

	const QString stateId = st.value(QLatin1String("preset")).toString();
	const bool holding = !m_holdId.isEmpty() && stateId != m_holdId && m_hold.isValid() && m_hold.elapsed() < kPresetHoldMs;
	if (!holding) {
		m_holdId.clear();
		m_presetId = stateId;
		m_presetName = st.value(QLatin1String("preset_name")).toString();
		rememberStyle(stateId);
		m_edited = st.value(QLatin1String("edited")).toBool();
	}
	m_gpuMs = st.value(QLatin1String("gpu_ms")).toDouble();

	/* core knobs: (re)made when the core table changes, otherwise relabelled/ranged/dimmed in place */
	const QJsonArray core = st.value(QLatin1String("core")).toArray();
	QStringList keys;
	for (const QJsonValue &c : core)
		keys.append(c.toObject().value(QLatin1String("key")).toString());
	if (keys != m_coreKeys) {
		for (RcKnob *k : m_core) {
			m_controls.remove(m_controls.key(k));
			k->hide();
			k->deleteLater();
		}
		m_core.clear();
		m_coreKeys = keys;
		for (const QString &key : keys)
			m_core.append(makeKnob(key));
		relayout = true;
	}
	for (int i = 0; i < core.size() && i < m_core.size(); i++) {
		const QJsonObject c = core[i].toObject();
		RcKnob *k = m_core[i];
		const QString label = c.value(QLatin1String("label")).toString();
		k->setLabel(coreShortLabel(keys[i], label));
		k->setToolTip(label);
		k->setRange(c.value(QLatin1String("min")).toDouble(), c.value(QLatin1String("max")).toDouble(), 0.0, false);
		k->setDimmed(!c.value(QLatin1String("used")).toBool(true));
		m_defs[keys[i]] = {c.value(QLatin1String("def")).toDouble()};
	}

	/* macros: the patch's labels, unused ones dimmed */
	for (const QJsonValue &mv : st.value(QLatin1String("macros")).toArray()) {
		const QJsonObject m = mv.toObject();
		const int n = m.value(QLatin1String("n")).toInt();
		if (n < 1 || n > m_macros.size())
			continue;
		m_macros[n - 1]->setLabel(m.value(QLatin1String("label")).toString());
		m_macros[n - 1]->setDimmed(!m.value(QLatin1String("used")).toBool(true));
	}

	/* patch controls: rebuilt only when they change */
	const QString patch = st.value(QLatin1String("patch")).toString();
	const QJsonArray uniforms = st.value(QLatin1String("uniforms")).toArray();
	const QString sig = patch + QLatin1Char('|') + QString::fromUtf8(QJsonDocument(uniforms).toJson(QJsonDocument::Compact));
	m_patch = patch;
	const bool patchChanged = sig != m_patchSig;
	if (sig != m_patchSig) {
		m_patchSig = sig;
		rebuildPatch(uniforms);
		relayout = true;
	}

	const QString presetsBefore = m_presetSig;
	rebuildPresets(st.value(QLatin1String("presets")).toArray());
	refreshDefaults();

	/* a menu does not outlive what it was about: the confirm closes when its preset is no longer current
	 * or the patch changed; a list closes on a patch change, unless that is the preset SELECT just picked */
	if (m_menu == MenuConfirmDelete && (patchChanged || m_presetId != m_confirmId || !presetIsUser())) {
		closeMenu();
	} else if (m_menu != MenuNone && m_menu != MenuConfirmDelete && patchChanged &&
		   !(m_menu == MenuPresets && !m_menuPickId.isEmpty() && m_presetId == m_menuPickId)) {
		closeMenu();
	} else if (m_menu == MenuPresets && m_presetSig != presetsBefore) {
		rebuildMenuRows();
	}

	applyMod(st);
	applyPad(st);
	applyAudio(st);
	if (m_menu == MenuRoute && !m_routable.contains(m_routeKey))
		closeMenu();

	bool moved = false;
	applyValues(st.value(QLatin1String("values")).toObject(), &moved);
	updateModKnobs(false);
	if (m_menu == MenuRoute && !m_routeKnob->busy())
		m_routeKnob->setValue(std::round(routes(m_routeKey)[m_routeSel] * 100.0));
	/* glide time: a setting of the source, not a value that glides */
	if (!m_glide->busy()) {
		const double g = st.value(QLatin1String("morph")).toDouble(kGlideDef);
		if (std::fabs(m_glide->value() - g) > 1e-9)
			m_glide->setValue(g);
	}
	if (relayout)
		layoutControls();
	updateWarning();
	updateAnim();
	refreshMeters();
	return moved;
}

/* the state's "audio": the four sources' latest values (drawn as they are: audio is too jumpy to
 * extrapolate), whether the source is hooked, and the gains for SETUP's knobs */
void RcPanel::applyAudio(const QJsonObject &st)
{
	const QJsonObject a = st.value(QLatin1String("audio")).toObject();
	static const char *names[] = {"low", "mid", "high", "flow"};
	auto unit = [](double v) { return std::isfinite(v) ? std::clamp(v, 0.0, 1.0) : 0.0; };
	for (int i = 0; i < 4; i++)
		m_audio[i] = unit(a.value(QLatin1String(names[i])).toDouble());
	m_audioActive = unit(a.value(QLatin1String("active")).toDouble());
	m_audioHooked = a.value(QLatin1String("hooked")).toBool();
	const QJsonObject gain = a.value(QLatin1String("gain")).toObject();
	for (int i = 0; i < 4; i++) {
		const QJsonValue v = gain.value(QLatin1String(kGainJson[i]));
		if (!v.isDouble() || m_gain[i]->busy() || held(QLatin1String(kGainKeys[i])))
			continue;
		if (std::fabs(m_gain[i]->value() - v.toDouble()) > 1e-6)
			m_gain[i]->setValue(v.toDouble());
	}
}

int RcPanel::meterLevel(int i) const
{
	return (int)std::lround(m_audio[i] * rchh::kMeterRows);
}

bool RcPanel::refreshMeters()
{
	if (m_empty || m_menu != MenuNone || m_tab != TabMod || !isVisible()) {
		/* not shown: the next time MOD shows, every meter repaints */
		for (int &l : m_meterShown)
			l = -1;
		return false;
	}
	bool any = false;
	for (int i = 0; i < 4; i++)
		if (meterLevel(i) != m_meterShown[i]) {
			update(toWidget(rchh::modMeterInner(i)));
			any = true;
		}
	return any;
}

bool RcPanel::audioLive() const
{
	if (m_empty || m_menu != MenuNone || !isVisible())
		return false;
	if (m_audioActive <= 0.0 && m_audio[0] <= 0.0 && m_audio[1] <= 0.0 && m_audio[2] <= 0.0 && m_audio[3] <= 0.0)
		return false;
	if (m_tab == TabMod)
		return true;
	for (auto it = m_routes.cbegin(); it != m_routes.cend(); ++it) {
		RcControl *c = m_controls.value(it.key(), nullptr);
		if (c && c->isVisible())
			for (int i = 4; i < kSources; i++)
				if (it.value()[i] != 0.0)
					return true;
	}
	return false;
}

void RcPanel::applyValues(const QJsonObject &values, bool *moved)
{
	for (auto it = values.constBegin(); it != values.constEnd(); ++it) {
		RcControl *c = m_controls.value(it.key(), nullptr);
		if (!c || c->busy())
			continue;
		const QVector<double> v = jsonNums(it.value());
		if (v.isEmpty())
			continue;
		if (auto *k = dynamic_cast<RcKnob *>(c)) {
			if (std::fabs(k->value() - v[0]) > 1e-6 * std::max(1.0, k->maximum() - k->minimum())) {
				const double before = k->value();
				k->setValue(v[0]);
				if (k->value() != before)
					*moved = true;
			}
		} else if (auto *s = dynamic_cast<RcSwitch *>(c)) {
			if (s->isChecked() != (v[0] != 0.0)) {
				s->setChecked(v[0] != 0.0);
				*moved = true;
			}
		} else if (auto *w = dynamic_cast<RcSwatch *>(c)) {
			const QColor col = colorFromNums(v);
			if (col.isValid() && col != w->color()) {
				w->setColor(col);
				*moved = true;
			}
		}
	}
}

void RcPanel::rebuildPresets(const QJsonArray &presets)
{
	QString sig;
	for (const QJsonValue &pv : presets) {
		const QJsonObject p = pv.toObject();
		sig += p.value(QLatin1String("id")).toString() + QLatin1Char('\x1f') + p.value(QLatin1String("name")).toString() +
		       QLatin1Char('\x1f') + (p.value(QLatin1String("user")).toBool() ? QLatin1Char('u') : QLatin1Char('f')) +
		       QLatin1Char('\x1e');
	}
	if (sig == m_presetSig)
		return;
	m_presetSig = sig;
	m_presetOrder.clear();
	m_presetUser.clear();
	m_presetNames.clear();
	m_presetPatch.clear();
	for (const QJsonValue &pv : presets) {
		const QJsonObject p = pv.toObject();
		const QString id = p.value(QLatin1String("id")).toString();
		m_presetOrder.append(id);
		m_presetPatch.insert(id, p.value(QLatin1String("patch")).toString());
		m_presetUser.insert(id, p.value(QLatin1String("user")).toBool());
		m_presetNames.insert(id, p.value(QLatin1String("name")).toString());
	}
}

void RcPanel::holdPreset(const QString &id)
{
	m_presetId = id;
	m_presetName = m_presetNames.value(id, m_presetName);
	m_edited = false;
	m_holdId = id;
	m_hold.start();
	rememberStyle(id);
}

QString RcPanel::styleOf(const QString &id) const
{
	const QString p = m_presetPatch.value(id);
	return p.isEmpty() ? id : p;
}

void RcPanel::rememberStyle(const QString &id)
{
	if (!id.isEmpty() && m_presetOrder.contains(id))
		m_lastInStyle.insert(styleOf(id), id);
}

QStringList RcPanel::styles() const
{
	QStringList out;
	for (const QString &id : m_presetOrder) {
		const QString s = styleOf(id);
		if (!out.contains(s))
			out.append(s);
	}
	std::sort(out.begin(), out.end()); /* byte order, as the controller's L / R stepping sorts them */
	return out;
}

void RcPanel::stepStyle(int dir)
{
	const QStringList all = styles();
	const int n = (int)all.size();
	if (!n)
		return;
	/* from the preset shown (a pick still on hold counts), else the patch running */
	QString cur = m_presetOrder.contains(m_presetId) ? styleOf(m_presetId) : m_patch;
	int i = (int)all.indexOf(cur);
	i = i < 0 ? (dir > 0 ? 0 : n - 1) : ((i + dir) % n + n) % n;
	const QString style = all[i];
	QString id = m_lastInStyle.value(style);
	if (id.isEmpty() || !m_presetOrder.contains(id) || styleOf(id) != style) {
		id.clear();
		for (const QString &p : std::as_const(m_presetOrder))
			if (styleOf(p) == style) {
				id = p;
				break;
			}
	}
	if (id.isEmpty())
		return;
	holdPreset(id);
	refreshChrome();
	if (onPreset)
		onPreset(id);
}

void RcPanel::rebuildPatch(const QJsonArray &uniforms)
{
	m_patchRebuilds++;
	/* the old controls may be mid-event (a turn that led here): hide now, delete later */
	for (const QString &key : std::as_const(m_patchKeys))
		if (RcControl *c = m_controls.take(key)) {
			c->hide();
			c->deleteLater();
		}
	m_patchKeys.clear();
	for (auto it = m_defs.begin(); it != m_defs.end();)
		it = it.key().startsWith(QLatin1String("u.")) ? m_defs.erase(it) : std::next(it);

	/* state order, grouped: each group's controls together, groups in order of first appearance */
	QStringList groups;
	for (const QJsonValue &uv : uniforms) {
		const QString g = uv.toObject().value(QLatin1String("group")).toString();
		if (!groups.contains(g))
			groups.append(g);
	}
	for (const QString &g : groups) {
		for (const QJsonValue &uv : uniforms) {
			const QJsonObject u = uv.toObject();
			if (u.value(QLatin1String("group")).toString() != g)
				continue;
			const QString key = u.value(QLatin1String("key")).toString();
			const QString type = u.value(QLatin1String("type")).toString();
			const QVector<double> def = jsonNums(u.value(QLatin1String("def")));
			m_defs[key] = def;
			RcControl *c = nullptr;
			if (type == QLatin1String("bool")) {
				auto *s = new RcSwitch(this);
				s->onChange = [this, key](bool on) {
					if (onSet)
						onSet(key, QVariant(on));
				};
				c = s;
			} else if (type == QLatin1String("color")) {
				auto *w = new RcSwatch(this);
				w->setColor(colorFromNums(def));
				w->onChange = [this, key](const QColor &col) {
					if (onSet)
						onSet(key, QVariant((qlonglong)rc_color_to_int(col)));
				};
				c = w;
			} else {
				auto *k = new RcKnob(this);
				k->setRange(u.value(QLatin1String("min")).toDouble(), u.value(QLatin1String("max")).toDouble(),
					    u.value(QLatin1String("step")).toDouble(), type == QLatin1String("int"));
				if (!def.isEmpty())
					k->setValue(def[0]);
				k->onChange = [this, key](double val) {
					if (onSet)
						onSet(key, QVariant(val));
				};
				c = k;
			}
			c->setLabel(u.value(QLatin1String("label")).toString());
			m_controls.insert(key, c);
			m_patchKeys.append(key);
			adopt(c);
		}
	}
	m_page = std::clamp(m_page, 0, patchPages() - 1);
}

/* ------------------------------------------------------------------------------------------------- menu */

bool RcPanel::menuRowIsHeader(int row) const
{
	return row >= 0 && row < m_menuRows.size() && m_menuRows[row].header;
}

QStringList RcPanel::menuItems() const
{
	QStringList out;
	if (m_menu == MenuRoute)
		return {QStringLiteral("ROUTE"), m_routeKey};
	if (m_menu == MenuConfirmDelete) {
		out << QStringLiteral("DELETE?") << m_presetNames.value(m_confirmId) << QStringLiteral("A:YES B:NO");
		return out;
	}
	for (const MenuRow &r : m_menuRows)
		out << r.text;
	return out;
}

void RcPanel::rebuildMenuRows()
{
	const QString keep = m_menuCursor >= 0 && m_menuCursor < m_menuRows.size() ? m_menuRows[m_menuCursor].value : QString();
	const bool hadCursor = m_menuCursor >= 0;
	QString want = keep;
	if (!hadCursor) {
		if (m_menu == MenuPresets)
			want = m_presetId;
		else if (m_menu == MenuSources)
			want = m_sourceUuid;
		else if (m_menu == MenuInputs)
			want = m_inputCurrent;
		else if (m_menu == MenuAudio)
			want = m_audioCurrent;
	}
	m_menuRows.clear();
	switch (m_menu) {
	case MenuPresets:
		/* one section per style, in ◀ ▶ order: its shipped looks, then yours. The style's name heads it
		 * (its plain-named shipped preset, else the patch file's). */
		for (const QString &style : styles()) {
			QString head;
			for (const QString &id : std::as_const(m_presetOrder)) {
				const QString n = m_presetNames.value(id);
				if (styleOf(id) == style && !m_presetUser.value(id) && !n.contains(QStringLiteral(" — "))) {
					head = n;
					break;
				}
			}
			if (head.isEmpty())
				head = m_presetPatch.values().contains(style) ? patchDisplayName(style) : m_presetNames.value(style);
			m_menuRows.append({head.toUpper(), QString(), true, false});
			for (bool user : {false, true})
				for (const QString &id : std::as_const(m_presetOrder))
					if (styleOf(id) == style && m_presetUser.value(id) == user)
						m_menuRows.append({m_presetNames.value(id), id, false, user});
		}
		break;
	case MenuSources:
		for (const auto &src : std::as_const(m_sources))
			m_menuRows.append({src.second, src.first, false, false});
		break;
	case MenuInputs:
		/* "None" sends an empty name, as the old combo did */
		m_menuRows.append({QStringLiteral("NONE"), QString(), false, false});
		for (const QString &n : std::as_const(m_inputNames))
			m_menuRows.append({n, n, false, false});
		if (!m_inputCurrent.isEmpty() && !m_inputNames.contains(m_inputCurrent)) /* named but not there (yet) */
			m_menuRows.append({m_inputCurrent + QStringLiteral(" (missing)"), m_inputCurrent, false, false});
		break;
	case MenuAudio:
		/* "(none)" listens to nothing; a named source not (yet) there stays listed */
		m_menuRows.append({T_("AudioSource.None", "(none)"), QString(), false, false});
		for (const QString &n : std::as_const(m_audioNames))
			m_menuRows.append({n, n, false, false});
		if (!m_audioCurrent.isEmpty() && !m_audioNames.contains(m_audioCurrent))
			m_menuRows.append({m_audioCurrent + QStringLiteral(" (missing)"), m_audioCurrent, false, false});
		break;
	default:
		break;
	}
	m_menuCursor = -1;
	for (int i = 0; i < m_menuRows.size(); i++)
		if (!m_menuRows[i].header && m_menuRows[i].value == want) {
			m_menuCursor = i;
			break;
		}
	if (m_menuCursor < 0)
		for (int i = 0; i < m_menuRows.size(); i++)
			if (!m_menuRows[i].header) {
				m_menuCursor = i;
				break;
			}
	scrollMenuToCursor();
}

void RcPanel::openMenu(int menu)
{
	/* a picker is about to open: the dock refreshes its list first */
	if (menu == MenuSources && onSourcesPopup)
		onSourcesPopup();
	else if (menu == MenuInputs && onInputsPopup)
		onInputsPopup();
	else if (menu == MenuAudio && onAudioPopup)
		onAudioPopup();
	if (menu == MenuPresets && m_empty)
		return;
	m_menu = menu;
	m_menuCursor = -1;
	m_menuFirst = 0;
	m_wheelAcc = 0;
	m_confirmId.clear();
	m_menuPickId.clear();
	rebuildMenuRows();
	layoutControls();
	refreshChrome();
}

void RcPanel::closeMenu()
{
	if (m_menu == MenuNone)
		return;
	m_menu = MenuNone;
	m_routeKey.clear();
	m_menuRows.clear();
	m_menuCursor = -1;
	m_menuFirst = 0;
	m_confirmId.clear();
	m_menuPickId.clear();
	layoutControls();
	refreshChrome();
	refreshPad();
}

void RcPanel::scrollMenuToCursor()
{
	const int n = rchh::menuRows();
	const int rows = (int)m_menuRows.size();
	if (m_menuCursor >= 0) {
		if (m_menuCursor < m_menuFirst)
			m_menuFirst = m_menuCursor;
		if (m_menuCursor >= m_menuFirst + n)
			m_menuFirst = m_menuCursor - n + 1;
		/* the section header right above the cursor comes into view with it */
		if (m_menuCursor == m_menuFirst && m_menuFirst > 0 && m_menuRows[m_menuFirst - 1].header)
			m_menuFirst--;
	}
	m_menuFirst = std::clamp(m_menuFirst, 0, std::max(0, rows - n));
}

void RcPanel::moveMenuCursor(int delta)
{
	const int rows = (int)m_menuRows.size();
	if (m_menuCursor < 0 || !delta)
		return;
	const int dir = delta > 0 ? 1 : -1;
	int target = std::clamp(m_menuCursor + delta, 0, rows - 1);
	/* off a header: on in the direction of travel, else back */
	int i = target;
	while (i >= 0 && i < rows && m_menuRows[i].header)
		i += dir;
	if (i < 0 || i >= rows) {
		i = target;
		while (i >= 0 && i < rows && m_menuRows[i].header)
			i -= dir;
	}
	if (i >= 0 && i < rows)
		m_menuCursor = i;
	scrollMenuToCursor();
}

/* scroll the list a row; the cursor, if pushed out of view, moves to the nearest real item still shown */
void RcPanel::scrollMenuBy(int dir)
{
	const int n = rchh::menuRows(), rows = (int)m_menuRows.size();
	const int first = std::clamp(m_menuFirst + dir, 0, std::max(0, rows - n));
	if (first == m_menuFirst)
		return;
	m_menuFirst = first;
	const int last = std::min(rows, first + n) - 1;
	if (m_menuCursor >= 0 && m_menuCursor < first) {
		int c = first;
		while (c < last && m_menuRows[c].header)
			c++;
		m_menuCursor = c;
	} else if (m_menuCursor > last) {
		int c = last;
		while (c > first && m_menuRows[c].header)
			c--;
		m_menuCursor = c;
	}
	refreshChrome();
}

void RcPanel::menuPress(Button b)
{
	if (m_menu == MenuConfirmDelete) {
		if (b == BtnA) {
			const QString id = m_confirmId;
			closeMenu();
			if (id == m_presetId && presetIsUser() && onDelete)
				onDelete();
		} else if (b == BtnB) {
			m_menu = MenuPresets;
			m_confirmId.clear();
			m_menuCursor = -1;
			rebuildMenuRows();
			refreshChrome();
		} else {
			refreshChrome();
		}
		return;
	}
	switch (b) {
	case BtnUp: moveMenuCursor(-1); break;
	case BtnDown: moveMenuCursor(1); break;
	case BtnLeft: moveMenuCursor(-rchh::menuRows()); break;
	case BtnRight: moveMenuCursor(rchh::menuRows()); break;
	case BtnA:
		if (m_menuCursor >= 0)
			menuPick(m_menuCursor);
		return;
	case BtnB: closeMenu(); return;
	case BtnSelect: menuSelect(); return;
	default: break;
	}
	refreshChrome();
}

void RcPanel::menuPick(int row)
{
	if (row < 0 || row >= m_menuRows.size() || m_menuRows[row].header)
		return;
	const int menu = m_menu;
	const QString value = m_menuRows[row].value;
	/* close first: what the callback sets off (a bind, a new state) finds no menu */
	closeMenu();
	if (menu == MenuPresets) {
		if (value == m_presetId)
			return;
		holdPreset(value);
		refreshChrome();
		if (onPreset)
			onPreset(value);
	} else if (menu == MenuSources) {
		if (value != m_sourceUuid && onSource)
			onSource(value);
	} else if (menu == MenuInputs) {
		if (value == m_inputCurrent)
			return;
		m_inputCurrent = value;
		refreshChrome();
		if (onInput)
			onInput(value);
	} else if (menu == MenuAudio) {
		if (value == m_audioCurrent)
			return;
		m_audioCurrent = value;
		refreshChrome();
		if (onAudio)
			onAudio(value);
	}
}

void RcPanel::menuSelect()
{
	if (m_menu != MenuPresets || m_menuCursor < 0) {
		refreshChrome();
		return;
	}
	const MenuRow &r = m_menuRows[m_menuCursor];
	if (!r.user) {
		refreshChrome();
		return;
	}
	if (r.value == m_presetId) {
		m_confirmId = r.value;
		m_menu = MenuConfirmDelete;
		refreshChrome();
		return;
	}
	/* not the current one: pick it (delete acts on the current preset) and stay */
	const QString id = r.value;
	m_menuPickId = id;
	holdPreset(id);
	refreshChrome();
	if (onPreset)
		onPreset(id);
}

/* -------------------------------------------------------------------------------------------- LFOs */

double RcPanel::nowS() const
{
	return m_clock.nsecsElapsed() / 1e9;
}

bool RcPanel::held(const QString &key) const
{
	const auto it = m_userHold.constFind(key);
	return it != m_userHold.constEnd() && it->isValid() && it->elapsed() < kHoldMs;
}

void RcPanel::hold(const QString &key)
{
	m_userHold[key].start();
}

double RcPanel::cyclesPerSec(int i) const
{
	const Lfo &l = m_lfo[i];
	if (l.sync)
		return m_bpm / 60.0 / rc_lfo_div_beats(l.div);
	return std::clamp(l.rate, (double)RC_LFO_RATE_MIN, (double)RC_LFO_RATE_MAX);
}

double RcPanel::lfoCycleAt(int i, double t) const
{
	return m_lfo[i].cycle + std::max(0.0, t - m_lfo[i].t) * cyclesPerSec(i);
}

double RcPanel::lfoValueAt(int i, double t) const
{
	const Lfo &l = m_lfo[i];
	if (l.shape == RC_LFO_RANDOM) {
		/* the dock cannot know the next random target: it eases from the value before to the last one over
		 * one poll interval (a poll behind, smooth) */
		double k = std::clamp((t - l.t) / std::max(0.05, m_rndSpan), 0.0, 1.0);
		k = k * k * (3.0 - 2.0 * k);
		return l.prevValue + (l.value - l.prevValue) * k;
	}
	return rc_lfo_shape_at(l.shape, lfoCycleAt(i, t) + l.phase, 0.0f, 0.0f);
}

double RcPanel::lfoValue(int i) const
{
	return i >= 0 && i < 4 ? lfoValueAt(i, nowS()) : 0.0;
}

std::array<double, RcPanel::kSources> RcPanel::routes(const QString &key) const
{
	return m_routes.value(key, std::array<double, kSources>{});
}

int RcPanel::markerFor(const QString &key) const
{
	const auto it = m_routes.constFind(key);
	if (it == m_routes.constEnd())
		return 0;
	/* 1..4 one LFO, 7..10 one audio source (LOW MID HIGH FLOW), 5 several */
	int n = 0, which = 0;
	for (int i = 0; i < kSources; i++)
		if ((*it)[i] != 0.0) {
			n++;
			which = i < 4 ? i + 1 : i + 3;
		}
	return n > 1 ? 5 : which;
}

/* the state's "mod" (clock + LFOs), "routable", and the mod.L.<key> values */
void RcPanel::applyMod(const QJsonObject &st)
{
	const double t = nowS();
	const QJsonObject mod = st.value(QLatin1String("mod")).toObject();
	if (!mod.isEmpty()) {
		if (m_lastModT >= 0)
			m_rndSpan = std::clamp(t - m_lastModT, 0.05, 1.0);
		m_lastModT = t;
		if (!held(QStringLiteral("bpm")))
			m_bpm = mod.value(QLatin1String("bpm")).toDouble(m_bpm);
		m_beat = mod.value(QLatin1String("beat")).toDouble(m_beat);
		m_beatT = t;
		const QJsonArray lfos = mod.value(QLatin1String("lfos")).toArray();
		for (int i = 0; i < 4 && i < lfos.size(); i++) {
			const QJsonObject o = lfos[i].toObject();
			Lfo &l = m_lfo[i];
			const double shown = lfoValueAt(i, t);
			auto take = [&](const char *name, auto *field, double def) {
				if (!held(QStringLiteral("lfo%1.%2").arg(i + 1).arg(QLatin1String(name))))
					*field = (std::remove_pointer_t<decltype(field)>)o.value(QLatin1String(name)).toDouble(def);
			};
			take("shape", &l.shape, l.shape);
			take("sync", &l.sync, l.sync);
			take("div", &l.div, l.div);
			take("rate", &l.rate, l.rate);
			take("phase", &l.phase, l.phase);
			l.shape = std::clamp(l.shape, 0, RC_LFO_SHAPES - 1);
			l.div = std::clamp(l.div, 0, RC_LFO_DIVS - 1);
			l.cycle = o.value(QLatin1String("cycle")).toDouble();
			l.prevValue = std::isfinite(shown) ? shown : 0.0;
			l.value = o.value(QLatin1String("value")).toDouble();
			l.t = t;
		}
	}
	m_routable.clear();
	for (const QJsonValue &v : st.value(QLatin1String("routable")).toArray())
		m_routable.append(v.isObject() ? v.toObject().value(QLatin1String("key")).toString() : v.toString());

	/* routes: mod.<1-4|low|mid|high|flow>.<target> = amount; one the hand just set keeps its local value */
	auto parse = [](const QString &k, int *src, QString *target) {
		if (!k.startsWith(QLatin1String("mod.")))
			return false;
		const QByteArray kb = k.toUtf8();
		const char *t = nullptr;
		if (!rc_mod_key_parse(kb.constData(), src, &t) || *src < 0 || *src >= kSources)
			return false;
		*target = QString::fromUtf8(t);
		return true;
	};
	QHash<QString, std::array<double, kSources>> next;
	const QJsonObject values = st.value(QLatin1String("values")).toObject();
	for (auto it = values.constBegin(); it != values.constEnd(); ++it) {
		int src = 0;
		QString target;
		if (!parse(it.key(), &src, &target) || held(it.key()))
			continue;
		const double a = std::clamp(it.value().toDouble(), -1.0, 1.0);
		if (a != 0.0)
			next[target][src] = a;
	}
	for (auto it = m_userHold.cbegin(); it != m_userHold.cend(); ++it) {
		int src = 0;
		QString target;
		if (!held(it.key()) || !parse(it.key(), &src, &target))
			continue;
		const double a = routes(target)[src];
		if (a != 0.0)
			next[target][src] = a;
	}
	m_routes = next;
}

/* the routed and bent knobs' second tick (and marker); visibleOnly: the animation's pass. A controller bend
 * goes on after the LFOs, as the source applies it: + bend x half the range, clamped */
void RcPanel::updateModKnobs(bool visibleOnly)
{
	const double t = nowS();
	float lfo[RC_MOD_SOURCES] = {}; /* LFOs extrapolated to now; audio as the last state had it */
	for (int i = 0; i < 4; i++)
		lfo[i] = (float)lfoValueAt(i, t);
	for (int i = 0; i < 4; i++)
		lfo[4 + i] = (float)m_audio[i];
	for (auto it = m_controls.cbegin(); it != m_controls.cend(); ++it) {
		auto *k = dynamic_cast<RcKnob *>(it.value());
		if (!k || (visibleOnly && !k->isVisible()))
			continue;
		int marker = markerFor(it.key());
		const double bend = m_padBend.value(it.key(), 0.0);
		if (!marker && bend == 0.0) {
			if (k->modMarker())
				k->setMod(k->value(), 0);
			continue;
		}
		float v = (float)k->value();
		if (marker) {
			const auto a = routes(it.key());
			float amt[RC_MOD_SOURCES] = {};
			for (int i = 0; i < kSources && i < RC_MOD_SOURCES; i++)
				amt[i] = (float)a[i];
			v = rc_mod_apply(v, (float)k->minimum(), (float)k->maximum(), k->isInt(), lfo, amt);
		} else {
			marker = 6; /* the controller alone: the tick without a tag */
		}
		if (bend != 0.0)
			v = rc_pad_keep(v, (float)bend, (float)k->minimum(), (float)k->maximum(), k->isInt());
		k->setMod(v, marker);
	}
}

bool RcPanel::wantAnim() const
{
	if (m_empty || m_menu != MenuNone || !isVisible())
		return false;
	if (m_tab == TabMod)
		return true;
	/* only LFO motion runs between polls; audio moves with the state */
	for (auto it = m_routes.cbegin(); it != m_routes.cend(); ++it)
		if (RcControl *c = m_controls.value(it.key(), nullptr); c && c->isVisible())
			for (int i = 0; i < 4; i++)
				if (it.value()[i] != 0.0)
					return true;
	return false;
}

void RcPanel::updateAnim()
{
	const bool want = wantAnim();
	if (want && !m_anim.isActive())
		m_anim.start();
	else if (!want && m_anim.isActive())
		m_anim.stop();
}

void RcPanel::animTick()
{
	if (!wantAnim()) {
		m_anim.stop();
		return;
	}
	const double t = nowS();
	if (m_tab == TabMod) {
		for (int i = 0; i < 4; i++)
			if (refreshScope(i, t, true))
				update(toWidget(rchh::modScopeInner(i)));
		const double beat = m_beat + std::max(0.0, t - m_beatT) * m_bpm / 60.0;
		const bool on = beat - std::floor(beat) < 0.2;
		if (on != m_beatOn) {
			m_beatOn = on;
			update(toWidget(rchh::modBeatRect()));
		}
		return;
	}
	updateModKnobs(true);
}

/* LFO i's scope (kScopeCols x kScopeRows): one cycle of its wave, phase offset included, with a dot where it
 * is now; a random LFO draws the trace of its recent output instead (`advance`: the animation's tick moves
 * the trace on a column). True when the picture changed. */
bool RcPanel::refreshScope(int i, double t, bool advance)
{
	const Lfo &l = m_lfo[i];
	auto row = [](double v) { return (int)std::lround((1.0 - std::clamp(v, -1.0, 1.0)) * 0.5 * (kScopeRows - 3)) + 1; };
	const double v = lfoValueAt(i, t);
	QString key;
	QVector<int> trace;
	int dotX = 0;
	if (l.shape == RC_LFO_RANDOM) {
		QVector<int> &h = m_rndHist[i];
		if (h.isEmpty())
			h.fill(row(v), kScopeCols);
		if (advance) {
			h.removeFirst();
			h.append(row(v));
		}
		trace = h;
		dotX = kScopeCols - 2;
		key = QStringLiteral("r");
		for (int y : trace)
			key += QChar(u'a' + y);
	} else {
		m_rndHist[i].clear();
		for (int x = 0; x < kScopeCols; x++)
			trace.append(row(rc_lfo_shape_at(l.shape, (x + 0.5) / kScopeCols + l.phase, 0.0f, 0.0f)));
		const double c = lfoCycleAt(i, t);
		dotX = std::clamp((int)std::floor((c - std::floor(c)) * kScopeCols), 0, kScopeCols - 1);
		key = QStringLiteral("%1|%2|%3").arg(l.shape).arg(std::lround(l.phase * kScopeCols)).arg(dotX);
	}
	const int dotY = l.shape == RC_LFO_RANDOM ? trace[dotX] : row(v);
	key += QStringLiteral("|%1").arg(dotY);
	if (key == m_scopeKey[i] && !m_scope[i].isNull())
		return false;
	m_scopeKey[i] = key;
	QImage im(kScopeCols, kScopeRows, QImage::Format_ARGB32);
	im.fill(rcpx::shade(rcpx::Lightest));
	/* the zero line, dotted */
	for (int x = 0; x < kScopeCols; x += 2)
		im.setPixel(x, kScopeRows / 2, rcpx::shade(rcpx::Light));
	/* the wave: each column joined to the one before (square edges read as edges) */
	for (int x = 0; x < kScopeCols; x++) {
		const int y = trace[x], py = x ? trace[x - 1] : y;
		for (int yy = std::min(y, py); yy <= std::max(y, py); yy++)
			im.setPixel(x, yy, rcpx::shade(rcpx::Dark));
	}
	/* the dot: 3x3 */
	for (int dy = -1; dy <= 1; dy++)
		for (int dx = -1; dx <= 1; dx++) {
			const int x = dotX + dx, y = dotY + dy;
			if (x >= 0 && y >= 0 && x < kScopeCols && y < kScopeRows)
				im.setPixel(x, y, rcpx::shade(rcpx::Darkest));
		}
	m_scope[i] = im;
	return true;
}

/* a MOD write: `name` is the setting after "lfoN." (i -1: the source's "bpm"). The local copy changes now
 * (a poll in the next kHoldMs leaves it alone) and the extrapolation is re-based so nothing jumps. */
void RcPanel::setLfoParam(int i, const char *name, double v)
{
	const double t = nowS();
	const QString key = i < 0 ? QString::fromLatin1(name) : QStringLiteral("lfo%1.%2").arg(i + 1).arg(QLatin1String(name));
	/* re-base every LFO at now (a BPM change moves all the synced ones) */
	for (int j = 0; j < 4; j++) {
		const double val = lfoValueAt(j, t);
		m_lfo[j].cycle = lfoCycleAt(j, t);
		m_lfo[j].prevValue = m_lfo[j].value = val;
		m_lfo[j].t = t;
	}
	m_beat += std::max(0.0, t - m_beatT) * m_bpm / 60.0;
	m_beatT = t;
	if (i < 0) {
		if (v == m_bpm)
			return;
		m_bpm = v;
	} else {
		Lfo &l = m_lfo[i];
		const QLatin1String n(name);
		double *dfield = n == QLatin1String("rate") ? &l.rate : n == QLatin1String("phase") ? &l.phase : nullptr;
		int *ifield = n == QLatin1String("shape") ? &l.shape : n == QLatin1String("sync") ? &l.sync : n == QLatin1String("div") ? &l.div : nullptr;
		if (dfield) {
			if (*dfield == v)
				return;
			*dfield = v;
		} else if (ifield) {
			if (*ifield == (int)v)
				return;
			*ifield = (int)v;
		}
		if (n == QLatin1String("sync") && l.sync) {
			/* synced phase follows the beat: start from where the beat puts it (as the source will) */
			l.cycle = m_beat / rc_lfo_div_beats(l.div);
		}
	}
	hold(key);
	refreshChrome();
	if (m_tab == TabMod)
		for (int j = 0; j < 4; j++)
			if (refreshScope(j, t))
				update(toWidget(rchh::modScopeInner(j)));
	if (onSet)
		onSet(key, QVariant(v));
}

void RcPanel::openRoute(const QString &key)
{
	if (m_empty || key.isEmpty() || !m_routable.contains(key) || !dynamic_cast<RcKnob *>(m_controls.value(key, nullptr)))
		return;
	if (m_menu != MenuNone)
		closeMenu();
	m_routeKey = key;
	const auto a = routes(key);
	m_routeSel = 0;
	for (int i = 0; i < kSources; i++)
		if (a[i] != 0.0) {
			m_routeSel = i;
			break;
		}
	m_menu = MenuRoute;
	m_routeKnob->setValue(std::round(a[m_routeSel] * 100.0));
	layoutControls();
	refreshChrome();
}

void RcPanel::selectRouteLfo(int lfo)
{
	m_routeSel = std::clamp(lfo, 0, kSources - 1);
	m_routeKnob->setValue(std::round(routes(m_routeKey)[m_routeSel] * 100.0));
	refreshChrome();
}

void RcPanel::setRouteAmount(int lfo, double amount)
{
	if (m_routeKey.isEmpty())
		return;
	amount = std::clamp(amount, -1.0, 1.0);
	auto a = routes(m_routeKey);
	const QString key = QStringLiteral("mod.%1.%2").arg(QLatin1String(rc_mod_source_key(lfo)), m_routeKey);
	hold(key);
	if (a[lfo] == amount)
		return;
	/* the source moves at most RC_MOD_MAX_ROUTES routes: a new one past that is refused here, so the
	 * dock never shows motion the output lacks */
	if (a[lfo] == 0.0 && amount != 0.0) {
		int n = 0;
		for (auto it = m_routes.cbegin(); it != m_routes.cend(); ++it)
			if (m_routable.contains(it.key()))
				for (double v : it.value())
					n += v != 0.0;
		if (n >= RC_MOD_MAX_ROUTES) {
			if (m_routeKnob)
				m_routeKnob->setValue(0.0);
			return;
		}
	}
	a[lfo] = amount;
	if (std::all_of(a.begin(), a.end(), [](double v) { return v == 0.0; }))
		m_routes.remove(m_routeKey);
	else
		m_routes[m_routeKey] = a;
	updateModKnobs(false);
	refreshChrome();
	if (onSet)
		onSet(key, QVariant(amount));
}

void RcPanel::clearRoute()
{
	for (int i = 0; i < kSources; i++) {
		/* every source's key is written 0, even one already at 0: a preset value the dock has not seen yet */
		const QString key = QStringLiteral("mod.%1.%2").arg(QLatin1String(rc_mod_source_key(i)), m_routeKey);
		hold(key);
		if (onSet)
			onSet(key, QVariant(0.0));
	}
	m_routes.remove(m_routeKey);
	m_routeKnob->setValue(0.0);
	updateModKnobs(false);
	refreshChrome();
}

void RcPanel::routePress(Button b)
{
	switch (b) {
	case BtnLeft: selectRouteLfo((m_routeSel + kSources - 1) % kSources); break;
	case BtnRight: selectRouteLfo((m_routeSel + 1) % kSources); break;
	case BtnUp:
	case BtnDown: {
		const double cur = std::round(routes(m_routeKey)[m_routeSel] * 100.0);
		const double next = std::clamp(cur + (b == BtnUp ? 10.0 : -10.0), -100.0, 100.0);
		m_routeKnob->setValue(next);
		setRouteAmount(m_routeSel, next / 100.0);
		refreshChrome();
		break;
	}
	case BtnSelect: clearRoute(); break;
	case BtnA:
	case BtnB: closeMenu(); break;
	default: refreshChrome(); break;
	}
}

/* a route's knob: its page (PATCH: the page it sits on) */
void RcPanel::jumpTo(const QString &key)
{
	int tab = -1, page = 0;
	if (m_coreKeys.contains(key)) {
		tab = TabFeedback;
	} else if (key.startsWith(QLatin1String("macro"))) {
		tab = TabMacros;
	} else if (const int at = (int)m_patchKeys.indexOf(key); at >= 0) {
		tab = TabPatch;
		page = at / kPerPage;
	}
	if (tab < 0)
		return;
	m_tab = tab;
	m_page = page;
	layoutControls();
	refreshChrome();
}

QString RcPanel::rateText(int i) const
{
	const Lfo &l = m_lfo[i];
	if (l.sync)
		return QLatin1String(kDivNames[std::clamp(l.div, 0, RC_LFO_DIVS - 1)]);
	const double r = l.rate;
	return QString::number(r, 'f', r < 10.0 ? 2 : 1) + QStringLiteral("HZ");
}

/* a control's name as the route lines and the popup title show it: short core names, M1..M8, the patch
 * control's label */
QString RcPanel::shortName(const QString &key) const
{
	static const QHash<QString, QString> core = {
		{QStringLiteral("zoom"), QStringLiteral("ZOOM")},      {QStringLiteral("rotate"), QStringLiteral("ROT")},
		{QStringLiteral("decay"), QStringLiteral("DECAY")},    {QStringLiteral("hueShift"), QStringLiteral("HUE")},
		{QStringLiteral("saturation"), QStringLiteral("SAT")}, {QStringLiteral("inputMix"), QStringLiteral("MIX")},
		{QStringLiteral("brightness"), QStringLiteral("BRT")},
	};
	if (core.contains(key))
		return core.value(key);
	if (key.startsWith(QLatin1String("macro")))
		return QStringLiteral("M") + key.mid(5);
	if (RcControl *c = m_controls.value(key, nullptr))
		return rcpx::fold(c->labelLines().join(QLatin1Char(' ')));
	return rcpx::fold(key.startsWith(QLatin1String("u.")) ? key.mid(2) : key);
}

/* LFO `lfo`'s route lines ("NAME\tAMOUNT"), targets in the state's routable order: at most two; a third
 * route turns the second line into "+N MORE". `keys` gets the target each line jumps to. */
QStringList RcPanel::routeLines(int lfo, QStringList *keys) const
{
	QStringList targets;
	for (const QString &k : m_routable)
		if (routes(k)[lfo] != 0.0)
			targets.append(k);
	for (auto it = m_routes.cbegin(); it != m_routes.cend(); ++it)
		if (it.value()[lfo] != 0.0 && !targets.contains(it.key()))
			targets.append(it.key());
	QStringList lines;
	for (int n = 0; n < targets.size() && n < 2; n++) {
		const int pct = (int)std::lround(routes(targets[n])[lfo] * 100.0);
		lines.append(shortName(targets[n]) + QLatin1Char('\t') + (pct > 0 ? QStringLiteral("+") : QString()) +
			     QString::number(pct));
	}
	if (targets.size() > 2)
		lines[1] = QStringLiteral("+%1 MORE").arg(targets.size() - 1);
	if (keys)
		*keys = targets.mid(0, 2);
	return lines;
}

int RcPanel::modPartAt(QPoint lp, int *lfo, int *line) const
{
	for (int i = 0; i < 4; i++) {
		*lfo = i;
		if (rchh::modShapeRect(i).contains(lp))
			return PartShape;
		if (rchh::modRateRect(i).contains(lp))
			return PartRate;
		if (rchh::modSyncRect(i).contains(lp))
			return PartSync;
		if (rchh::modScopeRect(i).contains(lp))
			return PartScope;
		for (int l = 0; l < 2; l++)
			if (rchh::modRouteRect(i, l).contains(lp)) {
				*line = l;
				return PartRoute;
			}
	}
	for (int i = 0; i < 4; i++)
		if (rchh::modMeterRect(i).adjusted(-6, 0, 0, 0).contains(lp)) {
			*lfo = i;
			return PartMeter;
		}
	*lfo = 0;
	if (rchh::modBpmRect().contains(lp))
		return PartBpm;
	if (rchh::modTapRect().contains(lp))
		return PartTap;
	return -1;
}

QRect RcPanel::modRect(int part, int lfo, int line) const
{
	switch (part) {
	case PartShape: return toWidget(rchh::modShapeRect(lfo));
	case PartRate: return toWidget(rchh::modRateRect(lfo));
	case PartSync: return toWidget(rchh::modSyncRect(lfo));
	case PartScope: return toWidget(rchh::modScopeRect(lfo));
	case PartRoute: return toWidget(rchh::modRouteRect(lfo, line));
	case PartBpm: return toWidget(rchh::modBpmRect());
	case PartTap: return toWidget(rchh::modTapRect());
	case PartRouteLfo: return toWidget(rchh::routeLfoRect(lfo));
	case PartRouteClear: return toWidget(rchh::routeClearRect());
	case PartMeter: return toWidget(rchh::modMeterInner(lfo));
	default: return QRect();
	}
}
