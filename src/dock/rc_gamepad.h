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
 * - The dock's PAD page shows view() (sticks, triggers, held buttons; onView when it moved) and plays the
 *   same source with the mouse: press() is a button as the pad's, setVirtual() holds a stick or trigger
 *   (it overrides the pad's for that stick / adds to its trigger) until it is set back to rest.
 * - Select + Start together hands the pad to Text Animation (textTarget names that source; nothing happens
 *   without one) and back. In text mode the D-pad steps its styles (◀ ▶) and presets (▲ ▼) through its
 *   st_cue proc, every other control is ignored and the Recur source is sent `{}` (its bends glide home).
 *   On their own, Select and Start act on release (rc_pad_chord). A disconnect returns the pad to Recur.
 * Built without SDL (RECUR_HAVE_SDL undefined) it does nothing. */
#pragma once

#include <QtCore/QObject>
#include <QtCore/QString>
#include <QtCore/QElapsedTimer>
#include <QtCore/QTimer>

#include "dock/rc_pad_view.h"

extern "C" {
#include "core/rc_pad.h"
}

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

	/* what the pad and the mouse are doing now (raw sticks, triggers, held buttons) */
	rcpad::View view() const { return m_view; }
	/* the PAD page: a button pressed with the mouse (L2/R2, stick drags: setVirtual) */
	void press(int ctl);
	/* the PAD page's mouse: a stick dragged (`lStick` / `rStick` true while it is) and the triggers held; the
	 * held bits show the button under the mouse. All at rest ends it. */
	void setVirtual(const rcpad::View &v, bool lStick, bool rStick);

	/* the pad plays Text Animation (Select + Start) */
	bool textMode() const { return m_text; }
	/* the Text Animation source text mode plays ("" = none: Select + Start stays with Recur) */
	std::function<QString()> textTarget;
	std::function<void(bool text)> onTextMode;

	std::function<void(bool connected)> onConnected;
	std::function<void()> onView;
	std::function<void(bool active)> onActivity;
	/* a proc went to the target: `button` for a one-shot (tap, step, keep...), false for a stick payload */
	std::function<void(bool button)> onSent;

private:
	void tick();
	void openFirst();
	void open(unsigned id);
	void close();
	void button(int b);
	void act(int ctl);
	bool virtualActive() const;
	void publish(const rcpad::View &v);
	void sendPayload(const QString &uuid, const QByteArray &json, const char *proc = "recur_pad");
	void call(const char *proc, const std::function<void(void *cd)> &fill = nullptr);
	bool targetFrozen();
	void setActive(bool on);
	void setText(bool on);
	void cueText(const char *what);

	std::function<QString()> m_target;
	QTimer m_timer;
	bool m_down = false, m_connected = false, m_active = false, m_text = false;
	rcpad::View m_view, m_virt;
	bool m_virtL = false, m_virtR = false;
	unsigned m_padHeld = 0; /* buttons held on the pad (from SDL's events) */
	QString m_name;
#ifdef RECUR_HAVE_SDL
	void *m_pad = nullptr; /* SDL_Gamepad * */
	unsigned m_id = 0;     /* its SDL_JoystickID */
	bool m_sdl = false;
	bool m_smear = false, m_flash = false;
	int m_pair = 0;
	rc_pad_chord m_chord = {}; /* Select + Start */
	QString m_sentTo;      /* the source the last payload went to */
	QByteArray m_lastSent; /* that payload ("{}" = at rest) */
	QString m_textSentTo;  /* text mode: the Text Animation source the last st_pad payload went to */
	QByteArray m_textLast; /* that payload */
	QString m_textCache;   /* the Text Animation source on air, refreshed every 250 ms */
	QElapsedTimer m_textLook;
#endif
};
