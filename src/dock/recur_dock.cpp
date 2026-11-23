/* Recur — the control dock. No Q_OBJECT / moc: signals are lambdas, behaviour is overridden virtuals. */
#include "dock/rc_dock_api.h"

#include <obs-module.h>
#include <obs-frontend-api.h>

#include <QtWidgets/QLabel>
#include <QtWidgets/QVBoxLayout>
#include <QtWidgets/QWidget>

namespace {

class RecurDock : public QWidget {
public:
	RecurDock() : QWidget(nullptr)
	{
		auto *lay = new QVBoxLayout(this);
		lay->addWidget(new QLabel(QStringLiteral("Recur"), this));
		lay->addStretch(1);
	}
};

bool g_created = false;

void on_frontend_event(enum obs_frontend_event ev, void *)
{
	if (ev != OBS_FRONTEND_EVENT_FINISHED_LOADING || g_created)
		return;
	g_created = true;
	/* the frontend takes ownership of the widget */
	if (!obs_frontend_add_dock_by_id("recur_dock", "Recur", new RecurDock())) {
		blog(LOG_WARNING, "[recur] dock id already registered");
		return;
	}
	blog(LOG_INFO, "[recur] dock ready");
}

} // namespace

extern "C" void recur_dock_register(void)
{
	obs_frontend_add_event_callback(on_frontend_event, nullptr);
}
