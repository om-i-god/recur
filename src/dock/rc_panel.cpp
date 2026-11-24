/* Recur dock — the knob panel (see rc_panel.h). */
#include "dock/rc_panel.h"

#include <QtCore/QJsonArray>
#include <QtCore/QJsonDocument>
#include <QtCore/QSignalBlocker>
#include <QtGui/QStandardItemModel>
#include <QtWidgets/QAbstractItemView>
#include <QtWidgets/QComboBox>
#include <QtWidgets/QGridLayout>
#include <QtWidgets/QHBoxLayout>
#include <QtWidgets/QLabel>
#include <QtWidgets/QLayout>
#include <QtWidgets/QPushButton>
#include <QtWidgets/QScrollArea>
#include <QtWidgets/QStyle>
#include <QtWidgets/QToolButton>
#include <QtWidgets/QVBoxLayout>

#include <algorithm>
#include <cmath>

std::function<QString(const char *, const char *)> RcPanel::text = [](const char *, const char *fallback) {
	return QString::fromUtf8(fallback);
};

namespace {

#define T_(k, f) RcPanel::text(k, f)

/* accents: saturated on OBS's dark theme */
const QColor kCoreAccent(0x22, 0xe4, 0xd4);  /* cyan */
const QColor kMacroAccent(0xff, 0x4f, 0xa8); /* magenta */
const QColor kGroupAccents[] = {
	QColor(0xff, 0xb3, 0x1f), /* amber */
	QColor(0x9c, 0xe8, 0x3a), /* lime */
	QColor(0xa0, 0x7c, 0xff), /* violet */
	QColor(0xff, 0x7a, 0x3d), /* orange */
	QColor(0x4d, 0xa8, 0xff), /* blue */
};
const QColor kAmber(0xff, 0xb0, 0x20);
constexpr int kPresetHoldMs = 500;

/* A layout that places items left to right and wraps them to its width (Qt's flow layout example). */
class FlowLayout : public QLayout {
public:
	explicit FlowLayout(QWidget *parent, int hSpace, int vSpace) : QLayout(parent), m_h(hSpace), m_v(vSpace)
	{
		setContentsMargins(0, 0, 0, 0);
	}
	~FlowLayout() override
	{
		while (QLayoutItem *it = takeAt(0))
			delete it;
	}
	void addItem(QLayoutItem *item) override { m_items.append(item); }
	int count() const override { return (int)m_items.size(); }
	QLayoutItem *itemAt(int i) const override { return m_items.value(i); }
	QLayoutItem *takeAt(int i) override { return i >= 0 && i < m_items.size() ? m_items.takeAt(i) : nullptr; }
	Qt::Orientations expandingDirections() const override { return {}; }
	bool hasHeightForWidth() const override { return true; }
	int heightForWidth(int w) const override { return place(QRect(0, 0, w, 0), true); }
	void setGeometry(const QRect &r) override
	{
		QLayout::setGeometry(r);
		place(r, false);
	}
	QSize sizeHint() const override { return minimumSize(); }
	QSize minimumSize() const override
	{
		QSize s;
		for (QLayoutItem *it : m_items)
			s = s.expandedTo(it->minimumSize());
		const QMargins m = contentsMargins();
		return s + QSize(m.left() + m.right(), m.top() + m.bottom());
	}

private:
	int place(const QRect &r, bool dry) const
	{
		const QMargins m = contentsMargins();
		const QRect a = r.adjusted(m.left(), m.top(), -m.right(), -m.bottom());
		int x = a.x(), y = a.y(), line = 0;
		for (QLayoutItem *it : m_items) {
			if (it->isEmpty())
				continue;
			const QSize sz = it->sizeHint();
			if (x + sz.width() > a.right() + 1 && line > 0) {
				x = a.x();
				y += line + m_v;
				line = 0;
			}
			if (!dry)
				it->setGeometry(QRect(QPoint(x, y), sz));
			x += sz.width() + m_h;
			line = std::max(line, sz.height());
		}
		return y + line - r.y() + m.bottom();
	}
	QList<QLayoutItem *> m_items;
	int m_h, m_v;
};

QLabel *sectionLabel(const QString &text, const QColor &accent, QWidget *parent)
{
	auto *l = new QLabel(text.toUpper(), parent);
	QFont f = l->font();
	f.setPixelSize(10);
	f.setBold(true);
	f.setLetterSpacing(QFont::AbsoluteSpacing, 1.2);
	l->setFont(f);
	l->setStyleSheet(QStringLiteral("color: %1; padding: 0 0 1px 2px; border-left: 3px solid %1;").arg(accent.name()));
	return l;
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

/* a combo that says when its list is about to open (to refresh it) */
class RcCombo : public QComboBox {
public:
	using QComboBox::QComboBox;
	std::function<void()> onPopup;
	void showPopup() override
	{
		if (onPopup)
			onPopup();
		QComboBox::showPopup();
	}
};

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
	auto *scroll = new QScrollArea(parent);
	scroll->setWidgetResizable(true);
	scroll->setFrameShape(QFrame::NoFrame);
	scroll->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
	scroll->setWidget(panel);
	return scroll;
}

/* ------------------------------------------------------------------------------------------------ build */

RcPanel::RcPanel(QWidget *parent) : QWidget(parent)
{
	buildStatic();
	setEmpty(T_("Dock.NoSource", "No Recur source. Add one to a scene (Sources → + → Recur), or pick one above."));
}

QSize RcPanel::sizeHint() const
{
	return QSize(340, QWidget::sizeHint().height());
}

void RcPanel::buildStatic()
{
	auto *root = new QVBoxLayout(this);
	root->setContentsMargins(8, 8, 8, 8);
	root->setSpacing(8);

	/* source + readout */
	auto *srcRow = new QHBoxLayout();
	srcRow->setSpacing(6);
	auto *srcLabel = new QLabel(T_("Dock.Source", "Source"), this);
	m_source = new RcCombo(this);
	m_source->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
	m_source->setMinimumContentsLength(6);
	m_source->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
	m_source->onPopup = [this] {
		if (onSourcesPopup)
			onSourcesPopup();
	};
	QObject::connect(m_source, &QComboBox::activated, this, [this](int i) {
		const QString uuid = m_source->itemData(i).toString();
		if (onSource && !uuid.isEmpty())
			onSource(uuid);
	});
	m_readout = new QLabel(this);
	m_readout->setAlignment(Qt::AlignRight | Qt::AlignVCenter);
	m_readout->setMinimumWidth(64);
	srcRow->addWidget(srcLabel);
	srcRow->addWidget(m_source, 1);
	srcRow->addWidget(m_readout);
	root->addLayout(srcRow);

	m_lag = new QLabel(QStringLiteral("● ") + T_("Dock.Dropping", "OBS is dropping frames"), this);
	m_lag->setStyleSheet(QStringLiteral("color: #1a1206; background: %1; border-radius: 4px; padding: 2px 6px; font-weight: bold;")
				     .arg(kAmber.name()));
	m_lag->setToolTip(T_("Dock.DroppingTip", "OBS missed render frames in the last few seconds: try a lighter preset, a lower resolution, or fewer sources."));
	m_lag->hide();
	root->addWidget(m_lag);

	m_emptyLabel = new QLabel(this);
	m_emptyLabel->setWordWrap(true);
	m_emptyLabel->setStyleSheet(QStringLiteral("color: #8a8c99; padding: 12px 4px;"));
	root->addWidget(m_emptyLabel);

	m_body = new QWidget(this);
	auto *body = new QVBoxLayout(m_body);
	body->setContentsMargins(0, 0, 0, 0);
	body->setSpacing(8);
	root->addWidget(m_body);

	/* preset bar */
	auto *presetRow = new QHBoxLayout();
	presetRow->setSpacing(4);
	m_prev = new QPushButton(QStringLiteral("◀"), m_body);
	m_next = new QPushButton(QStringLiteral("▶"), m_body);
	for (QPushButton *b : {m_prev, m_next}) {
		b->setFixedWidth(30);
		b->setAutoDefault(false);
	}
	m_prev->setToolTip(T_("Dock.Prev", "Previous preset"));
	m_next->setToolTip(T_("Dock.Next", "Next preset"));
	QObject::connect(m_prev, &QPushButton::clicked, this, [this] { stepPreset(-1); });
	QObject::connect(m_next, &QPushButton::clicked, this, [this] { stepPreset(1); });
	m_preset = new QComboBox(m_body);
	m_preset->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
	m_preset->setMinimumContentsLength(8);
	m_preset->setMaxVisibleItems(24);
	m_preset->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
	QObject::connect(m_preset, &QComboBox::activated, this, [this](int i) {
		const QString id = m_preset->itemData(i).toString();
		if (id.isEmpty() || id == m_presetId)
			return;
		holdPreset(id);
		updatePresetBar();
		if (onPreset)
			onPreset(id);
	});
	m_editedDot = new QLabel(QStringLiteral("●"), m_body);
	m_editedDot->setStyleSheet(QStringLiteral("color: %1; font-size: 14px;").arg(kMacroAccent.name()));
	m_editedDot->setToolTip(T_("Dock.Edited", "Edited: the knobs differ from the preset (Revert restores it)"));
	m_editedDot->setFixedWidth(12);
	presetRow->addWidget(m_prev);
	presetRow->addWidget(m_preset, 1);
	presetRow->addWidget(m_editedDot);
	presetRow->addWidget(m_next);
	body->addLayout(presetRow);

	auto *actRow = new QHBoxLayout();
	actRow->setSpacing(4);
	m_save = new QPushButton(T_("Dock.Save", "Save"), m_body);
	m_saveAs = new QPushButton(T_("Dock.SaveAs", "Save as…"), m_body);
	m_revert = new QPushButton(T_("Dock.Revert", "Revert"), m_body);
	m_delete = new QPushButton(T_("Dock.Delete", "Delete"), m_body);
	m_save->setToolTip(T_("Dock.SaveTip", "Save the knobs into this user preset (a shipped preset is saved as a new one)"));
	m_saveAs->setToolTip(T_("Dock.SaveAsTip", "Save the knobs as a new user preset"));
	m_revert->setToolTip(T_("Dock.RevertTip", "Put every knob back to the preset"));
	m_delete->setToolTip(T_("Dock.DeleteTip", "Delete this user preset"));
	for (QPushButton *b : {m_save, m_saveAs, m_revert, m_delete}) {
		b->setAutoDefault(false);
		b->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
		b->setMinimumWidth(40);
		actRow->addWidget(b);
	}
	QObject::connect(m_save, &QPushButton::clicked, this, [this] {
		if (onSave)
			onSave();
	});
	QObject::connect(m_saveAs, &QPushButton::clicked, this, [this] {
		if (onSaveAs)
			onSaveAs();
	});
	QObject::connect(m_revert, &QPushButton::clicked, this, [this] {
		if (onRevert)
			onRevert();
	});
	QObject::connect(m_delete, &QPushButton::clicked, this, [this] {
		if (onDelete)
			onDelete();
	});
	body->addLayout(actRow);

	/* core + macro grids, side by side when the dock is wide enough */
	auto *grids = new QWidget(m_body);
	auto *flow = new FlowLayout(grids, 12, 10);
	auto makeBox = [&](const QString &title, const QColor &accent, QGridLayout **grid) {
		auto *box = new QWidget(grids);
		auto *v = new QVBoxLayout(box);
		v->setContentsMargins(0, 0, 0, 0);
		v->setSpacing(4);
		v->addWidget(sectionLabel(title, accent, box));
		*grid = new QGridLayout();
		(*grid)->setContentsMargins(0, 0, 0, 0);
		(*grid)->setHorizontalSpacing(0);
		(*grid)->setVerticalSpacing(2);
		v->addLayout(*grid);
		box->setFixedWidth(4 * RcControl::kCellW * 2);
		flow->addWidget(box);
	};
	makeBox(T_("Dock.Core", "Feedback"), kCoreAccent, &m_coreGrid);
	makeBox(T_("Dock.Macros", "Macros"), kMacroAccent, &m_macroGrid);
	for (int m = 1; m <= 8; m++) {
		const QString key = QStringLiteral("macro%1").arg(m);
		RcKnob *k = makeKnob(key, kMacroAccent, grids);
		k->setRange(0.0, 1.0, 0.0, false);
		k->setLabel(QStringLiteral("Macro %1").arg(m));
		m_macroGrid->addWidget(k, (m - 1) / 4, (m - 1) % 4);
		m_macros.append(k);
		m_defs[key] = {0.5};
	}
	body->addWidget(grids);

	/* input */
	auto *inRow = new QHBoxLayout();
	inRow->setSpacing(6);
	inRow->addWidget(new QLabel(T_("Dock.Input", "Input"), m_body));
	m_input = new RcCombo(m_body);
	m_input->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
	m_input->setMinimumContentsLength(6);
	m_input->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
	m_input->onPopup = [this] {
		if (onInputsPopup)
			onInputsPopup();
	};
	QObject::connect(m_input, &QComboBox::activated, this, [this](int i) {
		if (onInput)
			onInput(m_input->itemData(i).toString());
	});
	inRow->addWidget(m_input, 1);
	body->addLayout(inRow);

	/* collapsible patch + code sections */
	auto makeToggle = [&](const QString &text) {
		auto *b = new QToolButton(m_body);
		b->setText(text);
		b->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
		b->setAutoRaise(true);
		b->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
		QFont f = b->font();
		f.setBold(true);
		b->setFont(f);
		return b;
	};
	m_patchToggle = makeToggle(T_("Dock.Patch", "Patch"));
	m_patchBody = new QWidget(m_body);
	m_patchLayout = new QVBoxLayout(m_patchBody);
	m_patchLayout->setContentsMargins(4, 0, 0, 0);
	m_patchLayout->setSpacing(4);
	body->addWidget(m_patchToggle);
	body->addWidget(m_patchBody);
	QObject::connect(m_patchToggle, &QToolButton::clicked, this, [this] {
		m_patchOpen = !m_patchOpen;
		setSectionOpen(m_patchToggle, m_patchBody, m_patchOpen);
	});

	m_codeToggle = makeToggle(T_("Dock.Code", "Code"));
	m_codeBody = new QWidget(m_body);
	auto *codeLay = new QVBoxLayout(m_codeBody);
	codeLay->setContentsMargins(4, 0, 0, 0);
	auto *edit = new QPushButton(T_("Dock.EditCode", "Edit code in Properties"), m_codeBody);
	edit->setAutoDefault(false);
	QObject::connect(edit, &QPushButton::clicked, this, [this] {
		if (onEditCode)
			onEditCode();
	});
	codeLay->addWidget(edit);
	body->addWidget(m_codeToggle);
	body->addWidget(m_codeBody);
	QObject::connect(m_codeToggle, &QToolButton::clicked, this, [this] {
		m_codeOpen = !m_codeOpen;
		setSectionOpen(m_codeToggle, m_codeBody, m_codeOpen);
	});
	setSectionOpen(m_patchToggle, m_patchBody, m_patchOpen);
	setSectionOpen(m_codeToggle, m_codeBody, m_codeOpen);

	root->addStretch(1);
}

void RcPanel::setSectionOpen(QToolButton *b, QWidget *body, bool open)
{
	b->setArrowType(open ? Qt::DownArrow : Qt::RightArrow);
	body->setVisible(open);
}

RcKnob *RcPanel::makeKnob(const QString &key, const QColor &accent, QWidget *parent)
{
	auto *k = new RcKnob(parent);
	k->setScale(2);
	k->setAccent(accent);
	k->onChange = [this, key](double v) {
		if (onSet)
			onSet(key, QVariant(v));
	};
	m_controls.insert(key, k);
	return k;
}

/* ------------------------------------------------------------------------------------------------ state */

void RcPanel::setEmpty(const QString &message)
{
	m_empty = true;
	m_emptyLabel->setText(message);
	m_emptyLabel->show();
	m_body->hide();
	m_lag->setVisible(false);
	m_readout->clear();
	m_presetId.clear();
	m_presetName.clear();
	m_patch.clear();
	m_patchSig.clear();
	m_presetSig.clear();
	m_presetValues.clear();
	m_edited = false;
	m_holdId.clear();
}

void RcPanel::setSources(const QVector<QPair<QString, QString>> &sources, const QString &currentUuid)
{
	if (m_source->view()->isVisible())
		return; /* never pull the list out from under an open popup */
	QSignalBlocker block(m_source);
	m_source->clear();
	int sel = -1;
	for (const auto &s : sources) {
		if (s.first == currentUuid)
			sel = m_source->count();
		m_source->addItem(s.second, s.first);
	}
	if (sel < 0) {
		m_source->insertItem(0, sources.isEmpty() ? T_("Dock.NoSources", "(no Recur sources)") : T_("Dock.Pick", "(pick a source)"),
				     QString());
		sel = 0;
	}
	m_source->setCurrentIndex(sel);
}

void RcPanel::setInputs(const QStringList &names, const QString &current)
{
	if (m_input->view()->isVisible())
		return;
	if (m_input->count() && names == m_inputNames && current == m_inputCurrent)
		return;
	m_inputNames = names;
	m_inputCurrent = current;
	QSignalBlocker block(m_input);
	m_input->clear();
	m_input->addItem(T_("InputSource.None", "None"), QString());
	int sel = 0;
	for (const QString &n : names) {
		if (n == current)
			sel = m_input->count();
		m_input->addItem(n, n);
	}
	if (!current.isEmpty() && sel == 0) {
		/* named but not there (yet): keep it visible rather than show None */
		m_input->addItem(current + QStringLiteral(" (missing)"), current);
		sel = m_input->count() - 1;
	}
	m_input->setCurrentIndex(sel);
}

void RcPanel::setPresetValues(const QHash<QString, QVector<double>> &values)
{
	m_presetValues = values;
	refreshDefaults();
}

void RcPanel::setLagging(bool lagging)
{
	m_lagging = lagging;
	updateReadout();
}

void RcPanel::updateReadout()
{
	if (m_empty) {
		m_lag->setVisible(false);
		return;
	}
	const bool gpu = m_gpuKind == QLatin1String("gpu");
	const bool slow = gpu && m_gpuMs > 8.0;
	m_readout->setText(QStringLiteral("<span style='font-size:13px; font-weight:bold; color:%1'>%2</span>"
					  "<span style='color:#8a8c99'> ms %3</span>")
				   .arg(slow ? kAmber.name() : QStringLiteral("#e6e7ee"))
				   .arg(m_gpuMs, 0, 'f', 1)
				   .arg(gpu ? QStringLiteral("GPU") : QStringLiteral("CPU")));
	m_readout->setToolTip(gpu ? T_("Dock.GpuTip", "GPU time this source takes per frame (mean over the last second); amber over 8 ms")
				  : T_("Dock.CpuTip", "Time this source's render calls take per frame (mean over the last second). "
						      "GPU timers are not available here, so this is CPU-side time; watch for the "
						      "dropping-frames warning instead."));
	m_lag->setVisible(m_lagging);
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
	QJsonParseError err;
	const QJsonDocument doc = QJsonDocument::fromJson(json, &err);
	if (err.error != QJsonParseError::NoError || !doc.isObject())
		return false;
	const QJsonObject st = doc.object();
	if (m_empty) {
		m_empty = false;
		m_emptyLabel->hide();
		m_body->show();
	}

	const QString stateId = st.value(QLatin1String("preset")).toString();
	const bool holding = !m_holdId.isEmpty() && stateId != m_holdId && m_hold.isValid() && m_hold.elapsed() < kPresetHoldMs;
	if (!holding) {
		m_holdId.clear();
		m_presetId = stateId;
		m_presetName = st.value(QLatin1String("preset_name")).toString();
		m_edited = st.value(QLatin1String("edited")).toBool();
	}
	m_gpuMs = st.value(QLatin1String("gpu_ms")).toDouble();
	m_gpuKind = st.value(QLatin1String("gpu_ms_kind")).toString(QStringLiteral("gpu"));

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
		QWidget *parent = m_macros.isEmpty() ? m_body : m_macros[0]->parentWidget();
		for (int i = 0; i < keys.size(); i++) {
			RcKnob *k = makeKnob(keys[i], kCoreAccent, parent);
			m_coreGrid->addWidget(k, i / 4, i % 4);
			m_core.append(k);
		}
	}
	for (int i = 0; i < core.size() && i < m_core.size(); i++) {
		const QJsonObject c = core[i].toObject();
		RcKnob *k = m_core[i];
		k->setLabel(c.value(QLatin1String("label")).toString());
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
	if (sig != m_patchSig) {
		m_patchSig = sig;
		rebuildPatch(uniforms);
	}

	rebuildPresets(st.value(QLatin1String("presets")).toArray());
	refreshDefaults();

	bool moved = false;
	applyValues(st.value(QLatin1String("values")).toObject(), &moved);
	updatePresetBar();
	updateReadout();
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
	if (m_preset->view()->isVisible())
		return; /* never pull the list out from under an open popup */
	QString sig = m_presetId.isEmpty() ? QStringLiteral("custom|") : QString();
	for (const QJsonValue &pv : presets) {
		const QJsonObject p = pv.toObject();
		sig += p.value(QLatin1String("id")).toString() + QLatin1Char('\x1f') + p.value(QLatin1String("name")).toString() +
		       QLatin1Char('\x1e');
	}
	if (sig != m_presetSig) {
		m_presetSig = sig;
		QSignalBlocker block(m_preset);
		m_preset->clear();
		m_presetOrder.clear();
		m_presetUser.clear();
		m_presetNames.clear();
		auto *model = qobject_cast<QStandardItemModel *>(m_preset->model());
		auto header = [&](const QString &t) {
			m_preset->addItem(t, QString());
			if (model) {
				QStandardItem *it = model->item(m_preset->count() - 1);
				it->setFlags(it->flags() & ~(Qt::ItemIsSelectable | Qt::ItemIsEnabled));
				QFont f = m_preset->font();
				f.setBold(true);
				it->setFont(f);
			}
		};
		if (m_presetId.isEmpty())
			m_preset->addItem(T_("Preset.Custom", "(custom)"), QString());
		bool inUser = false, any = false;
		for (const QJsonValue &pv : presets) {
			const QJsonObject p = pv.toObject();
			const bool user = p.value(QLatin1String("user")).toBool();
			const QString id = p.value(QLatin1String("id")).toString();
			if (!any || user != inUser) {
				if (m_preset->count())
					m_preset->insertSeparator(m_preset->count());
				header(user ? T_("Dock.UserPresets", "Your presets") : T_("Dock.FactoryPresets", "Shipped presets"));
				inUser = user;
				any = true;
			}
			m_preset->addItem(QStringLiteral("  ") + p.value(QLatin1String("name")).toString(), id);
			m_presetOrder.append(id);
			m_presetUser.insert(id, user);
			m_presetNames.insert(id, p.value(QLatin1String("name")).toString());
		}
	}
	QSignalBlocker block(m_preset);
	const int i = m_presetId.isEmpty() ? 0 : m_preset->findData(m_presetId);
	if (i >= 0) {
		m_preset->setCurrentIndex(i);
	} else if (!m_presetId.isEmpty()) {
		/* selected but not listed (e.g. its file vanished): show its name */
		m_preset->addItem(m_presetName, m_presetId);
		m_preset->setCurrentIndex(m_preset->count() - 1);
		m_presetSig.clear();
	}
}

void RcPanel::updatePresetBar()
{
	const bool hasPreset = !m_presetId.isEmpty();
	m_editedDot->setVisible(hasPreset && m_edited);
	/* keep the bar's layout steady: an invisible dot still takes its width */
	QSizePolicy sp = m_editedDot->sizePolicy();
	sp.setRetainSizeWhenHidden(true);
	m_editedDot->setSizePolicy(sp);
	m_revert->setEnabled(hasPreset && m_edited);
	m_delete->setVisible(presetIsUser());
	m_prev->setEnabled(!m_presetOrder.isEmpty());
	m_next->setEnabled(!m_presetOrder.isEmpty());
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
	m_presetSig.clear(); /* drops a "(custom)" row */
	if (m_preset->findData(id) >= 0) {
		QSignalBlocker block(m_preset);
		m_preset->setCurrentIndex(m_preset->findData(id));
	}
	updatePresetBar();
	if (onPreset)
		onPreset(id);
}

void RcPanel::rebuildPatch(const QJsonArray &uniforms)
{
	m_patchRebuilds++;
	/* the old controls may be mid-event (a turn that led here): hide now, delete later */
	if (m_patchContent) {
		for (auto it = m_controls.begin(); it != m_controls.end();)
			it = it.key().startsWith(QLatin1String("u.")) ? m_controls.erase(it) : std::next(it);
		m_patchContent->hide();
		m_patchLayout->removeWidget(m_patchContent);
		m_patchContent->deleteLater();
	}
	for (auto it = m_defs.begin(); it != m_defs.end();)
		it = it.key().startsWith(QLatin1String("u.")) ? m_defs.erase(it) : std::next(it);

	m_patchContent = new QWidget(m_patchBody);
	auto *v = new QVBoxLayout(m_patchContent);
	v->setContentsMargins(0, 0, 0, 0);
	v->setSpacing(4);

	QStringList groups;
	for (const QJsonValue &uv : uniforms) {
		const QString g = uv.toObject().value(QLatin1String("group")).toString();
		if (!groups.contains(g))
			groups.append(g);
	}
	int gi = 0;
	for (const QString &g : groups) {
		const QColor accent = kGroupAccents[gi++ % (sizeof(kGroupAccents) / sizeof(kGroupAccents[0]))];
		v->addWidget(sectionLabel(g.isEmpty() ? T_("Dock.PatchControls", "Controls") : g, accent, m_patchContent));
		auto *row = new QWidget(m_patchContent);
		auto *flow = new FlowLayout(row, 0, 2);
		for (const QJsonValue &uv : uniforms) {
			const QJsonObject u = uv.toObject();
			if (u.value(QLatin1String("group")).toString() != g)
				continue;
			const QString key = u.value(QLatin1String("key")).toString();
			const QString type = u.value(QLatin1String("type")).toString();
			const QString label = u.value(QLatin1String("label")).toString();
			const QVector<double> def = jsonNums(u.value(QLatin1String("def")));
			m_defs[key] = def;
			RcControl *c = nullptr;
			if (type == QLatin1String("bool")) {
				auto *s = new RcSwitch(row);
				s->setScale(2);
				s->onChange = [this, key](bool on) {
					if (onSet)
						onSet(key, QVariant(on));
				};
				c = s;
			} else if (type == QLatin1String("color")) {
				auto *w = new RcSwatch(row);
				w->setScale(2);
				w->setColor(colorFromNums(def));
				w->onChange = [this, key](const QColor &col) {
					if (onSet)
						onSet(key, QVariant((qlonglong)rc_color_to_int(col)));
				};
				c = w;
			} else {
				auto *k = new RcKnob(row);
				k->setScale(2);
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
			c->setAccent(accent);
			c->setLabel(label);
			m_controls.insert(key, c);
			flow->addWidget(c);
		}
		v->addWidget(row);
	}
	if (uniforms.isEmpty()) {
		auto *none = new QLabel(T_("Dock.NoPatchControls", "This patch plays from the knobs and macros above."), m_patchContent);
		none->setWordWrap(true);
		none->setStyleSheet(QStringLiteral("color: #8a8c99;"));
		v->addWidget(none);
	}
	m_patchLayout->addWidget(m_patchContent);
	m_patchToggle->setText(T_("Dock.Patch", "Patch") + QStringLiteral(": ") + patchDisplayName(m_patch));
}
