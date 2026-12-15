/* Recur — the control dock: binds the knob panel (rc_panel) to a Recur source.
 * No Q_OBJECT / moc: signals are lambdas, behaviour is overridden virtuals.
 *
 * Threading and lifetime (everything below runs on the UI thread unless marked):
 * - The dock holds only an obs_weak_source_t for its source (and one for the scene whose selection it
 *   follows). Each use upgrades it, works, and releases it in the same call; a failed upgrade, or a
 *   source marked removed, empties the dock.
 * - libobs' global signals (source_create/destroy/remove/rename) can fire on any thread: their handlers
 *   only queue work onto the dock (QMetaObject::invokeMethod, queued) and touch nothing else. The one
 *   per-source connection is the followed scene's item_select, same rule. All of them are disconnected
 *   on OBS_FRONTEND_EVENT_EXIT (and a scene's when the dock moves to another scene); signal_handler_
 *   disconnect waits for an emit in flight, so no handler runs after that.
 * - Knob turns write single keys through obs_source_update, coalesced and at most every 16 ms (60 Hz).
 *   MOD's LFO cells and the route popup write the same way (lfoN.*, bpm, mod.<L>.<key>); TAP calls
 *   recur_tap. The LFO animation (scopes, routed knobs' ticks) runs in the panel from the polled state.
 * - recur_state is polled every 250 ms (50 ms while the values glide, e.g. a preset morph; 67 ms while
 *   the panel shows audio that is moving: MOD's meters or a knob with an audio route) and shortly
 *   after each write, only while something shows it: the dock on screen (shown and not tabbed behind
 *   another dock) or the code editor window open.
 * - The code editor (rc_code) is fed the source's "code" and "last_error" settings on that poll, only
 *   while it is shown and only when they changed; its edits go out through the same write path. Opening
 *   or feeding it never writes.
 * - The game controller (rc_gamepad) is made on FINISHED_LOADING whether or not the dock is ever shown, and
 *   lives until EXIT. It plays pad_target(): in Studio Mode the program scene's Recur source (selected, else
 *   the first), otherwise the source this dock follows (or, without a dock, the current scene's by the same
 *   rule). The dock shows its glyph, FRZ and the bends from the polled state; it polls faster while a bend
 *   moves, only while it polls at all. */
#include "dock/rc_code.h"
#include "dock/rc_dock_api.h"
#include "dock/rc_gamepad.h"
#include "dock/rc_panel.h"

#include <obs-module.h>
#include <obs-frontend-api.h>
#include <util/bmem.h>
#include <util/platform.h>

extern "C" {
#include "obs/recur_presets.h"
}

#include <QtCore/QDateTime>
#include <QtCore/QElapsedTimer>
#include <QtCore/QEvent>
#include <QtCore/QPointer>
#include <QtCore/QTimer>
#include <QtWidgets/QInputDialog>
#include <QtWidgets/QLineEdit>
#include <QtWidgets/QMessageBox>
#include <QtWidgets/QPlainTextEdit>
#include <QtWidgets/QDockWidget>
#include <QtWidgets/QVBoxLayout>
#include <QtWidgets/QWidget>

#include <atomic>
#include <cstring>
#include <deque>

namespace {

constexpr int kPollMs = 250;
constexpr int kGlidePollMs = 50;
constexpr int kAudioPollMs = 67; /* the meters and audio-routed knobs: 15 fps while sound moves them */
constexpr int kWriteMs = 16;     /* ≤ 60 Hz per key */
constexpr qint64 kLagWindowMs = 3000;
constexpr qint64 kRevertWaitMs = 1000; /* longest wait for a revert's code to show in the settings */
constexpr int kAfterWriteMs = 80; /* a burst of writes gets one poll this long after its last flush */

class RecurDock;
std::atomic<RecurDock *> g_dock{nullptr};
bool g_created = false;

bool is_recur(obs_source_t *s)
{
	const char *id = s ? obs_source_get_unversioned_id(s) : nullptr;
	return id && !strcmp(id, "recur_source");
}

QString uuid_of(obs_source_t *s)
{
	const char *u = obs_source_get_uuid(s);
	return u ? QString::fromUtf8(u) : QString();
}

class RecurDock : public QWidget {
public:
	RecurDock() : QWidget(nullptr)
	{
		RcPanel::text = [](const char *key, const char *fallback) {
			const char *t = obs_module_text(key);
			/* obs_module_text returns the key itself when the locale lacks it */
			return QString::fromUtf8(t && strcmp(t, key) != 0 ? t : fallback);
		};
		m_panel = new RcPanel();
		auto *lay = new QVBoxLayout(this);
		lay->setContentsMargins(0, 0, 0, 0);
		lay->addWidget(rc_panel_wrap(m_panel, this));

		m_panel->onSet = [this](const QString &key, const QVariant &v) { queueWrite(key, v); };
		m_panel->onPreset = [this](const QString &id) {
			if (m_editor)
				m_editor->dropPendingEdit(); /* typing not yet sent belongs to the preset being left */
			queueWrite(QStringLiteral("preset"), id);
			loadPresetValues(id);
			glide();
		};
		m_panel->onInput = [this](const QString &name) { queueWrite(QStringLiteral("input_source"), name); };
		m_panel->onAudio = [this](const QString &name) { queueWrite(QStringLiteral("audio_source"), name); };
		m_panel->onSource = [this](const QString &uuid) { bind(uuid); };
		m_panel->onSourcesPopup = [this] { refreshSources(); };
		m_panel->onInputsPopup = [this] { refreshInputs(); };
		m_panel->onAudioPopup = [this] { refreshAudio(); };
		m_panel->onSave = [this] { save(); };
		m_panel->onSaveAs = [this] { saveAs(); };
		m_panel->onRevert = [this] { revert(); };
		m_panel->onDelete = [this] { deletePreset(); };
		m_panel->onEditCode = [this] { openEditor(); };
		m_panel->onTap = [this] { tap(); };

		m_poll.setInterval(kPollMs);
		QObject::connect(&m_poll, &QTimer::timeout, this, [this] { poll(); });
		m_flush.setSingleShot(true);
		QObject::connect(&m_flush, &QTimer::timeout, this, [this] { flush(); });
		m_afterWrite.setSingleShot(true);
		m_afterWrite.setInterval(kAfterWriteMs);
		QObject::connect(&m_afterWrite, &QTimer::timeout, this, [this] { poll(); });
		m_lists.setSingleShot(true);
		m_lists.setInterval(150);
		QObject::connect(&m_lists, &QTimer::timeout, this, [this] { listsChanged(); });
		m_sinceWrite.start();
	}

	/* normally EXIT came first and this is a no-op; otherwise let go here */
	~RecurDock() override { shutdown(); }

	/* ------------------------------------------------------------------------- frontend + signals */

	void start()
	{
		signal_handler_t *sh = obs_get_signal_handler();
		for (const char *sig : {"source_create", "source_destroy", "source_remove", "source_rename"})
			signal_handler_connect(sh, sig, on_global_source, nullptr);
		g_dock.store(this);
		m_started = true;
		watchDockWidget();
		/* the poll runs only while the dock is on screen or the editor is open (setOnScreen/updatePolling) */
		m_onScreen = dockOnScreen();
		updatePolling();
		followScene();
		refreshSources();
	}

	/* OBS_FRONTEND_EVENT_EXIT: let go of everything before the sources and the dock go away */
	void shutdown()
	{
		if (m_down)
			return;
		m_down = true;
		rc_dock_show_hook = nullptr;
		g_dock.store(nullptr);
		signal_handler_t *sh = obs_get_signal_handler();
		for (const char *sig : {"source_create", "source_destroy", "source_remove", "source_rename"})
			signal_handler_disconnect(sh, sig, on_global_source, nullptr);
		dropScene();
		m_poll.stop();
		m_flush.stop();
		m_afterWrite.stop();
		m_lists.stop();
		m_pending.clear();
		unbind(QString());
		if (m_editor) {
			m_editor->removeEventFilter(this);
			m_editor->onCodeEdited = nullptr;
			m_editor->onRevert = m_editor->onSave = m_editor->onSaveAs = nullptr;
			m_editor->close();
			delete m_editor.data();
		}
		m_editorShown = false;
	}

	/* shows and raises the QDockWidget this widget lives in; false when there is none to show */
	bool showDock()
	{
		QWidget *w = parentWidget();
		while (w && !qobject_cast<QDockWidget *>(w))
			w = w->parentWidget();
		if (!w)
			return false;
		w->show();
		w->raise();
		if (auto *dw = qobject_cast<QDockWidget *>(w); dw && dw->isFloating())
			dw->activateWindow();
		return true;
	}

	/* the first time a Recur source exists, open the dock once so it is found (flag in dock.json) */
	void autoShowOnce()
	{
		if (m_down || m_shownChecked)
			return;
		bool any = false;
		obs_enum_sources(
			[](void *p, obs_source_t *s) {
				if (is_recur(s))
					*static_cast<bool *>(p) = true;
				return !*static_cast<bool *>(p);
			},
			&any);
		if (!any)
			return;
		m_shownChecked = true;
		char *path = obs_module_config_path("dock.json");
		if (!path)
			return;
		obs_data_t *d = obs_data_create_from_json_file_safe(path, "bak");
		if (!d)
			d = obs_data_create();
		/* the flag is set only once a dock was actually shown, so a frontend without one tries again */
		if (!obs_data_get_bool(d, "dock_shown_once") && showDock()) {
			obs_data_set_bool(d, "dock_shown_once", true);
			char *dir = obs_module_config_path("");
			const bool dirOk = dir && os_mkdirs(dir) != MKDIR_ERROR;
			bfree(dir);
			if (!dirOk || !obs_data_save_json_safe(d, path, "tmp", "bak"))
				blog(LOG_WARNING, "[recur] could not save %s", path);
		}
		obs_data_release(d);
		bfree(path);
	}

	/* scene changed / collection loaded: follow its selected (or first) Recur source */
	void followScene()
	{
		if (m_down)
			return;
		obs_source_t *scene = obs_frontend_preview_program_mode_active() ? obs_frontend_get_current_preview_scene()
										 : obs_frontend_get_current_scene();
		if (!scene) {
			dropScene();
			return;
		}
		watchScene(scene);
		QString pick = recurInScene(scene, true);
		if (pick.isEmpty() && !inScene(scene, m_uuid))
			pick = recurInScene(scene, false);
		obs_source_release(scene);
		if (!pick.isEmpty() && pick != m_uuid)
			bind(pick);
		else if (m_uuid.isEmpty())
			bindAny();
	}

	/* the source the dock follows ("" = none) */
	QString boundUuid() const { return m_uuid; }

	/* the game controller: its glyph, and the polls follow what it does */
	void setPad(bool connected, bool active)
	{
		if (m_down)
			return;
		m_panel->setPad(connected, active);
		if (active && m_poll.isActive())
			glide();
	}
	/* the controller plays Text Animation (Select + Start): the strip and the PAD page say so */
	void setPadText(bool text)
	{
		if (!m_down)
			m_panel->setPadText(text);
	}
	/* the PAD page: the controller's view and name in, the page's mouse out to the glue */
	void attachPad(RcGamepad *pad)
	{
		if (m_down)
			return;
		if (!pad) { /* the glue is going away (EXIT) */
			m_panel->onPadPress = nullptr;
			m_panel->onPadVirtual = nullptr;
			return;
		}
		m_panel->onPadPress = [pad](int ctl) { pad->press(ctl); };
		m_panel->onPadVirtual = [pad](const rcpad::View &v, bool l, bool r) { pad->setVirtual(v, l, r); };
		padView(pad);
	}
	void padView(RcGamepad *pad)
	{
		if (m_down)
			return;
		m_panel->setPadName(pad->connected() ? pad->name() : QString());
		m_panel->setPadView(pad->view());
	}
	void padSent(bool button)
	{
		if (m_down || !m_poll.isActive())
			return;
		if (button)
			m_afterWrite.start(); /* a step, keep, freeze... shows on the poll after */
		else
			glide();
	}

	/* a scene's selected Recur source, else its first ("" = none) */
	static QString recurPick(obs_source_t *scene)
	{
		QString pick = recurInScene(scene, true);
		return pick.isEmpty() ? recurInScene(scene, false) : pick;
	}

	/* the collection is going away: drop every reference now */
	void collectionCleanup()
	{
		dropScene();
		m_pending.clear();
		unbind(RcPanel::text("Dock.NoSource", "No Recur source."));
	}

protected:
	/* closed, hidden or tabbed away: nothing on screen to keep current */
	void hideEvent(QHideEvent *e) override
	{
		QWidget::hideEvent(e);
		setOnScreen(false);
	}

	void showEvent(QShowEvent *e) override
	{
		QWidget::showEvent(e);
		watchDockWidget(); /* the QDockWidget exists once the frontend registered us */
		setOnScreen(dockOnScreen());
	}

	/* the editor window's own show/hide (including minimise) keeps the poll going while it is open */
	bool eventFilter(QObject *o, QEvent *e) override
	{
		if (m_editor && o == m_editor.data() && (e->type() == QEvent::Show || e->type() == QEvent::Hide)) {
			m_editorShown = e->type() == QEvent::Show;
			updatePolling();
		}
		return QWidget::eventFilter(o, e);
	}

private:
	/* ------------------------------------------------------------------------------ polling */

	/* shown, and not tabbed away behind another dock. A tabbed-away dock can still report isVisible() (and a
	 * stale visibilityChanged), but its visibleRegion() is empty, so that is what decides once the QDockWidget exists */
	bool dockOnScreen() const
	{
		if (!isVisible())
			return false;
		return !m_dockWidget || !visibleRegion().isEmpty();
	}

	void setOnScreen(bool on)
	{
		m_onScreen = on;
		updatePolling();
	}

	/* poll while the dock is on screen or the editor is open; stop otherwise. Starting catches up at once;
	 * the lag window starts afresh (the counter moved while nothing watched, which says nothing about now) */
	void updatePolling()
	{
		const bool want = m_started && !m_down && (m_onScreen || m_editorShown);
		if (want && !m_poll.isActive()) {
			m_lagSamples.clear();
			m_poll.start();
			poll();
		} else if (!want && m_poll.isActive()) {
			m_poll.stop();
			m_glideUntil = 0;
			m_poll.setInterval(kPollMs);
		}
	}

	/* a dock tabbed behind another one may stay "visible" to Qt; follow the QDockWidget's own visibility */
	void watchDockWidget()
	{
		if (m_dockWidget || m_down)
			return;
		QWidget *w = parentWidget();
		while (w && !qobject_cast<QDockWidget *>(w))
			w = w->parentWidget();
		auto *dw = qobject_cast<QDockWidget *>(w);
		if (!dw)
			return;
		m_dockWidget = dw;
		QObject::connect(dw, &QDockWidget::visibilityChanged, this, [this](bool visible) {
			if (!m_down)
				setOnScreen(visible && isVisible());
		});
	}

	/* ------------------------------------------------------------------------------ code editor */

	/* SELECT / Backspace: open (or raise) the code editor and fill it from the source; never writes */
	void openEditor()
	{
		if (m_down)
			return;
		if (!m_editor) {
			auto *main = static_cast<QWidget *>(obs_frontend_get_main_window());
			m_editor = new RcCodeEditor(main); /* a Qt::Window of its own */
			m_editor->onCodeEdited = [this](const QString &text) {
				if (!m_weak)
					return;
				/* whatever the source says next is fed again (an ignored echo included) */
				m_fedCodeValid = false;
				queueWrite(QStringLiteral("code"), text);
			};
			m_editor->onRevert = [this] { revert(); };
			/* their dialogs (name, replace?, errors) open over the editor */
			m_editor->onSave = [this] {
				sendTypedCode();
				m_dialogParent = m_editor.data();
				save();
				m_dialogParent = nullptr;
			};
			m_editor->onSaveAs = [this] {
				sendTypedCode();
				m_dialogParent = m_editor.data();
				saveAs();
				m_dialogParent = nullptr;
			};
			m_editor->installEventFilter(this);
			clearFed();
		}
		m_editor->setBound(m_weak != nullptr);
		m_editor->show();
		m_editor->raise();
		m_editor->activateWindow();
		feedEditor();
	}

	/* Save right after typing: the editor's 250 ms debounce may still hold the last keystrokes; queue them
	 * so the save's flush carries them. Writes only when the shown text differs from the source's. */
	void sendTypedCode()
	{
		if (!m_editor || !m_weak || m_editor->textEdit()->isReadOnly())
			return;
		obs_source_t *s = source();
		if (!s)
			return;
		obs_data_t *st = obs_source_get_settings(s);
		const char *c = obs_data_get_string(st, "code");
		const bool same = m_editor->code() == QString::fromUtf8(c ? c : "");
		obs_data_release(st);
		obs_source_release(s);
		if (!same) {
			m_fedCodeValid = false;
			queueWrite(QStringLiteral("code"), m_editor->code());
		}
	}

	/* Save / Save as dialogs open over the window they came from */
	QWidget *dialogParent() { return m_dialogParent ? m_dialogParent.data() : this; }

	void clearFed()
	{
		m_revertAt.invalidate();
		m_fedCodeValid = m_fedErrorValid = m_fedTitleValid = false;
		m_fedCode.clear();
		m_fedError.clear();
		m_fedTitle.clear();
	}

	/* read "code" and "last_error" (UI thread) and pass on only what changed since the last feed */
	void feedEditor()
	{
		if (m_down || !m_editor || !m_editorShown)
			return;
		const QString title = m_panel->presetName();
		if (!m_fedTitleValid || title != m_fedTitle) {
			m_editor->setTitle(title);
			m_fedTitle = title;
			m_fedTitleValid = true;
		}
		obs_source_t *s = source();
		if (!s)
			return;
		obs_data_t *st = obs_source_get_settings(s);
		const char *c = obs_data_get_string(st, "code");
		const char *e = obs_data_get_string(st, "last_error");
		const QString code = QString::fromUtf8(c ? c : "");
		const QString err = QString::fromUtf8(e ? e : "");
		obs_data_release(st);
		obs_source_release(s);
		/* a revert applies on a later engine tick: until the code moves off the pre-revert text (or 1 s
		 * passes, for a revert that leaves the code as it was) that text is stale, so the cache stays
		 * invalid and nothing is fed */
		bool waitRevert = false;
		if (m_revertAt.isValid()) {
			if (code == m_revertFrom && m_revertAt.elapsed() < kRevertWaitMs)
				waitRevert = true;
			else
				m_revertAt.invalidate();
		}
		/* a code write still queued here is newer than the settings: feed after it went out. The cache
		 * moves only when the editor took the text, so an ignored echo is retried next poll */
		if (!waitRevert && !m_pending.contains(QStringLiteral("code")) && (!m_fedCodeValid || code != m_fedCode) &&
		    m_editor->setCode(code)) {
			m_fedCode = code;
			m_fedCodeValid = true;
		}
		if (!m_fedErrorValid || err != m_fedError) {
			m_editor->setError(err);
			m_fedError = err;
			m_fedErrorValid = true;
		}
	}

	/* any thread: queue only */
	static void on_global_source(void *, calldata_t *cd)
	{
		RecurDock *d = g_dock.load();
		if (!d)
			return;
		obs_source_t *s = (obs_source_t *)calldata_ptr(cd, "source");
		const bool recur = is_recur(s);
		/* `d` is the context: a call still queued when the dock is deleted is dropped */
		QMetaObject::invokeMethod(
			d,
			[d, recur] {
				if (d->m_down)
					return;
				if (!d->m_lists.isActive())
					d->m_lists.start();
				if (recur) {
					d->m_recurChanged = true;
					d->autoShowOnce();
				}
			},
			Qt::QueuedConnection);
	}

	/* any thread: queue only */
	static void on_item_select(void *, calldata_t *cd)
	{
		RecurDock *d = g_dock.load();
		obs_sceneitem_t *item = (obs_sceneitem_t *)calldata_ptr(cd, "item");
		obs_source_t *s = item ? obs_sceneitem_get_source(item) : nullptr;
		if (!d || !is_recur(s))
			return;
		const QString uuid = uuid_of(s);
		QMetaObject::invokeMethod(
			d,
			[d, uuid] {
				if (!d->m_down && uuid != d->m_uuid)
					d->bind(uuid);
			},
			Qt::QueuedConnection);
	}

	void watchScene(obs_source_t *scene)
	{
		if (m_sceneWeak && obs_weak_source_references_source(m_sceneWeak, scene))
			return;
		dropScene();
		m_sceneWeak = obs_source_get_weak_source(scene);
		signal_handler_connect(obs_source_get_signal_handler(scene), "item_select", on_item_select, nullptr);
	}

	void dropScene()
	{
		if (!m_sceneWeak)
			return;
		/* a scene already destroyed took its signal handler (and our connection) with it */
		if (obs_source_t *old = obs_weak_source_get_source(m_sceneWeak)) {
			signal_handler_disconnect(obs_source_get_signal_handler(old), "item_select", on_item_select, nullptr);
			obs_source_release(old);
		}
		obs_weak_source_release(m_sceneWeak);
		m_sceneWeak = nullptr;
	}

	struct SceneFind {
		bool selectedOnly;
		const char *uuid;
		QString found;
	};

	static bool scene_item_cb(obs_scene_t *, obs_sceneitem_t *item, void *param)
	{
		auto *f = static_cast<SceneFind *>(param);
		obs_source_t *s = obs_sceneitem_get_source(item);
		if (obs_sceneitem_is_group(item))
			obs_sceneitem_group_enum_items(item, scene_item_cb, param);
		if (!f->found.isEmpty())
			return false;
		if (f->uuid) {
			if (s && !strcmp(obs_source_get_uuid(s), f->uuid))
				f->found = QString::fromUtf8(f->uuid);
		} else if (is_recur(s) && (!f->selectedOnly || obs_sceneitem_selected(item))) {
			f->found = uuid_of(s);
		}
		return f->found.isEmpty();
	}

	static QString recurInScene(obs_source_t *sceneSrc, bool selectedOnly)
	{
		SceneFind f{selectedOnly, nullptr, QString()};
		if (obs_scene_t *scene = obs_scene_from_source(sceneSrc))
			obs_scene_enum_items(scene, scene_item_cb, &f);
		return f.found;
	}

	static bool inScene(obs_source_t *sceneSrc, const QString &uuid)
	{
		if (uuid.isEmpty())
			return false;
		const QByteArray u = uuid.toUtf8();
		SceneFind f{false, u.constData(), QString()};
		if (obs_scene_t *scene = obs_scene_from_source(sceneSrc))
			obs_scene_enum_items(scene, scene_item_cb, &f);
		return !f.found.isEmpty();
	}

	/* ------------------------------------------------------------------------------ binding */

	/* the bound source (strong, caller releases), or null — and then the dock empties */
	obs_source_t *source()
	{
		if (!m_weak)
			return nullptr;
		obs_source_t *s = obs_weak_source_get_source(m_weak);
		if (s && !obs_source_removed(s))
			return s;
		obs_source_release(s);
		unbind(RcPanel::text("Dock.Removed", "The Recur source was removed. Pick another above."));
		refreshSources();
		return nullptr;
	}

	void unbind(const QString &message)
	{
		if (m_weak) {
			obs_weak_source_release(m_weak);
			m_weak = nullptr;
		}
		m_uuid.clear();
		m_pending.clear();
		m_flush.stop();
		m_presetForValues.clear();
		m_lagSamples.clear();
		clearFed();
		if (m_editor)
			m_editor->setBound(false);
		if (!m_down)
			m_panel->setEmpty(message.isEmpty() ? RcPanel::text("Dock.NoSource", "No Recur source.") : message);
	}

	void bind(const QString &uuid)
	{
		if (m_down)
			return;
		flush(); /* the old source gets its last turn */
		obs_source_t *s = obs_get_source_by_uuid(uuid.toUtf8().constData());
		if (!s || !is_recur(s) || obs_source_removed(s)) {
			obs_source_release(s);
			refreshSources();
			return;
		}
		if (m_weak)
			obs_weak_source_release(m_weak);
		m_weak = obs_source_get_weak_source(s);
		m_uuid = uuid;
		obs_source_release(s);
		m_presetForValues.clear();
		/* the next poll feeds the new source's code into the editor */
		clearFed();
		if (m_editor)
			m_editor->setBound(true);
		refreshSources();
		refreshInputs();
		refreshAudio();
		poll();
	}

	void bindAny()
	{
		struct Any {
			QString uuid;
		} a;
		obs_enum_sources(
			[](void *p, obs_source_t *s) {
				if (is_recur(s) && !obs_source_removed(s)) {
					static_cast<Any *>(p)->uuid = uuid_of(s);
					return false;
				}
				return true;
			},
			&a);
		if (!a.uuid.isEmpty())
			bind(a.uuid);
		else
			unbind(QString());
	}

	void listsChanged()
	{
		const bool recur = m_recurChanged;
		m_recurChanged = false;
		/* a Recur source created/removed/renamed, or any input (the input and audio lists) */
		if (m_weak) {
			if (obs_source_t *s = source())
				obs_source_release(s);
		} else if (recur) {
			bindAny();
		}
		refreshSources();
		refreshInputs();
		refreshAudio();
	}

	void refreshSources()
	{
		QVector<QPair<QString, QString>> list;
		obs_enum_sources(
			[](void *p, obs_source_t *s) {
				if (is_recur(s) && !obs_source_removed(s)) {
					const char *name = obs_source_get_name(s);
					static_cast<QVector<QPair<QString, QString>> *>(p)->append(
						{uuid_of(s), QString::fromUtf8(name ? name : "")});
				}
				return true;
			},
			&list);
		m_panel->setSources(list, m_uuid);
	}

	void refreshInputs()
	{
		obs_source_t *self = source();
		if (!self)
			return;
		QStringList names;
		auto add = [](void *p, obs_source_t *s) {
			if (!is_recur(s) && (obs_source_get_output_flags(s) & OBS_SOURCE_VIDEO)) {
				const char *n = obs_source_get_name(s);
				if (n && *n)
					static_cast<QStringList *>(p)->append(QString::fromUtf8(n));
			}
			return true;
		};
		obs_enum_sources(add, &names);
		obs_enum_scenes(add, &names);
		obs_data_t *st = obs_source_get_settings(self);
		const QString cur = QString::fromUtf8(obs_data_get_string(st, "input_source"));
		obs_data_release(st);
		obs_source_release(self);
		/* a just-picked input not written yet stays shown */
		const QVariant pend = m_pending.value(QStringLiteral("input_source"));
		m_panel->setInputs(names, pend.isValid() ? pend.toString() : cur);
	}

	/* SETUP's audio field: every OBS source with audio, and the audio_source setting */
	void refreshAudio()
	{
		obs_source_t *self = source();
		if (!self)
			return;
		QStringList names;
		auto add = [](void *p, obs_source_t *s) {
			if (!is_recur(s) && (obs_source_get_output_flags(s) & OBS_SOURCE_AUDIO)) {
				const char *n = obs_source_get_name(s);
				if (n && *n)
					static_cast<QStringList *>(p)->append(QString::fromUtf8(n));
			}
			return true;
		};
		obs_enum_sources(add, &names);
		obs_data_t *st = obs_source_get_settings(self);
		const QString cur = QString::fromUtf8(obs_data_get_string(st, "audio_source"));
		obs_data_release(st);
		obs_source_release(self);
		/* a just-picked source not written yet stays shown */
		const QVariant pend = m_pending.value(QStringLiteral("audio_source"));
		m_panel->setAudioSources(names, pend.isValid() ? pend.toString() : cur);
	}

	/* ------------------------------------------------------------------------------ state */

	void poll()
	{
		if (m_down)
			return;
		obs_source_t *s = source();
		if (!s)
			return;
		calldata_t cd = {};
		QByteArray json;
		if (proc_handler_call(obs_source_get_proc_handler(s), "recur_state", &cd)) {
			const char *j = calldata_string(&cd, "json");
			if (j)
				json = QByteArray(j);
		}
		calldata_free(&cd);
		obs_source_release(s);
		if (json.isEmpty()) {
			feedEditor();
			return;
		}

		/* render lag: OBS's missed-frame counter rose within the window */
		const qint64 now = QDateTime::currentMSecsSinceEpoch();
		m_lagSamples.push_back({now, obs_get_lagged_frames()});
		while (m_lagSamples.size() > 1 && now - m_lagSamples.front().first > kLagWindowMs)
			m_lagSamples.pop_front();
		m_panel->setLagging(m_lagSamples.back().second > m_lagSamples.front().second);

		const bool moved = m_panel->applyState(json);
		/* the input may be changed from Properties too: re-read it about once a second */
		if (++m_polls % 4 == 0) {
			refreshInputs();
			refreshAudio();
		}
		if (m_panel->presetId() != m_presetForValues)
			loadPresetValues(m_panel->presetId());
		if (moved || m_panel->padBending())
			glide();
		else if (m_glideUntil && now > m_glideUntil) {
			m_glideUntil = 0;
			m_poll.setInterval(kPollMs);
		}
		/* sound moving what the panel shows: poll at 15 fps (the glide's faster rate wins while it runs) */
		if (!m_glideUntil) {
			const int want = m_panel->audioLive() ? kAudioPollMs : kPollMs;
			if (m_poll.interval() != want)
				m_poll.setInterval(want);
		}
		feedEditor(); /* after applyState, so the title follows a preset change on the same poll */
	}

	/* values are moving (a morph): poll faster so the knobs follow it smoothly */
	void glide()
	{
		m_glideUntil = QDateTime::currentMSecsSinceEpoch() + 600;
		if (m_poll.interval() != kGlidePollMs)
			m_poll.setInterval(kGlidePollMs);
	}

	/* the selected preset's stored values, for double-click */
	void loadPresetValues(const QString &id)
	{
		m_presetForValues = id;
		QHash<QString, QVector<double>> out;
		if (!id.isEmpty()) {
			rc_valueset vals = {};
			char *patch = nullptr, *code = nullptr, *name = nullptr;
			if (recur_preset_load(id.toUtf8().constData(), &vals, &patch, &code, &name) == 0) {
				for (size_t i = 0; i < vals.count; i++) {
					QVector<double> v;
					for (int c = 0; c < vals.items[i].n; c++)
						v.append(vals.items[i].v[c]);
					out.insert(QString::fromUtf8(vals.items[i].key), v);
				}
				rc_valueset_free(&vals);
				bfree(patch);
				bfree(code);
				bfree(name);
			}
		}
		m_panel->setPresetValues(out);
	}

	/* ------------------------------------------------------------------------------ writes */

	void queueWrite(const QString &key, const QVariant &v)
	{
		m_pending.insert(key, v);
		if (m_flush.isActive())
			return;
		const qint64 since = m_sinceWrite.elapsed();
		if (since >= kWriteMs)
			flush();
		else
			m_flush.start((int)(kWriteMs - since));
	}

	void flush()
	{
		m_flush.stop();
		if (m_pending.isEmpty())
			return;
		const QHash<QString, QVariant> pend = m_pending;
		m_pending.clear();
		obs_source_t *s = source();
		if (!s)
			return;
		obs_data_t *d = obs_data_create();
		for (auto it = pend.cbegin(); it != pend.cend(); ++it) {
			const QByteArray k = it.key().toUtf8();
			const QVariant &v = it.value();
			switch (v.typeId()) {
			case QMetaType::Bool:
				obs_data_set_bool(d, k.constData(), v.toBool());
				break;
			case QMetaType::LongLong:
				obs_data_set_int(d, k.constData(), v.toLongLong());
				break;
			case QMetaType::QString:
				obs_data_set_string(d, k.constData(), v.toString().toUtf8().constData());
				break;
			default:
				obs_data_set_double(d, k.constData(), v.toDouble());
				break;
			}
		}
		obs_source_update(s, d);
		obs_data_release(d);
		obs_source_release(s);
		m_sinceWrite.restart();
		/* the edited dot and the readout follow soon after a turn: one poll after a burst of writes */
		m_afterWrite.start();
	}

	/* ------------------------------------------------------------------------------ presets */

	/* recur_save; returns the error ("" = saved) */
	QString callSave(const QString &name, bool overwrite)
	{
		obs_source_t *s = source();
		if (!s)
			return RcPanel::text("Dock.Removed", "The Recur source was removed.");
		calldata_t cd = {};
		const QByteArray n = name.toUtf8();
		calldata_set_string(&cd, "name", n.constData());
		calldata_set_bool(&cd, "overwrite", overwrite);
		QString err;
		if (proc_handler_call(obs_source_get_proc_handler(s), "recur_save", &cd)) {
			const char *e = calldata_string(&cd, "error");
			err = QString::fromUtf8(e ? e : "");
		} else {
			err = QStringLiteral("recur_save is missing");
		}
		calldata_free(&cd);
		obs_source_release(s);
		return err;
	}

	void saveNamed(const QString &name, bool overwrite)
	{
		flush();
		QString err = callSave(name, overwrite);
		if (!err.isEmpty() && !overwrite && (err.contains(QLatin1String("already exists")) || err.contains(QLatin1String("would replace")))) {
			const auto r = QMessageBox::question(dialogParent(), RcPanel::text("Dock.SaveAsTitle", "Save preset"),
							     err + QStringLiteral("\n\n") + RcPanel::text("Dock.Overwrite", "Replace it?"),
							     QMessageBox::Yes | QMessageBox::Cancel, QMessageBox::Cancel);
			if (r != QMessageBox::Yes)
				return;
			err = callSave(name, true);
		}
		if (!err.isEmpty()) {
			QMessageBox::warning(dialogParent(), RcPanel::text("Dock.SaveAsTitle", "Save preset"), err);
			return;
		}
		m_presetForValues.clear(); /* reload the saved values */
		poll();
	}

	void save()
	{
		if (m_panel->presetIsUser())
			saveNamed(m_panel->presetName(), true);
		else
			saveAs();
	}

	void saveAs()
	{
		QString suggestion = m_panel->presetName();
		if (m_panel->presetId().isEmpty() || !m_panel->presetIsUser())
			suggestion = suggestion.startsWith(QLatin1Char('(')) ? QString() : suggestion + RcPanel::text("Dock.Copy", " (mine)");
		bool ok = false;
		const QString name = QInputDialog::getText(dialogParent(), RcPanel::text("Dock.SaveAsTitle", "Save preset"),
							   RcPanel::text("Dock.SaveAsName", "Name:"), QLineEdit::Normal,
							   suggestion, &ok)
					     .trimmed();
		if (ok && !name.isEmpty())
			saveNamed(name, false);
	}

	void revert()
	{
		m_pending.clear();
		m_flush.stop();
		/* the editor must take the reverted code even if the settings hold what it was last fed, and its
		 * typing not yet sent must not go out after the revert (panel B / Z as well as its own Revert) */
		m_fedCodeValid = false;
		if (m_editor)
			m_editor->dropPendingEdit();
		if (obs_source_t *s = source()) {
			obs_data_t *st = obs_source_get_settings(s);
			const char *c = obs_data_get_string(st, "code");
			m_revertFrom = QString::fromUtf8(c ? c : "");
			obs_data_release(st);
			m_revertAt.start();
			calldata_t cd = {};
			proc_handler_call(obs_source_get_proc_handler(s), "recur_revert", &cd);
			calldata_free(&cd);
			obs_source_release(s);
		}
		poll();
	}

	/* MOD's TAP: the source keeps the taps (recur_tap); the new BPM shows on the poll after */
	void tap()
	{
		flush();
		if (obs_source_t *s = source()) {
			calldata_t cd = {};
			proc_handler_call(obs_source_get_proc_handler(s), "recur_tap", &cd);
			calldata_free(&cd);
			obs_source_release(s);
		}
		m_afterWrite.start();
	}

	void deletePreset()
	{
		const QString id = m_panel->presetId();
		/* the panel asked already (its in-screen DELETE? confirm) */
		if (!m_panel->presetIsUser())
			return;
		if (obs_source_t *s = source()) {
			calldata_t cd = {};
			const QByteArray i = id.toUtf8();
			calldata_set_string(&cd, "id", i.constData());
			proc_handler_call(obs_source_get_proc_handler(s), "recur_delete", &cd);
			calldata_free(&cd);
			obs_source_release(s);
		}
		poll();
	}

	RcPanel *m_panel = nullptr;
	QPointer<RcCodeEditor> m_editor;     /* the code window, made on first SELECT; parent = OBS main window */
	QPointer<QDockWidget> m_dockWidget; /* the frontend's QDockWidget around us, once found */
	QString m_fedCode, m_fedError, m_fedTitle; /* what the editor was last fed */
	bool m_fedCodeValid = false, m_fedErrorValid = false, m_fedTitleValid = false;
	QString m_revertFrom;         /* the code when revert() ran, until the revert shows in the settings */
	QElapsedTimer m_revertAt;     /* when revert() ran; invalid = no revert pending */
	QPointer<QWidget> m_dialogParent; /* the editor while its Save / Save as runs, else null (= the dock) */
	bool m_editorShown = false; /* the editor window is shown (not hidden, closed or minimised) */
	bool m_onScreen = false;    /* the dock is shown and not tabbed away */
	obs_weak_source_t *m_weak = nullptr;      /* the bound Recur source */
	obs_weak_source_t *m_sceneWeak = nullptr; /* the scene whose item_select we follow */
	QString m_uuid;
	QString m_presetForValues;
	QHash<QString, QVariant> m_pending;
	QTimer m_poll, m_flush, m_lists, m_afterWrite;
	QElapsedTimer m_sinceWrite;
	std::deque<std::pair<qint64, uint32_t>> m_lagSamples;
	qint64 m_glideUntil = 0;
	unsigned m_polls = 0;
	bool m_recurChanged = false;
	bool m_shownChecked = false;
	bool m_started = false; /* start() ran: signals connected, polling allowed */
	bool m_down = false;
};

QPointer<RecurDock> g_widget;
RcGamepad *g_pad = nullptr; /* the whole session (FINISHED_LOADING .. EXIT) */

/* the source the controller plays: Studio Mode's program scene, else what the dock follows */
QString pad_target()
{
	obs_source_t *scene = nullptr;
	if (obs_frontend_preview_program_mode_active()) {
		scene = obs_frontend_get_current_scene(); /* the program scene in Studio Mode */
	} else if (g_widget) {
		const QString u = g_widget->boundUuid();
		if (!u.isEmpty())
			return u;
		scene = obs_frontend_get_current_scene();
	} else {
		scene = obs_frontend_get_current_scene();
	}
	if (!scene)
		return QString();
	const QString pick = RecurDock::recurPick(scene);
	obs_source_release(scene);
	return pick;
}

/* the Text Animation source the controller's text mode plays: the first in the scene on air (its groups
 * included), else the first one showing anywhere (a nested scene), else none */
bool text_item_cb(obs_scene_t *, obs_sceneitem_t *item, void *param)
{
	auto *found = static_cast<QString *>(param);
	if (obs_sceneitem_is_group(item) && obs_sceneitem_visible(item)) /* a hidden group's are off air */
		obs_sceneitem_group_enum_items(item, text_item_cb, param);
	obs_source_t *s = obs_sceneitem_get_source(item);
	if (found->isEmpty() && s && !strcmp(obs_source_get_id(s), "text_animation_source") && obs_sceneitem_visible(item))
		*found = QString::fromUtf8(obs_source_get_uuid(s));
	return found->isEmpty();
}

QString text_target()
{
	QString found;
	if (obs_source_t *scene = obs_frontend_get_current_scene()) { /* the program scene, Studio Mode or not */
		if (obs_scene_t *sc = obs_scene_from_source(scene))
			obs_scene_enum_items(sc, text_item_cb, &found);
		obs_source_release(scene);
	}
	if (found.isEmpty())
		obs_enum_sources(
			[](void *param, obs_source_t *s) {
				auto *f = static_cast<QString *>(param);
				if (!strcmp(obs_source_get_id(s), "text_animation_source") && obs_source_showing(s))
					*f = QString::fromUtf8(obs_source_get_uuid(s));
				return f->isEmpty();
			},
			&found);
	return found;
}

void make_pad()
{
	if (g_pad)
		return;
	g_pad = new RcGamepad(pad_target);
	g_pad->textTarget = text_target;
	g_pad->onTextMode = [](bool text) {
		if (g_widget)
			g_widget->setPadText(text);
	};
	g_pad->onConnected = [](bool on) {
		if (g_widget) {
			g_widget->setPad(on, g_pad && g_pad->active());
			if (g_pad)
				g_widget->padView(g_pad);
		}
	};
	g_pad->onActivity = [](bool active) {
		if (g_widget && g_pad)
			g_widget->setPad(g_pad->connected(), active);
	};
	g_pad->onSent = [](bool button) {
		if (g_widget)
			g_widget->padSent(button);
	};
	g_pad->onView = [] {
		if (g_widget && g_pad)
			g_widget->padView(g_pad);
	};
	if (g_widget) {
		g_widget->setPad(g_pad->connected(), g_pad->active());
		g_widget->setPadText(g_pad->textMode());
		g_widget->attachPad(g_pad);
	}
}

void on_frontend_event(enum obs_frontend_event ev, void *)
{
	switch (ev) {
	case OBS_FRONTEND_EVENT_FINISHED_LOADING: {
		if (g_created)
			return;
		g_created = true;
		auto *dock = new RecurDock();
		/* the frontend takes ownership of the widget */
		if (!obs_frontend_add_dock_by_id("recur_dock", "Recur", dock)) {
			blog(LOG_WARNING, "[recur] dock id already registered");
			delete dock;
			make_pad(); /* the controller plays the current scene's source without a dock */
			return;
		}
		g_widget = dock;
		dock->start();
		rc_dock_show_hook = recur_dock_show;
		dock->autoShowOnce();
		blog(LOG_INFO, "[recur] dock ready");
		make_pad();
		break;
	}
	case OBS_FRONTEND_EVENT_SCENE_CHANGED:
	case OBS_FRONTEND_EVENT_PREVIEW_SCENE_CHANGED:
	case OBS_FRONTEND_EVENT_STUDIO_MODE_ENABLED:
	case OBS_FRONTEND_EVENT_STUDIO_MODE_DISABLED:
	case OBS_FRONTEND_EVENT_SCENE_COLLECTION_CHANGED:
		if (g_widget)
			g_widget->followScene();
		break;
	case OBS_FRONTEND_EVENT_SCENE_COLLECTION_CLEANUP:
		if (g_widget)
			g_widget->collectionCleanup();
		break;
	case OBS_FRONTEND_EVENT_EXIT:
		if (g_pad) {
			if (g_widget)
				g_widget->attachPad(nullptr);
			g_pad->shutdown(); /* closes the pad, SDL_Quit */
			delete g_pad;
			g_pad = nullptr;
		}
		if (g_widget)
			g_widget->shutdown();
		/* reverse iteration in the frontend makes removing the running callback safe */
		obs_frontend_remove_event_callback(on_frontend_event, nullptr);
		break;
	default:
		break;
	}
}

} // namespace

extern "C" void recur_dock_show(void)
{
	if (g_widget)
		g_widget->showDock();
}

extern "C" void recur_dock_unload(void)
{
	/* normally EXIT let go already; otherwise only SDL goes (Qt's loop is over: the object is left) */
	if (g_pad) {
		g_pad->releaseSdl();
		g_pad = nullptr;
	}
}

extern "C" void recur_dock_register(void)
{
	obs_frontend_add_event_callback(on_frontend_event, nullptr);
}
