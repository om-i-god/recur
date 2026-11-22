/* Recur — OBS source: compiles the assembled patch effect and renders, once per frame,
 * generate -> feedback (ping-pong RGBA16F) -> output at the internal resolution. */
#include <obs-module.h>
#include <graphics/graphics.h>
#include <util/platform.h>
#include <util/bmem.h>
#include <util/dstr.h>
#include <util/threading.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "core/rc_annot.h"
#include "core/rc_controls.h"
#include "core/rc_patch.h"
#include "core/rc_str.h"

#define T_(s) obs_module_text(s)
#define RC_DEFAULT_PATCH "default.glsl"
#define RC_RES_CANVAS 0
#define RC_RES_CUSTOM -1
#define RC_COMPILE_REST_S 0.3 /* an edited `code` compiles once it has rested this long */
#define RC_ERROR_REFRESH_S 0.6 /* a changed error text refreshes the panel after the code rests this long */
#define RC_MAX_SIZE 4096       /* custom resolution cap */
#define RC_UI_WAIT_NS 30000000000ULL /* no UI task has ever run this long after one was queued: no handler */

/* UI task health, shared by all Recur sources: a host without a UI task handler (libobs logs an error
 * and leaks each task) is detected once; settings writes are then skipped until a task does run. */
static volatile long rc_ui_ran, rc_ui_missing;

/* Shared by a source and one queued settings task: set once the task has written its values. Each
 * holder drops its reference; the last frees it, so neither outliving the other matters. */
typedef struct rc_token {
	volatile long refs, done;
} rc_token;

static rc_token *rc_token_new(void)
{
	rc_token *t = bzalloc(sizeof(*t));
	t->refs = 2;
	return t;
}

static void rc_token_release(rc_token *t)
{
	if (t && os_atomic_dec_long(&t->refs) == 0)
		bfree(t);
}

typedef struct recur_source {
	obs_source_t *self;
	rc_patch_parts parts; /* contents of the data/patch effect files (malloc'd) */

	/* written by update inside the graphics context, read by render */
	gs_effect_t *effect; /* last good effect */
	rc_uniform_list *ulist; /* the uniforms of `effect` */
	float uval[RC_MAX_UNIFORMS][3];
	float base[RC_C_COUNT];
	char *code_seen;  /* last code compiled (good or bad), so unchanged code is not recompiled */
	char *code_want;  /* latest code applied; an edit compiles once it rests (rc_tick) */
	char *patch_name; /* `patch` setting last applied */
	pthread_mutex_t input_mutex; /* guards input_name, input_pending, input_dirty, input_weak */
	char *input_name;
	char *input_pending; /* the input's new name after a rename, until the UI task has written it */
	struct rc_token *input_tok;
	uint64_t input_pending_ns;
	obs_weak_source_t *input_weak; /* bound in tick; an active child of this source while bound */
	int input_dirty;
	char *input_refused; /* tick thread: input name refused as a cycle, logged once */
	float alpha, alpha_threshold, alpha_softness;

	/* Settings are written on the UI thread only (rc_queue_settings): obs_data has no lock and the
	 * properties view writes `code` there on every keystroke. Until written, the source keeps its own. */
	pthread_mutex_t state_mutex; /* guards err_now, code_pending */
	char *err_now;               /* current error, "" when none; the properties panel shows it */
	char *code_pending;          /* a loaded patch's text, until the UI task has written it to `code` */
	struct rc_token *code_tok;
	uint64_t code_pending_ns;

	/* properties refresh (update + tick, video thread) */
	unsigned long long layout_sig; /* patch uniforms, patch name, error yes/no */
	char *err_shown;               /* the error as the panel last showed it */
	double code_time;              /* source time of the last code change */
	int res, res_w, res_h;
	volatile int width, height; /* internal resolution */

	/* graphics thread (tick + render) */
	double time, pending_dt, input_lookup_time;
	unsigned tick_seq, stepped_seq;
	double frame_no; /* a float counter would stall at 2^24 */
	float last_dt;
	gs_texrender_t *gen_tr, *in_tr, *fb[2];
	int fb_read; /* fb[fb_read] holds the latest feedback result */
	int tw, th;  /* size the texrenders were made for */
} recur_source;

/* ------------------------------------------------------------------------------------------- helpers */

static char *rc_module_read(const char *rel)
{
	char *path = obs_module_file(rel);
	char *text = path ? rc_read_file(path) : NULL;
	bfree(path);
	return text;
}

static int rc_patch_name_ok(const char *name)
{
	return name && *name && !strchr(name, '/') && !strchr(name, '\\') && !strstr(name, "..");
}

static void rc_compute_size(recur_source *f)
{
	int w = 1280, h = 720;
	switch (f->res) {
	case 540: w = 960; h = 540; break;
	case 1080: w = 1920; h = 1080; break;
	case RC_RES_CANVAS: {
		struct obs_video_info ovi;
		if (obs_get_video_info(&ovi) && ovi.base_width && ovi.base_height) {
			w = (int)ovi.base_width;
			h = (int)ovi.base_height;
		}
		break;
	}
	case RC_RES_CUSTOM:
		w = f->res_w < 16 ? 16 : f->res_w > RC_MAX_SIZE ? RC_MAX_SIZE : f->res_w;
		h = f->res_h < 16 ? 16 : f->res_h > RC_MAX_SIZE ? RC_MAX_SIZE : f->res_h;
		break;
	default: break; /* 720 */
	}
	f->width = w;
	f->height = h;
}

static void set_f(gs_effect_t *e, const char *name, float v)
{
	gs_eparam_t *p = gs_effect_get_param_by_name(e, name);
	if (p)
		gs_effect_set_float(p, v);
}

static void set_tex(gs_effect_t *e, const char *name, gs_texture_t *t)
{
	gs_eparam_t *p = gs_effect_get_param_by_name(e, name);
	if (p)
		gs_effect_set_texture(p, t);
}

/* ------------------------------------------------------------------------------------------- compile */

static void rc_trim_end(char *s)
{
	size_t n = strlen(s);
	while (n && (s[n - 1] == '\n' || s[n - 1] == '\r' || s[n - 1] == ' '))
		s[--n] = 0;
}

/* Builds the effect for `code`. Returns it with *ul_out (bmem) set, or NULL with *err_out (bmem) set. */
static gs_effect_t *rc_build(recur_source *f, const char *code, rc_uniform_list **ul_out, char **err_out)
{
	rc_uniform_list *ul = bzalloc(sizeof(*ul));
	char *mapped = NULL;
	gs_effect_t *e = NULL;
	if (rc_annot_parse(code, ul) != 0) {
		mapped = bstrdup(ul->error);
	} else {
		rc_patch_info info;
		char *text = rc_patch_assemble(code, &f->parts, &info);
		if (!text) {
			mapped = bstrdup("could not assemble the patch (missing data/patch files?)");
		} else {
			char *err = NULL;
			/* no file name: libobs caches named effects and never frees them, and every edit recompiles */
			obs_enter_graphics();
			e = gs_effect_create(text, NULL, &err);
			obs_leave_graphics();
			if (!e) {
				blog(LOG_WARNING, "[recur] raw effect error:\n%s", err && *err ? err : "(none given)");
				char *m = rc_patch_map_error(&info, err && *err ? err : "unknown effect error");
				mapped = bstrdup(m ? m : "unknown effect error");
				free(m);
			}
			bfree(err);
			free(text);
		}
	}
	/* the parser can drop trailing code without an error; a patch without all three passes is broken */
	static const char *const techs[] = {"Generate", "Feedback", "Output"};
	for (size_t i = 0; e && i < sizeof(techs) / sizeof(techs[0]); i++) {
		if (!gs_effect_get_technique(e, techs[i])) {
			mapped = bstrdup("the patch ends early: the effect lost its passes (check the last declaration)");
			obs_enter_graphics();
			gs_effect_destroy(e);
			obs_leave_graphics();
			e = NULL;
		}
	}
	if (e) {
		*ul_out = ul;
		*err_out = NULL;
	} else {
		bfree(ul);
		rc_trim_end(mapped);
		*ul_out = NULL;
		*err_out = mapped;
	}
	return e;
}

/* swaps in a new effect + its uniforms (inside the graphics context, which render holds) */
static void rc_install(recur_source *f, gs_effect_t *e, rc_uniform_list *ul)
{
	obs_enter_graphics();
	gs_effect_destroy(f->effect);
	f->effect = e;
	bfree(f->ulist);
	f->ulist = ul;
	obs_leave_graphics();
}

static long long rc_color_default(const rc_uniform *u)
{
	long long def = 0xFF000000LL;
	for (int c = 0; c < 3; c++) {
		float v = u->def[c] < 0 ? 0 : u->def[c] > 1 ? 1 : u->def[c];
		def |= (long long)lroundf(v * 255.0f) << (8 * c);
	}
	return def;
}

static void rc_uniform_key(struct dstr *k, const rc_uniform *u)
{
	dstr_copy(k, "u.");
	dstr_cat(k, u->name);
}

/* a settings write for the UI thread; NULL fields are left as they are */
typedef struct {
	obs_weak_source_t *weak;
	char *code, *err, *input;
	rc_uniform_list *defs; /* the patch uniforms' annotation defaults, for the panel */
	rc_token *tok;         /* marked done once written, or NULL */
} rc_settings_task;

static void rc_settings_task_run(void *param)
{
	rc_settings_task *t = param;
	obs_source_t *s = obs_weak_source_get_source(t->weak);
	os_atomic_set_long(&rc_ui_ran, 1);
	if (s) {
		/* no access to the source's own state here: OBS runs a task queued on the UI thread in place,
		 * which includes create, before libobs has stored the source's data; the token tells it */
		obs_data_t *st = obs_source_get_settings(s);
		struct dstr k = {0};
		for (int i = 0; t->defs && i < t->defs->count; i++) {
			const rc_uniform *u = &t->defs->u[i];
			rc_uniform_key(&k, u);
			if (u->type == RC_U_BOOL)
				obs_data_set_default_bool(st, k.array, u->def[0] != 0.0f);
			else if (u->type == RC_U_COLOR)
				obs_data_set_default_int(st, k.array, rc_color_default(u));
			else
				obs_data_set_default_double(st, k.array, u->def[0]);
		}
		dstr_free(&k);
		if (t->err)
			obs_data_set_string(st, "last_error", t->err);
		if (t->code)
			obs_data_set_string(st, "code", t->code);
		if (t->input)
			obs_data_set_string(st, "input_source", t->input);
		obs_data_release(st);
		/* the panel shows the written text; defaults need no rebuild: a compile that adds controls
		 * rebuilds the panel after this task, which was queued first */
		if (t->code || t->input)
			obs_source_update_properties(s);
		obs_source_release(s);
	}
	if (t->tok) {
		os_atomic_set_long(&t->tok->done, 1);
		rc_token_release(t->tok);
	}
	obs_weak_source_release(t->weak);
	bfree(t->code);
	bfree(t->err);
	bfree(t->input);
	bfree(t->defs);
	bfree(t);
}

/* Queues a settings write for the UI thread. With `tok`, the task takes one reference (released here
 * when nothing is queued). */
static void rc_queue_settings(recur_source *f, const char *code, const char *err, const char *input,
			      const rc_uniform_list *defs, rc_token *tok)
{
	if (os_atomic_load_long(&rc_ui_missing) && !os_atomic_load_long(&rc_ui_ran)) {
		rc_token_release(tok);
		return;
	}
	rc_settings_task *t = bzalloc(sizeof(*t));
	t->tok = tok;
	t->weak = obs_source_get_weak_source(f->self);
	t->code = code ? bstrdup(code) : NULL;
	t->err = err ? bstrdup(err) : NULL;
	t->input = input ? bstrdup(input) : NULL;
	t->defs = defs ? bmemdup(defs, sizeof(*defs)) : NULL;
	obs_queue_task(OBS_TASK_UI, rc_settings_task_run, t, false);
}

/* drops a pending value once its task has written it (lock held by the caller) */
static void rc_settle_pending(char **pending, rc_token **tok)
{
	if (*tok && os_atomic_load_long(&(*tok)->done)) {
		bfree(*pending);
		*pending = NULL;
		rc_token_release(*tok);
		*tok = NULL;
	}
}

static void rc_set_error(recur_source *f, const char *err)
{
	pthread_mutex_lock(&f->state_mutex);
	bfree(f->err_now);
	f->err_now = bstrdup(err);
	pthread_mutex_unlock(&f->state_mutex);
	rc_queue_settings(f, NULL, err, NULL, NULL, NULL);
}

/* Code that has never compiled (saved broken work at startup): the chosen shipped patch, else the
 * default one, renders in its place so output is never blank. The user's code and error stay. */
static void rc_fallback(recur_source *f, const char *code)
{
	const char *names[2] = {f->patch_name, RC_DEFAULT_PATCH};
	for (int i = 0; i < 2 && !f->effect; i++) {
		if (!names[i] || (i == 1 && names[0] && !strcmp(names[0], RC_DEFAULT_PATCH)))
			continue;
		struct dstr rel = {0};
		dstr_printf(&rel, "patches/%s", names[i]);
		char *text = rc_module_read(rel.array);
		dstr_free(&rel);
		rc_uniform_list *ul = NULL;
		char *err = NULL;
		gs_effect_t *e = text && strcmp(text, code) != 0 ? rc_build(f, text, &ul, &err) : NULL;
		if (e) {
			rc_install(f, e, ul);
			blog(LOG_INFO, "[recur] %s stands in until the code compiles", names[i]);
		}
		bfree(err);
		free(text);
	}
}

/* Compiles `code`; on success swaps in the new effect + uniforms, on failure keeps the old ones. */
static void rc_compile(recur_source *f, const char *code)
{
	rc_uniform_list *ul = NULL;
	char *err = NULL;
	gs_effect_t *e = rc_build(f, code, &ul, &err);
	if (e) {
		rc_install(f, e, ul);
		rc_set_error(f, "");
		rc_queue_settings(f, NULL, NULL, NULL, ul, NULL);
		blog(LOG_INFO, "[recur] compiled %s", f->patch_name ? f->patch_name : "patch");
	} else {
		rc_set_error(f, err);
		blog(LOG_WARNING, "[recur] compile failed: %s", err);
		if (!f->effect)
			rc_fallback(f, code);
	}
	bfree(err);
}

/* compiles code_want if it is not what was compiled last */
static void rc_compile_wanted(recur_source *f)
{
	if (!f->code_want || (f->code_seen && !strcmp(f->code_seen, f->code_want)))
		return;
	bfree(f->code_seen);
	f->code_seen = bstrdup(f->code_want);
	rc_compile(f, f->code_want);
}

/* ------------------------------------------------------------------------------------------- settings */

static const char *rc_get_name(void *unused)
{
	(void)unused;
	return T_("Recur");
}

/* patch uniforms: values from settings, else the annotation defaults (graphics context held). No
 * settings writes here: the UI thread sets the defaults (rc_queue_settings). */
static void rc_read_uniforms(recur_source *f, obs_data_t *st)
{
	if (!f->ulist)
		return;
	struct dstr k = {0};
	for (int i = 0; i < f->ulist->count; i++) {
		const rc_uniform *u = &f->ulist->u[i];
		rc_uniform_key(&k, u);
		int set = obs_data_has_user_value(st, k.array);
		switch (u->type) {
		case RC_U_BOOL:
			f->uval[i][0] = set ? (obs_data_get_bool(st, k.array) ? 1.0f : 0.0f) : (u->def[0] != 0.0f);
			break;
		case RC_U_COLOR: {
			long long col = set ? obs_data_get_int(st, k.array) : rc_color_default(u);
			for (int c = 0; c < 3; c++)
				f->uval[i][c] = (float)((col >> (8 * c)) & 0xFF) / 255.0f;
			break;
		}
		default:
			f->uval[i][0] = set ? (float)obs_data_get_double(st, k.array) : u->def[0];
			break;
		}
	}
	dstr_free(&k);
}

static unsigned long long rc_hash(unsigned long long h, const void *p, size_t n)
{
	const unsigned char *b = p;
	for (size_t i = 0; i < n; i++)
		h = (h ^ b[i]) * 1099511628211ull;
	return h;
}

/* what the properties panel depends on beyond the static controls */
static unsigned long long rc_layout_sig(const rc_uniform_list *ul, const char *patch, int has_err)
{
	unsigned long long h = 14695981039346656037ull;
	for (int i = 0; ul && i < ul->count; i++) {
		const rc_uniform *u = &ul->u[i];
		h = rc_hash(h, u->name, strlen(u->name) + 1);
		h = rc_hash(h, u->label, strlen(u->label) + 1);
		h = rc_hash(h, u->group, strlen(u->group) + 1);
		h = rc_hash(h, &u->type, sizeof(u->type));
		h = rc_hash(h, &u->min, sizeof(u->min));
		h = rc_hash(h, &u->max, sizeof(u->max));
		h = rc_hash(h, &u->step, sizeof(u->step));
		h = rc_hash(h, &u->macro, sizeof(u->macro));
	}
	h = rc_hash(h, patch, strlen(patch) + 1);
	return rc_hash(h, &has_err, sizeof(has_err));
}

/* Rebuilds the panel when what it lays out changed: a new patch, a changed set of patch controls, or
 * entering/leaving the error state. A changed error text waits until the code rests (rc_tick), so
 * typing is not interrupted by a rebuild per keystroke. */
static void rc_panel_sync(recur_source *f)
{
	pthread_mutex_lock(&f->state_mutex);
	char *err = bstrdup(f->err_now ? f->err_now : "");
	pthread_mutex_unlock(&f->state_mutex);
	obs_enter_graphics();
	unsigned long long sig = rc_layout_sig(f->ulist, f->patch_name ? f->patch_name : "", *err != 0);
	obs_leave_graphics();
	int refresh = f->layout_sig && sig != f->layout_sig;
	f->layout_sig = sig;
	if (!f->err_shown || refresh) {
		bfree(f->err_shown);
		f->err_shown = bstrdup(err);
	}
	bfree(err);
	if (refresh)
		obs_source_update_properties(f->self);
}

/* values the render reads from settings (graphics context held) */
static void rc_read_values(recur_source *f, obs_data_t *st)
{
	obs_enter_graphics();
	for (int i = 0; i < RC_C_COUNT; i++)
		f->base[i] = (float)obs_data_get_double(st, rc_control_def_get((rc_control_id)i)->key);
	rc_read_uniforms(f, st);
	f->alpha = obs_data_get_bool(st, "alpha") ? 1.0f : 0.0f;
	f->alpha_threshold = (float)obs_data_get_double(st, "alpha_threshold");
	f->alpha_softness = (float)obs_data_get_double(st, "alpha_softness");
	f->res = (int)obs_data_get_int(st, "res");
	f->res_w = (int)obs_data_get_int(st, "res_w");
	f->res_h = (int)obs_data_get_int(st, "res_h");
	rc_compute_size(f);
	obs_leave_graphics();
}

/* Runs on the video thread (OBS defers video sources' updates to the tick) and once from create. It
 * only reads settings; every write goes through rc_queue_settings. */
static void rc_update(void *data, obs_data_t *st)
{
	recur_source *f = data;

	/* a newly chosen shipped patch replaces the code; empty code loads the chosen patch */
	const char *patch = obs_data_get_string(st, "patch");
	if (!rc_patch_name_ok(patch))
		patch = RC_DEFAULT_PATCH;
	int patch_changed = f->patch_name && strcmp(f->patch_name, patch) != 0;
	pthread_mutex_lock(&f->state_mutex);
	rc_settle_pending(&f->code_pending, &f->code_tok);
	char *code = f->code_pending ? bstrdup(f->code_pending) : NULL; /* not in settings yet */
	pthread_mutex_unlock(&f->state_mutex);
	int load = patch_changed || (!code && !*obs_data_get_string(st, "code"));
	bfree(f->patch_name);
	f->patch_name = bstrdup(patch);
	if (load) {
		struct dstr rel = {0};
		dstr_printf(&rel, "patches/%s", patch);
		char *text = rc_module_read(rel.array);
		if (text) {
			bfree(code);
			code = bstrdup(text);
			rc_token *tok = rc_token_new();
			pthread_mutex_lock(&f->state_mutex);
			bfree(f->code_pending);
			rc_token_release(f->code_tok);
			f->code_pending = bstrdup(text);
			f->code_tok = tok;
			f->code_pending_ns = os_gettime_ns();
			pthread_mutex_unlock(&f->state_mutex);
			rc_queue_settings(f, text, NULL, NULL, NULL, tok);
		} else {
			blog(LOG_WARNING, "[recur] could not read %s", rel.array);
		}
		free(text);
		dstr_free(&rel);
	}
	if (!code)
		code = bstrdup(obs_data_get_string(st, "code"));
	if (!f->code_want || strcmp(f->code_want, code) != 0) {
		bfree(f->code_want);
		f->code_want = code;
		code = NULL;
		f->code_time = f->time;
	}
	bfree(code);
	/* the first load and a patch load compile now; an edit compiles once it rests (rc_tick) */
	if (load || !f->code_seen)
		rc_compile_wanted(f);

	rc_read_values(f, st);

	pthread_mutex_lock(&f->input_mutex);
	rc_settle_pending(&f->input_pending, &f->input_tok);
	const char *in = f->input_pending ? f->input_pending : obs_data_get_string(st, "input_source");
	if (!f->input_name || strcmp(f->input_name, in) != 0) {
		bfree(f->input_name);
		f->input_name = bstrdup(in);
		f->input_dirty = 1;
	}
	pthread_mutex_unlock(&f->input_mutex);

	rc_panel_sync(f);
}

static void rc_defaults(obs_data_t *st)
{
	obs_data_set_default_string(st, "patch", RC_DEFAULT_PATCH);
	obs_data_set_default_string(st, "code", "");
	obs_data_set_default_int(st, "res", 720);
	obs_data_set_default_int(st, "res_w", 1280);
	obs_data_set_default_int(st, "res_h", 720);
	obs_data_set_default_string(st, "input_source", "");
	obs_data_set_default_string(st, "last_error", "");
	obs_data_set_default_bool(st, "alpha", false);
	obs_data_set_default_double(st, "alpha_threshold", 0.1);
	obs_data_set_default_double(st, "alpha_softness", 0.2);
	for (int i = 0; i < RC_C_COUNT; i++) {
		const rc_control_def *d = rc_control_def_get((rc_control_id)i);
		obs_data_set_default_double(st, d->key, d->def);
	}
}

/* ------------------------------------------------------------------------------------------- properties */

static bool rc_res_changed(obs_properties_t *props, obs_property_t *p, obs_data_t *st)
{
	(void)p;
	bool custom = obs_data_get_int(st, "res") == RC_RES_CUSTOM;
	obs_property_set_visible(obs_properties_get(props, "res_w"), custom);
	obs_property_set_visible(obs_properties_get(props, "res_h"), custom);
	return true;
}

static void rc_add_patches(obs_property_t *list)
{
	char *dir = obs_module_file("patches");
	if (!dir)
		return;
	struct dstr pat = {0};
	dstr_printf(&pat, "%s/*.glsl", dir);
	os_glob_t *g = NULL;
	if (os_glob(pat.array, 0, &g) == 0) {
		for (size_t i = 0; i < g->gl_pathc; i++) {
			if (g->gl_pathv[i].directory)
				continue;
			const char *slash = strrchr(g->gl_pathv[i].path, '/');
			const char *name = slash ? slash + 1 : g->gl_pathv[i].path;
			obs_property_list_add_string(list, name, name);
		}
		os_globfree(g);
	}
	dstr_free(&pat);
	bfree(dir);
}

static bool rc_alpha_changed(obs_properties_t *props, obs_property_t *p, obs_data_t *st)
{
	(void)p;
	bool on = obs_data_get_bool(st, "alpha");
	obs_property_set_visible(obs_properties_get(props, "alpha_threshold"), on);
	obs_property_set_visible(obs_properties_get(props, "alpha_softness"), on);
	return true;
}

static int rc_is_recur(obs_source_t *s)
{
	const char *id = obs_source_get_unversioned_id(s);
	return id && !strcmp(id, "recur_source");
}

static bool rc_add_input(void *list, obs_source_t *s)
{
	if (!rc_is_recur(s) && (obs_source_get_output_flags(s) & OBS_SOURCE_VIDEO)) {
		const char *name = obs_source_get_name(s);
		if (name && *name)
			obs_property_list_add_string(list, name, name);
	}
	return true;
}

/* one group per patch @group, in declaration order */
static void rc_add_patch_controls(obs_properties_t *props, const rc_uniform_list *ul)
{
	struct dstr k = {0}, label = {0};
	for (int i = 0; i < ul->count; i++) {
		const rc_uniform *u = &ul->u[i];
		dstr_printf(&k, "pgrp_%s", u->group);
		obs_property_t *gp = obs_properties_get(props, k.array);
		obs_properties_t *grp = gp ? obs_property_group_content(gp) : NULL;
		if (!grp) {
			grp = obs_properties_create();
			obs_properties_add_group(props, k.array, u->group, OBS_GROUP_NORMAL, grp);
		}
		rc_uniform_key(&k, u);
		dstr_copy(&label, u->label[0] ? u->label : u->name);
		if (u->macro)
			dstr_catf(&label, " (Macro %d)", u->macro);
		obs_property_t *p;
		switch (u->type) {
		case RC_U_BOOL: p = obs_properties_add_bool(grp, k.array, label.array); break;
		case RC_U_COLOR: p = obs_properties_add_color(grp, k.array, label.array); break;
		case RC_U_INT:
			p = obs_properties_add_int_slider(grp, k.array, label.array, (int)lroundf(u->min),
							  (int)lroundf(u->max), u->step >= 1 ? (int)lroundf(u->step) : 1);
			break;
		default:
			p = obs_properties_add_float_slider(grp, k.array, label.array, u->min, u->max, u->step);
			break;
		}
		if (u->macro)
			obs_property_set_enabled(p, false); /* driven by its macro */
	}
	dstr_free(&k);
	dstr_free(&label);
}

static obs_properties_t *rc_properties(void *data)
{
	recur_source *f = data;
	obs_properties_t *props = obs_properties_create();
	obs_property_t *p;

	p = obs_properties_add_list(props, "patch", T_("Patch"), OBS_COMBO_TYPE_LIST, OBS_COMBO_FORMAT_STRING);
	rc_add_patches(p);

	p = obs_properties_add_list(props, "res", T_("Resolution"), OBS_COMBO_TYPE_LIST, OBS_COMBO_FORMAT_INT);
	obs_property_list_add_int(p, T_("Resolution.540"), 540);
	obs_property_list_add_int(p, T_("Resolution.720"), 720);
	obs_property_list_add_int(p, T_("Resolution.1080"), 1080);
	obs_property_list_add_int(p, T_("Resolution.Canvas"), RC_RES_CANVAS);
	obs_property_list_add_int(p, T_("Resolution.Custom"), RC_RES_CUSTOM);
	obs_property_set_modified_callback(p, rc_res_changed);
	obs_properties_add_int(props, "res_w", T_("Resolution.Width"), 16, RC_MAX_SIZE, 1);
	obs_properties_add_int(props, "res_h", T_("Resolution.Height"), 16, RC_MAX_SIZE, 1);

	p = obs_properties_add_list(props, "input_source", T_("InputSource"), OBS_COMBO_TYPE_LIST,
				    OBS_COMBO_FORMAT_STRING);
	obs_property_list_add_string(p, T_("InputSource.None"), "");
	obs_enum_sources(rc_add_input, p);
	obs_enum_scenes(rc_add_input, p); /* a scene holding this Recur is refused when bound (rc_bind_input) */

	/* core controls, one group per table group, in table order */
	obs_properties_t *grp = NULL;
	const char *grp_name = NULL;
	struct dstr k = {0};
	for (int i = 0; i < RC_C_COUNT; i++) {
		const rc_control_def *d = rc_control_def_get((rc_control_id)i);
		if (!grp_name || strcmp(grp_name, d->group) != 0) {
			grp = obs_properties_create();
			grp_name = d->group;
			dstr_printf(&k, "grp_%s", d->group);
			struct dstr lk = {0};
			dstr_printf(&lk, "Group.%s", d->group);
			obs_properties_add_group(props, k.array, T_(lk.array), OBS_GROUP_NORMAL, grp);
			dstr_free(&lk);
		}
		dstr_printf(&k, "Control.%s", d->key);
		obs_properties_add_float_slider(grp, d->key, T_(k.array), d->min, d->max, (d->max - d->min) / 200.0);
	}
	dstr_free(&k);

	/* the running effect's uniforms (swapped inside the graphics context) */
	if (f) {
		rc_uniform_list *ul = bzalloc(sizeof(*ul));
		obs_enter_graphics();
		if (f->ulist)
			*ul = *f->ulist;
		obs_leave_graphics();
		rc_add_patch_controls(props, ul);
		bfree(ul);
	}

	obs_properties_t *tg = obs_properties_create();
	p = obs_properties_add_bool(tg, "alpha", T_("Alpha"));
	obs_property_set_modified_callback(p, rc_alpha_changed);
	obs_properties_add_float_slider(tg, "alpha_threshold", T_("Alpha.Threshold"), 0.0, 1.0, 0.01);
	obs_properties_add_float_slider(tg, "alpha_softness", T_("Alpha.Softness"), 0.01, 1.0, 0.01);
	obs_properties_add_group(props, "grp_Transparency", T_("Group.Transparency"), OBS_GROUP_NORMAL, tg);

	obs_properties_add_text(props, "code", T_("Code"), OBS_TEXT_MULTILINE);

	char *err = NULL;
	if (f) {
		pthread_mutex_lock(&f->state_mutex);
		err = bstrdup(f->err_now ? f->err_now : "");
		pthread_mutex_unlock(&f->state_mutex);
	}
	p = obs_properties_add_text(props, "last_error", T_("ShaderError"), OBS_TEXT_INFO);
	obs_property_text_set_info_type(p, OBS_TEXT_INFO_ERROR);
	obs_property_set_long_description(p, err ? err : "");
	obs_property_set_visible(p, err && *err);
	bfree(err);
	return props;
}

/* ------------------------------------------------------------------------------------------- lifecycle */

static void rc_free_parts(rc_patch_parts *pp)
{
	free((char *)pp->prelude);
	free((char *)pp->def_generate);
	free((char *)pp->def_feedback);
	free((char *)pp->def_output);
	free((char *)pp->passes);
	memset(pp, 0, sizeof(*pp));
}

/* The bound input was renamed: follow it, and save the new name so a restart binds it again. */
static void rc_on_rename(void *data, calldata_t *cd)
{
	recur_source *f = data;
	obs_source_t *src = calldata_ptr(cd, "source");
	const char *nn = calldata_string(cd, "new_name"), *pn = calldata_string(cd, "prev_name");
	if (!src || !nn || !*nn || !pn || !*pn)
		return;
	pthread_mutex_lock(&f->input_mutex);
	int ours = f->input_weak && obs_weak_source_references_source(f->input_weak, src) && f->input_name &&
		   !strcmp(f->input_name, pn);
	if (ours) {
		bfree(f->input_name);
		f->input_name = bstrdup(nn); /* same source, still bound: no rebind */
		bfree(f->input_pending);
		rc_token_release(f->input_tok);
		f->input_pending = bstrdup(nn);
		f->input_tok = rc_token_new();
		f->input_pending_ns = os_gettime_ns();
	}
	rc_token *tok = ours ? f->input_tok : NULL;
	pthread_mutex_unlock(&f->input_mutex);
	if (ours)
		rc_queue_settings(f, NULL, NULL, nn, NULL, tok);
}

static void *rc_create(obs_data_t *settings, obs_source_t *source)
{
	recur_source *f = bzalloc(sizeof(*f));
	f->self = source;
	pthread_mutex_init(&f->input_mutex, NULL);
	pthread_mutex_init(&f->state_mutex, NULL);
	f->parts.prelude = rc_module_read("patch/prelude.effect");
	f->parts.def_generate = rc_module_read("patch/default_generate.effect");
	f->parts.def_feedback = rc_module_read("patch/default_feedback.effect");
	f->parts.def_output = rc_module_read("patch/default_output.effect");
	f->parts.passes = rc_module_read("patch/passes.effect");
	if (!f->parts.prelude || !f->parts.def_generate || !f->parts.def_feedback || !f->parts.def_output ||
	    !f->parts.passes)
		blog(LOG_WARNING, "[recur] missing data/patch/*.effect files");
	f->res = 720;
	rc_compute_size(f);
	rc_update(f, settings);
	signal_handler_connect(obs_get_signal_handler(), "source_rename", rc_on_rename, f);
	return f;
}

static void rc_destroy_targets(recur_source *f)
{
	gs_texrender_destroy(f->gen_tr);
	gs_texrender_destroy(f->in_tr);
	gs_texrender_destroy(f->fb[0]);
	gs_texrender_destroy(f->fb[1]);
	f->gen_tr = f->in_tr = f->fb[0] = f->fb[1] = NULL;
	f->tw = f->th = 0;
}

static void rc_destroy(void *data)
{
	recur_source *f = data;
	signal_handler_disconnect(obs_get_signal_handler(), "source_rename", rc_on_rename, f);
	obs_enter_graphics();
	rc_destroy_targets(f);
	gs_effect_destroy(f->effect);
	obs_leave_graphics();
	obs_weak_source_release(f->input_weak);
	pthread_mutex_destroy(&f->input_mutex);
	pthread_mutex_destroy(&f->state_mutex);
	rc_free_parts(&f->parts);
	bfree(f->err_shown);
	bfree(f->err_now);
	bfree(f->code_pending);
	bfree(f->code_want);
	bfree(f->input_pending);
	rc_token_release(f->code_tok);
	rc_token_release(f->input_tok);
	bfree(f->input_refused);
	bfree(f->ulist);
	bfree(f->code_seen);
	bfree(f->patch_name);
	bfree(f->input_name);
	bfree(f);
}

/* strong ref to the bound input, or NULL (a removed source counts as none) */
static obs_source_t *rc_input_get(recur_source *f)
{
	pthread_mutex_lock(&f->input_mutex);
	obs_source_t *in = obs_weak_source_get_source(f->input_weak);
	pthread_mutex_unlock(&f->input_mutex);
	if (in && obs_source_removed(in)) {
		obs_source_release(in);
		in = NULL;
	}
	return in;
}

/* Binds the named input (tick thread, outside the graphics context). The input is an active child of
 * this source, so libobs shows/activates it exactly while Recur itself is shown/active. */
static void rc_bind_input(recur_source *f)
{
	obs_source_t *cur = rc_input_get(f);
	pthread_mutex_lock(&f->input_mutex);
	/* the named source may not exist yet (scene collection load), may have been removed or re-created
	 * under the same name: look it up again, four times a second (a cheap name lookup) */
	if (!cur && f->input_name && *f->input_name && f->time - f->input_lookup_time >= 0.25)
		f->input_dirty = 1;
	int dirty = f->input_dirty;
	char *name = dirty && f->input_name ? bstrdup(f->input_name) : NULL;
	f->input_dirty = 0;
	pthread_mutex_unlock(&f->input_mutex);
	if (!dirty) {
		obs_source_release(cur);
		return;
	}
	f->input_lookup_time = f->time;

	obs_source_t *s = name && *name ? obs_get_source_by_name(name) : NULL;
	bfree(name);
	if (s && (s == f->self || rc_is_recur(s) || obs_source_removed(s))) {
		obs_source_release(s);
		s = NULL;
	}
	/* unbind the old input, then add the new one as a child and only then publish it (obs-scene order):
	 * add_active_child's recursion check walks the new input's tree, and if that tree holds this Recur
	 * an already-published input would make the walk loop through rc_enum_active forever.
	 * Race window: a show/hide of Recur between add_active_child and publishing (or between unpublishing
	 * and remove_active_child) enumerates without that child, which can leave its show/active count off
	 * by one; binds happen on the video thread, where show/hide normally run too. */
	pthread_mutex_lock(&f->input_mutex);
	obs_weak_source_t *old = f->input_weak;
	obs_source_t *old_src = obs_weak_source_get_source(old);
	f->input_weak = NULL;
	pthread_mutex_unlock(&f->input_mutex);
	if (old_src)
		obs_source_remove_active_child(f->self, old_src);
	obs_source_release(old_src);
	obs_weak_source_release(old);
	if (s && obs_source_add_active_child(f->self, s)) {
		pthread_mutex_lock(&f->input_mutex);
		f->input_weak = obs_source_get_weak_source(s);
		pthread_mutex_unlock(&f->input_mutex);
		bfree(f->input_refused);
		f->input_refused = NULL;
	} else if (s) {
		/* the input contains this Recur: left unbound; logged once per name, the retry stays quiet */
		const char *n = obs_source_get_name(s);
		if (!f->input_refused || strcmp(f->input_refused, n) != 0) {
			blog(LOG_WARNING, "[recur] input '%s' contains this Recur source; not used", n);
			bfree(f->input_refused);
			f->input_refused = bstrdup(n);
		}
	}
	obs_source_release(s);
	obs_source_release(cur);
}

static void rc_enum_active(void *data, obs_source_enum_proc_t cb, void *param)
{
	recur_source *f = data;
	/* the bound input even when removed: until it is unbound its show/active counts must stay balanced */
	pthread_mutex_lock(&f->input_mutex);
	obs_source_t *in = obs_weak_source_get_source(f->input_weak);
	pthread_mutex_unlock(&f->input_mutex);
	if (in)
		cb(f->self, in, param);
	obs_source_release(in);
}

/* A value pending this long with no UI task ever run: the host has no UI task handler. Say so once,
 * stop queuing, and let settings rule again. */
static void rc_check_ui(recur_source *f)
{
	if (os_atomic_load_long(&rc_ui_ran))
		return;
	uint64_t now = os_gettime_ns();
	pthread_mutex_lock(&f->state_mutex);
	int stale = f->code_pending && now - f->code_pending_ns > RC_UI_WAIT_NS;
	if (stale) {
		bfree(f->code_pending);
		f->code_pending = NULL;
		rc_token_release(f->code_tok);
		f->code_tok = NULL;
	}
	pthread_mutex_unlock(&f->state_mutex);
	pthread_mutex_lock(&f->input_mutex);
	if (f->input_pending && now - f->input_pending_ns > RC_UI_WAIT_NS) {
		stale = 1;
		bfree(f->input_pending);
		f->input_pending = NULL;
		rc_token_release(f->input_tok);
		f->input_tok = NULL;
	}
	pthread_mutex_unlock(&f->input_mutex);
	if (stale && !os_atomic_set_long(&rc_ui_missing, 1))
		blog(LOG_WARNING, "[recur] no UI task ran: settings are not written in this host");
}

static void rc_tick(void *data, float seconds)
{
	recur_source *f = data;
	if (f->res == RC_RES_CANVAS)
		rc_compute_size(f);
	f->time += seconds;
	f->pending_dt += seconds;
	f->tick_seq++;
	rc_bind_input(f);
	rc_check_ui(f);
	/* an edit compiles once the code has rested: a compile costs milliseconds of this thread */
	if (f->code_want && f->code_seen && strcmp(f->code_want, f->code_seen) != 0 &&
	    f->time - f->code_time >= RC_COMPILE_REST_S) {
		rc_compile_wanted(f);
		obs_data_t *st = obs_source_get_settings(f->self);
		rc_read_values(f, st);
		obs_data_release(st);
		rc_panel_sync(f);
	}
	/* a changed error text is shown once the code has rested */
	pthread_mutex_lock(&f->state_mutex);
	int changed = f->err_now && f->err_shown && strcmp(f->err_now, f->err_shown) != 0;
	char *err = changed ? bstrdup(f->err_now) : NULL;
	pthread_mutex_unlock(&f->state_mutex);
	if (changed && f->time - f->code_time >= RC_ERROR_REFRESH_S) {
		bfree(f->err_shown);
		f->err_shown = err;
		err = NULL;
		obs_source_update_properties(f->self);
	}
	bfree(err);
}

static uint32_t rc_width(void *data)
{
	return (uint32_t)((recur_source *)data)->width;
}

static uint32_t rc_height(void *data)
{
	return (uint32_t)((recur_source *)data)->height;
}

/* ------------------------------------------------------------------------------------------- render */

static void rc_clear_tr(gs_texrender_t *tr, int w, int h, float a)
{
	gs_texrender_reset(tr);
	if (gs_texrender_begin(tr, w, h)) {
		struct vec4 c;
		vec4_set(&c, 0.0f, 0.0f, 0.0f, a);
		gs_clear(GS_CLEAR_COLOR, &c, 0.0f, 0);
		gs_texrender_end(tr);
	}
}

static void rc_make_targets(recur_source *f, int w, int h)
{
	rc_destroy_targets(f);
	f->gen_tr = gs_texrender_create(GS_RGBA, GS_ZS_NONE);
	f->in_tr = gs_texrender_create(GS_RGBA, GS_ZS_NONE);
	f->fb[0] = gs_texrender_create(GS_RGBA16F, GS_ZS_NONE);
	f->fb[1] = gs_texrender_create(GS_RGBA16F, GS_ZS_NONE);
	rc_clear_tr(f->gen_tr, w, h, 1.0f);
	rc_clear_tr(f->in_tr, w, h, 0.0f);
	rc_clear_tr(f->fb[0], w, h, 1.0f);
	rc_clear_tr(f->fb[1], w, h, 1.0f);
	f->fb_read = 0;
	f->tw = w;
	f->th = h;
}

/* every value a pass reads; gs_technique_end clears them all, so this runs before each pass */
static void rc_set_uniforms(recur_source *f, gs_effect_t *e, int w, int h, gs_texture_t *prev, gs_texture_t *gen,
			    gs_texture_t *in)
{
	float dt = f->last_dt;
	rc_frame_controls fc = rc_controls_for_frame(f->base, dt);
	set_tex(e, "prevTex", prev);
	set_tex(e, "genTex", gen);
	set_tex(e, "inputTex", in);
	set_f(e, "zoom", fc.zoom);
	set_f(e, "rotate", fc.rotate);
	set_f(e, "decay", fc.decay);
	set_f(e, "hueShift", fc.hue_shift);
	set_f(e, "saturation", fc.saturation);
	set_f(e, "inputMix", fc.input_mix);
	set_f(e, "brightness", fc.brightness);
	char name[16];
	for (int i = 0; i < 8; i++) {
		snprintf(name, sizeof(name), "macro%d", i + 1);
		set_f(e, name, fc.macro[i]);
	}
	set_f(e, "iTime", (float)f->time);
	set_f(e, "iDelta", dt);
	gs_eparam_t *p = gs_effect_get_param_by_name(e, "iResolution");
	if (p) {
		struct vec2 v;
		vec2_set(&v, (float)w, (float)h);
		gs_effect_set_vec2(p, &v);
	}
	set_f(e, "iFrame", (float)f->frame_no);
	static const char *const zero[] = {"iLevel", "iBass", "iMid", "iHigh", "iOnset", "lfo1", "lfo2", "lfo3", "lfo4"};
	for (size_t i = 0; i < sizeof(zero) / sizeof(zero[0]); i++)
		set_f(e, zero[i], 0.0f);
	/* transparency is the host's job: patches never handle alpha */
	set_f(e, "rcAlpha", f->alpha);
	set_f(e, "rcAlphaThreshold", f->alpha_threshold);
	set_f(e, "rcAlphaSoftness", f->alpha_softness < 0.01f ? 0.01f : f->alpha_softness);

	if (!f->ulist)
		return;
	for (int i = 0; i < f->ulist->count; i++) {
		const rc_uniform *u = &f->ulist->u[i];
		gs_eparam_t *up = gs_effect_get_param_by_name(e, u->name);
		if (!up)
			continue;
		struct gs_effect_param_info info;
		gs_effect_get_param_info(up, &info);
		if (u->type == RC_U_COLOR) {
			struct vec3 c;
			vec3_set(&c, f->uval[i][0], f->uval[i][1], f->uval[i][2]);
			gs_effect_set_vec3(up, &c);
		} else if (u->type == RC_U_BOOL) {
			/* a `bool` takes a bool; a `float` declared @toggle takes 0 or 1 */
			if (info.type == GS_SHADER_PARAM_BOOL)
				gs_effect_set_bool(up, f->uval[i][0] != 0.0f);
			else
				gs_effect_set_float(up, f->uval[i][0] != 0.0f ? 1.0f : 0.0f);
		} else {
			float v = rc_uniform_value(u, f->uval[i][0], fc.macro);
			if (info.type == GS_SHADER_PARAM_INT)
				gs_effect_set_int(up, (int)lroundf(v));
			else
				gs_effect_set_float(up, v);
		}
	}
}

/* draws technique `tech` of e over a w x h target */
static void rc_draw(gs_effect_t *e, const char *tech, int w, int h)
{
	while (gs_effect_loop(e, tech))
		gs_draw_sprite(NULL, 0, (uint32_t)w, (uint32_t)h);
}

static void rc_pass(gs_texrender_t *tr, gs_effect_t *e, const char *tech, int w, int h)
{
	gs_texrender_reset(tr);
	if (!gs_texrender_begin(tr, w, h))
		return;
	gs_ortho(0.0f, (float)w, 0.0f, (float)h, -100.0f, 100.0f);
	rc_draw(e, tech, w, h);
	gs_texrender_end(tr);
}

/* the input source, stretched to the internal resolution, or transparent */
static void rc_render_input(recur_source *f, int w, int h)
{
	obs_source_t *in = rc_input_get(f);
	uint32_t iw = in ? obs_source_get_width(in) : 0, ih = in ? obs_source_get_height(in) : 0;
	gs_texrender_reset(f->in_tr);
	if (gs_texrender_begin(f->in_tr, w, h)) {
		struct vec4 c;
		vec4_zero(&c);
		gs_clear(GS_CLEAR_COLOR, &c, 0.0f, 0);
		if (in && iw && ih) {
			gs_ortho(0.0f, (float)iw, 0.0f, (float)ih, -100.0f, 100.0f);
			gs_blend_state_push();
			gs_enable_blending(true);
			gs_blend_function(GS_BLEND_ONE, GS_BLEND_INVSRCALPHA);
			obs_source_video_render(in);
			gs_blend_state_pop();
		}
		gs_texrender_end(f->in_tr);
	}
	obs_source_release(in);
}

static void rc_render(void *data, gs_effect_t *unused)
{
	(void)unused;
	recur_source *f = data;
	gs_effect_t *e = f->effect;
	int w = f->width, h = f->height;
	if (!e || w <= 0 || h <= 0)
		return;
	if (w != f->tw || h != f->th)
		rc_make_targets(f, w, h);

	/* one feedback step per OBS frame, however many times the source is drawn; a first draw before the
	 * first tick steps too, so it does not show the empty buffer */
	if (f->stepped_seq != f->tick_seq || f->frame_no == 0.0) {
		f->stepped_seq = f->tick_seq;
		float dt = (float)f->pending_dt;
		f->pending_dt = 0.0;
		f->last_dt = dt < 0.0f ? 0.0f : dt > 0.1f ? 0.1f : dt;

		gs_texture_t *prev = gs_texrender_get_texture(f->fb[f->fb_read]);
		int wr = 1 - f->fb_read;
		gs_blend_state_push();
		gs_enable_blending(false);
		rc_render_input(f, w, h);
		/* gen_tr is the target of Generate, so it is not bound there */
		rc_set_uniforms(f, e, w, h, prev, NULL, gs_texrender_get_texture(f->in_tr));
		rc_pass(f->gen_tr, e, "Generate", w, h);
		rc_set_uniforms(f, e, w, h, prev, gs_texrender_get_texture(f->gen_tr), gs_texrender_get_texture(f->in_tr));
		rc_pass(f->fb[wr], e, "Feedback", w, h);
		gs_blend_state_pop();
		f->fb_read = wr;
		f->frame_no += 1.0;
	}

	rc_set_uniforms(f, e, w, h, gs_texrender_get_texture(f->fb[f->fb_read]), gs_texrender_get_texture(f->gen_tr),
			gs_texrender_get_texture(f->in_tr));
	rc_draw(e, "Output", w, h);
}

struct obs_source_info recur_source_info = {
	.id = "recur_source",
	.type = OBS_SOURCE_TYPE_INPUT,
	.output_flags = OBS_SOURCE_VIDEO | OBS_SOURCE_CUSTOM_DRAW,
	.get_name = rc_get_name,
	.create = rc_create,
	.destroy = rc_destroy,
	.update = rc_update,
	.get_defaults = rc_defaults,
	.get_properties = rc_properties,
	.enum_active_sources = rc_enum_active,
	.video_tick = rc_tick,
	.video_render = rc_render,
	.get_width = rc_width,
	.get_height = rc_height,
};
