/* dock_preview — builds the Recur dock's panel from canned recur_state JSON, offscreen, renders it to PNG
 * and plays it with synthetic mouse events. No OBS: the panel is plain Qt (src/dock/rc_panel.*).
 *
 *   QT_QPA_PLATFORM=offscreen QT_QPA_PLATFORM_PLUGIN_PATH=/Applications/OBS.app/Contents/PlugIns/platforms \
 *     dock_preview <fixtures dir> <out dir>
 * Writes <out>/<fixture>_<tab>_<width>.png (the handheld as the dock's scroll area shows it, one per screen
 * page fdbk/macro/patch/mod/pad/setup) at 320 and 480 px, plus empty_320.png, empty_setup_320.png and
 * paging_patch_320.png, menu_presets_320.png, menu_confirm_320.png, menu_sources_320.png and
 * route_popup_<320|480>.png (the LFO route popup on mod.json's Zoom), route_audio_<320|480>.png (the popup on
 * audio.json's LOW-routed Zoom) and menu_audio_320.png (SETUP's audio source list); prints "PASS <check>" / "FAIL <check>: why" and
 * exits non-zero on any FAIL. Fixtures: tools/dock_fixtures (captured with the host test's
 * RECUR_STATE_DUMP=1, plus a hand-written one with colour, int and toggle controls).
 * With RECUR_WRITE_DOC_PNG=1 it also writes the README's docs/dock.png (next to the fixtures' tools/ dir).
 */
#include "dock/rc_handheld.h"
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
#include <QtGui/QPainter>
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

const char *kTabNames[] = {"fdbk", "macro", "patch", "mod", "pad", "setup"};

/* the handheld as the dock shows it (the scroll area), one PNG per tab, at 320 and 480 px wide */
void render(const QString &name, const QByteArray &json, const QString &outDir)
{
	for (int w : {320, 480}) {
		for (int t = 0; t < RcPanel::TabCount; t++) {
			auto *dock = new RcPanel;
			dock->setSources({{QStringLiteral("a"), QStringLiteral("Recur 1")}, {QStringLiteral("b"), QStringLiteral("Recur 2")}},
					 QStringLiteral("a"));
			dock->setInputs({QStringLiteral("Webcam"), QStringLiteral("Display Capture")}, QStringLiteral("Webcam"));
			dock->setAudioSources({QStringLiteral("Desktop Audio"), QStringLiteral("Mic/Aux")}, QStringLiteral("Desktop Audio"));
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
	check(k.sizeHint() == QSize(96, 120) && k.size() == QSize(96, 120), "knob_size_scaled",
	      QString("%1x%2").arg(k.sizeHint().width()).arg(k.sizeHint().height()));

	/* a long label stays inside the 32 px cell: at most two Small lines, each no wider than kLabelW (30) */
	RcKnob lab;
	lab.setScale(1);
	lab.setLabel(QStringLiteral("Trail Hue Drift (how fast trails change colour)"));
	const QStringList lines = lab.labelLines();
	bool fits = !lines.isEmpty() && lines.size() <= 2;
	for (const QString &l : lines)
		fits = fits && rcpx::textWidth(rcpx::Font::Small, l) <= RcControl::kLabelW;
	const QImage cell = lab.cellImage();
	bool ink = false; /* label rows (y >= 22) carry text pixels, none past the cell's edge */
	for (int y = 22; y < cell.height(); y++)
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
	/* centred where a knob's 20x20 face sits: equal margins left/right and top/bottom inside the face area */
	{
		const int fx = (RcControl::kCellW - rcpx::kFaceSize) / 2;
		int x0 = 999, x1 = -1, y0 = 999, y1 = -1;
		for (int y = 0; y < rcpx::kFaceSize; y++)
			for (int x = fx; x < fx + rcpx::kFaceSize; x++)
				if ((sc.pixel(x, y) | 0xff000000u) == 0xffc81e5au) {
					x0 = std::min(x0, x - fx), x1 = std::max(x1, x - fx);
					y0 = std::min(y0, y), y1 = std::max(y1, y);
				}
		const int ml = x0, mr = rcpx::kFaceSize - 1 - x1, mt = y0, mb = rcpx::kFaceSize - 1 - y1;
		check(ml == mr && mt == mb, "swatch_centred", QString("l%1 r%2 t%3 b%4").arg(ml).arg(mr).arg(mt).arg(mb));
	}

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

	/* after a long drag the value text gives way to the label again (one fade timer, restarted per move) */
	{
		RcKnob fk;
		fk.setRange(0.0, 1.0, 0.0, false);
		fk.setLabel(QStringLiteral("Zoom"));
		fk.show();
		QApplication::processEvents();
		const QPointF c(fk.width() / 2.0, 20);
		mouse(&fk, QEvent::MouseButtonPress, c);
		for (int i = 1; i <= 40; i++)
			mouse(&fk, QEvent::MouseMove, c + QPointF(0, -i));
		mouse(&fk, QEvent::MouseButtonRelease, c + QPointF(0, -40));
		QApplication::processEvents();
		const QImage during = fk.cellImage();
		const int p0 = fk.paints();
		QElapsedTimer t;
		t.start();
		while (t.elapsed() < 1100)
			QApplication::processEvents(QEventLoop::AllEvents, 20);
		const bool repainted = fk.paints() > p0;
		const bool label = fk.cellImage() != during;
		check(repainted && label, "value_text_fades_after_drag",
		      QString("repainted %1 label %2").arg(repainted).arg(label));
	}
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

	/* ◀ ▶ step styles: every step is a new patch; coming back lands on the look last picked there */
	{
		const QStringList all = p.styles();
		const QString from = p.presetId(), fromStyle = p.presetPatch(from);
		const int at = (int)all.indexOf(fromStyle);
		p.stepStyle(1);
		const QString next = all.value((at + 1) % all.size());
		QString firstOfNext;
		for (const QString &id : p.presetOrder())
			if (p.presetPatch(id) == next) {
				firstOfNext = id;
				break;
			}
		check(at >= 0 && all.size() > 10 && picked == firstOfNext && p.presetPatch(picked) == next, "next_style", picked);
		p.stepStyle(-1);
		check(picked == from, "prev_style_lands_on_last_look", picked + " vs " + from);
		QStringList seen;
		bool allNew = true;
		QString was = p.presetPatch(picked);
		for (int i = 0; i < all.size(); i++) {
			p.stepStyle(1);
			const QString st = p.presetPatch(picked);
			allNew = allNew && st != was && !seen.contains(st);
			seen << st;
			was = st;
		}
		check(allNew && seen.size() == all.size() && picked == from, "every_step_a_new_style",
		      QString("%1 styles, %2 seen, back on %3").arg(all.size()).arg(seen.size()).arg(picked));
	}

	/* a pick is held while state still reports the old preset (the source applies it next tick):
	 * pick -> stale poll -> second ▶ lands on the style after next, not the same one again */
	p.applyState(kali);
	{
		const QStringList all = p.styles();
		const int k = (int)all.indexOf(p.presetPatch(p.presetId())); /* the last pick is still on hold */
		p.stepStyle(1);
		p.applyState(kali); /* stale: still the old id */
		check(p.presetPatch(p.presetId()) == all.value((k + 1) % all.size()), "pick_survives_stale_state", p.presetId());
		p.stepStyle(1);
		check(k >= 0 && p.presetPatch(picked) == all.value((k + 2) % all.size()), "second_step_after_stale_state", picked);
		/* the source never takes it: after the hold, state wins */
		QElapsedTimer t;
		t.start();
		while (t.elapsed() < 550)
			QApplication::processEvents(QEventLoop::AllEvents, 20);
		p.applyState(kali);
		check(p.presetId() == QLatin1String("factory/kali-deep-tunnel"), "hold_expires", p.presetId());
		/* back to KALI from the next style: the Deep Tunnel look, not plain Kali */
		p.stepStyle(1);
		p.stepStyle(-1);
		check(picked == QLatin1String("factory/kali-deep-tunnel"), "style_remembers_its_look", picked);
		t.restart();
		while (t.elapsed() < 550)
			QApplication::processEvents(QEventLoop::AllEvents, 20);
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

		const QList<int> wantDown({P::TabMacros, P::TabPatch, P::TabMod, P::TabPad, P::TabSetup, P::TabFeedback});
		const QList<int> wantUp({P::TabSetup, P::TabPad, P::TabMod, P::TabPatch, P::TabMacros, P::TabFeedback});
		QList<int> seq;
		for (int i = 0; i < 6; i++) {
			p.press(P::BtnDown);
			seq << p.tab();
		}
		QList<int> up;
		for (int i = 0; i < 6; i++) {
			p.press(P::BtnUp);
			up << p.tab();
		}
		check(seq == wantDown && up == wantUp, "tabs_by_buttons");

		seq.clear();
		up.clear();
		for (int i = 0; i < 6; i++) {
			key(&p, Qt::Key_Down);
			seq << p.tab();
		}
		for (int i = 0; i < 6; i++) {
			key(&p, Qt::Key_Up);
			up << p.tab();
		}
		check(seq == wantDown && up == wantUp, "tabs_by_keys");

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
		for (int t = 0; t < P::TabCount && bad.isEmpty(); t++) {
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
		const bool setup = p.tab() == P::TabMod; /* after PATCH's last page: MOD */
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
			/* not mapped by a real window system (Windows CI), which clamps a top-level to the screen */
			wrap->setAttribute(Qt::WA_DontShowOnScreen);
			wrap->resize(cs.size);
			wrap->show();
			QApplication::processEvents();
			if (d->scale() != cs.scale) {
				ok = false;
				why += QString("%1x%2->%3 ").arg(cs.size.width()).arg(cs.size.height()).arg(d->scale());
			}
			for (int t = 0; t < P::TabCount; t++) {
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

/* round 5: the MOD page and LFO routing (fixture mod.json: plasma with six routes) */
void click(QWidget *w, QPoint pos, Qt::KeyboardModifiers mods = Qt::NoModifier)
{
	mouse(w, QEvent::MouseButtonPress, pos, mods);
	mouse(w, QEvent::MouseButtonRelease, pos, mods);
}

void rightClick(QWidget *w)
{
	const QPointF c(w->width() / 2.0, w->height() / 4.0);
	QMouseEvent press(QEvent::MouseButtonPress, c, w->mapToGlobal(c), Qt::RightButton, Qt::RightButton, Qt::NoModifier);
	QApplication::sendEvent(w, &press);
	QMouseEvent rel(QEvent::MouseButtonRelease, c, w->mapToGlobal(c), Qt::RightButton, Qt::NoButton, Qt::NoModifier);
	QApplication::sendEvent(w, &rel);
}

void modPage(const QByteArray &mod)
{
	using P = RcPanel;
	/* the popup as the dock shows it, at both widths */
	for (int w : {320, 480}) {
		auto *dock = new RcPanel;
		dock->setSources({{QStringLiteral("a"), QStringLiteral("Recur 1")}}, QStringLiteral("a"));
		dock->applyState(mod);
		QWidget *wrap = rc_panel_wrap(dock);
		wrap->resize(w, w * rcpx::kHandheldH / rcpx::kHandheldW + 24);
		wrap->show();
		QApplication::processEvents();
		dock->openRoute(QStringLiteral("zoom"));
		QApplication::processEvents();
		check(dock->menu() == P::MenuRoute, "route_popup_opens");
		savePng(wrap->grab(), QStringLiteral("%1/route_popup_%2.png").arg(g_out).arg(w));
		delete wrap;
	}
	RcPanel p;
	p.resize(320, 520);
	p.show();
	p.applyState(mod);
	QApplication::processEvents();
	QHash<QString, QVariant> sets;
	int setCount = 0;
	p.onSet = [&](const QString &k, const QVariant &v) {
		sets.insert(k, v);
		setCount++;
	};
	int taps = 0;
	p.onTap = [&] { taps++; };

	/* markers: one LFO -> its number, several -> '+' */
	auto *zoom = dynamic_cast<RcKnob *>(p.control(QStringLiteral("zoom")));
	auto *hue = dynamic_cast<RcKnob *>(p.control(QStringLiteral("hueShift")));
	auto *m3 = dynamic_cast<RcKnob *>(p.control(QStringLiteral("macro3")));
	auto *rot = dynamic_cast<RcKnob *>(p.control(QStringLiteral("rotate")));
	check(zoom && hue && m3 && rot && zoom->modMarker() == 5 && hue->modMarker() == 1 && m3->modMarker() == 2 &&
		      rot->modMarker() == 0 && p.routes(QStringLiteral("zoom"))[2] == -0.2,
	      "route_markers", zoom ? QString::number(zoom->modMarker()) : QString());
	check(setCount == 0, "mod_state_does_not_write");

	p.setTab(P::TabMod);
	QApplication::processEvents();
	click(&p, p.modRect(P::PartShape, 0).center());
	click(&p, p.modRect(P::PartSync, 0).center());
	check(sets.value(QStringLiteral("lfo1.shape")).toDouble() == 1.0 && sets.value(QStringLiteral("lfo1.sync")).toDouble() == 1.0,
	      "mod_shape_and_sync_cells");
	/* drag the free rate of LFO 3 up: faster; LFO 2 (synced) up: a shorter division */
	auto dragAt = [&](QPoint at, QPoint by, Qt::KeyboardModifiers mods = Qt::NoModifier) {
		mouse(&p, QEvent::MouseButtonPress, at, mods);
		for (int i = 1; i <= 5; i++)
			mouse(&p, QEvent::MouseMove, at + by * i / 5, mods);
		mouse(&p, QEvent::MouseButtonRelease, at + by, mods);
	};
	dragAt(p.modRect(P::PartRate, 2).center(), QPoint(0, -40));
	dragAt(p.modRect(P::PartRate, 1).center(), QPoint(0, -40));
	check(sets.value(QStringLiteral("lfo3.rate")).toDouble() > 0.5 && sets.value(QStringLiteral("lfo2.div")).toDouble() > 3.0,
	      "mod_rate_drag", QString("%1 %2").arg(sets.value("lfo3.rate").toDouble()).arg(sets.value("lfo2.div").toDouble()));
	dragAt(p.modRect(P::PartBpm).center(), QPoint(0, -20));
	const double bpm = sets.value(QStringLiteral("bpm")).toDouble();
	check(bpm > 124 && bpm == std::round(bpm), "mod_bpm_drag", QString::number(bpm));
	/* plain drag on a scope does nothing; Shift-drag sets the phase */
	sets.remove(QStringLiteral("lfo4.phase"));
	dragAt(p.modRect(P::PartScope, 3).center(), QPoint(30, 0));
	const bool plain = !sets.contains(QStringLiteral("lfo4.phase"));
	dragAt(p.modRect(P::PartScope, 3).center(), QPoint(30, 0), Qt::ShiftModifier);
	const double ph = sets.value(QStringLiteral("lfo4.phase")).toDouble();
	check(plain && ph > 0.0 && ph < 1.0, "mod_scope_shift_drag_phase", QString::number(ph));
	click(&p, p.modRect(P::PartTap).center());
	check(taps == 1, "mod_tap");
	/* a route line jumps to its knob's page */
	click(&p, p.modRect(P::PartRoute, 1, 0).center()); /* LFO 2: M3 */
	const bool toMacro = p.tab() == P::TabMacros;
	p.setTab(P::TabMod);
	click(&p, p.modRect(P::PartRoute, 2, 1).center()); /* LFO 3: ZOOM, then ORBIT */
	const bool toPatch = p.tab() == P::TabPatch && p.control(QStringLiteral("u.orbit"))->isVisible();
	check(toMacro && toPatch, "mod_route_jumps", QString("%1 %2").arg(toMacro).arg(toPatch));

	/* the route popup: right-click zoom -> LFO 1 selected (its first route); ▶ ▲ set LFO 2 +10 %;
	 * CLEAR writes all four to 0; Escape closes */
	p.setTab(P::TabFeedback);
	QApplication::processEvents();
	rightClick(zoom);
	const bool opened = p.menu() == P::MenuRoute && p.routeKey() == QLatin1String("zoom") && p.routeLfo() == 0 &&
			    p.routeKnob()->isVisible() && std::lround(p.routeKnob()->value()) == 30 && !zoom->isVisible();
	p.press(P::BtnRight);
	p.press(P::BtnUp);
	const bool lfo2 = p.routeLfo() == 1 && std::fabs(sets.value(QStringLiteral("mod.2.zoom")).toDouble() - 0.1) < 1e-9 &&
			  p.routes(QStringLiteral("zoom"))[1] == 0.1;
	click(&p, p.modRect(P::PartRouteLfo, 2).center());
	const bool lfo3 = p.routeLfo() == 2 && std::lround(p.routeKnob()->value()) == -20;
	drag(p.routeKnob(), -30);
	const bool turned = sets.value(QStringLiteral("mod.3.zoom")).toDouble() > -0.2;
	setCount = 0;
	click(&p, p.modRect(P::PartRouteClear).center());
	bool cleared = setCount == 8;
	for (const char *src : {"1", "2", "3", "4", "low", "mid", "high", "flow"})
		cleared = cleared && sets.contains(QStringLiteral("mod.%1.zoom").arg(QLatin1String(src))) &&
			  sets.value(QStringLiteral("mod.%1.zoom").arg(QLatin1String(src))).toDouble() == 0.0;
	cleared = cleared && zoom->modMarker() == 0;
	key(&p, Qt::Key_Escape);
	const bool closed = p.menu() == P::MenuNone && p.routeKey().isEmpty() && zoom->isVisible() && !p.routeKnob()->isVisible();
	check(opened && lfo2 && lfo3 && turned && cleared && closed, "route_popup_edits",
	      QString("open %1 lfo2 %2 lfo3 %3 turned %4 cleared %5 closed %6").arg(opened).arg(lfo2).arg(lfo3).arg(turned)
		      .arg(cleared).arg(closed));
	/* not routable: SETUP's GLIDE; and the popup's own knob */
	p.setTab(P::TabSetup);
	QApplication::processEvents();
	rightClick(p.control(QStringLiteral("morph")));
	check(p.menu() == P::MenuNone, "right_click_glide_opens_nothing");
	/* the popup closes when the patch changes under it */
	p.setTab(P::TabFeedback);
	rightClick(hue);
	const bool open2 = p.menu() == P::MenuRoute;
	QJsonObject o = QJsonDocument::fromJson(mod).object();
	o[QLatin1String("patch")] = QStringLiteral("other.glsl");
	p.applyState(QJsonDocument(o).toJson());
	check(open2 && p.menu() == P::MenuNone, "route_popup_closes_on_patch_change");
}

/* round 7: audio — the route popup's eight sources, audio markers and ticks, SETUP's audio field and knobs
 * (fixture audio.json: plasma hearing sound, LOW on zoom, FLOW on rotate, HIGH on M2, MID + LFO 2 on M3) */
QByteArray withAudioValues(const QByteArray &json, double low, double mid, double high, double flow, double active)
{
	QJsonObject o = QJsonDocument::fromJson(json).object();
	QJsonObject a = o.value(QLatin1String("audio")).toObject();
	a[QLatin1String("low")] = low;
	a[QLatin1String("mid")] = mid;
	a[QLatin1String("high")] = high;
	a[QLatin1String("flow")] = flow;
	a[QLatin1String("active")] = active;
	o[QLatin1String("audio")] = a;
	return QJsonDocument(o).toJson();
}

void audioPage(const QByteArray &audio)
{
	using P = RcPanel;
	/* the popup on an audio-routed knob, as the dock shows it */
	for (int w : {320, 480}) {
		auto *dock = new RcPanel;
		dock->setSources({{QStringLiteral("a"), QStringLiteral("Recur 1")}}, QStringLiteral("a"));
		dock->applyState(audio);
		QWidget *wrap = rc_panel_wrap(dock);
		wrap->resize(w, w * rcpx::kHandheldH / rcpx::kHandheldW + 24);
		wrap->show();
		QApplication::processEvents();
		dock->openRoute(QStringLiteral("zoom"));
		QApplication::processEvents();
		check(dock->menu() == P::MenuRoute && dock->routeLfo() == 4, "route_popup_opens_on_its_audio_source",
		      QString::number(dock->routeLfo()));
		savePng(wrap->grab(), QStringLiteral("%1/route_audio_%2.png").arg(g_out).arg(w));
		delete wrap;
	}

	RcPanel p;
	p.resize(320, 520);
	p.show();
	p.setAudioSources({QStringLiteral("Desktop Audio"), QStringLiteral("Mic/Aux")}, QStringLiteral("Desktop Audio"));
	p.applyState(audio);
	QApplication::processEvents();
	QHash<QString, QVariant> sets;
	QStringList order;
	p.onSet = [&](const QString &k, const QVariant &v) {
		sets.insert(k, v);
		order << k;
	};

	/* markers: L on zoom, F on rotate, H on M2, '+' on M3 (MID and LFO 2), 1 on hue */
	auto knob = [&](const char *k) { return dynamic_cast<RcKnob *>(p.control(QLatin1String(k))); };
	RcKnob *zoom = knob("zoom"), *rot = knob("rotate"), *m2 = knob("macro2"), *m3 = knob("macro3"), *hue = knob("hueShift");
	const bool markers = zoom && rot && m2 && m3 && hue && zoom->modMarker() == 7 && rot->modMarker() == 10 &&
			     m2->modMarker() == 9 && m3->modMarker() == 5 && hue->modMarker() == 1 &&
			     std::fabs(p.routes(QStringLiteral("zoom"))[4] - 0.4) < 1e-9;
	check(markers, "audio_route_markers",
	      zoom && rot && m2 && m3 ? QString("%1 %2 %3 %4").arg(zoom->modMarker()).arg(rot->modMarker()).arg(m2->modMarker())
						     .arg(m3->modMarker())
				  : QString());
	check(sets.isEmpty(), "audio_state_does_not_write");
	/* the audio tick: LOW 0.82 x 0.4 pushes zoom up, FLOW x -0.3 pulls rotate down; silence puts them back */
	const bool up = zoom && zoom->modValue() > zoom->value() + 1e-6 && rot && rot->modValue() < rot->value() - 1e-6;
	p.applyState(withAudioValues(audio, 0, 0, 0, 0, 0));
	const bool rest = zoom && std::fabs(zoom->modValue() - zoom->value()) < 1e-9 && std::fabs(rot->modValue() - rot->value()) < 1e-9;
	check(up && rest, "audio_tick_follows_state", QString("up %1 rest %2").arg(up).arg(rest));
	p.applyState(audio);

	/* the popup: eight cells; ◀ ▶ walk all eight and wrap; a click picks any */
	p.openRoute(QStringLiteral("zoom"));
	QList<int> right, left;
	for (int i = 0; i < 8; i++) {
		p.press(P::BtnRight);
		right << p.routeLfo();
	}
	for (int i = 0; i < 8; i++) {
		p.press(P::BtnLeft);
		left << p.routeLfo();
	}
	check(right == QList<int>({5, 6, 7, 0, 1, 2, 3, 4}) && left == QList<int>({3, 2, 1, 0, 7, 6, 5, 4}), "route_walks_eight_sources");
	bool clicks = true, apart = true;
	for (int i = 0; i < 8; i++) {
		const QRect r = p.modRect(P::PartRouteLfo, i);
		clicks = clicks && p.screenRect().contains(r);
		for (int j = 0; j < i; j++)
			apart = apart && !r.intersects(p.modRect(P::PartRouteLfo, j));
		click(&p, r.center());
		clicks = clicks && p.routeLfo() == i;
	}
	check(clicks && apart, "route_eight_cells_click", QString("clicks %1 apart %2").arg(clicks).arg(apart));
	/* FLOW on zoom: ▲ writes mod.flow.zoom 0.1, the marker turns '+'; CLEAR writes every source's key */
	click(&p, p.modRect(P::PartRouteLfo, 7).center());
	p.press(P::BtnUp);
	const bool flow = std::fabs(sets.value(QStringLiteral("mod.flow.zoom")).toDouble() - 0.1) < 1e-9 &&
			  p.routes(QStringLiteral("zoom"))[7] == 0.1 && zoom->modMarker() == 5;
	/* the amount knob drives the selected audio source */
	click(&p, p.modRect(P::PartRouteLfo, 5).center());
	drag(p.routeKnob(), -30);
	const bool knobbed = sets.value(QStringLiteral("mod.mid.zoom")).toDouble() > 0.0;
	order.clear();
	click(&p, p.modRect(P::PartRouteClear).center());
	const bool cleared = order.size() == 8 && order.contains(QStringLiteral("mod.low.zoom")) &&
			     order.contains(QStringLiteral("mod.flow.zoom")) && sets.value(QStringLiteral("mod.low.zoom")).toDouble() == 0.0 &&
			     zoom->modMarker() == 0;
	check(flow && knobbed && cleared, "route_audio_amount_and_clear",
	      QString("flow %1 knob %2 clear %3 (%4)").arg(flow).arg(knobbed).arg(cleared).arg(order.join(',')));
	key(&p, Qt::Key_Escape);

	/* the cap counts audio routes too: 24 routes in place, a 25th (LOW on hue) is refused, a change is not */
	{
		QJsonObject o = QJsonDocument::fromJson(audio).object();
		QJsonObject v = o.value(QLatin1String("values")).toObject();
		for (const QString &k : v.keys())
			if (k.startsWith(QLatin1String("mod.")))
				v.remove(k);
		for (const char *t : {"zoom", "rotate", "decay"})
			for (const char *src : {"1", "2", "3", "4", "low", "mid", "high", "flow"})
				v[QStringLiteral("mod.%1.%2").arg(QLatin1String(src), QLatin1String(t))] = 0.2;
		o[QLatin1String("values")] = v;
		RcPanel c;
		c.resize(320, 520);
		c.show();
		c.applyState(QJsonDocument(o).toJson());
		QHash<QString, QVariant> cs;
		c.onSet = [&](const QString &k, const QVariant &val) { cs.insert(k, val); };
		c.openRoute(QStringLiteral("hueShift"));
		c.press(P::BtnLeft);
		c.press(P::BtnLeft);
		c.press(P::BtnLeft);
		c.press(P::BtnLeft); /* LFO 1 -> FLOW HIGH MID LOW */
		c.press(P::BtnUp);
		const bool refused = c.routeLfo() == 4 && !cs.contains(QStringLiteral("mod.low.hueShift")) &&
				     c.routes(QStringLiteral("hueShift"))[4] == 0.0;
		key(&c, Qt::Key_Escape);
		c.openRoute(QStringLiteral("decay"));
		c.press(P::BtnLeft); /* FLOW */
		c.press(P::BtnUp);
		const bool changed = std::fabs(cs.value(QStringLiteral("mod.flow.decay")).toDouble() - 0.3) < 1e-9;
		check(refused && changed, "route_cap_counts_audio", QString("refused %1 changed %2").arg(refused).arg(changed));
	}

	/* SETUP: the audio field opens the list of audio sources ("(none)" first, the current one under the
	 * cursor); a pick goes out through onAudio. The gain knobs show the state's gains and write settings. */
	p.setTab(P::TabSetup);
	QApplication::processEvents();
	int popups = 0;
	QStringList picked;
	p.onAudioPopup = [&] { popups++; };
	p.onAudio = [&](const QString &n) { picked << n; };
	click(&p, p.audioFieldRect().center());
	const bool listed = p.menu() == P::MenuAudio && popups == 1 &&
			    p.menuItems() == QStringList({QStringLiteral("(none)"), QStringLiteral("Desktop Audio"), QStringLiteral("Mic/Aux")}) &&
			    p.menuCursor() == 1;
	savePng(p.grab(), QStringLiteral("%1/menu_audio_320.png").arg(g_out));
	p.press(P::BtnDown);
	p.press(P::BtnA);
	click(&p, p.audioFieldRect().center());
	p.press(P::BtnUp);
	p.press(P::BtnUp);
	p.press(P::BtnA);
	check(listed && picked == QStringList({QStringLiteral("Mic/Aux"), QString()}) && p.menu() == P::MenuNone,
	      "setup_audio_field_lists_and_picks", p.menuItems().join(',') + " | " + picked.join(','));
	p.setAudioSources({QStringLiteral("Mic/Aux")}, QStringLiteral("Desktop Audio"));
	click(&p, p.audioFieldRect().center());
	check(p.menuItems().contains(QStringLiteral("Desktop Audio (missing)")), "setup_audio_missing_listed", p.menuItems().join(','));
	key(&p, Qt::Key_Escape);
	RcKnob *sens = knob("audio_sens"), *bass = knob("audio_bass"), *mid = knob("audio_mid"), *high = knob("audio_high");
	RcControl *glide = p.control(QStringLiteral("morph"));
	const bool shown = sens && bass && mid && high && glide && sens->isVisible() && high->isVisible() && glide->isVisible() &&
			   std::fabs(sens->value() - 1.2) < 1e-9 && std::fabs(bass->value() - 1.5) < 1e-9 &&
			   std::fabs(high->value() - 0.8) < 1e-9;
	bool clear = shown;
	const QList<QRect> boxes = {p.sourceFieldRect(), p.inputFieldRect(), p.audioFieldRect()};
	for (RcControl *c : {(RcControl *)sens, (RcControl *)bass, (RcControl *)mid, (RcControl *)high, glide})
		for (const QRect &b : boxes)
			clear = clear && c && !c->geometry().intersects(b);
	clear = clear && p.screenRect().contains(high->geometry()) && p.screenRect().contains(glide->geometry());
	drag(sens, -20);
	const bool wrote = sets.contains(QStringLiteral("audio_sens")) && sets.value(QStringLiteral("audio_sens")).toDouble() > 1.2;
	/* a poll right after the turn leaves the hand's value */
	const double turned = sens->value();
	p.applyState(withAudioValues(audio, 0.1, 0.1, 0.1, 0.1, 1));
	const bool kept = std::fabs(sens->value() - turned) < 1e-9;
	p.onSet = nullptr;
	rightClick(sens);
	check(shown && clear && wrote && kept && p.menu() == P::MenuNone, "setup_audio_knobs",
	      QString("shown %1 clear %2 wrote %3 kept %4 menu %5").arg(shown).arg(clear).arg(wrote).arg(kept).arg(p.menu()));
	/* a state without "audio" (an older source): silence, gains at 1, no audio ticks */
	{
		QJsonObject o = QJsonDocument::fromJson(audio).object();
		o.remove(QLatin1String("audio"));
		RcPanel q;
		q.applyState(QJsonDocument(o).toJson());
		auto *qs = dynamic_cast<RcKnob *>(q.control(QStringLiteral("audio_sens")));
		auto *qz = dynamic_cast<RcKnob *>(q.control(QStringLiteral("zoom")));
		check(qs && qs->value() == 1.0 && q.audioValue(0) == 0.0 && qz && qz->modMarker() == 7 &&
			      std::fabs(qz->modValue() - qz->value()) < 1e-9,
		      "no_audio_state_is_silence");
	}
}

/* Task 4: the in-screen menus — presets, source, input, delete confirm */
void menus(const QByteArray &kali, const QByteArray &user)
{
	using P = RcPanel;
	auto click = [](RcPanel &p, QPoint at) {
		mouse(&p, QEvent::MouseButtonPress, at);
		mouse(&p, QEvent::MouseButtonRelease, at);
	};
	auto onPalette = [](const QImage &im, QString *bad) {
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
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(kali);
		QApplication::processEvents();
		QString picked;
		int saves = 0;
		p.onPreset = [&](const QString &id) { picked = id; };
		p.onSave = [&] { saves++; };
		const QStringList order = p.presetOrder();
		const int at = (int)order.indexOf(p.presetId());
		click(p, p.nameBarRect().center());
		const bool open = p.menu() == P::MenuPresets && p.menuCursor() >= 0 &&
				  p.menuItems().value(p.menuCursor()) == p.presetName();
		const bool hidden = visibleControls(p).isEmpty();
		p.press(P::BtnDown);
		p.press(P::BtnA);
		check(open && hidden && at >= 0 && picked == order.value(at + 1) && p.menu() == P::MenuNone && saves == 0 &&
			      p.control("zoom")->isVisible(),
		      "preset_menu_open_pick",
		      QString("open %1 hidden %2 picked %3 menu %4 saves %5").arg(open).arg(hidden).arg(picked).arg(p.menu()).arg(saves));

		/* the wheel moves the cursor a row a notch */
		click(p, p.nameBarRect().center());
		const int c0 = p.menuCursor();
		wheel(&p, -120);
		const int c1 = p.menuCursor();
		wheel(&p, 120);
		check(c1 == c0 + 1 && p.menuCursor() == c0, "menu_wheel", QString("%1 %2 %3").arg(c0).arg(c1).arg(p.menuCursor()));

		/* past a screenful: the cursor row stays in view, ▶ pages by a screen */
		bool inView = true;
		QString why;
		const int rows = p.menuRowsVisible();
		for (int i = 0; i < 70; i++) {
			p.press(P::BtnDown);
			if (p.menuCursor() < p.menuFirstRow() || p.menuCursor() >= p.menuFirstRow() + rows) {
				inView = false;
				why = QString("down %1: cursor %2 first %3").arg(i).arg(p.menuCursor()).arg(p.menuFirstRow());
				break;
			}
		}
		const int last = p.menuCursor();
		const bool atEnd = last == p.menuItems().size() - 1 && p.menuFirstRow() > 0;
		p.press(P::BtnLeft);
		/* a screen up; a style header there sends it one row further */
		const int pagedTo = p.menuRowIsHeader(last - rows) ? last - rows - 1 : last - rows;
		const bool paged = p.menuCursor() == pagedTo && p.menuCursor() >= p.menuFirstRow();
		for (int i = 0; i < 20; i++)
			p.press(P::BtnLeft);
		const bool top = p.menuFirstRow() == 0 && p.menuCursor() == 1; /* row 0 is the first style's header */
		check(inView && atEnd && paged && top && rows >= 6, "menu_scrolls",
		      why + QString(" end %1 paged %2 top %3 rows %4").arg(atEnd).arg(paged).arg(top).arg(rows));

		/* the arrow column: the top/bottom row there scrolls a row, picks nothing, cursor stays on a real item */
		{
			picked.clear();
			for (int i = 0; i < 20; i++)
				p.press(P::BtnLeft);
			for (int i = 0; i < 10; i++)
				p.press(P::BtnDown);
			const int f0 = p.menuFirstRow();
			const QRect topR = p.menuRowRect(p.menuFirstRow());
			const QRect botR = p.menuRowRect(p.menuFirstRow() + rows - 1);
			click(p, QPoint(topR.right() - 2, topR.center().y()));
			const int f1 = p.menuFirstRow();
			const bool upOk = f0 > 0 && f1 == f0 - 1;
			const QRect botR2 = p.menuRowRect(p.menuFirstRow() + rows - 1);
			click(p, QPoint(botR2.right() - 2, botR2.center().y()));
			const int f2 = p.menuFirstRow();
			const bool downOk = f2 == f1 + 1;
			const QString cur = p.menuItems().value(p.menuCursor());
			const bool real = p.menuCursor() >= f2 && p.menuCursor() < f2 + rows && !p.menuRowIsHeader(p.menuCursor());
			check(upOk && downOk && real && picked.isEmpty() && p.menu() == P::MenuPresets, "menu_arrow_column_scrolls",
			      QString("f0 %1 f1 %2 f2 %3 cursor '%4' picked '%5' menu %6 bot %7").arg(f0).arg(f1).arg(f2).arg(cur, picked).arg(p.menu()).arg(botR.top()));
		}

		/* B and Escape close; nothing fires */
		picked.clear();
		int reverts = 0, code = 0;
		p.onRevert = [&] { reverts++; };
		p.onEditCode = [&] { code++; };
		p.press(P::BtnB);
		const bool byB = p.menu() == P::MenuNone;
		click(p, p.nameBarRect().center());
		key(&p, Qt::Key_Escape);
		const bool byEsc = p.menu() == P::MenuNone;
		check(byB && byEsc && picked.isEmpty() && reverts == 0 && saves == 0 && code == 0, "menu_close",
		      QString("%1 %2 %3").arg(byB).arg(byEsc).arg(picked));

		/* SELECT on a shipped preset: no confirm, no delete, no code editor */
		int deletes = 0;
		p.onDelete = [&] { deletes++; };
		click(p, p.nameBarRect().center());
		p.press(P::BtnSelect);
		key(&p, Qt::Key_Delete);
		check(p.menu() == P::MenuPresets && deletes == 0 && code == 0 && picked.isEmpty(), "no_delete_factory",
		      QString("menu %1 deletes %2 code %3").arg(p.menu()).arg(deletes).arg(code));

		/* every screen pixel is a green with the menu up */
		QApplication::processEvents();
		QString bad;
		check(onPalette(p.grab(p.screenRect()).toImage(), &bad), "menu_pixels_on_palette", bad);
	}
	/* Return / Enter in an open list picks (as A); in the delete confirm only A confirms, Return does nothing */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(user);
		QApplication::processEvents();
		QString picked;
		int deletes = 0, saveAs = 0, saves = 0;
		p.onPreset = [&](const QString &id) { picked = id; };
		p.onDelete = [&] { deletes++; };
		p.onSaveAs = [&] { saveAs++; };
		p.onSave = [&] { saves++; };
		click(p, p.nameBarRect().center());
		p.press(P::BtnSelect); /* the current user preset: asks */
		const bool asks = p.menu() == P::MenuConfirmDelete;
		key(&p, Qt::Key_Return);
		key(&p, Qt::Key_Enter);
		const bool stillAsks = p.menu() == P::MenuConfirmDelete && deletes == 0;
		p.press(P::BtnB);
		p.press(P::BtnB); /* back to the list, then closed */
		click(p, p.nameBarRect().center());
		p.press(P::BtnDown);
		const QString want = p.menuItems().value(p.menuCursor());
		key(&p, Qt::Key_Return);
		const bool byReturn = p.menu() == P::MenuNone && !picked.isEmpty() && p.presetName() == want;
		const QString first = picked;
		picked.clear();
		click(p, p.nameBarRect().center());
		p.press(P::BtnDown);
		key(&p, Qt::Key_Enter);
		const bool byEnter = p.menu() == P::MenuNone && !picked.isEmpty() && picked != first;
		check(asks && stillAsks && byReturn && byEnter && deletes == 0 && saveAs == 0 && saves == 0,
		      "menu_return_picks_confirm_ignores",
		      QString("asks %1 still %2 return %3(%4) enter %5(%6) deletes %7 saveAs %8 saves %9")
			      .arg(asks).arg(stillAsks).arg(byReturn).arg(first).arg(byEnter).arg(picked).arg(deletes).arg(saveAs).arg(saves));
	}
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(user);
		QApplication::processEvents();
		QString picked;
		int deletes = 0;
		p.onPreset = [&](const QString &id) { picked = id; };
		p.onDelete = [&] { deletes++; };
		click(p, p.nameBarRect().center());
		const QStringList items = p.menuItems();
		const int openAt = p.menuCursor();
		bool neverHeader = true;
		for (int i = 0; i < 80; i++) {
			p.press(i < 40 ? P::BtnDown : P::BtnUp);
			if (p.menuRowIsHeader(p.menuCursor()))
				neverHeader = false;
		}
		for (int i = 0; i < 4; i++) {
			p.press(i < 2 ? P::BtnRight : P::BtnLeft);
			if (p.menuRowIsHeader(p.menuCursor()))
				neverHeader = false;
		}
		/* one section per style: KALI holds the shipped Kali looks, then My Kali; Stage Wash sits under PLASMA */
		const int kali = (int)items.indexOf(QStringLiteral("KALI"));
		const int plasma = (int)items.indexOf(QStringLiteral("PLASMA"));
		const int mine = (int)items.indexOf(QStringLiteral("My Kali"));
		const int wash = (int)items.indexOf(QStringLiteral("Stage Wash"));
		const bool sections = p.menuRowIsHeader(0) && kali > 0 && p.menuRowIsHeader(kali) &&
				      items.value(kali + 1) == QLatin1String("Kali") && mine > kali + 1 && !p.menuRowIsHeader(mine) &&
				      plasma > mine && wash > plasma && !items.contains(QStringLiteral("SHIPPED")) &&
				      !items.contains(QStringLiteral("YOURS"));
		check(sections && neverHeader && items.value(openAt) == p.presetName() && openAt == mine,
		      "menu_sections", items.mid(0, 4).join(QLatin1Char('|')) + QString(" kali %1 mine %2 plasma %3 wash %4 cursor %5")
							.arg(kali).arg(mine).arg(plasma).arg(wash).arg(openAt));

		/* the current user preset: SELECT asks; B backs out; SELECT, A deletes once */
		p.press(P::BtnB);
		click(p, p.nameBarRect().center()); /* the cursor back on the current preset */
		QApplication::processEvents();
		savePng(p.grab(), g_out + QStringLiteral("/menu_presets_320.png"));
		p.press(P::BtnSelect);
		const bool asks = p.menu() == P::MenuConfirmDelete;
		QApplication::processEvents();
		savePng(p.grab(), g_out + QStringLiteral("/menu_confirm_320.png"));
		QString bad;
		const bool green = onPalette(p.grab(p.screenRect()).toImage(), &bad);
		p.press(P::BtnB);
		const bool back = p.menu() == P::MenuPresets && deletes == 0;
		key(&p, Qt::Key_Delete);
		const bool asks2 = p.menu() == P::MenuConfirmDelete;
		p.press(P::BtnA);
		check(asks && green && back && asks2 && deletes == 1 && p.menu() == P::MenuNone, "delete_confirm",
		      QString("asks %1 green %2(%3) back %4 asks2 %5 deletes %6 menu %7")
			      .arg(asks).arg(green).arg(bad).arg(back).arg(asks2).arg(deletes).arg(p.menu()));

		/* SELECT on a user preset that is not the current one picks it and stays in the menu */
		click(p, p.nameBarRect().center());
		for (int i = 0; i < 200 && p.menuItems().value(p.menuCursor()) != QLatin1String("Stage Wash"); i++)
			p.press(P::BtnDown);
		const QString other = p.menuItems().value(p.menuCursor());
		p.press(P::BtnSelect);
		check(p.menu() == P::MenuPresets && picked == QLatin1String("user/stage-wash") && deletes == 1 &&
			      other == p.presetName(),
		      "select_picks_other_user", QString("%1 %2 %3").arg(p.menu()).arg(picked, other));

		/* a state with another patch closes an open confirm: A no longer deletes */
		p.applyState(user);
		p.press(P::BtnB);
		click(p, p.nameBarRect().center());
		p.press(P::BtnSelect);
		const bool confirm = p.menu() == P::MenuConfirmDelete;
		p.onSave = [] {};
		p.applyState(withControls(user, 3));
		p.press(P::BtnA);
		check(confirm && p.menu() == P::MenuNone && deletes == 1, "menu_survives_state_change",
		      QString("confirm %1 menu %2 deletes %3").arg(confirm).arg(p.menu()).arg(deletes));

		/* setEmpty closes too */
		click(p, p.nameBarRect().center());
		p.setEmpty(QStringLiteral("gone"));
		check(p.menu() == P::MenuNone, "menu_closes_on_empty", QString::number(p.menu()));
	}
	{
		/* SETUP: the SOURCE field opens the source menu (driven through the window); a row click picks */
		auto *p = new RcPanel;
		QWidget *wrap = rc_panel_wrap(p);
		wrap->resize(320, 544);
		wrap->show();
		const QVector<QPair<QString, QString>> srcs = {{QStringLiteral("a"), QStringLiteral("Recur 1")},
							       {QStringLiteral("b"), QStringLiteral("Recur 2")}};
		p->setSources(srcs, QStringLiteral("a"));
		p->applyState(kali);
		p->setTab(P::TabSetup);
		QApplication::processEvents();
		int popups = 0;
		QString bound;
		p->onSourcesPopup = [&] {
			popups++;
			p->setSources(srcs, QStringLiteral("a"));
		};
		p->onSource = [&](const QString &uuid) { bound = uuid; };
		QWindow *win = wrap->windowHandle();
		auto winClick = [&](QPoint at) {
			const QPointF pos = p->mapTo(wrap, QPointF(at));
			for (auto t : {QEvent::MouseButtonPress, QEvent::MouseButtonRelease}) {
				QMouseEvent e(t, pos, win->mapToGlobal(pos), Qt::LeftButton,
					      t == QEvent::MouseButtonPress ? Qt::MouseButtons(Qt::LeftButton) : Qt::NoButton, Qt::NoModifier);
				QApplication::sendEvent(win, &e);
				QApplication::processEvents();
			}
		};
		winClick(p->sourceFieldRect().center());
		const bool open = p->menu() == P::MenuSources && popups == 1 &&
				  p->menuItems() == QStringList({QStringLiteral("Recur 1"), QStringLiteral("Recur 2")}) &&
				  p->menuCursor() == 0;
		const bool glideHidden = !p->control("morph")->isVisible();
		QApplication::processEvents();
		savePng(wrap->grab(), g_out + QStringLiteral("/menu_sources_320.png"));
		/* a click on the screen outside the list does nothing */
		winClick(QPoint(p->screenRect().center().x(), p->screenRect().bottom() - 2));
		const bool stays = p->menu() == P::MenuSources && bound.isEmpty();
		winClick(p->menuRowRect(1).center());
		const bool picked = bound == QLatin1String("b") && p->menu() == P::MenuNone && p->control("morph")->isVisible();
		/* A on SETUP opens the source menu, not Save */
		int saves = 0;
		p->onSave = [&] { saves++; };
		p->press(P::BtnA);
		const bool aOpens = p->menu() == P::MenuSources && popups == 2 && saves == 0;
		p->press(P::BtnDown);
		p->press(P::BtnA);
		check(open && glideHidden && stays && picked && aOpens && bound == QLatin1String("b") && p->menu() == P::MenuNone,
		      "source_menu",
		      QString("open %1 hidden %2 stays %3 picked %4 aOpens %5 bound %6 items %7")
			      .arg(open).arg(glideHidden).arg(stays).arg(picked).arg(aOpens).arg(bound, p->menuItems().join(',')));
		delete wrap;
	}
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(kali);
		p.setTab(P::TabSetup);
		QApplication::processEvents();
		int popups = 0;
		QString input = QStringLiteral("unset"), cur = QStringLiteral("Webcam");
		/* as the dock: the list refreshed, a just-picked input shown as current */
		p.onInputsPopup = [&] {
			popups++;
			p.setInputs({QStringLiteral("Webcam"), QStringLiteral("Display Capture")}, cur);
		};
		p.onInput = [&](const QString &n) { input = cur = n; };
		click(p, p.inputFieldRect().center());
		const QStringList items = p.menuItems();
		const bool open = p.menu() == P::MenuInputs && popups == 1 && items.value(0) == QLatin1String("NONE") &&
				  items.value(1) == QLatin1String("Webcam") && p.menuCursor() == 1;
		p.press(P::BtnUp);
		p.press(P::BtnA);
		const bool none = input.isEmpty() && p.menu() == P::MenuNone;
		click(p, p.inputFieldRect().center());
		const bool cursorNone = p.menuCursor() == 0;
		p.press(P::BtnDown);
		p.press(P::BtnDown);
		p.press(P::BtnA);
		check(open && none && cursorNone && input == QLatin1String("Display Capture"), "input_menu",
		      QString("open %1 none %2 cursorNone %3 input %4 items %5")
			      .arg(open).arg(none).arg(cursorNone).arg(input, items.join(',')));
	}
}

/* Task 6: the look review — what the reviewer found stays fixed */
void look(const QList<QByteArray> &all, const QByteArray &kali, const QByteArray &user)
{
	using P = RcPanel;
	/* every label (and value text) in every fixture, page and patch page inks only columns 1..30 of its
	 * 32 px cell: with cells 34 apart, neighbours stay at least 4 px clear */
	{
		QString why;
		int seen = 0;
		for (const QByteArray &json : all) {
			RcPanel p;
			p.resize(320, 520);
			p.show();
			p.applyState(json);
			for (int t = P::TabFeedback; t <= P::TabSetup; t++) {
				p.setTab(t);
				for (int pg = 0; pg < p.patchPages(); pg++) {
					while (p.patchPage() < pg)
						p.press(P::BtnDown);
					for (RcControl *c : visibleControls(p)) {
						const QImage cell = c->cellImage();
						int x0 = cell.width(), x1 = -1;
						for (int y = rcpx::kFaceSize + 2; y < cell.height(); y++)
							for (int x = 0; x < cell.width(); x++)
								if (cell.pixel(x, y) != rcpx::shade(rcpx::Lightest)) {
									x0 = std::min(x0, x);
									x1 = std::max(x1, x);
								}
						seen++;
						if (x1 >= 0 && (x0 < 1 || x1 > RcControl::kLabelW))
							why += QString("%1(%2..%3) ").arg(c->labelLines().join(QLatin1Char('|'))).arg(x0).arg(x1);
					}
					if (t != P::TabPatch)
						break;
				}
			}
		}
		check(why.isEmpty() && seen > 40, "labels_clear_of_neighbours", why + QString(" seen %1").arg(seen));
	}
	/* the value text while turning obeys the same width */
	{
		RcKnob k;
		k.setRange(-1000.0, 1000.0, 0.001, false);
		k.setValue(-999.999);
		k.show();
		mouse(&k, QEvent::MouseButtonPress, QPointF(10, 10));
		const QImage cell = k.cellImage();
		mouse(&k, QEvent::MouseButtonRelease, QPointF(10, 10));
		int x0 = cell.width(), x1 = -1;
		for (int y = rcpx::kFaceSize + 2; y < cell.height(); y++)
			for (int x = 0; x < cell.width(); x++)
				if (cell.pixel(x, y) != rcpx::shade(rcpx::Lightest)) {
					x0 = std::min(x0, x);
					x1 = std::max(x1, x);
				}
		check(x1 >= 0 && x0 >= 1 && x1 <= RcControl::kLabelW, "value_text_fits", QString("%1..%2").arg(x0).arg(x1));
	}
	/* SEL:DEL shows in the preset menu's footer only on the current user preset (elsewhere SELECT picks) */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(user);
		QApplication::processEvents();
		/* the footer's right half, in logical screen coordinates x 80..133, y 112..117 */
		auto footerInk = [&p] {
			const QImage im = p.grab(p.screenRect()).toImage();
			const int s = p.scale();
			for (int y = 112 * s; y < 118 * s; y++)
				for (int x = 80 * s; x < 134 * s; x++)
					if ((im.pixel(x, y) | 0xff000000u) == rcpx::shade(rcpx::Darkest))
						return true;
			return false;
		};
		mouse(&p, QEvent::MouseButtonPress, p.nameBarRect().center());
		mouse(&p, QEvent::MouseButtonRelease, p.nameBarRect().center());
		QApplication::processEvents();
		const bool onCurrent = p.menuItems().value(p.menuCursor()) == p.presetName() && footerInk();
		p.press(P::BtnDown); /* the next style's shipped look */
		QApplication::processEvents();
		const bool shipped = !footerInk();
		const int wash = (int)p.menuItems().indexOf(QStringLiteral("Stage Wash"));
		for (int i = 0; i < 200 && p.menuCursor() < wash; i++)
			p.press(P::BtnDown); /* the other user preset */
		QApplication::processEvents();
		const bool otherUser = p.menuCursor() == wash && !footerInk();
		check(onCurrent && otherUser && shipped, "sel_del_only_on_current_user",
		      QString("current %1 other %2 shipped %3").arg(onCurrent).arg(otherUser).arg(shipped));
	}
	/* the LED's blink timer runs only while the dock is shown */
	{
		RcPanel p;
		p.resize(320, 520);
		p.applyState(kali);
		p.setLagging(true);
		const bool hiddenAtStart = !p.blinking();
		p.show();
		const bool shown = p.blinking();
		p.hide();
		const bool hidden = !p.blinking();
		p.show();
		const bool again = p.blinking();
		p.setLagging(false);
		check(hiddenAtStart && shown && hidden && again && !p.blinking(), "led_timer_stops_while_hidden",
		      QString("%1 %2 %3 %4").arg(hiddenAtStart).arg(shown).arg(hidden).arg(again));
	}
	/* a readout-only change redraws the bezel strip, not the whole chrome, and only the strip repaints */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(kali);
		QApplication::processEvents();
		const int base0 = p.chromeBaseBuilds(), all0 = p.chromeBuilds();
		const QImage before = p.grab().toImage();
		QJsonObject o = jsonObj(kali);
		o[QLatin1String("gpu_ms")] = 3.25;
		p.applyState(QJsonDocument(o).toJson());
		QApplication::processEvents();
		const QImage after = p.grab().toImage();
		const bool readout = p.readoutText() == QLatin1String("3.2MS") || p.readoutText() == QLatin1String("3.3MS");
		/* the pixels that changed lie inside the strip */
		const QRect strip(p.screenRect().left() - 2 * p.scale(), p.screenRect().top() - 11 * p.scale(), 137 * p.scale(),
				  10 * p.scale());
		bool inside = true, any = false;
		for (int y = 0; y < after.height(); y++)
			for (int x = 0; x < after.width(); x++)
				if (after.pixel(x, y) != before.pixel(x, y)) {
					any = true;
					inside = inside && strip.contains(x, y);
				}
		/* and the strip-only update leaves the image as a full rebuild would */
		RcPanel fresh;
		fresh.resize(320, 520);
		fresh.show();
		fresh.applyState(QJsonDocument(o).toJson());
		QApplication::processEvents();
		const bool same = fresh.grab().toImage() == after;
		check(readout && p.chromeBaseBuilds() == base0 && p.chromeBuilds() == all0 + 1 && any && inside && same,
		      "chrome_strip_only_on_readout",
		      QString("%1 base %2 all %3 any %4 inside %5 same %6")
			      .arg(p.readoutText()).arg(p.chromeBaseBuilds() - base0).arg(p.chromeBuilds() - all0)
			      .arg(any).arg(inside).arg(same));
	}
	/* goal 8: a poll whose only news is the readout (gpu_ms), or a value that moves less than one knob
	 * step, repaints no control; the panel repaints only the bezel strip */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(kali);
		QApplication::processEvents();
		QVector<RcControl *> shown;
		for (QWidget *w : p.findChildren<QWidget *>())
			if (auto *c = dynamic_cast<RcControl *>(w); c && c->isVisible())
				shown.append(c);
		auto paints = [&] {
			int n = 0;
			for (RcControl *c : shown)
				n += c->paints();
			return n;
		};
		/* the bezel strip exactly, in widget coordinates (the screen's origin places the handheld) */
		const QPoint org = p.screenRect().topLeft() - rchh::screen().topLeft() * p.scale();
		const QRect strip(org + rchh::stripRect().topLeft() * p.scale(), rchh::stripRect().size() * p.scale());
		QJsonObject o = jsonObj(kali);
		/* readout only */
		const int c0 = paints();
		p.resetPainted();
		o[QLatin1String("gpu_ms")] = 2.5;
		p.applyState(QJsonDocument(o).toJson());
		QApplication::processEvents();
		const int c1 = paints();
		const QRegion r1 = p.painted();
		const bool stripOnly1 = !r1.isEmpty() && QRegion(strip).united(r1) == QRegion(strip);
		/* the zoom knob moves within its face step (and the readout again) */
		auto *zoom = dynamic_cast<RcKnob *>(p.control(QStringLiteral("zoom")));
		bool sameStep = false;
		if (zoom && zoom->isVisible()) {
			const double span = zoom->maximum() - zoom->minimum();
			const double v0 = zoom->value();
			const int step = rcpx::knobStep((v0 - zoom->minimum()) / span);
			double v1 = v0 + span * 0.004;
			if (rcpx::knobStep((v1 - zoom->minimum()) / span) != step)
				v1 = v0 - span * 0.004;
			sameStep = rcpx::knobStep((v1 - zoom->minimum()) / span) == step;
			QJsonObject vals = o.value(QLatin1String("values")).toObject();
			vals[QLatin1String("zoom")] = v1;
			o[QLatin1String("values")] = vals;
		}
		o[QLatin1String("gpu_ms")] = 4.75;
		p.resetPainted();
		p.applyState(QJsonDocument(o).toJson());
		QApplication::processEvents();
		const int c2 = paints();
		const QRegion r2 = p.painted();
		const bool stripOnly2 = !r2.isEmpty() && QRegion(strip).united(r2) == QRegion(strip);
		const bool moved = zoom && std::fabs(zoom->value() - o.value(QLatin1String("values")).toObject()
									     .value(QLatin1String("zoom")).toDouble()) < 1e-9;
		check(!shown.isEmpty() && zoom && sameStep && moved && c1 == c0 && c2 == c0 && stripOnly1 && stripOnly2,
		      "no_control_repaint_on_readout_or_substep",
		      QString("shown %1 zoom %2 sameStep %3 moved %4 paints +%5 +%6 strip %7 %8 (%9)")
			      .arg(shown.size()).arg(zoom != nullptr).arg(sameStep).arg(moved).arg(c1 - c0).arg(c2 - c0)
			      .arg(stripOnly1).arg(stripOnly2).arg(QString("%1,%2 %3x%4 vs %5,%6 %7x%8").arg(r1.boundingRect().x()).arg(r1.boundingRect().y()).arg(r1.boundingRect().width()).arg(r1.boundingRect().height()).arg(strip.x()).arg(strip.y()).arg(strip.width()).arg(strip.height())));
	}
	/* around the handheld the dock is a dark neutral (#2c2c34), so the shell's corners blend */
	{
		RcPanel p;
		p.resize(400, 600);
		p.show();
		p.applyState(kali);
		QApplication::processEvents();
		const QImage im = p.grab().toImage();
		const QRgb dark = 0xff2c2c34;
		check((im.pixel(0, 0) | 0xff000000u) == dark && (im.pixel(im.width() - 1, im.height() - 1) | 0xff000000u) == dark,
		      "letterbox_dark", QString::number(im.pixel(0, 0), 16));
	}
	/* the confirm reads A:YES B:NO, as the footers do */
	{
		RcPanel p;
		p.resize(320, 520);
		p.show();
		p.applyState(user);
		mouse(&p, QEvent::MouseButtonPress, p.nameBarRect().center());
		mouse(&p, QEvent::MouseButtonRelease, p.nameBarRect().center());
		p.press(P::BtnSelect);
		check(p.menu() == P::MenuConfirmDelete && p.menuItems().value(2) == QLatin1String("A:YES B:NO"), "confirm_wording",
		      p.menuItems().join(QLatin1Char('|')));
	}
}

/* docs/dock.png: the five pages and the preset menu at the 480 px dock width, 3 + 3 on the dark neutral
 * (MOD from the routed fixture) */
/* PAD: the controller drawn live, repainting only itself, and played with the mouse */
void padPage(const QByteArray &kali, const QString &outDir)
{
	using P = RcPanel;
	RcPanel p;
	p.resize(320, 520);
	p.show();
	p.applyState(kali);
	QList<int> presses;
	rcpad::View virt;
	bool virtL = false, virtR = false;
	int virts = 0;
	p.onPadPress = [&](int c) { presses << c; };
	p.onPadVirtual = [&](const rcpad::View &v, bool l, bool r) {
		virt = v;
		virtL = l;
		virtR = r;
		virts++;
	};
	p.setTab(P::TabPad);
	QApplication::processEvents();
	check(visibleControls(p).isEmpty(), "pad_page_has_no_knobs", QString::number(visibleControls(p).size()));
	check(p.padFooter().startsWith(QLatin1String("NO PAD")), "pad_footer_without_pad", p.padFooter());

	/* a stick moving repaints the page only, once per change */
	const int b0 = p.padBuilds();
	p.resetPainted();
	rcpad::View v;
	v.lx = 1.0f;
	p.setPadView(v);
	QApplication::processEvents();
	const QRect area = p.padControlRect(rcpad::LStick).united(p.padControlRect(rcpad::A)).united(p.padControlRect(rcpad::L2));
	const QRect painted = p.painted().boundingRect();
	check(p.padBuilds() == b0 + 1 && !painted.isEmpty() && p.screenRect().contains(painted), "pad_stick_repaints_page_only",
	      QString("builds %1 painted %2,%3 %4x%5").arg(p.padBuilds() - b0).arg(painted.x()).arg(painted.y()).arg(painted.width()).arg(painted.height()));
	p.setPadView(v);
	check(p.padBuilds() == b0 + 1, "pad_same_view_no_rebuild", QString::number(p.padBuilds() - b0));
	(void)area;

	/* a button held on the pad: the footer says what it does */
	v.held = rcpad::bit(rcpad::X);
	p.setPadView(v);
	check(p.padFooter().startsWith(QLatin1String("X:")), "pad_footer_follows_press", p.padFooter());

	/* hidden page: no rebuilds */
	p.setTab(P::TabFeedback);
	const int b1 = p.padBuilds();
	v.ry = 0.5f;
	p.setPadView(v);
	check(p.padBuilds() == b1, "pad_hidden_no_rebuild", QString::number(p.padBuilds() - b1));
	p.setTab(P::TabPad);
	p.setPadView(rcpad::View());
	QApplication::processEvents();

	/* the mouse: a face button presses it */
	const QPoint a = p.padControlRect(rcpad::A).center();
	mouse(&p, QEvent::MouseButtonPress, a);
	const bool aDown = presses == QList<int>{rcpad::A} && (virt.held & rcpad::bit(rcpad::A));
	mouse(&p, QEvent::MouseButtonRelease, a);
	check(aDown && virt.held == 0, "pad_click_face_button", QString("presses %1 held %2").arg(presses.size()).arg(virt.held));

	/* a stick dragged bends (y up), springs back on release, and is not a click */
	presses.clear();
	const QRect ls = p.padControlRect(rcpad::LStick);
	const QPoint c = ls.center();
	const int s = p.scale();
	mouse(&p, QEvent::MouseButtonPress, c);
	mouse(&p, QEvent::MouseMove, c + QPoint(12 * s, 0));
	const bool right = virtL && !virtR && virt.lx > 0.95f && std::fabs(virt.ly) < 0.05f;
	mouse(&p, QEvent::MouseMove, c + QPoint(0, -12 * s));
	const bool up = virtL && virt.ly > 0.95f;
	mouse(&p, QEvent::MouseButtonRelease, c + QPoint(0, -12 * s));
	check(right && up && !virtL && virt.ly == 0.0f && presses.isEmpty(), "pad_drag_stick",
	      QString("right %1 up %2 presses %3").arg(right).arg(up).arg(presses.size()));

	/* a stick clicked in place keeps its bend */
	mouse(&p, QEvent::MouseButtonPress, c);
	mouse(&p, QEvent::MouseButtonRelease, c);
	check(presses == QList<int>{rcpad::LStick}, "pad_click_stick_keeps", QString::number(presses.size()));

	/* a trigger holds while the mouse does */
	presses.clear();
	const QPoint r2 = p.padControlRect(rcpad::R2).center();
	mouse(&p, QEvent::MouseButtonPress, r2);
	const bool held = virt.r2 == 1.0f;
	mouse(&p, QEvent::MouseButtonRelease, r2);
	check(held && virt.r2 == 0.0f && presses.isEmpty(), "pad_hold_trigger");

	/* every control can be reached */
	QString missing;
	for (int k = 0; k < rcpad::CtlCount; k++)
		if (p.padControlRect(k).isEmpty())
			missing += QString::number(k) + QLatin1Char(' ');
	check(missing.isEmpty(), "pad_every_control_drawn", missing);

	/* Select + Start handed the pad to Text Animation: the footer says what works, the strip says TEXT */
	p.setPad(true, false);
	p.setPadView(rcpad::View());
	QApplication::processEvents();
	const QImage before = p.grab().toImage();
	p.setPadText(true);
	QApplication::processEvents();
	const QImage after = p.grab().toImage();
	check(p.padFooter().startsWith(QLatin1String("TEXT:")), "pad_text_footer", p.padFooter());
	check(before != after, "pad_text_badge_drawn");
	after.save(QStringLiteral("%1/pad_text_320.png").arg(outDir));
	rcpad::View heldA;
	heldA.held = rcpad::bit(rcpad::A);
	p.setPadView(heldA);
	check(p.padFooter() == QLatin1String("A: DROP NOW"), "pad_text_footer_follows_press", p.padFooter());
	p.setPadView(rcpad::View());
	p.setPadText(false);
	check(!p.padFooter().startsWith(QLatin1String("TEXT:")) && p.padFooter() != QLatin1String("A: DROP NOW"),
	      "pad_text_footer_clears", p.padFooter());
	(void)virts;
}

void writeDocPng(const QByteArray &kali, const QByteArray &user, QByteArray mod, const QByteArray &audio, const QString &path)
{
	using P = RcPanel;
	/* MOD hears something: the routed fixture with audio.json's "audio" */
	if (!audio.isEmpty()) {
		QJsonObject o = QJsonDocument::fromJson(mod).object();
		o[QLatin1String("audio")] = QJsonDocument::fromJson(audio).object().value(QLatin1String("audio"));
		mod = QJsonDocument(o).toJson();
	}
	QList<QImage> tiles;
	for (int t = P::TabFeedback; t < P::TabCount; t++) {
		RcPanel p;
		p.setSources({{QStringLiteral("a"), QStringLiteral("Recur 1")}}, QStringLiteral("a"));
		p.setInputs({QStringLiteral("Webcam")}, QStringLiteral("Webcam"));
		p.setAudioSources({QStringLiteral("Desktop Audio")}, QStringLiteral("Desktop Audio"));
		p.resize(480, 780);
		p.show();
		p.applyState(t == P::TabMod ? mod : t == P::TabPatch || t == P::TabCount ? user : kali);
		p.setTab(t);
		if (t == P::TabPad) { /* mid-play: the left stick up and over, R2 held, X just pressed */
			p.setPad(true, true);
			p.setPadName(QStringLiteral("8BitDo SN30 Pro"));
			rcpad::View v;
			v.lx = 0.6f;
			v.ly = 0.7f;
			v.r2 = 1.0f;
			v.held = rcpad::bit(rcpad::R2) | rcpad::bit(rcpad::X);
			p.setPadView(v);
		}
		QApplication::processEvents();
		tiles << p.grab().toImage();
	}
	const int gap = 24, w = 480, h = 780;
	QImage out(3 * w + 4 * gap, 2 * h + 3 * gap, QImage::Format_RGB32);
	out.fill(QColor(0x2c, 0x2c, 0x34));
	{
		QPainter painter(&out);
		for (int i = 0; i < tiles.size(); i++)
			painter.drawImage(QPoint(gap + (i % 3) * (w + gap), gap + (i / 3) * (h + gap)), tiles[i]);
	}
	check(out.save(path), "doc_png_written", path);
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
		padPage(kali, out);
		menus(kali, user);
		const QByteArray mod = readFile(fixtures + QStringLiteral("/mod.json"));
		check(!mod.isEmpty(), "mod_fixture_found");
		if (!mod.isEmpty())
			modPage(mod);
		const QByteArray audio = readFile(fixtures + QStringLiteral("/audio.json"));
		check(!audio.isEmpty(), "audio_fixture_found");
		if (!audio.isEmpty())
			audioPage(audio);
		QList<QByteArray> all;
		for (const QString &f : files)
			all << readFile(fixtures + QLatin1Char('/') + f);
		look(all, kali, user);
		/* RECUR_WRITE_DOC_PNG=1: also write the README's screenshot to <repo>/docs/dock.png */
		if (qEnvironmentVariableIntValue("RECUR_WRITE_DOC_PNG") == 1 && !mod.isEmpty())
			writeDocPng(kali, user, mod, readFile(fixtures + QStringLiteral("/audio.json")), QFileInfo(fixtures).absoluteDir().absoluteFilePath(QStringLiteral("../docs/dock.png")));
	}
	std::printf(g_fail ? "DOCK PREVIEW FAILED (%d)\n" : "DOCK PREVIEW PASSED\n", g_fail);
	return g_fail ? 1 : 0;
}
