/* recur_presets: preset files — factory ones in the module's data/presets, user ones in the module's
 * config folder (obs_module_config_path("presets")). Ids are "factory/<stem>" and "user/<stem>". */
#pragma once
#include <stddef.h>
#include "core/rc_presetio.h"

typedef struct {
	char *id, *name, *patch; /* bmem; patch = the file's `patch` (its group for controller stepping) */
	int user;
} recur_preset_entry;

typedef struct {
	recur_preset_entry *items;
	size_t count;
} recur_preset_list;

/* Factory presets, then user presets, each sorted by name. Cached; rescanned when older than 2 s or after
 * a save/delete. Thread-safe. Free with recur_presets_list_free. */
void recur_presets_list(recur_preset_list *out);
void recur_presets_list_free(recur_preset_list *l);
/* Frees the cached list (obs_module_unload). */
void recur_presets_unload(void);
/* 1 if `id` is "factory/<stem>" or "user/<stem>" with a stem of [A-Za-z0-9._-] not starting with '.' */
int recur_preset_id_ok(const char *id, int *user);
/* Loads a preset. 0 ok: *vals filled (caller frees), *patch and *name bmem, *code bmem or NULL when the
 * file embeds none. -1 when missing or invalid (logged). */
int recur_preset_load(const char *id, rc_valueset *vals, char **patch, char **code, char **name);
/* Writes user/<slug of name>.json. A file already there (the same name, or another whose slug matches)
 * is an error unless `overwrite`. 0 ok with id_out; -1 with err. Never writes outside the folder. */
int recur_preset_save(const char *name, const char *patch, const rc_valueset *vals, const char *code, int overwrite,
		      char *id_out, size_t idn, char *err, size_t errn);
/* Deletes a user preset; factory ids and bad ids are refused (0). 1 when deleted. */
int recur_preset_delete(const char *id);
