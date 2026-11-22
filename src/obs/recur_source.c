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
#define RC_ERROR_REFRESH_S 0.6 /* a changed error text refreshes the panel after the code rests this long */

typedef struct recur_source {
	obs_source_t *self;
	rc_patch_parts parts; /* contents of the data/patch effect files (malloc'd) */

	/* written by update inside the graphics context, read by render */
	gs_effect_t *effect; /* last good effect */
	rc_uniform_list *ulist; /* the uniforms of `effect` */
	float uval[RC_MAX_UNIFORMS][3];
	float base[RC_C_COUNT];
	char *code_seen;  /* last code compiled (good or bad), so unchanged code is not recompiled */
	char *patch_name; /* `patch` setting last applied */
	pthread_mutex_t input_mutex; /* guards input_name, input_dirty, input_weak */
	char *input_name;
	obs_weak_source_t *input_weak; /* bound in tick; an active child of this source while bound */
	int input_dirty;
	char *input_refused; /* tick thread: input name refused as a cycle, logged once */
	float alpha, alpha_threshold, alpha_softness;

	/* properties refresh (update + tick, video thread) */
	unsigned long long layout_sig; /* patch uniforms, patch name, error yes/no */
	char *err_shown;               /* last_error as the panel last showed it */
	char *err_now;                 /* current last_error */
	double code_time;              /* source time of the last code change */
	int res, res_w, res_h;
	volatile int width, height; /* internal resolution */

	/* graphics thread (tick + render) */
	double time, pending_dt, input_lookup_time;
	unsigned tick_seq, stepped_seq;
	float frame_no, last_dt;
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
		w = f->res_w < 16 ? 16 : f->res_w > 8192 ? 8192 : f->res_w;
		h = f->res_h < 16 ? 16 : f->res_h > 8192 ? 8192 : f->res_h;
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

/* Compiles `code`; on success swaps in the new effect + uniforms, on failure keeps the old ones.
 * Sets `last_error` in st. */
static void rc_compile(recur_source *f, obs_data_t *st, const char *code)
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
		obs_enter_graphics();
		gs_effect_destroy(f->effect);
		f->effect = e;
		bfree(f->ulist);
		f->ulist = ul;
		obs_leave_graphics();
		obs_data_set_string(st, "last_error", "");
		blog(LOG_INFO, "[recur] compiled %s", f->patch_name ? f->patch_name : "patch");
	} else {
		bfree(ul);
		rc_trim_end(mapped);
		obs_data_set_string(st, "last_error", mapped);
		blog(LOG_WARNING, "[recur] compile failed: %s", mapped);
	}
	bfree(mapped);
}

/* ------------------------------------------------------------------------------------------- settings */

static const char *rc_get_name(void *unused)
{
	(void)unused;
	return T_("Recur");
}

static void rc_uniform_key(struct dstr *k, const rc_uniform *u)
{
	dstr_copy(k, "u.");
	dstr_cat(k, u->name);
}

/* patch uniforms: defaults from the annotations, values from settings (graphics context held) */
static void rc_read_uniforms(recur_source *f, obs_data_t *st)
{
	if (!f->ulist)
		return;
	struct dstr k = {0};
	for (int i = 0; i < f->ulist->count; i++) {
		const rc_uniform *u = &f->ulist->u[i];
		rc_uniform_key(&k, u);
		switch (u->type) {
		case RC_U_BOOL:
			obs_data_set_default_bool(st, k.array, u->def[0] != 0.0f);
			f->uval[i][0] = obs_data_get_bool(st, k.array) ? 1.0f : 0.0f;
			break;
		case RC_U_COLOR: {
			long long def = 0xFF000000LL;
			for (int c = 0; c < 3; c++) {
				float v = u->def[c] < 0 ? 0 : u->def[c] > 1 ? 1 : u->def[c];
				def |= (long long)lroundf(v * 255.0f) << (8 * c);
			}
			obs_data_set_default_int(st, k.array, def);
			long long col = obs_data_get_int(st, k.array);
			for (int c = 0; c < 3; c++)
				f->uval[i][c] = (float)((col >> (8 * c)) & 0xFF) / 255.0f;
			break;
		}
		default:
			obs_data_set_default_double(st, k.array, u->def[0]);
			f->uval[i][0] = (float)obs_data_get_double(st, k.array);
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

static void rc_update(void *data, obs_data_t *st)
{
	recur_source *f = data;

	/* a newly chosen shipped patch replaces the code; empty code loads the chosen patch */
	const char *patch = obs_data_get_string(st, "patch");
	if (!rc_patch_name_ok(patch))
		patch = RC_DEFAULT_PATCH;
	int patch_changed = f->patch_name && strcmp(f->patch_name, patch) != 0;
	if (patch_changed || !*obs_data_get_string(st, "code")) {
		struct dstr rel = {0};
		dstr_printf(&rel, "patches/%s", patch);
		char *text = rc_module_read(rel.array);
		if (text)
			obs_data_set_string(st, "code", text);
		else
			blog(LOG_WARNING, "[recur] could not read %s", rel.array);
		free(text);
		dstr_free(&rel);
	}
	bfree(f->patch_name);
	f->patch_name = bstrdup(patch);

	const char *code = obs_data_get_string(st, "code");
	if (!f->code_seen || strcmp(f->code_seen, code) != 0) {
		bfree(f->code_seen);
		f->code_seen = bstrdup(code);
		f->code_time = f->time;
		rc_compile(f, st, code);
	}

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
	const char *err = obs_data_get_string(st, "last_error");
	unsigned long long sig = rc_layout_sig(f->ulist, patch, *err != 0);
	obs_leave_graphics();

	pthread_mutex_lock(&f->input_mutex);
	const char *in = obs_data_get_string(st, "input_source");
	if (!f->input_name || strcmp(f->input_name, in) != 0) {
		bfree(f->input_name);
		f->input_name = bstrdup(in);
		f->input_dirty = 1;
	}
	pthread_mutex_unlock(&f->input_mutex);

	/* a new patch, a changed set of patch controls, or entering/leaving the error state rebuilds the
	 * panel now; a changed error text waits until the code rests (rc_tick), so typing is not
	 * interrupted by a rebuild per keystroke */
	int refresh = f->layout_sig && sig != f->layout_sig;
	f->layout_sig = sig;
	bfree(f->err_now);
	f->err_now = bstrdup(err);
	if (!f->err_shown || refresh) {
		bfree(f->err_shown);
		f->err_shown = bstrdup(err);
	}
	if (refresh)
		obs_source_update_properties(f->self);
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
	obs_properties_add_int(props, "res_w", T_("Resolution.Width"), 16, 8192, 1);
	obs_properties_add_int(props, "res_h", T_("Resolution.Height"), 16, 8192, 1);

	p = obs_properties_add_list(props, "input_source", T_("InputSource"), OBS_COMBO_TYPE_LIST,
				    OBS_COMBO_FORMAT_STRING);
	obs_property_list_add_string(p, T_("InputSource.None"), "");
	obs_enum_sources(rc_add_input, p);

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

	obs_data_t *st = f ? obs_source_get_settings(f->self) : NULL;
	const char *err = st ? obs_data_get_string(st, "last_error") : "";
	p = obs_properties_add_text(props, "last_error", T_("ShaderError"), OBS_TEXT_INFO);
	obs_property_text_set_info_type(p, OBS_TEXT_INFO_ERROR);
	obs_property_set_long_description(p, err);
	obs_property_set_visible(p, err && *err);
	obs_data_release(st);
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

static void *rc_create(obs_data_t *settings, obs_source_t *source)
{
	recur_source *f = bzalloc(sizeof(*f));
	f->self = source;
	pthread_mutex_init(&f->input_mutex, NULL);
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
	obs_enter_graphics();
	rc_destroy_targets(f);
	gs_effect_destroy(f->effect);
	obs_leave_graphics();
	obs_weak_source_release(f->input_weak);
	pthread_mutex_destroy(&f->input_mutex);
	rc_free_parts(&f->parts);
	bfree(f->err_shown);
	bfree(f->err_now);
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

static void rc_tick(void *data, float seconds)
{
	recur_source *f = data;
	if (f->res == RC_RES_CANVAS)
		rc_compute_size(f);
	f->time += seconds;
	f->pending_dt += seconds;
	f->tick_seq++;
	rc_bind_input(f);
	/* a changed error text is shown once the code has rested */
	if (f->err_now && f->err_shown && strcmp(f->err_now, f->err_shown) != 0 &&
	    f->time - f->code_time >= RC_ERROR_REFRESH_S) {
		bfree(f->err_shown);
		f->err_shown = bstrdup(f->err_now);
		obs_source_update_properties(f->self);
	}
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
	set_f(e, "iFrame", f->frame_no);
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
			gs_effect_set_bool(up, f->uval[i][0] != 0.0f);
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

	/* one feedback step per OBS frame, however many times the source is drawn */
	if (f->stepped_seq != f->tick_seq) {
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
		f->frame_no += 1.0f;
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
