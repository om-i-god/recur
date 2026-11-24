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

#include <algorithm>
#include <cmath>

std::function<QString(const char *, const char *)> RcPanel::text = [](const char *, const char *fallback) {
	return QString::fromUtf8(fallback);
};

namespace {

#define T_(k, f) RcPanel::text(k, f)

constexpr int kPresetHoldMs = 500;
constexpr int kPressMs = 120;    /* a pressed button shows pressed this long */
constexpr int kBlinkMs = 250;    /* LED toggles: 2 Hz */
constexpr double kSlowMs = 8.0;  /* over this the LED blinks */
constexpr int kPerPage = 8;      /* PATCH controls per page */
constexpr double kGlideDef = 2.0;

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
QRect RcPanel::buttonRect(Button b) const { return toWidget(rchh::buttonRect(b)); }
QRect RcPanel::nameBarRect() const { return toWidget(rchh::nameBar()); }
QRect RcPanel::sourceFieldRect() const { return toWidget(rchh::sourceFieldRect(m_empty)); }
QRect RcPanel::inputFieldRect() const { return toWidget(rchh::inputFieldRect()); }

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
	tab = std::clamp(tab, (int)TabFeedback, (int)TabSetup);
	if (tab == m_tab)
		return;
	m_tab = tab;
	m_page = 0;
	layoutControls();
	refreshChrome();
}

void RcPanel::press(Button b)
{
	m_pressed = b;
	m_pressTimer.start();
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
			m_tab = (m_tab + dir + 4) % 4;
			m_page = m_tab == TabPatch && dir < 0 ? patchPages() - 1 : 0;
		}
		layoutControls();
	}
	refreshChrome();
	switch (b) {
	case BtnLeft:
	case BtnRight:
		if (bound)
			stepPreset(b == BtnRight ? 1 : -1);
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
	if (m_menu == MenuNone || m_menu == MenuConfirmDelete) {
		if (m_menu == MenuConfirmDelete)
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
	}
	if (!m_empty)
		for (int t = TabFeedback; t <= TabSetup; t++)
			if (rchh::tabRect(t).contains(lp)) {
				setTab(t);
				return;
			}
}

bool RcPanel::eventFilter(QObject *watched, QEvent *e)
{
	/* the controls: a click on one focuses the panel; keys reach the panel whoever holds them */
	if (watched != this && dynamic_cast<RcControl *>(watched)) {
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
		default:
			at.insert(m_glide, rchh::glidePos());
			break;
		}
	}
	const QPoint o = origin();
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
	c.pressed = m_pressed;
	c.page = m_page;
	c.pages = patchPages();
	c.noControls = m_patchKeys.isEmpty();
	c.patchName = patchDisplayName(m_patch);
	c.sourceField = m_sourceName.isEmpty() ? T_("Dock.Pick", "(pick a source)") : m_sourceName;
	c.inputField = m_inputCurrent.isEmpty() ? T_("InputSource.None", "None") : m_inputCurrent;
	if (m_menu == MenuConfirmDelete) {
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
}

/* ------------------------------------------------------------------------------------------------ state */

QString RcPanel::readoutText() const
{
	if (m_empty)
		return QStringLiteral("--");
	if (m_lagging)
		return QStringLiteral("DROP");
	return QString::number(m_gpuMs, 'f', 1) + QStringLiteral("MS");
}

void RcPanel::showEvent(QShowEvent *e)
{
	QWidget::showEvent(e);
	updateWarning();
}

void RcPanel::hideEvent(QHideEvent *e)
{
	QWidget::hideEvent(e);
	updateWarning(); /* hidden: the LED timer stops */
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

void RcPanel::setPresetValues(const QHash<QString, QVector<double>> &values)
{
	m_presetValues = values;
	refreshDefaults();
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

	bool moved = false;
	applyValues(st.value(QLatin1String("values")).toObject(), &moved);
	/* glide time: a setting of the source, not a value that glides */
	if (!m_glide->busy()) {
		const double g = st.value(QLatin1String("morph")).toDouble(kGlideDef);
		if (std::fabs(m_glide->value() - g) > 1e-9)
			m_glide->setValue(g);
	}
	if (relayout)
		layoutControls();
	updateWarning();
	return moved;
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
	for (const QJsonValue &pv : presets) {
		const QJsonObject p = pv.toObject();
		const QString id = p.value(QLatin1String("id")).toString();
		m_presetOrder.append(id);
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
}

void RcPanel::stepPreset(int dir)
{
	const int n = (int)m_presetOrder.size();
	if (!n)
		return;
	int i = (int)m_presetOrder.indexOf(m_presetId);
	i = i < 0 ? (dir > 0 ? 0 : n - 1) : ((i + dir) % n + n) % n;
	const QString id = m_presetOrder[i];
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

QStringList RcPanel::menuItems() const
{
	QStringList out;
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
	}
	m_menuRows.clear();
	switch (m_menu) {
	case MenuPresets:
		for (bool user : {true, false}) {
			bool any = false;
			for (const QString &id : std::as_const(m_presetOrder)) {
				if (m_presetUser.value(id) != user)
					continue;
				if (!any)
					m_menuRows.append({user ? QStringLiteral("YOURS") : QStringLiteral("SHIPPED"), QString(), true, false});
				any = true;
				m_menuRows.append({m_presetNames.value(id), id, false, user});
			}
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
	m_menuRows.clear();
	m_menuCursor = -1;
	m_menuFirst = 0;
	m_confirmId.clear();
	m_menuPickId.clear();
	layoutControls();
	refreshChrome();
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
