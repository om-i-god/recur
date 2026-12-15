/* RcGamepad — the game controller glue (see rc_gamepad.h). */
#include "dock/rc_gamepad.h"

#ifdef RECUR_HAVE_SDL

#include <obs-module.h>

extern "C" {
#include "core/rc_pad.h"
}

#include <SDL3/SDL.h>

#include <QtCore/QJsonDocument>
#include <QtCore/QJsonObject>

#include <algorithm>
#include <cmath>

namespace {

constexpr int kPadMs = 8;      /* ~120 Hz while a pad is open */
constexpr int kIdleMs = 500;   /* otherwise only SDL's hotplug check, 2 Hz */
constexpr float kTrigOn = 0.5f, kTrigOff = 0.3f; /* L2/R2 as buttons, with hysteresis */

float axis(SDL_Gamepad *g, SDL_GamepadAxis a)
{
	return std::clamp(SDL_GetGamepadAxis(g, a) / 32767.0f, -1.0f, 1.0f);
}

/* one stick value for the payload: 3 decimals, exact 0 when it rounds there */
void addNum(QByteArray &j, const char *key, float v)
{
	const long q = std::lround(v * 1000.0f);
	if (!q)
		return;
	if (j.size() > 1)
		j += ',';
	j += '"';
	j += key;
	j += "\":";
	j += QByteArray::number(q / 1000.0, 'f', 3);
}

/* an SDL button as the PAD page names it (by position; -1 for the rest) */
int ctlFor(int b)
{
	switch (b) {
	case SDL_GAMEPAD_BUTTON_EAST: return rcpad::A;
	case SDL_GAMEPAD_BUTTON_SOUTH: return rcpad::B;
	case SDL_GAMEPAD_BUTTON_NORTH: return rcpad::X;
	case SDL_GAMEPAD_BUTTON_WEST: return rcpad::Y;
	case SDL_GAMEPAD_BUTTON_BACK: return rcpad::Select;
	case SDL_GAMEPAD_BUTTON_START: return rcpad::Start;
	case SDL_GAMEPAD_BUTTON_LEFT_STICK: return rcpad::LStick;
	case SDL_GAMEPAD_BUTTON_RIGHT_STICK: return rcpad::RStick;
	case SDL_GAMEPAD_BUTTON_LEFT_SHOULDER: return rcpad::L;
	case SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER: return rcpad::R;
	case SDL_GAMEPAD_BUTTON_DPAD_UP: return rcpad::Up;
	case SDL_GAMEPAD_BUTTON_DPAD_DOWN: return rcpad::Down;
	case SDL_GAMEPAD_BUTTON_DPAD_LEFT: return rcpad::Left;
	case SDL_GAMEPAD_BUTTON_DPAD_RIGHT: return rcpad::Right;
	default: return -1;
	}
}

/* the view as the page needs it: 1/64 steps, so a resting stick's jitter is not news */
float quant(float v)
{
	return std::round(std::clamp(v, -1.0f, 1.0f) * 64.0f) / 64.0f;
}

} // namespace

RcGamepad::RcGamepad(std::function<QString()> targetUuid, QObject *parent) : QObject(parent), m_target(std::move(targetUuid))
{
	/* OBS is not an SDL window: pads must report while another window has focus; and OBS owns the signals */
	SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, "1");
	SDL_SetHint(SDL_HINT_NO_SIGNAL_HANDLERS, "1");
	if (!SDL_Init(SDL_INIT_GAMEPAD)) {
		blog(LOG_WARNING, "[recur] game controller support off: SDL_Init failed: %s", SDL_GetError());
		return;
	}
	m_sdl = true;
	m_timer.setTimerType(Qt::PreciseTimer);
	m_timer.setInterval(kIdleMs);
	QObject::connect(&m_timer, &QTimer::timeout, this, [this] { tick(); });
	m_timer.start();
	tick(); /* a pad already connected opens now */
}

RcGamepad::~RcGamepad()
{
	shutdown();
}

void RcGamepad::shutdown()
{
	if (m_down)
		return;
	m_down = true;
	m_timer.stop();
	releaseSdl();
}

void RcGamepad::releaseSdl()
{
	m_down = true;
	if (m_pad) {
		SDL_CloseGamepad(static_cast<SDL_Gamepad *>(m_pad));
		m_pad = nullptr;
	}
	if (m_sdl) {
		m_sdl = false;
		SDL_Quit();
	}
}

void RcGamepad::tick()
{
	if (m_down || !m_sdl)
		return;
	SDL_Event e;
	while (SDL_PollEvent(&e)) {
		switch (e.type) {
		case SDL_EVENT_GAMEPAD_ADDED:
			if (!m_pad)
				open(e.gdevice.which);
			break;
		case SDL_EVENT_GAMEPAD_REMOVED:
			if (m_pad && e.gdevice.which == m_id) {
				close();
				openFirst(); /* a second pad waiting takes over */
			}
			break;
		case SDL_EVENT_GAMEPAD_BUTTON_DOWN:
			if (m_pad && e.gbutton.which == m_id) {
				const int c = ctlFor(e.gbutton.button);
				if (c >= 0)
					m_padHeld |= rcpad::bit(c);
				if (c == rcpad::Select || c == rcpad::Start) { /* their jobs wait for the release */
					if (rc_pad_chord_down(&m_chord, c == rcpad::Select ? RC_CHORD_SELECT : RC_CHORD_START))
						setText(!m_text);
				} else {
					button(e.gbutton.button);
				}
			}
			break;
		case SDL_EVENT_GAMEPAD_BUTTON_UP:
			if (m_pad && e.gbutton.which == m_id) {
				const int c = ctlFor(e.gbutton.button);
				if (c >= 0)
					m_padHeld &= ~rcpad::bit(c);
				if ((c == rcpad::Select || c == rcpad::Start) &&
				    rc_pad_chord_up(&m_chord, c == rcpad::Select ? RC_CHORD_SELECT : RC_CHORD_START))
					act(c);
			}
			break;
		default:
			break;
		}
		if (m_down)
			return;
	}
	const bool virt = virtualActive();
	if (!m_pad && !virt && m_lastSent == "{}" && !m_pair) {
		publish(rcpad::View());
		return;
	}

	/* the pad's sticks and triggers (rest without one); a stick the mouse drags overrides the pad's */
	rcpad::View v;
	if (m_pad) {
		auto *g = static_cast<SDL_Gamepad *>(m_pad);
		v.lx = axis(g, SDL_GAMEPAD_AXIS_LEFTX);
		v.ly = -axis(g, SDL_GAMEPAD_AXIS_LEFTY);
		v.rx = axis(g, SDL_GAMEPAD_AXIS_RIGHTX);
		v.ry = -axis(g, SDL_GAMEPAD_AXIS_RIGHTY);
		v.l2 = std::max(0.0f, axis(g, SDL_GAMEPAD_AXIS_LEFT_TRIGGER));
		v.r2 = std::max(0.0f, axis(g, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER));
	}
	if (m_virtL) {
		v.lx = m_virt.lx;
		v.ly = m_virt.ly;
	}
	if (m_virtR) {
		v.rx = m_virt.rx;
		v.ry = m_virt.ry;
	}
	v.l2 = std::max(v.l2, m_virt.l2);
	v.r2 = std::max(v.r2, m_virt.r2);
	float lx, ly, rx, ry;
	rc_pad_shape(v.lx, v.ly, &lx, &ly);
	rc_pad_shape(v.rx, v.ry, &rx, &ry);
	m_smear = m_smear ? v.l2 > kTrigOff : v.l2 > kTrigOn;
	m_flash = m_flash ? v.r2 > kTrigOff : v.r2 > kTrigOn;
	v.held = m_padHeld | m_virt.held | (m_smear ? rcpad::bit(rcpad::L2) : 0u) | (m_flash ? rcpad::bit(rcpad::R2) : 0u);
	publish(v);

	QByteArray j("{");
	addNum(j, "lx", lx);
	addNum(j, "ly", ly);
	addNum(j, "rx", rx);
	addNum(j, "ry", ry);
	const bool bent = j.size() > 1 || m_smear || m_flash;
	if (m_smear)
		j += j.size() > 1 ? ",\"smear\":1" : "\"smear\":1";
	if (m_flash)
		j += j.size() > 1 ? ",\"flash\":1" : "\"flash\":1";
	/* text mode: the sticks and holds go to Text Animation's st_pad (it has no macro pair); Recur's bends glide
	 * home and stay there */
	const QByteArray tj = m_text ? j + '}' : QByteArray("{}");
	if (m_pair)
		j += (j.size() > 1 ? QByteArray(",") : QByteArray()) + "\"pair\":" + QByteArray::number(m_pair);
	j += '}';
	if (m_text)
		j = QByteArray("{}");
	setActive(bent);
	/* the source on air, looked up 4 times a second (a scene walk, not every 8 ms) */
	if (m_text && textTarget && (!m_textLook.isValid() || m_textLook.elapsed() >= 250)) {
		m_textCache = textTarget();
		m_textLook.restart();
	}
	const QString tt = m_text ? m_textCache : QString();
	if (tt != m_textSentTo) {
		if (!m_textSentTo.isEmpty() && m_textLast != "{}")
			sendPayload(m_textSentTo, QByteArray("{}"), "st_pad");
		m_textSentTo = tt;
		m_textLast = QByteArray("{}");
	}
	if (!tt.isEmpty() && tj != m_textLast) {
		sendPayload(tt, tj, "st_pad");
		m_textLast = tj;
		if (onSent)
			onSent(false);
	}

	/* the target moved (scene change, Studio Mode, the dock picked another): the old one lets go */
	const QString t = m_target ? m_target() : QString();
	if (t != m_sentTo) {
		if (!m_sentTo.isEmpty() && m_lastSent != "{}")
			sendPayload(m_sentTo, QByteArray("{}"));
		m_sentTo = t;
		m_lastSent = QByteArray("{}"); /* a fresh source is at rest */
	}
	if (!t.isEmpty() && j != m_lastSent) {
		sendPayload(t, j);
		m_lastSent = j;
		if (onSent)
			onSent(false);
	}
}

void RcGamepad::openFirst()
{
	int n = 0;
	SDL_JoystickID *ids = SDL_GetGamepads(&n);
	for (int i = 0; ids && i < n && !m_pad; i++)
		open(ids[i]);
	SDL_free(ids);
}

void RcGamepad::open(unsigned id)
{
	SDL_Gamepad *g = SDL_OpenGamepad((SDL_JoystickID)id);
	if (!g) {
		blog(LOG_WARNING, "[recur] controller %u could not be opened: %s", id, SDL_GetError());
		return;
	}
	m_pad = g;
	m_id = id;
	const char *n = SDL_GetGamepadName(g);
	m_name = QString::fromUtf8(n ? n : "?");
	m_pair = 0;
	m_padHeld = 0;
	m_chord = rc_pad_chord{};
	m_smear = m_flash = false;
	m_sentTo.clear();
	m_lastSent = QByteArray("{}");
	m_connected = true;
	blog(LOG_INFO, "[recur] controller connected: %s", m_name.toUtf8().constData());
	m_timer.setInterval(kPadMs);
	if (onConnected)
		onConnected(true);
}

void RcGamepad::close()
{
	if (!m_pad)
		return;
	/* bends and SMEAR/FLASH glide home on the source; a freeze stays as it was */
	if (!m_sentTo.isEmpty() && m_lastSent != "{}")
		sendPayload(m_sentTo, QByteArray("{}"));
	SDL_CloseGamepad(static_cast<SDL_Gamepad *>(m_pad));
	m_pad = nullptr;
	m_connected = false;
	blog(LOG_INFO, "[recur] controller disconnected: %s", m_name.toUtf8().constData());
	m_sentTo.clear();
	m_lastSent = QByteArray("{}");
	m_padHeld = 0;
	m_chord = rc_pad_chord{};
	setText(false); /* the next pad starts on Recur */
	m_timer.setInterval(virtualActive() ? kPadMs : kIdleMs);
	setActive(false);
	publish(rcpad::View());
	if (onConnected)
		onConnected(false);
}

void RcGamepad::setActive(bool on)
{
	if (on == m_active)
		return;
	m_active = on;
	if (onActivity)
		onActivity(on);
}

void RcGamepad::setText(bool on)
{
	if (on == m_text)
		return;
	if (on) {
		const QString t = textTarget ? textTarget() : QString();
		if (t.isEmpty()) {
			blog(LOG_INFO, "[recur] Select + Start: no Text Animation source on air, the controller stays on Recur");
			return;
		}
	}
	m_text = on;
	m_textLook.invalidate(); /* look the source up afresh */
	if (!on) { /* Text Animation lets go of the sticks and holds now (its hold and hide stay as they are) */
		if (!m_textSentTo.isEmpty() && m_textLast != "{}")
			sendPayload(m_textSentTo, QByteArray("{}"), "st_pad");
		m_textSentTo.clear();
		m_textLast = QByteArray("{}");
	}
	blog(LOG_INFO, "[recur] controller plays %s", on ? "Text Animation" : "Recur");
	if (onTextMode)
		onTextMode(on);
	if (onSent)
		onSent(true);
}

/* a step on the Text Animation source on air (its st_cue proc) */
void RcGamepad::cueText(const char *what)
{
	const QString t = textTarget ? textTarget() : QString();
	obs_source_t *s = t.isEmpty() ? nullptr : obs_get_source_by_uuid(t.toUtf8().constData());
	if (!s)
		return;
	if (!obs_source_removed(s)) {
		calldata_t cd = {};
		calldata_set_string(&cd, "what", what);
		proc_handler_call(obs_source_get_proc_handler(s), "st_cue", &cd);
		calldata_free(&cd);
	}
	obs_source_release(s);
	if (onSent)
		onSent(true);
}

void RcGamepad::sendPayload(const QString &uuid, const QByteArray &json, const char *proc)
{
	obs_source_t *s = obs_get_source_by_uuid(uuid.toUtf8().constData());
	if (!s)
		return;
	if (!obs_source_removed(s)) {
		calldata_t cd = {};
		calldata_set_string(&cd, "json", json.constData());
		proc_handler_call(obs_source_get_proc_handler(s), proc, &cd);
		calldata_free(&cd);
	}
	obs_source_release(s);
}

/* a one-shot proc on the current target */
void RcGamepad::call(const char *proc, const std::function<void(void *cd)> &fill)
{
	const QString t = m_target ? m_target() : QString();
	if (t.isEmpty())
		return;
	obs_source_t *s = obs_get_source_by_uuid(t.toUtf8().constData());
	if (!s)
		return;
	if (!obs_source_removed(s)) {
		calldata_t cd = {};
		if (fill)
			fill(&cd);
		proc_handler_call(obs_source_get_proc_handler(s), proc, &cd);
		calldata_free(&cd);
	}
	obs_source_release(s);
	if (onSent)
		onSent(true);
}

/* the target's freeze, from its state (a button press, so reading the whole state is fine) */
bool RcGamepad::targetFrozen()
{
	const QString t = m_target ? m_target() : QString();
	obs_source_t *s = t.isEmpty() ? nullptr : obs_get_source_by_uuid(t.toUtf8().constData());
	if (!s)
		return false;
	QByteArray json;
	calldata_t cd = {};
	if (proc_handler_call(obs_source_get_proc_handler(s), "recur_state", &cd)) {
		const char *j = calldata_string(&cd, "json");
		if (j)
			json = QByteArray(j);
	}
	calldata_free(&cd);
	obs_source_release(s);
	const QJsonObject pad = QJsonDocument::fromJson(json).object().value(QLatin1String("pad")).toObject();
	return pad.value(QLatin1String("frozen")).toBool();
}

void RcGamepad::button(int b)
{
	const int c = ctlFor(b);
	if (c >= 0)
		act(c);
}

void RcGamepad::act(int ctl)
{
	auto step = [this](int dpatch, int dpreset) {
		call("recur_step", [dpatch, dpreset](void *cd) {
			calldata_set_int(static_cast<calldata_t *>(cd), "dpatch", dpatch);
			calldata_set_int(static_cast<calldata_t *>(cd), "dpreset", dpreset);
		});
	};
	auto keep = [this](const char *which) {
		call("recur_keep", [which](void *cd) { calldata_set_string(static_cast<calldata_t *>(cd), "which", which); });
	};
	if (m_text) { /* the whole pad plays Text Animation; Select + Start (handled above) brings Recur back */
		switch (ctl) {
		case rcpad::Left: cueText("prev_style"); break;
		case rcpad::Right: cueText("next_style"); break;
		case rcpad::Up: cueText("prev_preset"); break;
		case rcpad::Down: cueText("next_preset"); break;
		case rcpad::A: cueText("drop"); break;
		case rcpad::B: cueText("hide"); break;
		case rcpad::X: cueText("hold"); break;
		case rcpad::Y: cueText("hue_step"); break;
		case rcpad::L: cueText("prev_phrase"); break;
		case rcpad::R: cueText("next_phrase"); break;
		case rcpad::Select: cueText("random_style"); break;
		case rcpad::Start: cueText("auto"); break;
		case rcpad::LStick:
		case rcpad::RStick: cueText("revert"); break;
		default: break;
		}
		return;
	}
	switch (ctl) {
	case rcpad::Up: m_pair = rc_pad_pair_step(m_pair, -1); break; /* sent with the next payload */
	case rcpad::Down: m_pair = rc_pad_pair_step(m_pair, 1); break;
	case rcpad::Left: step(-1, 0); break; /* ◀ ▶: a whole new style */
	case rcpad::Right: step(1, 0); break;
	case rcpad::L: step(0, -1); break; /* L / R: the variations within it */
	case rcpad::R: step(0, 1); break;
	case rcpad::A: call("recur_tap"); break;
	case rcpad::B: call("recur_revert"); break;
	case rcpad::X: {
		const bool on = !targetFrozen();
		call("recur_freeze", [on](void *cd) { calldata_set_bool(static_cast<calldata_t *>(cd), "on", on); });
		break;
	}
	case rcpad::Y: call("recur_hue_kick"); break;
	case rcpad::Select: call("recur_shuffle"); break;
	case rcpad::Start: keep("all"); break;
	case rcpad::LStick: keep("left"); break;
	case rcpad::RStick: keep("right"); break;
	default: break;
	}
}

void RcGamepad::press(int ctl)
{
	if (m_down || !m_sdl || ctl == rcpad::L2 || ctl == rcpad::R2)
		return;
	act(ctl);
	if (ctl == rcpad::Up || ctl == rcpad::Down)
		tick(); /* the pair goes out now, not with the next stick move */
}

bool RcGamepad::virtualActive() const
{
	return m_virtL || m_virtR || m_virt.l2 > 0.0f || m_virt.r2 > 0.0f || m_virt.held;
}

void RcGamepad::setVirtual(const rcpad::View &v, bool lStick, bool rStick)
{
	if (m_down || !m_sdl)
		return;
	m_virt = v;
	m_virtL = lStick;
	m_virtR = rStick;
	m_timer.setInterval(m_pad || virtualActive() ? kPadMs : kIdleMs);
	tick();
}

void RcGamepad::publish(const rcpad::View &v)
{
	rcpad::View q = v;
	q.lx = quant(v.lx);
	q.ly = quant(v.ly);
	q.rx = quant(v.rx);
	q.ry = quant(v.ry);
	q.l2 = quant(v.l2);
	q.r2 = quant(v.r2);
	if (q == m_view)
		return;
	m_view = q;
	if (onView)
		onView();
}

#else /* no SDL: no controller */

RcGamepad::RcGamepad(std::function<QString()> targetUuid, QObject *parent) : QObject(parent), m_target(std::move(targetUuid)) {}
RcGamepad::~RcGamepad() = default;
void RcGamepad::shutdown() { m_down = true; }
void RcGamepad::releaseSdl() { m_down = true; }
void RcGamepad::tick() {}
void RcGamepad::openFirst() {}
void RcGamepad::open(unsigned) {}
void RcGamepad::close() {}
void RcGamepad::button(int) {}
void RcGamepad::act(int) {}
void RcGamepad::press(int) {}
bool RcGamepad::virtualActive() const { return false; }
void RcGamepad::setVirtual(const rcpad::View &, bool, bool) {}
void RcGamepad::publish(const rcpad::View &) {}
void RcGamepad::setText(bool on)
{
	if (on == m_text)
		return;
	if (on) {
		const QString t = textTarget ? textTarget() : QString();
		if (t.isEmpty()) {
			blog(LOG_INFO, "[recur] Select + Start: no Text Animation source on air, the controller stays on Recur");
			return;
		}
	}
	m_text = on;
	blog(LOG_INFO, "[recur] controller plays %s", on ? "Text Animation" : "Recur");
	if (onTextMode)
		onTextMode(on);
	if (onSent)
		onSent(true);
}

/* a step on the Text Animation source on air (its st_cue proc) */
void RcGamepad::cueText(const char *what)
{
	const QString t = textTarget ? textTarget() : QString();
	obs_source_t *s = t.isEmpty() ? nullptr : obs_get_source_by_uuid(t.toUtf8().constData());
	if (!s)
		return;
	if (!obs_source_removed(s)) {
		calldata_t cd = {};
		calldata_set_string(&cd, "what", what);
		proc_handler_call(obs_source_get_proc_handler(s), "st_cue", &cd);
		calldata_free(&cd);
	}
	obs_source_release(s);
	if (onSent)
		onSent(true);
}

void RcGamepad::sendPayload(const QString &, const QByteArray &, const char *) {}
void RcGamepad::call(const char *, const std::function<void(void *)> &) {}
bool RcGamepad::targetFrozen() { return false; }
void RcGamepad::setActive(bool) {}
void RcGamepad::setText(bool) {}
void RcGamepad::cueText(const char *) {}

#endif
