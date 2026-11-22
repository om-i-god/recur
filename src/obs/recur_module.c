/* Recur — OBS module entry: registers the Recur source. */
#include <obs-module.h>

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
