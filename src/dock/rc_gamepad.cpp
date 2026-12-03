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
			if (m_pad && e.gbutton.which == m_id)
				button(e.gbutton.button);
			break;
		default:
			break;
		}
		if (m_down)
			return;
	}
	if (!m_pad)
		return;

	auto *g = static_cast<SDL_Gamepad *>(m_pad);
	float lx, ly, rx, ry;
	rc_pad_shape(axis(g, SDL_GAMEPAD_AXIS_LEFTX), -axis(g, SDL_GAMEPAD_AXIS_LEFTY), &lx, &ly);
	rc_pad_shape(axis(g, SDL_GAMEPAD_AXIS_RIGHTX), -axis(g, SDL_GAMEPAD_AXIS_RIGHTY), &rx, &ry);
	const float l2 = axis(g, SDL_GAMEPAD_AXIS_LEFT_TRIGGER), r2 = axis(g, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER);
	m_smear = m_smear ? l2 > kTrigOff : l2 > kTrigOn;
	m_flash = m_flash ? r2 > kTrigOff : r2 > kTrigOn;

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
	if (m_pair)
		j += (j.size() > 1 ? QByteArray(",") : QByteArray()) + "\"pair\":" + QByteArray::number(m_pair);
	j += '}';
	setActive(bent);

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
	m_timer.setInterval(kIdleMs);
	setActive(false);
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

void RcGamepad::sendPayload(const QString &uuid, const QByteArray &json)
{
	obs_source_t *s = obs_get_source_by_uuid(uuid.toUtf8().constData());
	if (!s)
		return;
	if (!obs_source_removed(s)) {
		calldata_t cd = {};
		calldata_set_string(&cd, "json", json.constData());
		proc_handler_call(obs_source_get_proc_handler(s), "recur_pad", &cd);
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
	auto step = [this](int dpatch, int dpreset) {
		call("recur_step", [dpatch, dpreset](void *cd) {
			calldata_set_int(static_cast<calldata_t *>(cd), "dpatch", dpatch);
			calldata_set_int(static_cast<calldata_t *>(cd), "dpreset", dpreset);
		});
	};
	auto keep = [this](const char *which) {
		call("recur_keep", [which](void *cd) { calldata_set_string(static_cast<calldata_t *>(cd), "which", which); });
	};
	switch (b) {
	case SDL_GAMEPAD_BUTTON_DPAD_UP: m_pair = rc_pad_pair_step(m_pair, -1); break; /* sent with the next payload */
	case SDL_GAMEPAD_BUTTON_DPAD_DOWN: m_pair = rc_pad_pair_step(m_pair, 1); break;
	case SDL_GAMEPAD_BUTTON_DPAD_LEFT: step(0, -1); break;
	case SDL_GAMEPAD_BUTTON_DPAD_RIGHT: step(0, 1); break;
	case SDL_GAMEPAD_BUTTON_LEFT_SHOULDER: step(-1, 0); break;
	case SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER: step(1, 0); break;
	case SDL_GAMEPAD_BUTTON_EAST: call("recur_tap"); break;     /* A on an SN30 Pro */
	case SDL_GAMEPAD_BUTTON_SOUTH: call("recur_revert"); break; /* B */
	case SDL_GAMEPAD_BUTTON_NORTH: {                            /* X */
		const bool on = !targetFrozen();
		call("recur_freeze", [on](void *cd) { calldata_set_bool(static_cast<calldata_t *>(cd), "on", on); });
		break;
	}
	case SDL_GAMEPAD_BUTTON_WEST: call("recur_hue_kick"); break; /* Y */
	case SDL_GAMEPAD_BUTTON_BACK: call("recur_shuffle"); break;  /* SELECT */
	case SDL_GAMEPAD_BUTTON_START: keep("all"); break;
	case SDL_GAMEPAD_BUTTON_LEFT_STICK: keep("left"); break;
	case SDL_GAMEPAD_BUTTON_RIGHT_STICK: keep("right"); break;
	default: break;
	}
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
void RcGamepad::sendPayload(const QString &, const QByteArray &) {}
void RcGamepad::call(const char *, const std::function<void(void *)> &) {}
bool RcGamepad::targetFrozen() { return false; }
void RcGamepad::setActive(bool) {}

#endif
