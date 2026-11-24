/* dock_preview — builds the Recur dock's panel from canned recur_state JSON, offscreen, renders it to PNG
 * and plays it with synthetic mouse events. No OBS: the panel is plain Qt (src/dock/rc_panel.*).
 *
 *   QT_QPA_PLATFORM=offscreen QT_QPA_PLATFORM_PLUGIN_PATH=/Applications/OBS.app/Contents/PlugIns/platforms \
 *     dock_preview <fixtures dir> <out dir>
 * Writes <out>/<fixture>_<width>.png (the whole panel) and <out>/<fixture>_<width>_dock.png (as the dock's
 * scroll area shows it, 640 px tall) at 320 and 480 px; prints "PASS <check>" / "FAIL <check>: why" and
 * exits non-zero on any FAIL. Fixtures: tools/dock_fixtures (captured with the host test's
 * RECUR_STATE_DUMP=1, plus a hand-written one with colour, int and toggle controls).
 */
#include "dock/rc_panel.h"
#include "dock/rc_pixel.h"

#include <QtCore/QDir>
#include <QtCore/QElapsedTimer>
#include <QtCore/QFile>
#include <QtCore/QFileInfo>
#include <QtCore/QJsonDocument>
#include <QtGui/QMouseEvent>
#include <QtGui/QPalette>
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

void render(const QString &name, const QByteArray &json, const QString &outDir)
{
	for (int w : {320, 480}) {
		RcPanel panel;
		panel.setSources({{QStringLiteral("a"), QStringLiteral("Recur 1")}, {QStringLiteral("b"), QStringLiteral("Recur 2")}},
				 QStringLiteral("a"));
		panel.setInputs({QStringLiteral("Webcam"), QStringLiteral("Display Capture")}, QStringLiteral("Webcam"));
		panel.applyState(json);
		panel.setLagging(name.contains(QLatin1String("plasma")));
		panel.show();
		const int h = panel.heightForWidth(w) > 0 ? panel.heightForWidth(w) : panel.sizeHint().height();
		panel.resize(w, h);
		QApplication::processEvents();
		panel.resize(w, panel.heightForWidth(w) > 0 ? panel.heightForWidth(w) : h);
		QApplication::processEvents();
		savePng(panel.grab(), QStringLiteral("%1/%2_%3.png").arg(outDir, name).arg(w));

		auto *dock = new RcPanel;
		dock->setSources({{QStringLiteral("a"), QStringLiteral("Recur 1")}}, QStringLiteral("a"));
		dock->setInputs({}, QString());
		dock->applyState(json);
		QWidget *wrap = rc_panel_wrap(dock);
		wrap->resize(w, 640);
		wrap->show();
		QApplication::processEvents();
		savePng(wrap->grab(), QStringLiteral("%1/%2_%3_dock.png").arg(outDir, name).arg(w));
		delete wrap;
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
	{
		/* the empty dock (no Recur source / source removed) */
		RcPanel empty;
		empty.setSources({}, QString());
		empty.show();
		empty.resize(320, 160);
		QApplication::processEvents();
		savePng(empty.grab(), out + QStringLiteral("/empty_320.png"));
	}
	pixelControls();
	const QByteArray kali = readFile(fixtures + QStringLiteral("/kali-deep-tunnel.json"));
	const QByteArray plasma = readFile(fixtures + QStringLiteral("/plasma.json"));
	const QByteArray user = readFile(fixtures + QStringLiteral("/user-colour.json"));
	check(!kali.isEmpty() && !plasma.isEmpty() && !user.isEmpty(), "fixtures_found", fixtures);
	if (!kali.isEmpty() && !plasma.isEmpty() && !user.isEmpty())
		interact(kali, plasma, user);
	std::printf(g_fail ? "DOCK PREVIEW FAILED (%d)\n" : "DOCK PREVIEW PASSED\n", g_fail);
	return g_fail ? 1 : 0;
}
