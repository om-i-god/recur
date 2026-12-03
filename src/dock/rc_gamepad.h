/* RcGamepad — the game controller glue: SDL3's gamepad API, pumped on the Qt UI thread, playing one Recur
 * source through its procs (recur_pad, recur_keep, recur_freeze, recur_shuffle, recur_hue_kick, recur_step,
 * recur_tap, recur_revert). Lives for the whole OBS session, dock shown or not. No Q_OBJECT / moc.
 *
 * - The pump is a QTimer: every 8 ms while a pad is open, every 500 ms otherwise (SDL's hotplug check only;
 *   no procs are called without a pad). The first pad connected wins; others wait until it disconnects.
 * - Sticks: read each tick, normalised (y up = +), shaped with rc_pad_shape, and sent as one recur_pad
 *   payload only when it changed; `{}` on disconnect and to the old source when the target changes.
 * - Buttons: edges from SDL's events, by position (an SN30 Pro's labels in brackets): east (A) tap, south (B)
 *   revert, north (X) freeze toggle, west (Y) hue kick, BACK/SELECT shuffle, START keep all, stick clicks
 *   keep that stick, D-pad up/down the right stick's macro pair (local, sent in each payload), left/right
 *   presets of the patch, shoulders patches. L2/R2 (digital on many pads, read as axes) hold SMEAR / FLASH.
 * - `targetUuid` names the source to play (the dock decides: Studio Mode's program, else what it follows).
 * Built without SDL (RECUR_HAVE_SDL undefined) it does nothing. */
#pragma once

#include <QtCore/QObject>
#include <QtCore/QString>
#include <QtCore/QTimer>

#include <functional>

class RcGamepad : public QObject {
public:
	explicit RcGamepad(std::function<QString()> targetUuid, QObject *parent = nullptr);
	~RcGamepad() override;

	/* stop pumping, close the pad and SDL_Quit (idempotent; OBS_FRONTEND_EVENT_EXIT) */
	void shutdown();
	/* module unload without an EXIT first: let SDL go without touching Qt (the UI loop is over) */
	void releaseSdl();

	bool connected() const { return m_connected; }
	QString name() const { return m_name; }
	/* a stick off centre or SMEAR/FLASH held: something is being bent right now */
	bool active() const { return m_active; }

	std::function<void(bool connected)> onConnected;
	std::function<void(bool active)> onActivity;
	/* a proc went to the target: `button` for a one-shot (tap, step, keep...), false for a stick payload */
	std::function<void(bool button)> onSent;

private:
	void tick();
	void openFirst();
	void open(unsigned id);
	void close();
	void button(int b);
	void sendPayload(const QString &uuid, const QByteArray &json);
	void call(const char *proc, const std::function<void(void *cd)> &fill = nullptr);
	bool targetFrozen();
	void setActive(bool on);

	std::function<QString()> m_target;
	QTimer m_timer;
	bool m_down = false, m_connected = false, m_active = false;
	QString m_name;
#ifdef RECUR_HAVE_SDL
	void *m_pad = nullptr; /* SDL_Gamepad * */
	unsigned m_id = 0;     /* its SDL_JoystickID */
	bool m_sdl = false;
	bool m_smear = false, m_flash = false;
	int m_pair = 0;
	QString m_sentTo;      /* the source the last payload went to */
	QByteArray m_lastSent; /* that payload ("{}" = at rest) */
#endif
};
