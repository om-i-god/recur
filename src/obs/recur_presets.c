/* Recur — preset files: discovery, load, save, delete (any thread). */
#include "obs/recur_presets.h"
#include <obs-module.h>
#include <util/bmem.h>
#include <util/dstr.h>
#include <util/platform.h>
#include <util/threading.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>

#define RC_LIST_TTL_NS 2000000000ULL

static pthread_mutex_t list_mutex = PTHREAD_MUTEX_INITIALIZER;
static recur_preset_list cache;
static uint64_t cache_ns;
static int cache_ok;

int recur_preset_id_ok(const char *id, int *user)
{
	if (!id)
		return 0;
	const char *stem;
	int u;
	if (!strncmp(id, "factory/", 8)) {
		stem = id + 8;
		u = 0;
	} else if (!strncmp(id, "user/", 5)) {
		stem = id + 5;
		u = 1;
	} else {
		return 0;
	}
	if (!*stem || *stem == '.' || strlen(stem) > 64)
		return 0;
	for (const char *p = stem; *p; p++)
		if (!(isalnum((unsigned char)*p) || *p == '-' || *p == '_' || *p == '.'))
			return 0;
	if (user)
		*user = u;
	return 1;
}

/* the file of a valid id (bmem; NULL when bad, or a factory file that does not exist) */
static char *rc_preset_path(const char *id)
{
	int user = 0;
	if (!recur_preset_id_ok(id, &user))
		return NULL;
	struct dstr rel = {0};
	dstr_printf(&rel, "presets/%s.json", strchr(id, '/') + 1);
	char *path = user ? obs_module_config_path(rel.array) : obs_module_file(rel.array);
	dstr_free(&rel);
	return path;
}

static char *rc_user_dir(void)
{
	return obs_module_config_path("presets");
}

int recur_preset_load(const char *id, rc_valueset *vals, char **patch, char **code, char **name)
{
	char *path = rc_preset_path(id);
	char *text = path ? os_quick_read_utf8_file(path) : NULL;
	int r = -1;
	if (!text) {
		blog(LOG_WARNING, "[recur] preset %s: no such preset file", id ? id : "(null)");
	} else {
		rc_preset_doc d;
		char err[256];
		if (rc_preset_parse(text, &d, err, sizeof(err)) != 0) {
			blog(LOG_WARNING, "[recur] preset %s: %s", id, err);
		} else {
			*vals = d.values;
			d.values = (rc_valueset){0};
			*patch = bstrdup(d.patch);
			*name = bstrdup(d.name);
			*code = d.code ? bstrdup(d.code) : NULL;
			rc_preset_doc_free(&d);
			r = 0;
		}
	}
	bfree(text);
	bfree(path);
	return r;
}

/* the `name` (returned) and `patch` (*patch) of a preset file, bmem; NULL when unreadable */
static char *rc_preset_file_name(const char *path, char **patch)
{
	char *text = os_quick_read_utf8_file(path);
	char *name = NULL;
	rc_preset_doc d;
	*patch = NULL;
	if (text && rc_preset_parse(text, &d, NULL, 0) == 0) {
		name = bstrdup(d.name);
		*patch = bstrdup(d.patch ? d.patch : "");
		rc_preset_doc_free(&d);
	}
	bfree(text);
	return name;
}

static int rc_entry_cmp(const void *a, const void *b)
{
	const recur_preset_entry *x = a, *y = b;
	if (x->user != y->user)
		return x->user - y->user;
	int c = astrcmpi(x->name, y->name);
	return c ? c : strcmp(x->id, y->id);
}

static void rc_scan_dir(const char *dir, int user, recur_preset_entry **items, size_t *n, size_t *cap)
{
	if (!dir)
		return;
	struct dstr pat = {0};
	dstr_printf(&pat, "%s/*.json", dir);
	os_glob_t *g = NULL;
	if (os_glob(pat.array, 0, &g) == 0) {
		for (size_t i = 0; i < g->gl_pathc; i++) {
			if (g->gl_pathv[i].directory)
				continue;
			const char *path = g->gl_pathv[i].path;
			const char *base = strrchr(path, '/') ? strrchr(path, '/') + 1 : path;
			struct dstr id = {0};
			dstr_printf(&id, "%s/%.*s", user ? "user" : "factory", (int)(strlen(base) - 5), base);
			char *patch = NULL;
			char *name = recur_preset_id_ok(id.array, NULL) ? rc_preset_file_name(path, &patch) : NULL;
			if (name) {
				if (*n == *cap) {
					*cap = *cap ? *cap * 2 : 64;
					*items = brealloc(*items, *cap * sizeof(**items));
				}
				(*items)[(*n)++] = (recur_preset_entry){bstrdup(id.array), name, patch, user};
			} else {
				bfree(patch);
				blog(LOG_WARNING, "[recur] preset file %s is not a valid preset", path);
			}
			dstr_free(&id);
		}
		os_globfree(g);
	}
	dstr_free(&pat);
}

static void rc_list_copy(const recur_preset_list *from, recur_preset_list *to)
{
	to->count = from->count;
	to->items = from->count ? bzalloc(from->count * sizeof(*to->items)) : NULL;
	for (size_t i = 0; i < from->count; i++)
		to->items[i] = (recur_preset_entry){bstrdup(from->items[i].id), bstrdup(from->items[i].name),
						    bstrdup(from->items[i].patch), from->items[i].user};
}

void recur_presets_list_free(recur_preset_list *l)
{
	for (size_t i = 0; l && i < l->count; i++) {
		bfree(l->items[i].id);
		bfree(l->items[i].name);
		bfree(l->items[i].patch);
	}
	if (l) {
		bfree(l->items);
		l->items = NULL;
		l->count = 0;
	}
}

void recur_presets_list(recur_preset_list *out)
{
	uint64_t now = os_gettime_ns();
	pthread_mutex_lock(&list_mutex);
	if (!cache_ok || now - cache_ns > RC_LIST_TTL_NS) {
		recur_presets_list_free(&cache);
		size_t cap = 0;
		char *fdir = obs_module_file("presets"), *udir = rc_user_dir();
		rc_scan_dir(fdir, 0, &cache.items, &cache.count, &cap);
		rc_scan_dir(udir, 1, &cache.items, &cache.count, &cap);
		bfree(fdir);
		bfree(udir);
		if (cache.count)
			qsort(cache.items, cache.count, sizeof(*cache.items), rc_entry_cmp);
		cache_ns = now;
		cache_ok = 1;
	}
	rc_list_copy(&cache, out);
	pthread_mutex_unlock(&list_mutex);
}

void recur_presets_unload(void)
{
	pthread_mutex_lock(&list_mutex);
	recur_presets_list_free(&cache);
	cache_ok = 0;
	pthread_mutex_unlock(&list_mutex);
}

static void rc_list_invalidate(void)
{
	pthread_mutex_lock(&list_mutex);
	cache_ok = 0;
	pthread_mutex_unlock(&list_mutex);
}

/* a stem Windows will not open as a file (con, nul, aux, prn, com1-9, lpt1-9) */
static int rc_reserved_stem(const char *s)
{
	static const char *const names[] = {"con", "nul", "aux", "prn"};
	for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++)
		if (!strcmp(s, names[i]))
			return 1;
	return (!strncmp(s, "com", 3) || !strncmp(s, "lpt", 3)) && s[3] >= '1' && s[3] <= '9' && !s[4];
}

int recur_preset_save(const char *name, const char *patch, const rc_valueset *vals, const char *code, int overwrite,
		      char *id_out, size_t idn, char *err, size_t errn)
{
	if (id_out && idn)
		id_out[0] = 0;
	if (err && errn)
		err[0] = 0;
	while (name && isspace((unsigned char)*name))
		name++;
	if (!name || !*name) {
		snprintf(err, errn, "the preset needs a name");
		return -1;
	}
	char stem[80];
	rc_preset_slug(name, stem, 56);
	if (rc_reserved_stem(stem))
		strcat(stem, "-preset");
	char id[96];
	snprintf(id, sizeof(id), "user/%s", stem);
	char *dir = rc_user_dir();
	char *path = rc_preset_path(id);
	if (!dir || !path) {
		bfree(dir);
		bfree(path);
		snprintf(err, errn, "no folder for user presets");
		return -1;
	}
	if (!overwrite && os_file_exists(path)) {
		char *other_patch = NULL;
		char *other = rc_preset_file_name(path, &other_patch);
		bfree(other_patch);
		if (other && strcmp(other, name) != 0)
			snprintf(err, errn, "\"%s\" would replace the user preset \"%s\"", name, other);
		else
			snprintf(err, errn, "a user preset named \"%s\" already exists", name);
		bfree(other);
		bfree(dir);
		bfree(path);
		return -1;
	}
	rc_preset_doc d = {0};
	d.name = (char *)name;
	d.patch = (char *)patch;
	d.code = (char *)code;
	d.values = *vals;
	char *json = rc_preset_write(&d);
	int ok = 0;
	if (json && os_mkdirs(dir) != MKDIR_ERROR)
		ok = os_quick_write_utf8_file_safe(path, json, strlen(json), false, "tmp", NULL);
	free(json);
	if (ok) {
		snprintf(id_out, idn, "%s", id);
		blog(LOG_INFO, "[recur] saved preset %s", id);
	} else {
		snprintf(err, errn, "could not write %s", path);
	}
	bfree(dir);
	bfree(path);
	rc_list_invalidate();
	return ok ? 0 : -1;
}

int recur_preset_delete(const char *id)
{
	int user = 0;
	if (!recur_preset_id_ok(id, &user) || !user)
		return 0;
	char *path = rc_preset_path(id);
	int ok = path && os_file_exists(path) && os_unlink(path) == 0;
	if (ok)
		blog(LOG_INFO, "[recur] deleted preset %s", id);
	bfree(path);
	rc_list_invalidate();
	return ok;
}
