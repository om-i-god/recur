/* dock_preview — builds the Recur dock's panel from canned recur_state JSON, offscreen, renders it to PNG
 * and plays it with synthetic mouse events. No OBS: the panel is plain Qt (src/dock/rc_panel.*).
 *
 *   QT_QPA_PLATFORM=offscreen QT_QPA_PLATFORM_PLUGIN_PATH=/Applications/OBS.app/Contents/PlugIns/platforms \
 *     dock_preview <fixtures dir> <out dir>
 * Writes <out>/<fixture>_<tab>_<width>.png (the handheld as the dock's scroll area shows it, one per screen
 * page fdbk/macro/patch/setup) at 320 and 480 px, plus empty_320.png, empty_setup_320.png and
 * paging_patch_320.png; prints "PASS <check>" / "FAIL <check>: why" and
 * exits non-zero on any FAIL. Fixtures: tools/dock_fixtures (captured with the host test's
 * RECUR_STATE_DUMP=1, plus a hand-written one with colour, int and toggle controls).
 */
#include "dock/rc_panel.h"
#include "dock/rc_pixel.h"

#include <QtCore/QDir>
#include <QtCore/QElapsedTimer>
#include <QtCore/QFile>
#include <QtCore/QFileInfo>
#include <QtCore/QJsonArray>
#include <QtCore/QJsonDocument>
#include <QtCore/QJsonObject>
#include <QtGui/QKeyEvent>
#include <QtGui/QMouseEvent>
#include <QtGui/QPalette>
#include <QtGui/QWindow>
#include <QtGui/QWheelEvent>
#include <QtWidgets/QApplication>
#include <QtWidgets/QStyleFactory>

#include <cmath>
#include <cstdio>

namespace {

int g_fail = 0;
QString g_out;

void check(bool ok, const char *name, const QString &why = QString())
{
	if (ok) {
		std::printf("PASS %s\n", name);
	} else {
		std::printf("FAIL %s: %s\n", name, qPrintable(why));
		g_fail++;
	}
}

QByteArray readFile(const QString &path)
{
	QFile f(path);
	return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray();
}

/* OBS's default dark theme (Yami), roughly */
void darkTheme(QApplication &app)
{
	app.setStyle(QStyleFactory::create(QStringLiteral("Fusion")));
	QPalette p;
	p.setColor(QPalette::Window, QColor(0x1f, 0x21, 0x2a));
	p.setColor(QPalette::WindowText, QColor(0xe6, 0xe7, 0xee));
	p.setColor(QPalette::Base, QColor(0x2b, 0x2e, 0x38));
	p.setColor(QPalette::AlternateBase, QColor(0x27, 0x2a, 0x33));
	p.setColor(QPalette::Text, QColor(0xe6, 0xe7, 0xee));
	p.setColor(QPalette::Button, QColor(0x3c, 0x40, 0x4b));
	p.setColor(QPalette::ButtonText, QColor(0xe6, 0xe7, 0xee));
	p.setColor(QPalette::Highlight, QColor(0x28, 0x4c, 0xb8));
	p.setColor(QPalette::HighlightedText, Qt::white);
	p.setColor(QPalette::ToolTipBase, QColor(0x2b, 0x2e, 0x38));
	p.setColor(QPalette::ToolTipText, Qt::white);
	p.setColor(QPalette::Disabled, QPalette::ButtonText, QColor(0x70, 0x72, 0x7e));
	p.setColor(QPalette::Disabled, QPalette::WindowText, QColor(0x70, 0x72, 0x7e));
	app.setPalette(p);
	QFont f = app.font();
	f.setPixelSize(12);
	app.setFont(f);
}

void savePng(const QPixmap &pm, const QString &path)
{
	if (!pm.save(path))
		check(false, "png_written", path);
}

const char *kTabNames[] = {"fdbk", "macro", "patch", "setup"};

/* the handheld as the dock shows it (the scroll area), one PNG per tab, at 320 and 480 px wide */
void render(const QString &name, const QByteArray &json, const QString &outDir)
{
	for (int w : {320, 480}) {
		for (int t = 0; t < 4; t++) {
			auto *dock = new RcPanel;
			dock->setSources({{QStringLiteral("a"), QStringLiteral("Recur 1")}, {QStringLiteral("b"), QStringLiteral("Recur 2")}},
					 QStringLiteral("a"));
			dock->setInputs({QStringLiteral("Webcam"), QStringLiteral("Display Capture")}, QStringLiteral("Webcam"));
			dock->applyState(json);
			dock->setLagging(name.contains(QLatin1String("plasma")));
			dock->setTab(t);
			QWidget *wrap = rc_panel_wrap(dock);
			wrap->resize(w, w * rcpx::kHandheldH / rcpx::kHandheldW + 24);
			wrap->show();
			QApplication::processEvents();
			savePng(wrap->grab(), QStringLiteral("%1/%2_%3_%4.png").arg(outDir, name, QLatin1String(kTabNames[t])).arg(w));
			delete wrap;
		}
	}
}

void mouse(QWidget *w, QEvent::Type t, QPointF pos, Qt::KeyboardModifiers mods = Qt::NoModifier)
{
	const Qt::MouseButtons held = t == QEvent::MouseButtonRelease ? Qt::NoButton : Qt::MouseButtons(Qt::LeftButton);
	QMouseEvent e(t, pos, w->mapToGlobal(pos), t == QEvent::MouseMove ? Qt::NoButton : Qt::LeftButton, held, mods);
	QApplication::sendEvent(w, &e);
}

void drag(QWidget *w, double dy, Qt::KeyboardModifiers mods = Qt::NoModifier)
{
	const QPointF c(w->width() / 2.0, 20);
	mouse(w, QEvent::MouseButtonPress, c, mods);
	for (int i = 1; i <= 5; i++)
		mouse(w, QEvent::MouseMove, c + QPointF(0, dy * i / 5.0), mods);
	mouse(w, QEvent::MouseButtonRelease, c + QPointF(0, dy), mods);
}

void wheel(QWidget *w, int angle, Qt::ScrollPhase phase = Qt::NoScrollPhase)
{
	const QPointF c(w->width() / 2.0, 20);
	QWheelEvent e(c, w->mapToGlobal(c), QPoint(), QPoint(0, angle), Qt::NoButton, Qt::NoModifier, phase, false);
	QApplication::sendEvent(w, &e);
}

/* Task 2: the pixel controls */
void pixelControls()
{
	RcKnob k;
	k.setRange(0.0, 1.0, 0.0, false);
	k.setLabel(QStringLiteral("Zoom"));
	k.setScale(3);
	check(k.sizeHint() == QSize(96, 90) && k.size() == QSize(96, 90), "knob_size_scaled",
	      QString("%1x%2").arg(k.sizeHint().width()).arg(k.sizeHint().height()));

	/* a long label stays inside the 32 px cell: at most two Small lines, each no wider than 32 */
	RcKnob lab;
	lab.setScale(1);
	lab.setLabel(QStringLiteral("Trail Hue Drift (how fast trails change colour)"));
	const QStringList lines = lab.labelLines();
	bool fits = !lines.isEmpty() && lines.size() <= 2;
	for (const QString &l : lines)
		fits = fits && rcpx::textWidth(rcpx::Font::Small, l) <= RcControl::kCellW;
	const QImage cell = lab.cellImage();
	bool ink = false; /* label rows (y >= 18) carry text pixels, none past the cell's edge */
	for (int y = 18; y < cell.height(); y++)
		for (int x = 0; x < cell.width(); x++)
			ink = ink || cell.pixel(x, y) == rcpx::shade(rcpx::Darkest);
	check(fits && ink && cell.width() == RcControl::kCellW, "label_fits_cell", lines.join(QLatin1Char('|')));

	/* every pixel of a grabbed knob, switch and swatch is one of the four greens */
	auto palette = [](const QImage &im, QString *bad) {
		const QRgb ok[4] = {rcpx::shade(rcpx::Darkest), rcpx::shade(rcpx::Dark), rcpx::shade(rcpx::Light),
				    rcpx::shade(rcpx::Lightest)};
		for (int y = 0; y < im.height(); y++)
			for (int x = 0; x < im.width(); x++) {
				const QRgb c = im.pixel(x, y) | 0xff000000u;
				if (c != ok[0] && c != ok[1] && c != ok[2] && c != ok[3]) {
					*bad = QString("%1,%2=%3").arg(x).arg(y).arg(c, 8, 16);
					return false;
				}
			}
		return true;
	};
	RcKnob pk;
	pk.setRange(0.0, 1.0, 0.0, false);
	pk.setLabel(QStringLiteral("Hue Drift"));
	pk.setValue(0.6);
	pk.setScale(2);
	pk.setAccent(QColor(255, 0, 0));
	pk.show();
	QString bad;
	check(palette(pk.grab().toImage(), &bad), "knob_pixels_on_palette", bad);
	RcSwitch psw;
	psw.setLabel(QStringLiteral("Mirror"));
	psw.setChecked(true);
	psw.setScale(2);
	psw.show();
	check(palette(psw.grab().toImage(), &bad), "switch_pixels_on_palette", bad);
	pk.setDimmed(true);
	check(palette(pk.grab().toImage(), &bad), "dimmed_knob_pixels_on_palette", bad);
	/* the swatch shows its real colour in an 8x8 patch and nothing else off-palette */
	RcSwatch sw;
	sw.setLabel(QStringLiteral("Tint"));
	sw.setColor(QColor(200, 30, 90));
	sw.setScale(1);
	const QImage sc = sw.cellImage();
	int patch = 0, off = 0;
	for (int y = 0; y < sc.height(); y++)
		for (int x = 0; x < sc.width(); x++) {
			const QRgb c = sc.pixel(x, y) | 0xff000000u;
			if (c == 0xffc81e5au)
				patch++;
			else if (c != rcpx::shade(rcpx::Darkest) && c != rcpx::shade(rcpx::Dark) && c != rcpx::shade(rcpx::Light) &&
				 c != rcpx::shade(rcpx::Lightest))
				off++;
		}
	check(patch == 64 && off == 0, "swatch_patch_8x8", QString("patch=%1 off=%2").arg(patch).arg(off));

	/* the cell is rebuilt only when what it shows changes: a nudge inside one of 32 steps costs nothing */
	RcKnob st;
	st.setRange(0.0, 1.0, 0.0, false);
	st.setLabel(QStringLiteral("Zoom"));
	st.setValue(0.5);
	st.cellImage();
	const int b0 = st.cellBuilds();
	st.setValue(0.5 + 1.0 / 400.0);
	st.cellImage();
	check(st.cellBuilds() == b0, "knob_repaints_on_step_only", QString::number(st.cellBuilds() - b0));
	st.setValue(0.9);
	st.cellImage();
	check(st.cellBuilds() == b0 + 1, "knob_rebuilds_on_new_step", QString::number(st.cellBuilds() - b0));
	st.setDimmed(true);
	st.cellImage();
	check(st.cellBuilds() == b0 + 2, "knob_rebuilds_on_dim", QString::number(st.cellBuilds() - b0));
}

void interact(const QByteArray &kali, const QByteArray &plasma, const QByteArray &user)
{
	RcPanel p;
	QString lastKey;
	QVariant lastVal;
	int sets = 0;
	p.onSet = [&](const QString &k, const QVariant &v) {
		lastKey = k;
		lastVal = v;
		sets++;
	};
	QString picked;
	p.onPreset = [&](const QString &id) { picked = id; };

	check(p.isEmpty(), "starts_empty");
	p.applyState(kali);
	check(!p.isEmpty() && p.presetId() == QLatin1String("factory/kali-deep-tunnel"), "binds_state", p.presetId());

	auto *zoom = dynamic_cast<RcKnob *>(p.control(QStringLiteral("zoom")));
	check(zoom && std::fabs(zoom->value() - 1.012) < 1e-4, "core_value", zoom ? QString::number(zoom->value()) : "no knob");
	auto *sat = p.control(QStringLiteral("saturation"));
	check(sat && sat->dimmed(), "unused_core_dimmed");
	auto *m1 = p.control(QStringLiteral("macro1")), *m5 = p.control(QStringLiteral("macro5"));
	check(m1 && m1->label() == QLatin1String("Fold Scale") && !m1->dimmed() && m5 && m5->dimmed(), "macro_labels",
	      m1 ? m1->label() : "no macro1");
	check(!p.control(QStringLiteral("u.foldScale")), "macro_bound_uniform_has_no_knob");
	check(p.control(QStringLiteral("u.tunnel")) != nullptr, "patch_knob_present");
	check(sets == 0, "state_does_not_write", QString::number(sets));

	if (zoom) {
		/* drag up 50 px = a quarter of the range (0.95..1.05 -> +0.025, clamped at 1.05) */
		drag(zoom, -50);
		check(lastKey == QLatin1String("zoom") && std::fabs(lastVal.toDouble() - 1.037) < 1e-3, "drag_turns",
		      lastKey + QLatin1Char('=') + lastVal.toString());
		const double before = zoom->value();
		drag(zoom, 50, Qt::ShiftModifier);
		check(std::fabs((before - zoom->value()) - 0.0025) < 2e-4, "shift_is_fine",
		      QString::number(before - zoom->value()));
		/* a poll right after a turn leaves the knob alone */
		/* the value shows while turning */
		mouse(zoom, QEvent::MouseButtonPress, QPointF(27, 20));
		mouse(zoom, QEvent::MouseButtonRelease, QPointF(27, 20));
		savePng(zoom->grab(), g_out + QStringLiteral("/knob_turning.png"));
		const double held = zoom->value();
		p.applyState(kali);
		check(zoom->value() == held, "busy_knob_not_overwritten", QString::number(zoom->value()));
		/* double-click: the preset's stored value, else the core default */
		p.setPresetValues({{QStringLiteral("zoom"), {1.02}}});
		mouse(zoom, QEvent::MouseButtonDblClick, QPointF(29, 20));
		check(std::fabs(zoom->value() - 1.02) < 1e-6 && lastKey == QLatin1String("zoom"), "double_click_preset_value",
		      QString::number(zoom->value()));
		p.setPresetValues({});
		mouse(zoom, QEvent::MouseButtonDblClick, QPointF(29, 20));
		check(std::fabs(zoom->value() - 1.01) < 1e-6, "double_click_default", QString::number(zoom->value()));
	}
	auto *tunnel = dynamic_cast<RcKnob *>(p.control(QStringLiteral("u.tunnel")));
	if (tunnel) {
		const double before = tunnel->value();
		wheel(tunnel, 120);
		check(std::fabs(tunnel->value() - before - 0.001) < 1e-6 && lastKey == QLatin1String("u.tunnel"), "wheel_one_step",
		      QString::number(tunnel->value() - before));
		wheel(tunnel, 40);
		wheel(tunnel, 40);
		const double mid = tunnel->value();
		wheel(tunnel, 40);
		check(std::fabs(mid - before - 0.001) < 1e-6 && std::fabs(tunnel->value() - before - 0.002) < 1e-6,
		      "trackpad_wheel_whole_notches", QString::number(tunnel->value() - before));
		/* the trackpad's coasting after the finger lifts does not turn the knob */
		const double lifted = tunnel->value();
		wheel(tunnel, 120, Qt::ScrollMomentum);
		wheel(tunnel, 120, Qt::ScrollMomentum);
		check(tunnel->value() == lifted, "trackpad_momentum_ignored", QString::number(tunnel->value() - lifted));
	}

	const int rebuilds = p.patchRebuilds();
	p.applyState(kali);
	check(p.patchRebuilds() == rebuilds, "same_patch_no_rebuild");
	p.applyState(plasma);
	check(p.patchRebuilds() == rebuilds + 1 && !p.control(QStringLiteral("u.tunnel")), "patch_change_rebuilds");
	QApplication::processEvents(); /* deleteLater of the old patch controls */
	auto *ring = dynamic_cast<RcSwitch *>(p.control(QStringLiteral("u.thirdRing")));
	check(ring && ring->isChecked(), "toggle_is_switch");
	if (ring) {
		mouse(ring, QEvent::MouseButtonPress, QPointF(29, 20));
		mouse(ring, QEvent::MouseButtonRelease, QPointF(29, 20));
		check(lastKey == QLatin1String("u.thirdRing") && lastVal.typeId() == QMetaType::Bool && !lastVal.toBool(),
		      "switch_click_writes_bool", lastVal.toString());
	}

	/* glide: values that move between polls report a move */
	QJsonDocument d = QJsonDocument::fromJson(plasma);
	QJsonObject o = d.object();
	QJsonObject vals = o.value(QLatin1String("values")).toObject();
	vals[QLatin1String("decay")] = 0.9;
	o[QLatin1String("values")] = vals;
	check(p.applyState(QJsonDocument(o).toJson()), "glide_reports_move");
	check(!p.applyState(QJsonDocument(o).toJson()), "still_reports_no_move");

	const QStringList order = p.presetOrder();
	const int at = (int)order.indexOf(p.presetId());
	p.stepPreset(1);
	check(at >= 0 && picked == order.value((at + 1) % order.size()), "next_preset", picked);
	p.stepPreset(-1);
	check(picked == order.value(at), "prev_preset", picked);

	/* a pick is held while state still reports the old preset (the source applies it next tick):
	 * pick -> stale poll -> second ▶ lands on the preset after next, not the same one again */
	p.applyState(kali);
	{
		const QStringList ord = p.presetOrder();
		const int k = (int)ord.indexOf(p.presetId());
		p.stepPreset(1);
		p.applyState(kali); /* stale: still the old id */
		check(p.presetId() == ord.value((k + 1) % ord.size()), "pick_survives_stale_state", p.presetId());
		p.stepPreset(1);
		check(k >= 0 && picked == ord.value((k + 2) % ord.size()), "second_step_after_stale_state", picked);
		/* the source never takes it: after the hold, state wins */
		QElapsedTimer t;
		t.start();
		while (t.elapsed() < 550)
			QApplication::processEvents(QEventLoop::AllEvents, 20);
		p.applyState(kali);
		check(p.presetId() == QLatin1String("factory/kali-deep-tunnel"), "hold_expires", p.presetId());
	}

	p.applyState(user);
	check(p.presetIsUser() && p.edited(), "user_preset_edited");
	auto *tint = dynamic_cast<RcSwatch *>(p.control(QStringLiteral("u.tint")));
	check(tint && tint->color() == QColor::fromRgbF(0.2f, 0.9f, 1.0f), "colour_swatch_value",
	      tint ? tint->color().name() : "no swatch");
	if (tint) {
		tint->pick = [](const QColor &, QWidget *, const QString &) { return QColor(255, 0, 0); };
		mouse(tint, QEvent::MouseButtonPress, QPointF(29, 20));
		mouse(tint, QEvent::MouseButtonRelease, QPointF(29, 20));
		check(lastKey == QLatin1String("u.tint") && lastVal.toLongLong() == 0xFF0000FFLL, "swatch_writes_colour_int",
		      QString::number(lastVal.toLongLong(), 16));
	}
	auto *arms = dynamic_cast<RcKnob *>(p.control(QStringLiteral("u.arms")));
	if (arms) {
		drag(arms, -7); /* 7 px of a 10-wide range: 0.35 -> stays on a whole number */
		check(arms->value() == std::round(arms->value()), "int_knob_snaps", QString::number(arms->value()));
	}

	p.setEmpty(QStringLiteral("gone"));
	check(p.isEmpty(), "empties");
	p.applyState(kali);
	check(!p.isEmpty() && p.control(QStringLiteral("u.tunnel")), "rebinds_after_empty");
}

void key(QWidget *w, int k)
{
	QKeyEvent press(QEvent::KeyPress, k, Qt::NoModifier);
	QApplication::sendEvent(w, &press);
	QKeyEvent release(QEvent::KeyRelease, k, Qt::NoModifier);
	QApplication::sendEvent(w, &release);
}

QJsonObject jsonObj(const QByteArray &json)
{
	return QJsonDocument::fromJson(json).object();
}

/* the fixture with `n` own float controls in place of its patch's */
QByteArray withControls(const QByteArray &json, int n)
{
	QJsonObject o = jsonObj(json);
	QJsonArray u;
	for (int i = 0; i < n; i++)
		u.append(QJsonObject{{"key", QStringLiteral("u.c%1").arg(i)}, {"label", QStringLiteral("Ctl %1").arg(i)}, {"group", "G"},
				     {"type", "float"}, {"min", 0.0}, {"max", 1.0}, {"step", 0.01}, {"def", 0.5}});
	o[QLatin1String("uniforms")] = u;
	o[QLatin1String("patch")] = QStringLiteral("test%1.glsl").arg(n);
	return QJsonDocument(o).toJson(QJsonDocument::Compact);
}

QList<RcControl *> visibleControls(const RcPanel &p)
{
	QList<RcControl *> out;
	for (QWidget *w : p.findChildren<QWidget *>())
		if (auto *c = dynamic_cast<RcControl *>(w); c && c->isVisible())
			out.append(c);
	return out;
}

/* Task 3: the handheld — tabs, pages, buttons, keys, scaling, repaint economy, empty state */
void handheld(const QByteArray &kali, const QByteArray &user)
{
	using P = RcPanel;
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(kali);
		QApplication::processEvents();

		QList<int> seq;
		for (int i = 0; i < 4; i++) {
			p.press(P::BtnDown);
			seq << p.tab();
		}
		QList<int> up;
		for (int i = 0; i < 4; i++) {
			p.press(P::BtnUp);
			up << p.tab();
		}
		check(seq == QList<int>({P::TabMacros, P::TabPatch, P::TabSetup, P::TabFeedback}) &&
			      up == QList<int>({P::TabSetup, P::TabPatch, P::TabMacros, P::TabFeedback}),
		      "tabs_by_buttons");

		seq.clear();
		up.clear();
		for (int i = 0; i < 4; i++) {
			key(&p, Qt::Key_Down);
			seq << p.tab();
		}
		for (int i = 0; i < 4; i++) {
			key(&p, Qt::Key_Up);
			up << p.tab();
		}
		check(seq == QList<int>({P::TabMacros, P::TabPatch, P::TabSetup, P::TabFeedback}) &&
			      up == QList<int>({P::TabSetup, P::TabPatch, P::TabMacros, P::TabFeedback}),
		      "tabs_by_keys");

		p.setTab(P::TabFeedback);
		const bool fd = p.control("zoom") && p.control("zoom")->isVisible() && p.control("u.tunnel") &&
				!p.control("u.tunnel")->isVisible() && !p.control("macro1")->isVisible();
		p.setTab(P::TabPatch);
		const bool pt = !p.control("zoom")->isVisible() && p.control("u.tunnel")->isVisible();
		check(fd && pt, "controls_on_tab");

		int saves = 0, saveAs = 0, code = 0, reverts = 0;
		p.onSave = [&] { saves++; };
		p.onSaveAs = [&] { saveAs++; };
		p.onEditCode = [&] { code++; };
		p.onRevert = [&] { reverts++; };
		p.press(P::BtnA);
		p.press(P::BtnStart);
		p.press(P::BtnSelect);
		p.press(P::BtnB); /* not edited: no-op */
		const int revertsClean = reverts;
		p.applyState(user);
		p.press(P::BtnB);
		check(saves == 1 && saveAs == 1 && code == 1 && revertsClean == 0 && reverts == 1, "ab_start_select",
		      QString("save %1 saveAs %2 code %3 revert %4/%5").arg(saves).arg(saveAs).arg(code).arg(revertsClean).arg(reverts));

		QString picked;
		p.onPreset = [&](const QString &id) { picked = id; };
		p.applyState(kali);
		const QStringList order = p.presetOrder();
		const int at = (int)order.indexOf(p.presetId());
		p.press(P::BtnRight);
		const QString right = picked;
		p.press(P::BtnLeft);
		check(at >= 0 && right == order.value((at + 1) % order.size()) && picked == order.value(at), "dpad_steps_preset",
		      right + QLatin1Char('|') + picked);

		/* a click on the drawn ▶ steps the preset (and gives the panel focus) */
		picked.clear();
		const QPoint c = p.buttonRect(P::BtnRight).center();
		mouse(&p, QEvent::MouseButtonPress, c);
		mouse(&p, QEvent::MouseButtonRelease, c);
		check(!p.buttonRect(P::BtnRight).isEmpty() && picked == order.value((at + 1) % order.size()), "click_buttons", picked);
	}
	{
		/* every pixel on the screen is one of the four greens, on every page */
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(kali);
		const QRgb ok[4] = {rcpx::shade(rcpx::Darkest), rcpx::shade(rcpx::Dark), rcpx::shade(rcpx::Light),
				    rcpx::shade(rcpx::Lightest)};
		QString bad;
		for (int t = 0; t < 4 && bad.isEmpty(); t++) {
			p.setTab(t);
			QApplication::processEvents();
			const QImage im = p.grab(p.screenRect()).toImage();
			for (int y = 0; y < im.height() && bad.isEmpty(); y++)
				for (int x = 0; x < im.width(); x++) {
					const QRgb c = im.pixel(x, y) | 0xff000000u;
					if (c != ok[0] && c != ok[1] && c != ok[2] && c != ok[3]) {
						bad = QString("tab%1 %2,%3=%4").arg(t).arg(x).arg(y).arg(c, 8, 16);
						break;
					}
				}
		}
		check(bad.isEmpty(), "screen_pixels_on_palette", bad);
	}
	{
		/* 10 own controls: two PATCH pages; ▲ ▼ step pages before leaving the tab */
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(withControls(kali, 10));
		p.setTab(P::TabPatch);
		QApplication::processEvents();
		savePng(p.grab(), g_out + QStringLiteral("/paging_patch_320.png"));
		const bool two = p.patchPages() == 2 && p.patchPage() == 0 && p.control("u.c0")->isVisible() &&
				 !p.control("u.c8")->isVisible();
		p.press(P::BtnDown);
		const bool page2 = p.tab() == P::TabPatch && p.patchPage() == 1 && p.control("u.c8")->isVisible() &&
				   !p.control("u.c0")->isVisible();
		p.press(P::BtnDown);
		const bool setup = p.tab() == P::TabSetup;
		p.press(P::BtnUp);
		const bool back = p.tab() == P::TabPatch && p.patchPage() == 1;
		p.press(P::BtnUp);
		p.press(P::BtnUp);
		const bool macro = p.tab() == P::TabMacros;
		p.applyState(withControls(kali, 0));
		p.setTab(P::TabPatch);
		const bool none = p.patchPages() == 1 && visibleControls(p).isEmpty();
		check(two && page2 && setup && back && macro && none, "patch_paging",
		      QString("%1%2%3%4%5%6").arg(two).arg(page2).arg(setup).arg(back).arg(macro).arg(none));
	}
	{
		/* SETUP's GLIDE knob is the source's morph time */
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(kali);
		auto *g0 = dynamic_cast<RcKnob *>(p.control("morph"));
		const bool absent = g0 && std::fabs(g0->value() - 2.0) < 1e-9;
		QJsonObject o = jsonObj(kali);
		o[QLatin1String("morph")] = 3.5;
		p.applyState(QJsonDocument(o).toJson());
		p.setTab(P::TabSetup);
		QApplication::processEvents();
		auto *g = dynamic_cast<RcKnob *>(p.control("morph"));
		QString k;
		QVariant v;
		p.onSet = [&](const QString &key, const QVariant &val) {
			k = key;
			v = val;
		};
		const bool shown = g && g->isVisible() && std::fabs(g->value() - 3.5) < 1e-9;
		if (g)
			drag(g, -20);
		check(absent && shown && k == QLatin1String("morph") && v.typeId() == QMetaType::Double && v.toDouble() > 3.5,
		      "glide_knob", QString("%1 %2 %3=%4").arg(absent).arg(shown).arg(k, v.toString()));
	}
	{
		/* integer scale from the dock's size; every visible control inside the screen */
		struct Case {
			QSize size;
			int scale;
		};
		bool ok = true;
		QString why;
		for (const Case &cs : {Case{{320, 600}, 2}, Case{{480, 900}, 3}, Case{{200, 300}, 1}, Case{{0, 0}, 1}}) {
			auto *d = new RcPanel;
			d->applyState(user);
			QWidget *wrap = rc_panel_wrap(d);
			wrap->resize(cs.size);
			wrap->show();
			QApplication::processEvents();
			if (d->scale() != cs.scale) {
				ok = false;
				why += QString("%1x%2->%3 ").arg(cs.size.width()).arg(cs.size.height()).arg(d->scale());
			}
			for (int t = 0; t < 4; t++) {
				d->setTab(t);
				QApplication::processEvents();
				for (RcControl *c : visibleControls(*d))
					if (!d->screenRect().contains(c->geometry())) {
						ok = false;
						why += QString("tab%1 %2 outside ").arg(t).arg(c->label());
					}
			}
			delete wrap;
		}
		check(ok, "scale_and_fit", why);
	}
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(kali);
		QApplication::processEvents();
		const int b0 = p.chromeBuilds();
		const bool again = p.applyState(kali);
		QApplication::processEvents();
		check(!again && p.chromeBuilds() == b0, "no_repaint_on_same_state", QString::number(p.chromeBuilds() - b0));
		check(p.readoutText() == QLatin1String("0.7MS"), "readout_ms", p.readoutText());
		const bool calm = !p.blinking();
		p.setLagging(true);
		const bool drop = p.readoutText() == QLatin1String("DROP") && p.blinking();
		p.setLagging(false);
		check(calm && drop && !p.blinking(), "led_blinks_only_while_warning", p.readoutText());
	}
	{
		auto *e = new RcPanel;
		e->setSources({}, QString());
		QWidget *wrap = rc_panel_wrap(e);
		wrap->resize(320, 544);
		wrap->show();
		e->setEmpty(QStringLiteral("gone"));
		QApplication::processEvents();
		savePng(wrap->grab(), g_out + QStringLiteral("/empty_320.png"));
		const bool hidden = visibleControls(*e).isEmpty();
		e->press(P::BtnDown);
		QApplication::processEvents();
		savePng(wrap->grab(), g_out + QStringLiteral("/empty_setup_320.png"));
		check(e->isEmpty() && hidden && e->tab() == P::TabSetup && visibleControls(*e).isEmpty() &&
			      e->readoutText() == QLatin1String("--"),
		      "empty_state", QString::number(e->tab()));
		delete wrap;
	}
	{
		/* keys still work mid-drag; the release adds no turn of its own */
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(kali);
		QApplication::processEvents();
		int zoomSets = 0;
		p.onSet = [&](const QString &k, const QVariant &) {
			if (k == QLatin1String("zoom"))
				zoomSets++;
		};
		QString picked;
		p.onPreset = [&](const QString &id) { picked = id; };
		RcControl *zoom = p.control("zoom");
		const QPointF c(zoom->width() / 2.0, 20);
		mouse(zoom, QEvent::MouseButtonPress, c);
		mouse(zoom, QEvent::MouseMove, c + QPointF(0, -10));
		key(&p, Qt::Key_Right);
		mouse(zoom, QEvent::MouseMove, c + QPointF(0, -20));
		const int during = zoomSets;
		mouse(zoom, QEvent::MouseButtonRelease, c + QPointF(0, -20));
		check(!picked.isEmpty() && during > 0 && zoomSets == during, "keys_and_drag",
		      QString("picked=%1 sets %2/%3").arg(picked).arg(during).arg(zoomSets));
	}
	{
		/* through the window (real grab logic): a knob hidden mid-drag by ▼ never gets its release; it
		 * must not stay busy (polls would skip it forever) */
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(kali);
		QApplication::processEvents();
		QWindow *win = p.windowHandle();
		RcControl *zoom = p.control("zoom");
		auto winMouse = [&](QEvent::Type t, QPointF pos, Qt::MouseButton b, Qt::MouseButtons held) {
			QMouseEvent e(t, pos, win->mapToGlobal(pos), b, held, Qt::NoModifier);
			QApplication::sendEvent(win, &e);
			QApplication::processEvents();
		};
		const QPointF c = zoom->mapTo(&p, QPointF(zoom->width() / 2.0, 20));
		winMouse(QEvent::MouseButtonPress, c, Qt::LeftButton, Qt::LeftButton);
		winMouse(QEvent::MouseMove, c + QPointF(0, -10), Qt::NoButton, Qt::LeftButton);
		const bool grabbed = zoom->busy();
		key(&p, Qt::Key_Down);
		QApplication::processEvents();
		winMouse(QEvent::MouseButtonRelease, c + QPointF(0, -20), Qt::LeftButton, Qt::NoButton);
		p.press(P::BtnUp);
		QElapsedTimer t;
		t.start();
		while (t.elapsed() < 800)
			QApplication::processEvents(QEventLoop::AllEvents, 20);
		check(grabbed && zoom->isVisible() && !zoom->busy(), "hidden_mid_drag_lets_go",
		      QString("grabbed %1 visible %2 busy %3").arg(grabbed).arg(zoom->isVisible()).arg(zoom->busy()));
	}
}

} // namespace

int main(int argc, char **argv)
{
	QApplication app(argc, argv);
	if (argc < 3) {
		std::fprintf(stderr, "usage: dock_preview <fixtures dir> <out dir>\n");
		return 2;
	}
	darkTheme(app);
	const QString fixtures = QString::fromLocal8Bit(argv[1]);
	const QString out = QString::fromLocal8Bit(argv[2]);
	QDir().mkpath(out);
	g_out = out;

	const QStringList files = QDir(fixtures).entryList({QStringLiteral("*.json")}, QDir::Files, QDir::Name);
	for (const QString &f : files) {
		const QByteArray json = readFile(fixtures + QLatin1Char('/') + f);
		render(QFileInfo(f).completeBaseName(), json, out);
	}
	pixelControls();
	const QByteArray kali = readFile(fixtures + QStringLiteral("/kali-deep-tunnel.json"));
	const QByteArray plasma = readFile(fixtures + QStringLiteral("/plasma.json"));
	const QByteArray user = readFile(fixtures + QStringLiteral("/user-colour.json"));
	check(!kali.isEmpty() && !plasma.isEmpty() && !user.isEmpty(), "fixtures_found", fixtures);
	if (!kali.isEmpty() && !plasma.isEmpty() && !user.isEmpty()) {
		interact(kali, plasma, user);
		handheld(kali, user);
	}
	std::printf(g_fail ? "DOCK PREVIEW FAILED (%d)\n" : "DOCK PREVIEW PASSED\n", g_fail);
	return g_fail ? 1 : 0;
}
