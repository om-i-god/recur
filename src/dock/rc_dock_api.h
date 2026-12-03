/* Recur dock — C entry point into the (C++/Qt) dock code. */
#pragma once
#ifdef __cplusplus
extern "C" {
#endif

/* Call from obs_module_post_load(). Hooks the frontend event stream; the dock itself is created on
 * OBS_FRONTEND_EVENT_FINISHED_LOADING (when Qt and the main window exist). Harmless with no frontend. */
void recur_dock_register(void);

/* Call from obs_module_unload(): lets the game controller's SDL go if OBS_FRONTEND_EVENT_EXIT never came. */
void recur_dock_unload(void);

/* Shows and raises the Recur dock. UI thread only; a no-op without a frontend or dock. */
void recur_dock_show(void);

/* Defined by the source module (recur_source.c), set by recur_dock_register(): lets the Properties
 * button open the dock while the source module still runs without it (host test). */
extern void (*rc_dock_show_hook)(void);

#ifdef __cplusplus
}
#endif
