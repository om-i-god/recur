/* Recur — OBS module entry: registers the Recur source. */
#include <obs-module.h>
#include "obs/recur_presets.h"
#ifdef RECUR_DOCK
#include "dock/rc_dock_api.h"
#endif

OBS_DECLARE_MODULE()
OBS_MODULE_USE_DEFAULT_LOCALE("recur", "en-US")

MODULE_EXPORT const char *obs_module_description(void)
{
	return "Recur: a GPU video-feedback instrument — live-coded generate, feedback and output shaders";
}

extern struct obs_source_info recur_source_info; /* recur_source.c */

bool obs_module_load(void)
{
	obs_register_source(&recur_source_info);
	blog(LOG_INFO, "[recur] loaded");
	return true;
}

void obs_module_post_load(void)
{
#ifdef RECUR_DOCK
	recur_dock_register(); /* the dock is built on FINISHED_LOADING */
#endif
}

void obs_module_unload(void)
{
#ifdef RECUR_DOCK
	recur_dock_unload(); /* the game controller's SDL, if EXIT did not already let it go */
#endif
	recur_presets_unload(); /* OBS counts what is left after unload as leaks */
}
