/* Recur dock — C entry point into the (C++/Qt) dock code. */
#pragma once
#ifdef __cplusplus
extern "C" {
#endif

/* Call from obs_module_post_load(). Hooks the frontend event stream; the dock itself is created on
 * OBS_FRONTEND_EVENT_FINISHED_LOADING (when Qt and the main window exist). Harmless with no frontend. */
void recur_dock_register(void);

#ifdef __cplusplus
}
#endif
