/* Recur — OBS source: compiles the assembled patch effect and renders, once per frame,
 * generate -> feedback (ping-pong RGBA16F) -> output at the internal resolution. Presets set the patch,
 * code and values: same code morphs the values, other code crossfades from a snapshot of the last frame
 * while the new patch starts from cleared buffers. The Recur dock plays it through procs (recur_state,
 * recur_save, recur_delete, recur_revert, recur_tap) and obs_source_update. Four LFOs move routed controls
 * on the render path only: modulation never writes the settings. A game controller plays it through
 * recur_pad (stick bends, SMEAR/FLASH holds: transient, after the LFOs), recur_keep, recur_freeze,
 * recur_shuffle, recur_hue_kick and recur_step. It listens to one OBS audio source (recur_listen): the
 * audio uniforms and the LOW/MID/HIGH/FLOW mod sources, which route like LFOs (recur_audio_feed plays a
 * synthetic pattern for tests).
 *
 * Threads: update, tick and render run on the video thread (create runs update on the UI thread); procs
 * run on the dock's (UI) thread. Settings are written on the UI thread only (rc_queue_settings). What the
 * render reads (effect, ulist, base, uval, targets) changes inside the graphics context; the preset
 * state and pending writes are guarded by state_mutex; morph state belongs to the video thread. */
#include <obs-module.h>
#include <graphics/graphics.h>
#include <util/platform.h>
#include <util/bmem.h>
#include <util/darray.h>
#include <util/dstr.h>
#include <util/threading.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "core/rc_annot.h"
#include "core/rc_controls.h"
#include "core/rc_lfo.h"
#include "core/rc_pad.h"
#include "core/rc_patch.h"
#include "core/rc_preset.h"
#include "core/rc_str.h"
#include "dock/rc_dock_api.h"
#include "obs/recur_listen.h"
#include "obs/recur_presets.h"

#define T_(s) obs_module_text(s)
#define RC_DEFAULT_PATCH "default.glsl"
#define RC_RES_CANVAS 0
#define RC_RES_CUSTOM -1
#define RC_COMPILE_REST_S 0.3 /* an edited `code` compiles once it has rested this long */
#define RC_ERROR_REFRESH_S 0.6 /* a changed error text refreshes the panel after the code rests this long */
#define RC_MAX_SIZE 4096       /* custom resolution cap */
#define RC_UI_WAIT_NS 30000000000ULL /* no UI task has ever run this long after one was queued: no handler */
#define RC_DEFAULT_PRESET "factory/default"
#define RC_VALUE_EPS 1e-5f /* edited: a value differs from its preset by more than this */
#define RC_TIMERS 4        /* GPU timers in flight: a result is read back RC_TIMERS renders later */
#define RC_UNDO 8          /* states replaced by preset changes, kept for the properties dialog's Cancel */

/* UI task health, shared by all Recur sources: a host without a UI task handler (libobs logs an error
 * and leaks each task) is detected once; settings writes are then skipped until a task does run. */
static volatile long rc_ui_ran, rc_ui_missing;
/* settings copies taken on the UI thread, counted: a token done at epoch e is in every copy from e on */
static volatile long rc_snap_epoch;
static volatile long rc_timer_logged; /* 1 once the timing method is logged, 2 once the CPU fallback is */

/* Shared by a source and one queued settings task: `done` is set once the task has written its values,
 * to the epoch of the first settings copy that holds them (rc_tok_done). Each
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

/* what a preset change replaced: the `preset` value then, and the patch, code and values it held */
typedef struct {
	char *seen; /* NULL = empty slot */
	char *patch, *code;
	rc_valueset vals;
	rc_uniform_list *ul; /* the uniforms `vals` were read over */
} rc_undo;

/* controller: the stick axes of recur_pad and what they bend */
enum { RC_PAD_LX, RC_PAD_LY, RC_PAD_RX, RC_PAD_RY, RC_PAD_IN };
#define RC_PAD_KEEP_LEFT 1
#define RC_PAD_KEEP_RIGHT 2
#define RC_PAD_FLASH_AMOUNT 0.6f
#define RC_PAD_SHUFFLE_S 1.0
typedef struct {
	char *patch, *id;
} rc_pad_last;

typedef struct recur_source {
	obs_source_t *self;
	rc_patch_parts parts; /* contents of the data/patch effect files (malloc'd) */

	/* written by update inside the graphics context, read by render */
	gs_effect_t *effect; /* last good effect */
	rc_uniform_list *ulist; /* the uniforms of `effect` */
	float uval[RC_MAX_UNIFORMS][3];
	float base[RC_C_COUNT];
	/* LFO params and routes, like base/uval: from the settings or a preset's values. mod_routes holds every
	 * route key (amount in v[0]), dormant ones included: a route to a uniform the patch lacks resolves to
	 * nothing until a uniform of that name returns */
	rc_lfo_params lfo_params[RC_LFO_COUNT];
	float bpm;
	rc_valueset mod_routes;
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
	double hue_phase; /* iHuePhase: Hue Shift accumulated per step, in turns, kept in 0..1 */
	rc_lfo_state lfo;           /* the LFOs' phases and the beat clock, stepped by tick on the video clock */
	float lfo_out[RC_LFO_COUNT]; /* their outputs this frame, -1..1 */
	rc_listen *listen;          /* the audio source and its analyser (own locking) */
	rc_listen_out aud;          /* what this frame hears (tick) */
	float mod_src[RC_MOD_SOURCES]; /* the routes' sources this frame: LFO 1-4 (-1..1), LOW MID HIGH FLOW (0..1) */
	gs_texrender_t *gen_tr, *in_tr, *fb[2];
	int fb_read; /* fb[fb_read] holds the latest feedback result */
	int tw, th;  /* size the texrenders were made for */

	/* presets (state_mutex): the selected preset as loaded, for recur_state/edited/save */
	char *preset_seen;       /* the `preset` value last acted on ("" = custom) */
	char *ps_id, *ps_name;   /* selected id (NULL = custom); its name (NULL = file missing) */
	char *ps_patch, *ps_code; /* its patch and code (embedded, else the patch file's text) */
	rc_valueset ps_vals;     /* its complete values (defaults filled in) */
	rc_uniform_list *ps_ul;  /* its code's uniforms */
	char *patch_pending;     /* written with code_pending (code_tok) by a preset apply */
	rc_valueset vals_pending; /* the values of that write */
	char *preset_pending;    /* a `preset` value written by the source (preset_tok) */
	struct rc_token *preset_tok;
	uint64_t preset_pending_ns;
	volatile long revert_req;
	int creating; /* create's update: a saved preset is adopted, not applied */

	/* morph (video thread): same-code preset changes glide from the live values */
	double morph_s; /* setting `morph` */
	rc_valueset morph_from, morph_to;
	double morph_t0, morph_dur;
	int morphing;
	int fresh_start; /* the next good compile is a new patch: snapshot + clear the buffers */
	rc_undo undo[RC_UNDO]; /* video thread; ring, newest at undo_next - 1 */
	int undo_next;

	/* crossfade (graphics): the last frame of the previous patch, fading out over fade_dur */
	gs_texrender_t *snap_tr, *out_tr;
	double fade_t0, fade_dur;
	volatile long snapshots; /* snapshot textures alive (recur_state) */

	/* render time (graphics), published as gpu_us: mean over the last second */
	gs_timer_t *timer[RC_TIMERS];
	gs_timer_range_t *trange[RC_TIMERS];
	int timer_live[RC_TIMERS], timer_next, timer_mode; /* mode 0 untried, 1 GPU timers, 2 CPU clock */
	int timer_zero, timer_nonzero;                     /* GPU readings of 0 / any reading above 0 */
	double gpu_acc_ms;
	int gpu_acc_n, gpu_published;
	uint64_t gpu_win_ns;
	volatile long gpu_us;
	volatile long gpu_kind; /* where gpu_us came from: 1 GPU timers, 2 the CPU clock (0 none yet) */

	/* published by each tick (state_mutex) so recur_state never enters graphics on the UI thread:
	 * the live values and the running effect's uniforms */
	unsigned ulist_gen;        /* graphics thread: bumped when ulist changes */
	int pub_ok;                /* a tick has published */
	unsigned pub_ul_gen;       /* the ulist_gen pub_ul was copied at */
	rc_uniform_list *pub_ul;   /* NULL = no effect yet */
	rc_valueset pub_live;
	rc_valueset pub_eff;       /* routed controls' modulated values */
	rc_lfo_params pub_lfo[RC_LFO_COUNT];
	float pub_lfo_out[RC_LFO_COUNT];
	double pub_lfo_cycle[RC_LFO_COUNT];
	double pub_beat, pub_t;
	float pub_bpm;

	/* tap tempo (state_mutex): recur_tap's taps; tap_ns = a tap the tick has yet to put on a bar start */
	rc_tap tap;
	uint64_t tap_ns;

	/* knob edits the source makes itself (controller keep/shuffle; state_mutex): pending until the UI
	 * task has written them, like vals_pending, but partial (core controls only, no routes) */
	rc_valueset edit_pending;
	struct rc_token *edit_tok;
	uint64_t edit_pending_ns;

	/* game controller, from the procs (state_mutex): the latest recur_pad payload and button requests */
	float pad_in[RC_PAD_IN];  /* lx, ly, rx, ry: shaped, -1..1 */
	int pad_smear, pad_flash, pad_pair;
	int pad_keep_req;         /* RC_PAD_KEEP_* bits */
	int pad_kick_req;         /* kicks not yet added */
	int pad_shuffle_req;
	rc_pad_last *pad_last;    /* the preset last picked per patch this session */
	size_t pad_nlast;
	unsigned pad_rng;
	/* video thread: bends (-1..1 per stick axis), hold envelopes, the hue kick, re-arm after keep */
	float pad_bend[RC_PAD_IN];
	float pad_smear_env, pad_flash_env;
	int pad_armed[2];         /* left, right: 0 after a keep or a preset change until the stick recentres */
	int pad_rpair;            /* the macro pair the right stick bends (follows pad_pair while at rest) */
	float hue_kick;           /* turns */
	volatile long frozen;     /* generate + feedback hold (set by recur_freeze, ended by a preset change) */

	/* simulation (graphics): the running effect's @state/@step declarations and their buffers. Each state
	 * is a ping-pong pair; sim_read[i] holds its latest value. The buffers follow the declarations and the
	 * size (sim_ok once they match), are cleared on a resize or fresh start and kept across edits and
	 * presets that leave the declarations alone. */
	rc_sim_decl sim;
	gs_texrender_t *sim_tr[RC_SIM_MAX_STATES][2];
	int sim_read[RC_SIM_MAX_STATES];
	int sim_w[RC_SIM_MAX_STATES], sim_h[RC_SIM_MAX_STATES], sim_full[RC_SIM_MAX_STATES];
	int sim_n;         /* states the buffers were made for */
	int sim_ok;        /* the buffers match `sim` at the current size: states may be bound */
	int sim_clear;     /* clear the buffers before the next tick */
	int sim_istep;     /* iStep of the pass being drawn */
	int sim_mod_cached; /* the step passes of a frame share one set of modulated values */
	float sim_mb[RC_C_COUNT], sim_mu[RC_MAX_UNIFORMS];
	double sim_acc;    /* source time not yet ticked */
	float sim_seed;    /* iSeed */
	double forced_dt;  /* RECUR_SIM_DT (host tests): every step takes this frame time; 0 = real time */
	volatile long sim_ticks, sim_frames, sim_states; /* since the last clear (recur_state) */
	/* settings, as the video thread sees them. OBS runs a video source's update on its video thread while
	 * the UI thread writes the same settings (the dock, presets, the properties dialog's Cancel), and libobs
	 * has no lock for them: walking them there while an item is freed aborted OBS. So the video thread never
	 * reads them: its update asks the UI thread for a copy (snap_queued) and the next tick applies it. */
	obs_data_t *snap_next;   /* state_mutex: the latest copy, not applied yet */
	long snap_next_epoch;
	obs_data_t *snap_cur;    /* video thread: the copy last applied */
	long settle_epoch;       /* the epoch of the settings being applied: tokens done by then count */
	volatile long snap_queued;
	uint64_t snap_queued_ns;
	/* published by tick (state_mutex) */
	rc_valueset pub_bend;
	float pub_kick;
	int pub_pair;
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

/* 1 when `code` is the shipped text of patch `name` (unedited) */
static int rc_is_patch_text(const char *name, const char *code)
{
	if (!rc_patch_name_ok(name))
		return 0;
	struct dstr rel = {0};
	dstr_printf(&rel, "patches/%s", name);
	char *text = rc_module_read(rel.array);
	dstr_free(&rel);
	int same = text && !strcmp(text, code);
	free(text);
	return same;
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

/* iSeed: 0..1, new at every fresh start */
static float rc_sim_seed(void)
{
	uint64_t x = os_gettime_ns() * 0x9E3779B97F4A7C15ULL;
	x ^= x >> 29;
	return (float)((x >> 40) & 0xFFFFFF) / 16777216.0f;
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
static gs_effect_t *rc_build(recur_source *f, const char *code, rc_uniform_list **ul_out, rc_sim_decl **sim_out,
			    char **err_out)
{
	rc_uniform_list *ul = bzalloc(sizeof(*ul));
	rc_sim_decl *sim = bzalloc(sizeof(*sim));
	char *mapped = NULL;
	gs_effect_t *e = NULL;
	if (rc_annot_parse(code, ul) != 0) {
		mapped = bstrdup(ul->error);
	} else {
		rc_patch_info info;
		char *text = rc_patch_assemble(code, &f->parts, &info);
		*sim = info.sim;
		if (!text && info.sim_failed) {
			mapped = bstrdup(info.sim.error); /* a bad @state/@step/@scatter line, on its user line */
		} else if (!text) {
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
	for (int k = 0; e && k < sim->nsteps; k++) {
		char tech[16];
		snprintf(tech, sizeof(tech), "Step%d", k);
		if (!gs_effect_get_technique(e, tech)) {
			mapped = bstrdup("the patch ends early: the effect lost its simulation steps");
			obs_enter_graphics();
			gs_effect_destroy(e);
			obs_leave_graphics();
			e = NULL;
		}
	}
	if (e) {
		*ul_out = ul;
		*sim_out = sim;
		*err_out = NULL;
	} else {
		bfree(ul);
		bfree(sim);
		*sim_out = NULL;
		rc_trim_end(mapped);
		*ul_out = NULL;
		*err_out = mapped;
	}
	return e;
}

/* swaps in a new effect + its uniforms and simulation declarations (inside the graphics context, which
 * render holds). Takes ul and sim. The state buffers are matched to the declarations at the next render;
 * until then no state is bound. */
static void rc_install(recur_source *f, gs_effect_t *e, rc_uniform_list *ul, rc_sim_decl *sim)
{
	obs_enter_graphics();
	gs_effect_destroy(f->effect);
	f->effect = e;
	bfree(f->ulist);
	f->ulist = ul;
	f->ulist_gen++;
	f->sim = *sim;
	f->sim_ok = 0;
	os_atomic_set_long(&f->sim_states, sim->nstates);
	obs_leave_graphics();
	bfree(sim);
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

/* ------------------------------------------------------------------------------------------- values */
/* Value sets carry every control by its settings key: the core table's keys (macros included) and
 * "u.<name>" for patch uniforms that no macro drives (a macro-bound uniform follows its macro). */

static const rc_uniform *rc_ufind(const rc_uniform_list *ul, const char *key)
{
	if (!ul || strncmp(key, "u.", 2) != 0)
		return NULL;
	for (int i = 0; i < ul->count; i++)
		if (!strcmp(ul->u[i].name, key + 2))
			return &ul->u[i];
	return NULL;
}

static int rc_core_index(const char *key)
{
	for (int i = 0; i < RC_C_COUNT; i++)
		if (!strcmp(rc_control_def_get((rc_control_id)i)->key, key))
			return i;
	return -1;
}

static rc_lerp_kind rc_ukind(const rc_uniform *u)
{
	return u->type == RC_U_INT || u->type == RC_U_BOOL ? RC_LERP_STEP : RC_LERP_FLOAT;
}

/* NaN-safe: NaN clamps to lo (a NaN in the feedback buffer would poison every later frame) */
static float rc_clampf(float v, float lo, float hi)
{
	return !(v >= lo) ? lo : v > hi ? hi : v;
}

/* a colour channel as the settings store it (8 bits) */
static float rc_q8(float v)
{
	return (float)lroundf(rc_clampf(v, 0.0f, 1.0f) * 255.0f) / 255.0f;
}

static long long rc_color_int(const float *v)
{
	long long c = 0xFF000000LL;
	for (int k = 0; k < 3; k++)
		c |= (long long)lroundf(rc_clampf(v[k], 0.0f, 1.0f) * 255.0f) << (8 * k);
	return c;
}

/* Route targets: a core control (macros included) or a float/int uniform no macro drives (a macro-bound
 * uniform moves with its macro; toggles and colours are not routable). Index into base, or RC_C_COUNT +
 * the uniform's index in `ul`; -1 when `target` is no routable control of `ul`. */
static int rc_route_target(const rc_uniform_list *ul, const char *target)
{
	int c = rc_core_index(target);
	if (c >= 0)
		return c;
	if (!ul || strncmp(target, "u.", 2) != 0)
		return -1;
	for (int i = 0; i < ul->count; i++) {
		const rc_uniform *u = &ul->u[i];
		if (!strcmp(u->name, target + 2))
			return !u->macro && (u->type == RC_U_FLOAT || u->type == RC_U_INT) ? RC_C_COUNT + i : -1;
	}
	return -1;
}

static int rc_route_routable(const rc_uniform_list *ul, const char *key)
{
	const char *target;
	return rc_mod_key_parse(key, NULL, &target) && rc_route_target(ul, target) >= 0;
}

/* the route user values of the settings: those routable over `ul`, or with `all` every one (dormant too) */
static void rc_routes_from_settings(obs_data_t *st, const rc_uniform_list *ul, int all, rc_valueset *out)
{
	for (obs_data_item_t *it = obs_data_first(st); it; obs_data_item_next(&it)) {
		const char *k = obs_data_item_get_name(it);
		if (!obs_data_item_has_user_value(it) || obs_data_item_gettype(it) != OBS_DATA_NUMBER ||
		    !rc_mod_key_parse(k, NULL, NULL) || (!all && !rc_route_routable(ul, k)))
			continue;
		float v = rc_clampf((float)obs_data_item_get_double(it), -1.0f, 1.0f);
		rc_valueset_set(out, k, 1, &v, RC_LERP_FLOAT);
	}
}

/* LFO param i of the key table (rc_lfo_key_get) as a value, and back (clamped; STEP keys whole) */
static float rc_lfo_param_get(const recur_source *f, int i)
{
	if (i == 0)
		return f->bpm;
	const rc_lfo_params *p = &f->lfo_params[(i - 1) / RC_LK_FIELDS];
	switch ((i - 1) % RC_LK_FIELDS) {
	case RC_LK_SHAPE: return (float)p->shape;
	case RC_LK_RATE: return p->rate_hz;
	case RC_LK_SYNC: return (float)p->sync;
	case RC_LK_DIV: return (float)p->div;
	default: return p->phase;
	}
}

static float rc_lfo_key_clamp(const rc_lfo_key *lk, float v)
{
	v = rc_clampf(isfinite(v) ? v : lk->def, lk->min, lk->max);
	return lk->step ? (float)lroundf(v) : v;
}

static void rc_lfo_param_set(recur_source *f, int i, float v)
{
	const rc_lfo_key *lk = rc_lfo_key_get(i);
	if (!lk)
		return;
	v = rc_lfo_key_clamp(lk, v);
	if (i == 0) {
		f->bpm = v;
		return;
	}
	rc_lfo_params *p = &f->lfo_params[(i - 1) / RC_LK_FIELDS];
	switch ((i - 1) % RC_LK_FIELDS) {
	case RC_LK_SHAPE: p->shape = (int)v; break;
	case RC_LK_RATE: p->rate_hz = v; break;
	case RC_LK_SYNC: p->sync = (int)v; break;
	case RC_LK_DIV: p->div = (int)v; break;
	default: p->phase = v; break;
	}
}

/* settings -> values (core controls + `ul`'s uniforms; unset uniforms take their annotation default; the
 * LFO params; the routes routable over `ul`) */
static void rc_values_from_settings(obs_data_t *st, const rc_uniform_list *ul, rc_valueset *out)
{
	for (int i = 0; i < RC_C_COUNT; i++) {
		const rc_control_def *d = rc_control_def_get((rc_control_id)i);
		float v = (float)obs_data_get_double(st, d->key);
		rc_valueset_set(out, d->key, 1, &v, RC_LERP_FLOAT);
	}
	struct dstr k = {0};
	for (int i = 0; ul && i < ul->count; i++) {
		const rc_uniform *u = &ul->u[i];
		if (u->macro)
			continue;
		rc_uniform_key(&k, u);
		int set = obs_data_has_user_value(st, k.array);
		float v[3] = {0, 0, 0};
		if (u->type == RC_U_COLOR) {
			long long col = set ? obs_data_get_int(st, k.array) : rc_color_default(u);
			for (int c = 0; c < 3; c++)
				v[c] = (float)((col >> (8 * c)) & 0xFF) / 255.0f;
			rc_valueset_set(out, k.array, 3, v, RC_LERP_FLOAT);
			continue;
		}
		if (u->type == RC_U_BOOL)
			v[0] = set ? (obs_data_get_bool(st, k.array) ? 1.0f : 0.0f) : (u->def[0] != 0.0f);
		else
			v[0] = set ? (float)obs_data_get_double(st, k.array) : u->def[0];
		rc_valueset_set(out, k.array, 1, v, rc_ukind(u));
	}
	dstr_free(&k);
	for (int i = 0; i < RC_LFO_KEYS; i++) {
		const rc_lfo_key *lk = rc_lfo_key_get(i);
		float v = (float)obs_data_get_double(st, lk->key);
		rc_valueset_set(out, lk->key, 1, &v, lk->step ? RC_LERP_STEP : RC_LERP_FLOAT);
	}
	rc_routes_from_settings(st, ul, 0, out);
}

/* values -> settings user values (`ul` gives the uniforms' kinds) */
static void rc_values_to_data(const rc_valueset *vs, const rc_uniform_list *ul, obs_data_t *d)
{
	for (size_t i = 0; i < vs->count; i++) {
		const rc_value *v = &vs->items[i];
		const rc_uniform *u = rc_ufind(ul, v->key);
		if (u && u->type == RC_U_BOOL)
			obs_data_set_bool(d, v->key, v->v[0] != 0.0f);
		else if (u && u->type == RC_U_COLOR && v->n == 3)
			obs_data_set_int(d, v->key, rc_color_int(v->v));
		else if (u || rc_core_index(v->key) >= 0 || rc_lfo_key_index(v->key) >= 0 ||
			 rc_mod_key_parse(v->key, NULL, NULL))
			obs_data_set_double(d, v->key, v->v[0]);
	}
}

/* A preset's complete values: every core control, every uniform of `ul` no macro drives and every LFO
 * param, at its default unless `doc` sets it; clamped to its range, colours 8-bit, ints whole; plus the
 * routes of `doc` whose target `ul` has (amount -1..1; no route = amount 0, so none is filled in). Keys of
 * `doc` that are no such control are ignored (logged). */
static void rc_values_target(const rc_valueset *doc, const rc_uniform_list *ul, rc_valueset *out, const char *id)
{
	for (int i = 0; i < RC_C_COUNT; i++) {
		const rc_control_def *d = rc_control_def_get((rc_control_id)i);
		const rc_value *pv = rc_valueset_get(doc, d->key);
		float v = rc_clampf(pv && pv->n == 1 ? pv->v[0] : d->def, d->min, d->max);
		rc_valueset_set(out, d->key, 1, &v, RC_LERP_FLOAT);
	}
	struct dstr k = {0};
	for (int i = 0; ul && i < ul->count; i++) {
		const rc_uniform *u = &ul->u[i];
		if (u->macro)
			continue;
		rc_uniform_key(&k, u);
		const rc_value *pv = rc_valueset_get(doc, k.array);
		float v[3];
		if (u->type == RC_U_COLOR) {
			for (int c = 0; c < 3; c++)
				v[c] = rc_q8(pv && pv->n == 3 ? pv->v[c] : u->def[c]);
			rc_valueset_set(out, k.array, 3, v, RC_LERP_FLOAT);
			continue;
		}
		v[0] = pv && pv->n == 1 && isfinite(pv->v[0]) ? pv->v[0] : u->def[0];
		if (u->type == RC_U_BOOL)
			v[0] = v[0] != 0.0f ? 1.0f : 0.0f;
		else if (u->max > u->min)
			v[0] = rc_clampf(v[0], u->min, u->max);
		if (u->type == RC_U_INT)
			v[0] = (float)lroundf(v[0]);
		rc_valueset_set(out, k.array, 1, v, rc_ukind(u));
	}
	dstr_free(&k);
	for (int i = 0; i < RC_LFO_KEYS; i++) {
		const rc_lfo_key *lk = rc_lfo_key_get(i);
		const rc_value *pv = rc_valueset_get(doc, lk->key);
		float v = rc_lfo_key_clamp(lk, pv && pv->n == 1 ? pv->v[0] : lk->def);
		rc_valueset_set(out, lk->key, 1, &v, lk->step ? RC_LERP_STEP : RC_LERP_FLOAT);
	}
	for (size_t i = 0; doc && i < doc->count; i++) {
		const rc_value *pv = &doc->items[i];
		if (pv->n != 1 || !isfinite(pv->v[0]) || !rc_route_routable(ul, pv->key))
			continue;
		float v = rc_clampf(pv->v[0], -1.0f, 1.0f);
		rc_valueset_set(out, pv->key, 1, &v, RC_LERP_FLOAT);
	}
	for (size_t i = 0; doc && i < doc->count; i++)
		if (!rc_valueset_get(out, doc->items[i].key))
			blog(LOG_INFO, "[recur] preset %s: '%s' is not a control of its patch; ignored", id,
			     doc->items[i].key);
}

/* the values the render uses now (graphics context held) */
static void rc_values_live(recur_source *f, rc_valueset *out)
{
	for (int i = 0; i < RC_C_COUNT; i++)
		rc_valueset_set(out, rc_control_def_get((rc_control_id)i)->key, 1, &f->base[i], RC_LERP_FLOAT);
	struct dstr k = {0};
	for (int i = 0; f->ulist && i < f->ulist->count; i++) {
		const rc_uniform *u = &f->ulist->u[i];
		if (u->macro)
			continue;
		rc_uniform_key(&k, u);
		rc_valueset_set(out, k.array, u->type == RC_U_COLOR ? 3 : 1, f->uval[i], rc_ukind(u));
	}
	dstr_free(&k);
	for (int i = 0; i < RC_LFO_KEYS; i++) {
		const rc_lfo_key *lk = rc_lfo_key_get(i);
		float v = rc_lfo_param_get(f, i);
		rc_valueset_set(out, lk->key, 1, &v, lk->step ? RC_LERP_STEP : RC_LERP_FLOAT);
	}
	for (size_t i = 0; i < f->mod_routes.count; i++) {
		const rc_value *r = &f->mod_routes.items[i];
		if (rc_route_routable(f->ulist, r->key))
			rc_valueset_set(out, r->key, 1, r->v, RC_LERP_FLOAT);
	}
}

/* sets what the render uses from `vs` (keys it has; graphics context held). Every caller passes a
 * complete set (a preset's values, a morph's blend), so its routes replace the render's: a route it lacks
 * is no route. */
static void rc_values_apply(recur_source *f, const rc_valueset *vs)
{
	for (int i = 0; i < RC_C_COUNT; i++) {
		const rc_value *v = rc_valueset_get(vs, rc_control_def_get((rc_control_id)i)->key);
		if (v)
			f->base[i] = v->v[0];
	}
	struct dstr k = {0};
	for (int i = 0; f->ulist && i < f->ulist->count; i++) {
		rc_uniform_key(&k, &f->ulist->u[i]);
		const rc_value *v = rc_valueset_get(vs, k.array);
		if (v)
			for (int c = 0; c < v->n && c < 3; c++)
				f->uval[i][c] = v->v[c];
	}
	dstr_free(&k);
	for (int i = 0; i < RC_LFO_KEYS; i++) {
		const rc_value *v = rc_valueset_get(vs, rc_lfo_key_get(i)->key);
		if (v)
			rc_lfo_param_set(f, i, v->v[0]);
	}
	rc_valueset_free(&f->mod_routes);
	for (size_t i = 0; i < vs->count; i++)
		if (vs->items[i].n == 1 && rc_mod_key_parse(vs->items[i].key, NULL, NULL))
			rc_valueset_set(&f->mod_routes, vs->items[i].key, 1, vs->items[i].v, RC_LERP_FLOAT);
}

static void rc_valueset_copy(const rc_valueset *from, rc_valueset *to)
{
	rc_valueset_free(to);
	for (size_t i = 0; from && i < from->count; i++)
		rc_valueset_set(to, from->items[i].key, from->items[i].n, from->items[i].v, from->items[i].kind);
}

/* `vals` (from the settings) with a preset's queued values over them. Those are a complete set whose
 * routes replace the settings' (the write clears them), so a queued set drops every route of `vals`. */
static void rc_values_overlay(rc_valueset *vals, const rc_valueset *pending)
{
	if (!pending->count)
		return;
	rc_valueset keep = {0};
	for (size_t i = 0; i < vals->count; i++)
		if (!rc_mod_key_parse(vals->items[i].key, NULL, NULL))
			rc_valueset_set(&keep, vals->items[i].key, vals->items[i].n, vals->items[i].v, vals->items[i].kind);
	for (size_t i = 0; i < pending->count; i++)
		rc_valueset_set(&keep, pending->items[i].key, pending->items[i].n, pending->items[i].v,
				pending->items[i].kind);
	rc_valueset_free(vals);
	*vals = keep;
}

/* `vals` with the source's own knob edits (keep, shuffle) over them: partial, so nothing else changes */
static void rc_edit_overlay(rc_valueset *vals, const rc_valueset *edit)
{
	for (size_t i = 0; i < edit->count; i++)
		rc_valueset_set(vals, edit->items[i].key, edit->items[i].n, edit->items[i].v, edit->items[i].kind);
}

/* a settings write for the UI thread; NULL fields are left as they are */
typedef struct {
	obs_weak_source_t *weak;
	char *code, *err, *input, *patch, *preset;
	char *audio;           /* audio_source (the hooked audio source was renamed) */
	obs_data_t *vals;      /* control values (a preset's), applied over the settings */
	int clear_routes;      /* unset every route first: a preset's routes replace the old ones */
	rc_uniform_list *defs; /* the patch uniforms' annotation defaults, for the panel */
	rc_token *tok;         /* marked done once written, or NULL */
} rc_settings_task;

static void rc_settings_task_free(rc_settings_task *t);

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
		if (t->clear_routes) {
			/* names first: unsetting while walking the items would free the one in hand */
			DARRAY(char *) gone;
			da_init(gone);
			for (obs_data_item_t *it = obs_data_first(st); it; obs_data_item_next(&it))
				if (obs_data_item_has_user_value(it) && rc_mod_key_parse(obs_data_item_get_name(it), NULL, NULL))
				{
					char *name = bstrdup(obs_data_item_get_name(it));
					da_push_back(gone, &name);
				}
			for (size_t i = 0; i < gone.num; i++) {
				obs_data_unset_user_value(st, gone.array[i]);
				bfree(gone.array[i]);
			}
			da_free(gone);
		}
		if (t->vals)
			obs_data_apply(st, t->vals);
		if (t->patch)
			obs_data_set_string(st, "patch", t->patch);
		if (t->code)
			obs_data_set_string(st, "code", t->code);
		if (t->input)
			obs_data_set_string(st, "input_source", t->input);
		if (t->audio)
			obs_data_set_string(st, "audio_source", t->audio);
		if (t->preset)
			obs_data_set_string(st, "preset", t->preset);
		obs_data_release(st);
		/* the panel shows the written text; defaults need no rebuild: a compile that adds controls
		 * rebuilds the panel after this task, which was queued first */
		if (t->code || t->input || t->preset || t->audio)
			obs_source_update_properties(s);
		obs_source_release(s);
	}
	if (t->tok) {
		os_atomic_set_long(&t->tok->done, os_atomic_load_long(&rc_snap_epoch) + 1);
		rc_token_release(t->tok);
	}
	rc_settings_task_free(t);
}

static void rc_settings_task_free(rc_settings_task *t)
{
	obs_weak_source_release(t->weak);
	bfree(t->code);
	bfree(t->err);
	bfree(t->input);
	bfree(t->audio);
	bfree(t->patch);
	bfree(t->preset);
	obs_data_release(t->vals);
	bfree(t->defs);
	bfree(t);
}

/* Queues a settings write for the UI thread. With `tok`, the task takes one reference (released here
 * when nothing is queued). */
static void rc_queue_task(recur_source *f, rc_settings_task *t)
{
	if (os_atomic_load_long(&rc_ui_missing) && !os_atomic_load_long(&rc_ui_ran)) {
		rc_token_release(t->tok);
		rc_settings_task_free(t);
		return;
	}
	t->weak = obs_source_get_weak_source(f->self);
	obs_queue_task(OBS_TASK_UI, rc_settings_task_run, t, false);
}

static void rc_queue_settings(recur_source *f, const char *code, const char *err, const char *input,
			      const rc_uniform_list *defs, rc_token *tok)
{
	rc_settings_task *t = bzalloc(sizeof(*t));
	t->tok = tok;
	t->code = code ? bstrdup(code) : NULL;
	t->err = err ? bstrdup(err) : NULL;
	t->input = input ? bstrdup(input) : NULL;
	t->defs = defs ? bmemdup(defs, sizeof(*defs)) : NULL;
	rc_queue_task(f, t);
}

/* a token's task has run and the settings being applied (of `epoch`) hold what it wrote */
static int rc_tok_done(rc_token *t, long epoch)
{
	long d = t ? os_atomic_load_long(&t->done) : 0;
	return d && d <= epoch;
}

/* drops a pending value once its task has written it (lock held by the caller) */
static void rc_settle_pending(char **pending, rc_token **tok, long epoch)
{
	if (*tok && rc_tok_done(*tok, epoch)) {
		bfree(*pending);
		*pending = NULL;
		rc_token_release(*tok);
		*tok = NULL;
	}
}

/* drops what a preset apply (or a patch load) has queued for the settings (state_mutex held) */
static void rc_drop_code_pending(recur_source *f)
{
	bfree(f->code_pending);
	f->code_pending = NULL;
	bfree(f->patch_pending);
	f->patch_pending = NULL;
	rc_valueset_free(&f->vals_pending);
	rc_token_release(f->code_tok);
	f->code_tok = NULL;
}

/* drops the source's own pending knob edits (state_mutex held) */
static void rc_drop_edit_pending(recur_source *f)
{
	rc_valueset_free(&f->edit_pending);
	rc_token_release(f->edit_tok);
	f->edit_tok = NULL;
}

/* settles the pending writes whose tasks have run (state_mutex held) */
static void rc_settle_all(recur_source *f)
{
	if (f->code_tok && rc_tok_done(f->code_tok, f->settle_epoch))
		rc_drop_code_pending(f);
	if (f->edit_tok && rc_tok_done(f->edit_tok, f->settle_epoch))
		rc_drop_edit_pending(f);
	rc_settle_pending(&f->preset_pending, &f->preset_tok, f->settle_epoch);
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
		rc_sim_decl *sim = NULL;
		char *err = NULL;
		gs_effect_t *e = text && strcmp(text, code) != 0 ? rc_build(f, text, &ul, &sim, &err) : NULL;
		if (e) {
			rc_install(f, e, ul, sim);
			blog(LOG_INFO, "[recur] %s stands in until the code compiles", names[i]);
		}
		bfree(err);
		free(text);
	}
}

static void rc_fresh_start(recur_source *f);
static void rc_modulated(const recur_source *f, float mb[RC_C_COUNT], float mu[RC_MAX_UNIFORMS], unsigned char *routed);
static void rc_timers_destroy(recur_source *f);

/* Compiles `code`; on success swaps in the new effect + uniforms, on failure keeps the old ones. */
static void rc_compile(recur_source *f, const char *code)
{
	rc_uniform_list *ul = NULL;
	rc_sim_decl *sim = NULL;
	char *err = NULL;
	gs_effect_t *e = rc_build(f, code, &ul, &sim, &err);
	int fresh = f->fresh_start;
	f->fresh_start = 0;
	if (e) {
		if (fresh)
			rc_fresh_start(f); /* while the previous patch is still installed */
		rc_install(f, e, ul, sim);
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
	for (int i = 0; i < RC_LFO_KEYS; i++)
		rc_lfo_param_set(f, i, (float)obs_data_get_double(st, rc_lfo_key_get(i)->key));
	rc_valueset_free(&f->mod_routes);
	rc_routes_from_settings(st, NULL, 1, &f->mod_routes);
	f->alpha = obs_data_get_bool(st, "alpha") ? 1.0f : 0.0f;
	f->alpha_threshold = (float)obs_data_get_double(st, "alpha_threshold");
	f->alpha_softness = (float)obs_data_get_double(st, "alpha_softness");
	f->res = (int)obs_data_get_int(st, "res");
	f->res_w = (int)obs_data_get_int(st, "res_w");
	f->res_h = (int)obs_data_get_int(st, "res_h");
	rc_compute_size(f);
	obs_leave_graphics();
}

/* ------------------------------------------------------------------------------------------- presets */

/* replaces the selected-preset state (state_mutex held); NULL name = its file is missing */
static void rc_preset_state_set(recur_source *f, const char *id, const char *name, const char *patch,
				const char *code, const rc_valueset *vals, const rc_uniform_list *ul)
{
	bfree(f->ps_id);
	bfree(f->ps_name);
	bfree(f->ps_patch);
	bfree(f->ps_code);
	bfree(f->ps_ul);
	f->ps_id = id ? bstrdup(id) : NULL;
	f->ps_name = name ? bstrdup(name) : NULL;
	f->ps_patch = patch ? bstrdup(patch) : NULL;
	f->ps_code = code ? bstrdup(code) : NULL;
	f->ps_ul = ul ? bmemdup(ul, sizeof(*ul)) : NULL;
	rc_valueset_copy(vals, &f->ps_vals);
}

/* The source sets its own `preset` setting (a new source's default, a plan-1 scene's "" = custom, a
 * save, a delete): pending until the UI task has written it, and not acted on as a change. */
static void rc_note_preset(recur_source *f, const char *id)
{
	rc_settings_task *t = bzalloc(sizeof(*t));
	t->preset = bstrdup(id);
	t->tok = rc_token_new();
	pthread_mutex_lock(&f->state_mutex);
	bfree(f->preset_seen);
	f->preset_seen = bstrdup(id);
	bfree(f->preset_pending);
	rc_token_release(f->preset_tok);
	f->preset_pending = bstrdup(id);
	f->preset_tok = t->tok;
	f->preset_pending_ns = os_gettime_ns();
	pthread_mutex_unlock(&f->state_mutex);
	rc_queue_task(f, t);
}

static void rc_morph_stop(recur_source *f)
{
	f->morphing = 0;
	rc_valueset_free(&f->morph_from);
	rc_valueset_free(&f->morph_to);
}

/* glides from the live values (mid-morph: the blend shown now) to `target` over `morph` seconds */
static void rc_morph_start(recur_source *f, const rc_valueset *target)
{
	rc_valueset_free(&f->morph_from);
	obs_enter_graphics();
	rc_values_live(f, &f->morph_from);
	obs_leave_graphics();
	rc_valueset_copy(target, &f->morph_to);
	f->morph_t0 = f->time;
	f->morph_dur = f->morph_s;
	f->morphing = 1;
}

/* A knob turned mid-morph (settings + pending differ from the morph target) takes its value at once. */
static void rc_morph_follow(recur_source *f, obs_data_t *st, const rc_valueset *pending, const rc_valueset *edit)
{
	rc_valueset cur = {0};
	rc_values_from_settings(st, f->ulist, &cur);
	rc_values_overlay(&cur, pending);
	rc_edit_overlay(&cur, edit);
	for (size_t i = 0; i < f->morph_to.count; i++) {
		rc_value *to = &f->morph_to.items[i];
		const rc_value *c = rc_valueset_get(&cur, to->key);
		if (!c || c->n != to->n)
			continue;
		int moved = 0;
		for (int k = 0; k < c->n; k++)
			moved |= fabsf(c->v[k] - to->v[k]) > RC_VALUE_EPS;
		if (moved) {
			memcpy(to->v, c->v, sizeof(to->v));
			rc_valueset_set(&f->morph_from, to->key, c->n, c->v, c->kind);
		}
	}
	/* a route the target lacks (added mid-morph) joins at its value */
	for (size_t i = 0; i < cur.count; i++) {
		const rc_value *c = &cur.items[i];
		if (rc_mod_key_parse(c->key, NULL, NULL) && !rc_valueset_get(&f->morph_to, c->key)) {
			rc_valueset_set(&f->morph_to, c->key, c->n, c->v, c->kind);
			rc_valueset_set(&f->morph_from, c->key, c->n, c->v, c->kind);
		}
	}
	rc_valueset_free(&cur);
}

/* ------------------------------------------------------------------------------------------- cancel */
/* OBS's properties dialog cancels by clearing the settings and replaying the ones from before it opened
 * (obs_source_reset_settings). For a `preset` changed in the dialog that replay is a change back to the
 * old id: applying that preset would replace the edits it carries. So each preset change remembers what
 * it replaced; a change back that brings exactly that patch, code and values restores them instead. */

static void rc_undo_free(rc_undo *u)
{
	bfree(u->seen);
	bfree(u->patch);
	bfree(u->code);
	bfree(u->ul);
	rc_valueset_free(&u->vals);
	memset(u, 0, sizeof(*u));
}

static void rc_undo_clear(recur_source *f)
{
	for (int i = 0; i < RC_UNDO; i++)
		rc_undo_free(&f->undo[i]);
	f->undo_next = 0;
}

/* remembers what plays now (settings + pending) before a preset change away from `seen` */
static void rc_undo_push(recur_source *f, const char *seen, obs_data_t *st)
{
	rc_undo *u = &f->undo[f->undo_next];
	f->undo_next = (f->undo_next + 1) % RC_UNDO;
	rc_undo_free(u);
	u->seen = bstrdup(seen ? seen : "");
	u->ul = bzalloc(sizeof(*u->ul));
	if (f->ulist)
		*u->ul = *f->ulist;
	rc_values_from_settings(st, u->ul, &u->vals);
	pthread_mutex_lock(&f->state_mutex);
	u->patch = bstrdup(f->patch_pending ? f->patch_pending : obs_data_get_string(st, "patch"));
	u->code = bstrdup(f->code_pending ? f->code_pending : obs_data_get_string(st, "code"));
	rc_values_overlay(&u->vals, &f->vals_pending);
	rc_edit_overlay(&u->vals, &f->edit_pending);
	pthread_mutex_unlock(&f->state_mutex);
}

/* rc_undo_push for settings the dialog's Defaults has just cleared: what plays now is the render's own
 * state (live values, the running patch and code) plus anything still pending */
static void rc_undo_push_live(recur_source *f, const char *seen)
{
	rc_undo *u = &f->undo[f->undo_next];
	f->undo_next = (f->undo_next + 1) % RC_UNDO;
	rc_undo_free(u);
	u->seen = bstrdup(seen ? seen : "");
	u->ul = bzalloc(sizeof(*u->ul));
	obs_enter_graphics();
	if (f->ulist)
		*u->ul = *f->ulist;
	rc_values_live(f, &u->vals);
	obs_leave_graphics();
	pthread_mutex_lock(&f->state_mutex);
	u->patch = bstrdup(f->patch_pending ? f->patch_pending : f->patch_name ? f->patch_name : RC_DEFAULT_PATCH);
	u->code = bstrdup(f->code_pending ? f->code_pending : f->code_want ? f->code_want : "");
	rc_values_overlay(&u->vals, &f->vals_pending);
	rc_edit_overlay(&u->vals, &f->edit_pending);
	pthread_mutex_unlock(&f->state_mutex);
}

/* a remembered state that `want` + the settings bring back exactly (newest first), or NULL */
static const rc_undo *rc_undo_match(recur_source *f, const char *want, obs_data_t *st)
{
	for (int k = 1; k <= RC_UNDO; k++) {
		const rc_undo *u = &f->undo[(f->undo_next - k + RC_UNDO) % RC_UNDO];
		if (!u->seen || strcmp(u->seen, want) != 0 || strcmp(u->patch, obs_data_get_string(st, "patch")) != 0 ||
		    strcmp(u->code, obs_data_get_string(st, "code")) != 0)
			continue;
		rc_valueset cur = {0};
		rc_values_from_settings(st, u->ul, &cur);
		int same = !rc_valueset_differs(&u->vals, &cur, RC_VALUE_EPS);
		rc_valueset_free(&cur);
		if (same)
			return u;
	}
	return NULL;
}

static int rc_preset_apply(recur_source *f, const char *id, int adopt, int instant, obs_data_t *keep);

/* ------------------------------------------------------------------------------------------- controller */

/* remembers `id` as the preset last picked for `patch` (state_mutex held) */
static void rc_pad_remember(recur_source *f, const char *patch, const char *id)
{
	if (!patch || !id)
		return;
	for (size_t i = 0; i < f->pad_nlast; i++)
		if (!strcmp(f->pad_last[i].patch, patch)) {
			bfree(f->pad_last[i].id);
			f->pad_last[i].id = bstrdup(id);
			return;
		}
	f->pad_last = brealloc(f->pad_last, (f->pad_nlast + 1) * sizeof(*f->pad_last));
	f->pad_last[f->pad_nlast++] = (rc_pad_last){bstrdup(patch), bstrdup(id)};
}

/* the preset last picked for `patch` this session (state_mutex held), or NULL */
static const char *rc_pad_recall(const recur_source *f, const char *patch)
{
	for (size_t i = 0; patch && i < f->pad_nlast; i++)
		if (!strcmp(f->pad_last[i].patch, patch))
			return f->pad_last[i].id;
	return NULL;
}

/* A preset change (video thread): the freeze ends and the bends reset; a stick still pushed bends the
 * new preset only once it has recentred. */
static void rc_pad_preset_changed(recur_source *f)
{
	os_atomic_set_long(&f->frozen, 0);
	memset(f->pad_bend, 0, sizeof(f->pad_bend));
	f->pad_smear_env = f->pad_flash_env = 0.0f;
	f->pad_armed[0] = f->pad_armed[1] = 0;
}

/* the settings write of the source's own knob edit `vals` (core controls), pending until written; a
 * morph under way takes the edited values as its target too, so it does not undo them (video thread) */
static void rc_edit_write(recur_source *f, const rc_valueset *vals)
{
	if (!vals->count)
		return;
	rc_settings_task *t = bzalloc(sizeof(*t));
	t->vals = obs_data_create();
	rc_values_to_data(vals, NULL, t->vals);
	t->tok = rc_token_new();
	pthread_mutex_lock(&f->state_mutex);
	rc_edit_overlay(&f->edit_pending, vals);
	rc_token_release(f->edit_tok); /* an older edit task runs first (UI tasks keep their order) */
	f->edit_tok = t->tok;
	f->edit_pending_ns = os_gettime_ns();
	pthread_mutex_unlock(&f->state_mutex);
	rc_queue_task(f, t);
}

/* the core control a stick axis bends: left = Rotate (x) and Zoom (y); right = the current macro pair,
 * y the first of it, x the second */
static int rc_pad_target(const recur_source *f, int ax)
{
	switch (ax) {
	case RC_PAD_LX: return RC_C_ROTATE;
	case RC_PAD_LY: return RC_C_ZOOM;
	case RC_PAD_RY: return RC_C_MACRO1 + 2 * f->pad_rpair;
	default: return RC_C_MACRO1 + 2 * f->pad_rpair + 1;
	}
}

/* 0..1 from the source's own xorshift (a zero state is nudged) */
static float rc_pad_rand(recur_source *f)
{
	unsigned x = f->pad_rng ? f->pad_rng : 0x9E3779B9u;
	x ^= x << 13;
	x ^= x >> 17;
	x ^= x << 5;
	f->pad_rng = x;
	return (float)((double)x / 4294967295.0);
}

/* SELECT: the macros the patch uses (a macro-bound uniform or code that reads it, as recur_state's
 * `used`) take random values, gliding there over 1 s; written to the settings like a knob edit */
static void rc_pad_shuffle(recur_source *f)
{
	unsigned usage = rc_core_usage(f->code_want ? f->code_want : "");
	rc_valueset target = {0}, edit = {0};
	obs_data_t *st = obs_source_get_settings(f->self);
	rc_values_from_settings(st, f->ulist, &target);
	obs_data_release(st);
	pthread_mutex_lock(&f->state_mutex);
	rc_values_overlay(&target, &f->vals_pending);
	rc_edit_overlay(&target, &f->edit_pending);
	pthread_mutex_unlock(&f->state_mutex);
	for (int m = 1; m <= 8; m++) {
		int used = (usage >> (RC_C_MACRO1 + m - 1)) & 1u;
		for (int i = 0; !used && f->ulist && i < f->ulist->count; i++)
			used = f->ulist->u[i].macro == m;
		if (!used)
			continue;
		const rc_control_def *d = rc_control_def_get((rc_control_id)(RC_C_MACRO1 + m - 1));
		float v = d->min + rc_pad_rand(f) * (d->max - d->min);
		rc_valueset_set(&target, d->key, 1, &v, RC_LERP_FLOAT);
		rc_valueset_set(&edit, d->key, 1, &v, RC_LERP_FLOAT);
	}
	if (edit.count) {
		rc_morph_start(f, &target);
		f->morph_dur = RC_PAD_SHUFFLE_S;
		rc_edit_write(f, &edit);
	}
	rc_valueset_free(&target);
	rc_valueset_free(&edit);
}

/* controller requests and envelopes, once per tick (video thread) */
static void rc_pad_step(recur_source *f, float dt)
{
	float in[RC_PAD_IN];
	pthread_mutex_lock(&f->state_mutex);
	memcpy(in, f->pad_in, sizeof(in));
	int smear = f->pad_smear, flash = f->pad_flash, pair = f->pad_pair;
	int keep = f->pad_keep_req, kicks = f->pad_kick_req, shuffle = f->pad_shuffle_req;
	f->pad_keep_req = f->pad_kick_req = f->pad_shuffle_req = 0;
	pthread_mutex_unlock(&f->state_mutex);

	/* keep: the bend becomes the knob's value, and that bend is gone in the same tick (no jump) */
	if (keep) {
		rc_valueset kept = {0};
		obs_enter_graphics();
		/* what plays now (LFOs + bends), then the same without the kept bends: the new base is chosen so
		 * the LFOs on top of it land exactly where the picture is, even where a clamp was in play */
		float before[RC_C_COUNT], after[RC_C_COUNT], mu[RC_MAX_UNIFORMS];
		rc_modulated(f, before, mu, NULL);
		int kc[4], nk = 0;
		for (int s = 0; s < 2; s++) {
			if (!(keep & (s ? RC_PAD_KEEP_RIGHT : RC_PAD_KEEP_LEFT)))
				continue;
			for (int a = 0; a < 2; a++) {
				int ax = s * 2 + a;
				if (f->pad_bend[ax] != 0.0f)
					kc[nk++] = rc_pad_target(f, ax);
				f->pad_bend[ax] = 0.0f;
			}
			f->pad_armed[s] = 0;
		}
		rc_modulated(f, after, mu, NULL);
		for (int i = 0; i < nk; i++) {
			int c = kc[i];
			const rc_control_def *d = rc_control_def_get((rc_control_id)c);
			float lfo = after[c] - f->base[c]; /* the LFOs' (clamped) part of what plays */
			f->base[c] = rc_clampf(before[c] - lfo, d->min, d->max);
			rc_valueset_set(&kept, d->key, 1, &f->base[c], RC_LERP_FLOAT);
		}
		obs_leave_graphics();
		if (f->morphing)
			for (size_t i = 0; i < kept.count; i++) {
				rc_valueset_set(&f->morph_to, kept.items[i].key, 1, kept.items[i].v, RC_LERP_FLOAT);
				rc_valueset_set(&f->morph_from, kept.items[i].key, 1, kept.items[i].v, RC_LERP_FLOAT);
			}
		rc_edit_write(f, &kept);
		rc_valueset_free(&kept);
	}
	if (shuffle)
		rc_pad_shuffle(f);

	/* the right stick's pair changes only while its bends are at rest */
	if (f->pad_bend[RC_PAD_RX] == 0.0f && f->pad_bend[RC_PAD_RY] == 0.0f)
		f->pad_rpair = pair;
	for (int s = 0; s < 2; s++)
		if (!f->pad_armed[s] && rc_pad_recentred(in[s * 2], in[s * 2 + 1]))
			f->pad_armed[s] = 1;
	for (int ax = 0; ax < RC_PAD_IN; ax++)
		f->pad_bend[ax] = rc_pad_follow(f->pad_bend[ax], f->pad_armed[ax / 2] ? in[ax] : 0.0f, dt);
	f->pad_smear_env = rc_pad_env(f->pad_smear_env, smear, dt);
	f->pad_flash_env = rc_pad_env(f->pad_flash_env, flash, dt);
	f->hue_kick = rc_pad_kick_decay(f->hue_kick, dt);
	for (int i = 0; i < kicks; i++)
		f->hue_kick = rc_pad_kick(f->hue_kick);
}

/* the undo state to a remembered state: they rule (patch, code, values), `want` is selected
 * again without applying it; other code than the running one starts as a new patch */
static void rc_undo_restore(recur_source *f, const char *want, obs_data_t *st)
{
	if (*want) {
		rc_preset_apply(f, want, 1, 0, NULL); /* adopt: the selection only */
	} else {
		pthread_mutex_lock(&f->state_mutex);
		rc_preset_state_set(f, NULL, NULL, NULL, NULL, NULL, NULL);
		pthread_mutex_unlock(&f->state_mutex);
	}
	pthread_mutex_lock(&f->state_mutex);
	rc_drop_code_pending(f);
	rc_drop_edit_pending(f);
	pthread_mutex_unlock(&f->state_mutex);
	rc_morph_stop(f);
	const char *patch = obs_data_get_string(st, "patch");
	bfree(f->patch_name);
	f->patch_name = bstrdup(rc_patch_name_ok(patch) ? patch : RC_DEFAULT_PATCH);
	const char *code = obs_data_get_string(st, "code");
	if (*code && (!f->code_want || strcmp(f->code_want, code) != 0)) {
		bfree(f->code_want);
		f->code_want = bstrdup(code);
		f->code_time = f->time;
		f->fresh_start = f->effect != NULL;
		rc_compile_wanted(f);
		f->fresh_start = 0;
	}
	rc_undo_clear(f);
	blog(LOG_INFO, "[recur] preset %s restored with its edits", *want ? want : "(custom)");
}

/* Loads preset `id` as the selected one. Unless `adopt` (a saved scene keeps its own patch, code and
 * values), writes its patch, code and values to the settings and plays them: other code compiles now as
 * a new patch (snapshot crossfade, cleared buffers); the same code morphs the values over `morph` s, or
 * at once when `instant`. With `keep` (a source created with values but no code of its own), the values
 * `keep` sets play instead of the preset's, so the preset reads as edited. A missing or invalid file keeps
 * everything and reads "(missing)". 0 ok, -1 missing. Video thread (or create). */
static int rc_preset_apply(recur_source *f, const char *id, int adopt, int instant, obs_data_t *keep)
{
	rc_valueset doc = {0};
	char *patch = NULL, *code = NULL, *name = NULL;
	int ok = recur_preset_load(id, &doc, &patch, &code, &name) == 0;
	if (ok && !code) {
		if (rc_patch_name_ok(patch)) {
			struct dstr rel = {0};
			dstr_printf(&rel, "patches/%s", patch);
			char *text = rc_module_read(rel.array);
			dstr_free(&rel);
			code = text ? bstrdup(text) : NULL;
			free(text);
		}
		if (!code) {
			blog(LOG_WARNING, "[recur] preset %s: its patch '%s' is missing", id, patch);
			ok = 0;
		}
	}
	if (!ok) {
		pthread_mutex_lock(&f->state_mutex);
		rc_preset_state_set(f, id, NULL, NULL, NULL, NULL, NULL);
		pthread_mutex_unlock(&f->state_mutex);
		rc_valueset_free(&doc);
		bfree(patch);
		bfree(code);
		bfree(name);
		return -1;
	}
	rc_uniform_list *ul = bzalloc(sizeof(*ul));
	if (rc_annot_parse(code, ul) != 0)
		ul->count = 0;
	rc_valueset target = {0};
	rc_values_target(&doc, ul, &target, id);
	rc_valueset_free(&doc);
	rc_valueset play = {0}; /* what plays: the preset's values, or the ones `keep` sets */
	rc_valueset_copy(&target, &play);
	if (keep) {
		rc_valueset given = {0};
		rc_values_from_settings(keep, ul, &given);
		for (size_t i = 0; i < given.count; i++)
			if (obs_data_has_user_value(keep, given.items[i].key))
				rc_valueset_set(&play, given.items[i].key, given.items[i].n, given.items[i].v,
						given.items[i].kind);
		rc_valueset_free(&given);
	}
	rc_settings_task *t = NULL;
	if (!adopt) {
		t = bzalloc(sizeof(*t));
		t->patch = bstrdup(patch);
		t->code = bstrdup(code);
		t->vals = obs_data_create();
		t->clear_routes = 1; /* the old preset's routes must not move the new one */
		rc_values_to_data(&play, ul, t->vals);
		/* already set, exactly; routes are written again, since the old ones are cleared first */
		for (size_t i = 0; keep && i < play.count; i++)
			if (obs_data_has_user_value(keep, play.items[i].key) && !rc_mod_key_parse(play.items[i].key, NULL, NULL))
				obs_data_erase(t->vals, play.items[i].key);
		t->tok = rc_token_new();
	}
	pthread_mutex_lock(&f->state_mutex);
	rc_preset_state_set(f, id, name, patch, code, &target, ul);
	rc_pad_remember(f, patch, id);
	if (t) {
		rc_drop_code_pending(f);
		rc_drop_edit_pending(f); /* written before this task: the preset's values replace them */
		f->code_pending = bstrdup(code);
		f->patch_pending = bstrdup(patch);
		rc_valueset_copy(&play, &f->vals_pending);
		f->code_tok = t->tok;
		f->code_pending_ns = os_gettime_ns();
	}
	pthread_mutex_unlock(&f->state_mutex);
	if (t) {
		rc_queue_task(f, t);
		rc_pad_preset_changed(f);
		int same = f->code_want && !strcmp(f->code_want, code);
		bfree(f->patch_name);
		f->patch_name = bstrdup(patch);
		if (!same) {
			bfree(f->code_want);
			f->code_want = bstrdup(code);
			f->code_time = f->time;
			rc_morph_stop(f);
			f->fresh_start = f->effect != NULL;
			rc_compile_wanted(f);
			f->fresh_start = 0;
		}
		if (!same || instant || f->morph_s <= 0.0 || !f->effect) {
			rc_morph_stop(f);
			obs_enter_graphics();
			rc_values_apply(f, &play);
			obs_leave_graphics();
		} else {
			rc_morph_start(f, &play);
		}
		blog(LOG_INFO, "[recur] preset %s", id);
	}
	rc_valueset_free(&play);
	rc_valueset_free(&target);
	bfree(ul);
	bfree(patch);
	bfree(code);
	bfree(name);
	return 0;
}

/* Runs on the video thread (OBS defers video sources' updates to the tick) and once from create. It
 * only reads settings; every write goes through rc_queue_settings. */
/* A copy of the settings with their defaults (UI thread). Objects and arrays are shared, not copied:
 * Recur keeps none. */
static obs_data_t *rc_settings_copy(obs_data_t *st)
{
	obs_data_t *d = obs_data_create();
	for (obs_data_item_t *it = obs_data_first(st); it; obs_data_item_next(&it)) {
		const char *k = obs_data_item_get_name(it);
		const int u = obs_data_item_has_user_value(it), df = obs_data_item_has_default_value(it);
		switch (obs_data_item_gettype(it)) {
		case OBS_DATA_STRING:
			if (df)
				obs_data_set_default_string(d, k, obs_data_item_get_default_string(it));
			if (u)
				obs_data_set_string(d, k, obs_data_item_get_string(it));
			break;
		case OBS_DATA_NUMBER:
			if (obs_data_item_numtype(it) == OBS_DATA_NUM_INT) {
				if (df)
					obs_data_set_default_int(d, k, obs_data_item_get_default_int(it));
				if (u)
					obs_data_set_int(d, k, obs_data_item_get_int(it));
			} else {
				if (df)
					obs_data_set_default_double(d, k, obs_data_item_get_default_double(it));
				if (u)
					obs_data_set_double(d, k, obs_data_item_get_double(it));
			}
			break;
		case OBS_DATA_BOOLEAN:
			if (df)
				obs_data_set_default_bool(d, k, obs_data_item_get_default_bool(it));
			if (u)
				obs_data_set_bool(d, k, obs_data_item_get_bool(it));
			break;
		case OBS_DATA_OBJECT: {
			obs_data_t *o = df ? obs_data_item_get_default_obj(it) : NULL;
			if (o)
				obs_data_set_default_obj(d, k, o);
			obs_data_release(o);
			o = u ? obs_data_item_get_obj(it) : NULL;
			if (o)
				obs_data_set_obj(d, k, o);
			obs_data_release(o);
			break;
		}
		case OBS_DATA_ARRAY: {
			obs_data_array_t *a = df ? obs_data_item_get_default_array(it) : NULL;
			if (a)
				obs_data_set_default_array(d, k, a);
			obs_data_array_release(a);
			a = u ? obs_data_item_get_array(it) : NULL;
			if (a)
				obs_data_set_array(d, k, a);
			obs_data_array_release(a);
			break;
		}
		default:
			break;
		}
	}
	return d;
}

/* no UI task has ever run and one waited too long: the host has no UI task handler */
static int rc_ui_gone(void)
{
	return os_atomic_load_long(&rc_ui_missing) && !os_atomic_load_long(&rc_ui_ran);
}

/* UI thread: copies the settings for the video thread's next tick */
static void rc_snap_task_run(void *param)
{
	obs_weak_source_t *w = param;
	obs_source_t *s = obs_weak_source_get_source(w);
	obs_weak_source_release(w);
	os_atomic_set_long(&rc_ui_ran, 1);
	if (!s)
		return;
	recur_source *f = obs_obj_get_data(s);
	if (f) {
		os_atomic_set_long(&f->snap_queued, 0); /* a write after this copy asks again */
		obs_data_t *st = obs_source_get_settings(s);
		obs_data_t *copy = rc_settings_copy(st);
		obs_data_release(st);
		long e = os_atomic_inc_long(&rc_snap_epoch);
		pthread_mutex_lock(&f->state_mutex);
		obs_data_release(f->snap_next);
		f->snap_next = copy;
		f->snap_next_epoch = e;
		pthread_mutex_unlock(&f->state_mutex);
	}
	obs_source_release(s);
}

static void rc_apply_settings(recur_source *f, obs_data_t *st, long epoch);

/* OBS calls this on the video thread for a running source (and on the creating thread from create).
 * The video thread does not read the settings (see snap_next): it asks the UI thread for a copy. */
static void rc_update(void *data, obs_data_t *st)
{
	recur_source *f = data;
	if (obs_in_task_thread(OBS_TASK_GRAPHICS) && !rc_ui_gone()) {
		if (!os_atomic_set_long(&f->snap_queued, 1)) {
			f->snap_queued_ns = os_gettime_ns();
			obs_queue_task(OBS_TASK_UI, rc_snap_task_run, obs_source_get_weak_source(f->self), false);
		}
		return;
	}
	rc_apply_settings(f, st, LONG_MAX);
}

/* applies settings: a UI-thread copy of `epoch` on the video thread, or the settings themselves (LONG_MAX)
 * where nothing else writes them meanwhile (create, a host with no UI thread) */
static void rc_apply_settings(recur_source *f, obs_data_t *st, long epoch)
{
	f->settle_epoch = epoch;
	f->morph_s = obs_data_get_double(st, "morph");

	/* presets: a changed `preset` is applied; revert re-applies the selected one at once */
	pthread_mutex_lock(&f->state_mutex);
	rc_settle_all(f);
	/* no `preset` user value on a running source: the dialog's Defaults cleared the settings, which
	 * selects (and plays) the default preset */
	int cleared = !f->preset_pending && !f->creating && !obs_data_has_user_value(st, "preset");
	const char *sp = f->preset_pending					   ? f->preset_pending
			 : obs_data_has_user_value(st, "preset") ? obs_data_get_string(st, "preset")
			 : f->creating				   ? NULL
								   : RC_DEFAULT_PRESET;
	char *want = sp && (cleared || !f->preset_seen || strcmp(sp, f->preset_seen) != 0) ? bstrdup(sp) : NULL;
	char *was = want && f->preset_seen ? bstrdup(f->preset_seen) : NULL;
	if (want) {
		bfree(f->preset_seen);
		f->preset_seen = bstrdup(want);
	}
	char *revert = os_atomic_set_long(&f->revert_req, 0) && f->ps_id && f->ps_name ? bstrdup(f->ps_id) : NULL;
	pthread_mutex_unlock(&f->state_mutex);
	int has_code = obs_data_has_user_value(st, "code") && *obs_data_get_string(st, "code");
	int applied = 0;
	if (f->creating && !sp) {
		/* no preset: a new source (nothing set) starts on the default preset; a plan-1 scene, or a
		 * source made with its own patch, code or values, keeps them as "(custom)" */
		int fresh = !has_code && !obs_data_has_user_value(st, "patch");
		for (int i = 0; fresh && i < RC_C_COUNT; i++)
			fresh = !obs_data_has_user_value(st, rc_control_def_get((rc_control_id)i)->key);
		rc_note_preset(f, fresh ? RC_DEFAULT_PRESET : "");
		applied = fresh && rc_preset_apply(f, RC_DEFAULT_PRESET, 0, 1, NULL) == 0;
	} else if (want && !f->creating && !cleared && rc_undo_match(f, want, st)) {
		rc_undo_restore(f, want, st); /* the properties dialog's Cancel */
		applied = 1;
	} else if (want && *want) {
		/* a saved scene adopts its preset and keeps its own code and values */
		int adopt = f->creating && has_code;
		if (cleared)
			rc_undo_push_live(f, was);
		else if (!f->creating)
			rc_undo_push(f, was, st);
		/* created with values but no code: the preset's patch and code, the source's own values */
		applied = rc_preset_apply(f, want, adopt, f->creating, f->creating && !adopt ? st : NULL) == 0 && !adopt;
		if (cleared)
			rc_note_preset(f, want); /* written, so later updates read it as chosen */
	} else if (want) {
		if (!f->creating)
			rc_undo_push(f, was, st);
		pthread_mutex_lock(&f->state_mutex);
		rc_preset_state_set(f, NULL, NULL, NULL, NULL, NULL, NULL);
		pthread_mutex_unlock(&f->state_mutex);
	} else if (revert) {
		applied = rc_preset_apply(f, revert, 0, 1, NULL) == 0;
	}
	bfree(want);
	bfree(was);
	bfree(revert);

	/* a newly chosen shipped patch replaces the code; empty code loads the chosen patch */
	pthread_mutex_lock(&f->state_mutex);
	char *patch = bstrdup(f->patch_pending ? f->patch_pending : obs_data_get_string(st, "patch"));
	char *code = f->code_pending ? bstrdup(f->code_pending) : NULL; /* not in settings yet */
	pthread_mutex_unlock(&f->state_mutex);
	if (!rc_patch_name_ok(patch)) {
		bfree(patch);
		patch = bstrdup(RC_DEFAULT_PATCH);
	}
	int patch_changed = f->patch_name && strcmp(f->patch_name, patch) != 0;
	const char *set_code = obs_data_get_string(st, "code");
	int load = !code && !*set_code;
	int keep = 0; /* a new patch with code of its own (a Cancel replay, a scene): the code stays */
	if (patch_changed && !load) {
		load = code != NULL || rc_is_patch_text(f->patch_name, set_code);
		keep = !load;
	}
	bfree(f->patch_name);
	f->patch_name = patch;
	if (load) {
		struct dstr rel = {0};
		dstr_printf(&rel, "patches/%s", patch);
		char *text = rc_module_read(rel.array);
		if (text) {
			bfree(code);
			code = bstrdup(text);
			rc_token *tok = rc_token_new();
			pthread_mutex_lock(&f->state_mutex);
			rc_drop_code_pending(f);
			f->code_pending = bstrdup(text);
			f->code_tok = tok;
			f->code_pending_ns = os_gettime_ns();
			pthread_mutex_unlock(&f->state_mutex);
			rc_queue_settings(f, text, NULL, NULL, NULL, tok);
			f->fresh_start = patch_changed && f->effect; /* a new patch starts from empty buffers */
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
	if (keep)
		f->fresh_start = f->effect != NULL;
	if (load || keep || !f->code_seen)
		rc_compile_wanted(f);
	f->fresh_start = 0;

	rc_read_values(f, st);
	/* values a preset has queued for the settings rule until written */
	pthread_mutex_lock(&f->state_mutex);
	rc_valueset pend = {0}, edit = {0};
	rc_valueset_copy(&f->vals_pending, &pend);
	rc_valueset_copy(&f->edit_pending, &edit);
	pthread_mutex_unlock(&f->state_mutex);
	if (pend.count || edit.count) {
		obs_enter_graphics();
		if (pend.count)
			rc_values_apply(f, &pend);
		for (size_t i = 0; i < edit.count; i++) { /* core controls only */
			int c = rc_core_index(edit.items[i].key);
			if (c >= 0)
				f->base[c] = edit.items[i].v[0];
		}
		obs_leave_graphics();
	}
	if (f->morphing && !applied)
		rc_morph_follow(f, st, &pend, &edit);
	rc_valueset_free(&pend);
	rc_valueset_free(&edit);

	pthread_mutex_lock(&f->input_mutex);
	rc_settle_pending(&f->input_pending, &f->input_tok, f->settle_epoch);
	const char *in = f->input_pending ? f->input_pending : obs_data_get_string(st, "input_source");
	if (!f->input_name || strcmp(f->input_name, in) != 0) {
		bfree(f->input_name);
		f->input_name = bstrdup(in);
		f->input_dirty = 1;
	}
	pthread_mutex_unlock(&f->input_mutex);
	rc_listen_settings(f->listen, st);

	rc_panel_sync(f);
}

static void rc_defaults(obs_data_t *st)
{
	obs_data_set_default_string(st, "preset", RC_DEFAULT_PRESET);
	obs_data_set_default_double(st, "morph", 2.0);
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
	rc_listen_defaults(st);
	for (int i = 0; i < RC_C_COUNT; i++) {
		const rc_control_def *d = rc_control_def_get((rc_control_id)i);
		obs_data_set_default_double(st, d->key, d->def);
	}
	for (int i = 0; i < RC_LFO_KEYS; i++) {
		const rc_lfo_key *lk = rc_lfo_key_get(i);
		obs_data_set_default_double(st, lk->key, lk->def);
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

static void rc_add_presets(obs_property_t *list)
{
	obs_property_list_add_string(list, T_("Preset.Custom"), "");
	recur_preset_list l;
	recur_presets_list(&l);
	struct dstr label = {0};
	for (size_t i = 0; i < l.count; i++) {
		dstr_copy(&label, l.items[i].name);
		if (l.items[i].user)
			dstr_cat(&label, T_("Preset.UserSuffix"));
		obs_property_list_add_string(list, label.array, l.items[i].id);
	}
	dstr_free(&label);
	recur_presets_list_free(&l);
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

/* set by the dock code once it exists (stays NULL with no frontend, e.g. in the host test) */
void (*rc_dock_show_hook)(void) = NULL;

static bool rc_open_dock(obs_properties_t *props, obs_property_t *prop, void *data)
{
	UNUSED_PARAMETER(props);
	UNUSED_PARAMETER(prop);
	UNUSED_PARAMETER(data);
	if (rc_dock_show_hook)
		rc_dock_show_hook();
	return false;
}

/* The properties list sets up the source; the knobs (core, macros, patch controls) live in the dock. */
static obs_properties_t *rc_properties(void *data)
{
	recur_source *f = data;
	obs_properties_t *props = obs_properties_create();
	obs_property_t *p;

	obs_properties_add_button(props, "open_dock", T_("OpenDock"), rc_open_dock);
	p = obs_properties_add_text(props, "dock_info", T_("DockInfo"), OBS_TEXT_INFO);

	p = obs_properties_add_list(props, "preset", T_("Preset"), OBS_COMBO_TYPE_LIST, OBS_COMBO_FORMAT_STRING);
	rc_add_presets(p);

	p = obs_properties_add_list(props, "input_source", T_("InputSource"), OBS_COMBO_TYPE_LIST,
				    OBS_COMBO_FORMAT_STRING);
	obs_property_list_add_string(p, T_("InputSource.None"), "");
	obs_enum_sources(rc_add_input, p);
	obs_enum_scenes(rc_add_input, p); /* a scene holding this Recur is refused when bound (rc_bind_input) */

	p = obs_properties_add_list(props, "res", T_("Resolution"), OBS_COMBO_TYPE_LIST, OBS_COMBO_FORMAT_INT);
	obs_property_list_add_int(p, T_("Resolution.540"), 540);
	obs_property_list_add_int(p, T_("Resolution.720"), 720);
	obs_property_list_add_int(p, T_("Resolution.1080"), 1080);
	obs_property_list_add_int(p, T_("Resolution.Canvas"), RC_RES_CANVAS);
	obs_property_list_add_int(p, T_("Resolution.Custom"), RC_RES_CUSTOM);
	obs_property_set_modified_callback(p, rc_res_changed);
	obs_properties_add_int(props, "res_w", T_("Resolution.Width"), 16, RC_MAX_SIZE, 1);
	obs_properties_add_int(props, "res_h", T_("Resolution.Height"), 16, RC_MAX_SIZE, 1);

	obs_properties_t *tg = obs_properties_create();
	p = obs_properties_add_bool(tg, "alpha", T_("Alpha"));
	obs_property_set_modified_callback(p, rc_alpha_changed);
	obs_properties_add_float_slider(tg, "alpha_threshold", T_("Alpha.Threshold"), 0.0, 1.0, 0.01);
	obs_properties_add_float_slider(tg, "alpha_softness", T_("Alpha.Softness"), 0.01, 1.0, 0.01);
	obs_properties_add_group(props, "grp_Transparency", T_("Group.Transparency"), OBS_GROUP_NORMAL, tg);
	rc_listen_properties(props); /* per-source, like the input: never in presets */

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
	/* the hooked audio source: follow it and save its new name (the listener keeps the hook meanwhile) */
	if (rc_listen_renamed(f->listen, src, pn, nn)) {
		rc_settings_task *t = bzalloc(sizeof(*t));
		t->audio = bstrdup(nn);
		rc_queue_task(f, t);
	}
}

/* ------------------------------------------------------------------------------------------- procs */
/* The dock's API (any thread; the dock calls from the UI thread, where reading settings is safe). */

static void rc_json_str(struct dstr *j, const char *s)
{
	dstr_cat(j, "\"");
	char tmp[8];
	for (const unsigned char *p = (const unsigned char *)(s ? s : ""); *p; p++) {
		if (*p == '"' || *p == '\\') {
			tmp[0] = '\\';
			tmp[1] = (char)*p;
			tmp[2] = 0;
		} else if (*p < 0x20) {
			snprintf(tmp, sizeof(tmp), "\\u%04x", *p);
		} else {
			tmp[0] = (char)*p;
			tmp[1] = 0;
		}
		dstr_cat(j, tmp);
	}
	dstr_cat(j, "\"");
}

/* a number, '.' whatever the locale */
static void rc_json_num(struct dstr *j, double v)
{
	char t[48];
	snprintf(t, sizeof(t), "%.9g", isfinite(v) ? v : 0.0);
	for (char *c = t; *c; c++)
		if (*c == ',')
			*c = '.';
	dstr_cat(j, t);
}

static void rc_json_key(struct dstr *j, const char *k)
{
	rc_json_str(j, k);
	dstr_cat(j, ":");
}

static const char *rc_utype_name(rc_utype t)
{
	switch (t) {
	case RC_U_INT: return "int";
	case RC_U_BOOL: return "bool";
	case RC_U_COLOR: return "color";
	default: return "float";
	}
}

/* what the source plays now, from the settings plus what it has queued for them (bmem strings) */
typedef struct {
	char *patch, *code;
	rc_valueset vals;     /* current values (settings + pending) over `ul` */
	rc_uniform_list *ul;  /* the running effect's uniforms */
	rc_valueset live;     /* the values rendered now (mid-morph: the blend) */
} rc_now;

static void rc_now_get(recur_source *f, rc_now *n)
{
	memset(n, 0, sizeof(*n));
	n->ul = bzalloc(sizeof(*n->ul));
	/* the tick's snapshot (no graphics lock on the caller's thread); before the first tick, the source */
	pthread_mutex_lock(&f->state_mutex);
	int pub = f->pub_ok;
	if (pub) {
		if (f->pub_ul)
			*n->ul = *f->pub_ul;
		rc_valueset_copy(&f->pub_live, &n->live);
	}
	pthread_mutex_unlock(&f->state_mutex);
	if (!pub) {
		obs_enter_graphics();
		if (f->ulist)
			*n->ul = *f->ulist;
		rc_values_live(f, &n->live);
		obs_leave_graphics();
	}
	obs_data_t *st = obs_source_get_settings(f->self);
	rc_values_from_settings(st, n->ul, &n->vals);
	pthread_mutex_lock(&f->state_mutex);
	n->patch = bstrdup(f->patch_pending ? f->patch_pending : obs_data_get_string(st, "patch"));
	n->code = bstrdup(f->code_pending ? f->code_pending : obs_data_get_string(st, "code"));
	rc_values_overlay(&n->vals, &f->vals_pending);
	rc_edit_overlay(&n->vals, &f->edit_pending);
	pthread_mutex_unlock(&f->state_mutex);
	obs_data_release(st);
}

static void rc_now_free(rc_now *n)
{
	bfree(n->patch);
	bfree(n->code);
	bfree(n->ul);
	rc_valueset_free(&n->vals);
	rc_valueset_free(&n->live);
}

/* recur_state(out string json): see the plan's proc table; plus `values` (live, LFO params and routes
 * included), `snapshots`, `mod` (clock + LFOs), `routable` and `effective` (modulated values) */
static void rc_proc_state(void *data, calldata_t *cd)
{
	recur_source *f = data;
	rc_now now;
	rc_now_get(f, &now);
	pthread_mutex_lock(&f->state_mutex);
	char *id = f->ps_id ? bstrdup(f->ps_id) : NULL;
	char *name = f->ps_name ? bstrdup(f->ps_name) : NULL;
	int edited = id && name &&
		     (rc_valueset_differs(&f->ps_vals, &now.vals, RC_VALUE_EPS) || !f->ps_code || strcmp(f->ps_code, now.code) != 0);
	/* the LFOs as the last tick left them: the dock extrapolates from beat/t for its scopes */
	rc_valueset eff = {0};
	rc_valueset_copy(&f->pub_eff, &eff);
	rc_lfo_params lp[RC_LFO_COUNT];
	float lout[RC_LFO_COUNT];
	double lcyc[RC_LFO_COUNT];
	memcpy(lp, f->pub_lfo, sizeof(lp));
	memcpy(lout, f->pub_lfo_out, sizeof(lout));
	memcpy(lcyc, f->pub_lfo_cycle, sizeof(lcyc));
	double beat = f->pub_beat, bt = f->pub_t;
	float bpm = f->pub_bpm;
	int lpub = f->pub_ok;
	rc_valueset pbend = {0};
	rc_valueset_copy(&f->pub_bend, &pbend);
	float pkick = f->pub_kick;
	int ppair = lpub ? f->pub_pair : f->pad_pair;
	pthread_mutex_unlock(&f->state_mutex);
	if (!lpub) {
		/* before the first tick: the params the source holds, the clock at zero */
		memcpy(lp, f->lfo_params, sizeof(lp));
		memset(lout, 0, sizeof(lout));
		memset(lcyc, 0, sizeof(lcyc));
		bpm = f->bpm;
	}
	unsigned usage = rc_core_usage(now.code);

	struct dstr j = {0};
	dstr_cat(&j, "{");
	rc_json_key(&j, "preset");
	rc_json_str(&j, id ? id : "");
	dstr_cat(&j, ",");
	rc_json_key(&j, "preset_name");
	rc_json_str(&j, !id ? "(custom)" : name ? name : "(missing)");
	dstr_cat(&j, ",");
	rc_json_key(&j, "edited");
	dstr_cat(&j, edited ? "true," : "false,");
	rc_json_key(&j, "patch");
	rc_json_str(&j, now.patch);
	dstr_cat(&j, ",");
	rc_json_key(&j, "gpu_ms");
	rc_json_num(&j, (double)os_atomic_load_long(&f->gpu_us) / 1000.0);
	dstr_cat(&j, ",");
	rc_json_key(&j, "gpu_ms_kind");
	rc_json_str(&j, os_atomic_load_long(&f->gpu_kind) == 1 ? "gpu" : "cpu");
	dstr_cat(&j, ",");
	rc_json_key(&j, "snapshots");
	rc_json_num(&j, (double)os_atomic_load_long(&f->snapshots));
	dstr_cat(&j, ",");
	/* the simulation: states declared, ticks and stepped frames since its buffers were last cleared */
	rc_json_key(&j, "sim");
	dstr_catf(&j, "{\"states\":%ld,\"ticks\":%ld,\"frames\":%ld},", os_atomic_load_long(&f->sim_states),
		  os_atomic_load_long(&f->sim_ticks), os_atomic_load_long(&f->sim_frames));
	rc_json_key(&j, "morph");
	obs_data_t *mst = obs_source_get_settings(f->self);
	rc_json_num(&j, obs_data_get_double(mst, "morph"));
	obs_data_release(mst);

	/* "mod": the clock (bpm, beat at source time t) and each LFO's params, position (cycle) and output */
	dstr_cat(&j, ",\"mod\":{\"bpm\":");
	rc_json_num(&j, bpm);
	dstr_cat(&j, ",\"beat\":");
	rc_json_num(&j, beat);
	dstr_cat(&j, ",\"t\":");
	rc_json_num(&j, bt);
	dstr_cat(&j, ",\"lfos\":[");
	for (int i = 0; i < RC_LFO_COUNT; i++) {
		dstr_catf(&j, "%s{\"shape\":%d,\"rate\":", i ? "," : "", lp[i].shape);
		rc_json_num(&j, lp[i].rate_hz);
		dstr_catf(&j, ",\"sync\":%d,\"div\":%d,\"phase\":", lp[i].sync, lp[i].div);
		rc_json_num(&j, lp[i].phase);
		dstr_cat(&j, ",\"cycle\":");
		rc_json_num(&j, lcyc[i] - floor(lcyc[i]));
		dstr_cat(&j, ",\"value\":");
		rc_json_num(&j, lout[i]);
		dstr_cat(&j, "}");
	}
	dstr_cat(&j, "]}");
	/* "routable": the keys a route may target on the running patch, as [{"key": k}] (libobs's JSON reader
	 * drops arrays of plain strings) */
	dstr_cat(&j, ",\"routable\":[");
	for (int i = 0; i < RC_C_COUNT; i++) {
		dstr_cat(&j, i ? ",{\"key\":" : "{\"key\":");
		rc_json_str(&j, rc_control_def_get((rc_control_id)i)->key);
		dstr_cat(&j, "}");
	}
	struct dstr rk = {0};
	for (int i = 0; i < now.ul->count; i++) {
		const rc_uniform *u = &now.ul->u[i];
		if (u->macro || (u->type != RC_U_FLOAT && u->type != RC_U_INT))
			continue;
		rc_uniform_key(&rk, u);
		dstr_cat(&j, ",{\"key\":");
		rc_json_str(&j, rk.array);
		dstr_cat(&j, "}");
	}
	dstr_free(&rk);
	/* "effective": the modulated value of each routed control (the knob's second tick) */
	dstr_cat(&j, "],\"effective\":{");
	for (size_t i = 0; i < eff.count; i++) {
		if (i)
			dstr_cat(&j, ",");
		rc_json_key(&j, eff.items[i].key);
		rc_json_num(&j, eff.items[i].v[0]);
	}
	dstr_cat(&j, "}");
	rc_valueset_free(&eff);
	/* "pad": the controller's bends per core control (-1..1, non-zero only), freeze, macro pair, hue kick */
	dstr_cat(&j, ",\"pad\":{\"bend\":{");
	for (size_t i = 0; i < pbend.count; i++) {
		if (i)
			dstr_cat(&j, ",");
		rc_json_key(&j, pbend.items[i].key);
		rc_json_num(&j, pbend.items[i].v[0]);
	}
	dstr_catf(&j, "},\"frozen\":%s,\"pair\":%d,\"kick\":", os_atomic_load_long(&f->frozen) ? "true" : "false", ppair);
	rc_json_num(&j, pkick);
	dstr_cat(&j, "}");
	rc_valueset_free(&pbend);
	/* "audio": the listened source, whether it is hooked, and what it hears (0..1): active, the four mod
	 * sources (low mid high flow), the drum envelopes and level; plus its sensitivity and gains */
	{
		rc_listen_status as = {0};
		rc_listen_get_status(f->listen, &as);
		dstr_cat(&j, ",\"audio\":{\"source\":");
		rc_json_str(&j, as.source ? as.source : "");
		dstr_catf(&j, ",\"hooked\":%s,\"feeding\":%s", as.hooked ? "true" : "false", as.feeding ? "true" : "false");
		const char *const nk[] = {"active", "low", "mid", "high", "flow", "kick", "snare", "hat", "level"};
		const float nv[] = {as.out.active, as.out.src[0], as.out.src[1], as.out.src[2], as.out.src[3],
				    as.out.kick, as.out.snare, as.out.hat, as.out.level};
		for (size_t i = 0; i < sizeof(nk) / sizeof(nk[0]); i++) {
			dstr_catf(&j, ",\"%s\":", nk[i]);
			rc_json_num(&j, nv[i]);
		}
		dstr_cat(&j, ",\"gain\":{\"sens\":");
		rc_json_num(&j, as.sens);
		const char *const gk[] = {"bass", "mid", "high"};
		for (int i = 0; i < 3; i++) {
			dstr_catf(&j, ",\"%s\":", gk[i]);
			rc_json_num(&j, as.gain[i]);
		}
		dstr_cat(&j, "}}");
		rc_listen_status_free(&as);
	}

	dstr_cat(&j, ",\"core\":[");
	for (int i = 0; i < RC_C_MACRO1; i++) {
		const rc_control_def *d = rc_control_def_get((rc_control_id)i);
		dstr_cat(&j, i ? ",{" : "{");
		rc_json_key(&j, "key");
		rc_json_str(&j, d->key);
		dstr_cat(&j, ",");
		rc_json_key(&j, "label");
		rc_json_str(&j, d->label);
		dstr_cat(&j, ",\"min\":");
		rc_json_num(&j, d->min);
		dstr_cat(&j, ",\"max\":");
		rc_json_num(&j, d->max);
		dstr_cat(&j, ",\"def\":");
		rc_json_num(&j, d->def);
		dstr_cat(&j, (usage >> i) & 1u ? ",\"used\":true}" : ",\"used\":false}");
	}
	dstr_cat(&j, "],\"macros\":[");
	struct dstr label = {0};
	for (int m = 1; m <= 8; m++) {
		dstr_free(&label);
		for (int i = 0; i < now.ul->count; i++) {
			const rc_uniform *u = &now.ul->u[i];
			if (u->macro != m)
				continue;
			if (label.len)
				dstr_cat(&label, " / ");
			dstr_cat(&label, u->label[0] ? u->label : u->name);
		}
		int used = label.len || ((usage >> (RC_C_MACRO1 + m - 1)) & 1u);
		if (!label.len)
			dstr_printf(&label, "Macro %d", m);
		dstr_catf(&j, "%s{\"n\":%d,", m > 1 ? "," : "", m);
		rc_json_key(&j, "label");
		rc_json_str(&j, label.array);
		dstr_cat(&j, used ? ",\"used\":true}" : ",\"used\":false}");
	}
	dstr_free(&label);
	dstr_cat(&j, "],\"uniforms\":[");
	struct dstr k = {0};
	int first = 1;
	for (int i = 0; i < now.ul->count; i++) {
		const rc_uniform *u = &now.ul->u[i];
		if (u->macro)
			continue;
		rc_uniform_key(&k, u);
		dstr_cat(&j, first ? "{" : ",{");
		first = 0;
		rc_json_key(&j, "key");
		rc_json_str(&j, k.array);
		dstr_cat(&j, ",");
		rc_json_key(&j, "label");
		rc_json_str(&j, u->label[0] ? u->label : u->name);
		dstr_cat(&j, ",");
		rc_json_key(&j, "group");
		rc_json_str(&j, u->group);
		dstr_cat(&j, ",");
		rc_json_key(&j, "type");
		rc_json_str(&j, rc_utype_name(u->type));
		float mn = u->type == RC_U_BOOL || u->type == RC_U_COLOR ? 0.0f : u->min;
		float mx = u->type == RC_U_BOOL || u->type == RC_U_COLOR ? 1.0f : u->max;
		dstr_cat(&j, ",\"min\":");
		rc_json_num(&j, mn);
		dstr_cat(&j, ",\"max\":");
		rc_json_num(&j, mx);
		dstr_cat(&j, ",\"step\":");
		rc_json_num(&j, u->step);
		dstr_cat(&j, ",\"def\":");
		if (u->type == RC_U_COLOR) {
			dstr_cat(&j, "[");
			for (int c = 0; c < 3; c++) {
				if (c)
					dstr_cat(&j, ",");
				rc_json_num(&j, u->def[c]);
			}
			dstr_cat(&j, "]}");
		} else {
			rc_json_num(&j, u->def[0]);
			dstr_cat(&j, "}");
		}
	}
	dstr_free(&k);
	dstr_cat(&j, "],\"values\":{");
	for (size_t i = 0; i < now.live.count; i++) {
		const rc_value *v = &now.live.items[i];
		if (i)
			dstr_cat(&j, ",");
		rc_json_key(&j, v->key);
		if (v->n == 3) {
			dstr_cat(&j, "[");
			for (int c = 0; c < 3; c++) {
				if (c)
					dstr_cat(&j, ",");
				rc_json_num(&j, v->v[c]);
			}
			dstr_cat(&j, "]");
		} else {
			rc_json_num(&j, v->v[0]);
		}
	}
	dstr_cat(&j, "},\"presets\":[");
	recur_preset_list l;
	recur_presets_list(&l);
	for (size_t i = 0; i < l.count; i++) {
		dstr_cat(&j, i ? ",{" : "{");
		rc_json_key(&j, "id");
		rc_json_str(&j, l.items[i].id);
		dstr_cat(&j, ",");
		rc_json_key(&j, "name");
		rc_json_str(&j, l.items[i].name);
		dstr_cat(&j, ",");
		rc_json_key(&j, "patch");
		rc_json_str(&j, l.items[i].patch ? l.items[i].patch : "");
		dstr_cat(&j, l.items[i].user ? ",\"user\":true}" : ",\"user\":false}");
	}
	recur_presets_list_free(&l);
	dstr_cat(&j, "]}");
	calldata_set_string(cd, "json", j.array);
	dstr_free(&j);
	bfree(id);
	bfree(name);
	rc_now_free(&now);
}

/* recur_save(in string name, in bool overwrite, out string id, out string error): a user preset from
 * what plays now; the code is embedded only when it differs from the patch file. It becomes the
 * selected preset. A factory preset is never written (user presets live in the config folder). */
static void rc_proc_save(void *data, calldata_t *cd)
{
	recur_source *f = data;
	const char *name = calldata_string(cd, "name");
	bool overwrite = calldata_bool(cd, "overwrite");
	rc_now now;
	rc_now_get(f, &now);
	if (!rc_patch_name_ok(now.patch)) {
		bfree(now.patch);
		now.patch = bstrdup(RC_DEFAULT_PATCH);
	}
	struct dstr rel = {0};
	dstr_printf(&rel, "patches/%s", now.patch);
	char *file_code = rc_module_read(rel.array);
	dstr_free(&rel);
	const char *embed = !file_code || strcmp(file_code, now.code) != 0 ? now.code : NULL;
	char id[128], err[512];
	int r = recur_preset_save(name, now.patch, &now.vals, embed, overwrite, id, sizeof(id), err, sizeof(err));
	free(file_code);
	if (r == 0) {
		char *clean = bstrdup(name);
		char *p = clean;
		while (*p == ' ' || *p == '\t')
			p++;
		pthread_mutex_lock(&f->state_mutex);
		rc_preset_state_set(f, id, p, now.patch, now.code, &now.vals, now.ul);
		pthread_mutex_unlock(&f->state_mutex);
		bfree(clean);
		rc_note_preset(f, id);
	}
	calldata_set_string(cd, "id", r == 0 ? id : "");
	calldata_set_string(cd, "error", r == 0 ? "" : err);
	rc_now_free(&now);
}

/* recur_delete(in string id, out bool ok): user presets only; the selected one becomes "(custom)" */
static void rc_proc_delete(void *data, calldata_t *cd)
{
	recur_source *f = data;
	const char *id = calldata_string(cd, "id");
	int ok = recur_preset_delete(id);
	if (ok) {
		pthread_mutex_lock(&f->state_mutex);
		int selected = f->ps_id && !strcmp(f->ps_id, id);
		if (selected)
			rc_preset_state_set(f, NULL, NULL, NULL, NULL, NULL, NULL);
		pthread_mutex_unlock(&f->state_mutex);
		if (selected)
			rc_note_preset(f, "");
	}
	calldata_set_bool(cd, "ok", ok);
}

/* recur_revert(): the selected preset's patch, code and values again, at once (applied in update) */
static void rc_proc_revert(void *data, calldata_t *cd)
{
	(void)cd;
	recur_source *f = data;
	os_atomic_set_long(&f->revert_req, 1);
	obs_source_update(f->self, NULL);
}

/* recur_tap(): a tap of the dock's TAP cell. Two or more taps less than 2 s apart set `bpm` (the mean of the
 * last four intervals), written like a knob edit; every tap also puts the beat clock on a bar start at
 * the tap (tick), so bar-length LFOs line up with the music. Taps are timed on the wall clock here, on
 * the caller's thread, so a slow frame does not skew them. */
static void rc_proc_tap(void *data, calldata_t *cd)
{
	(void)cd;
	recur_source *f = data;
	uint64_t now = os_gettime_ns();
	float bpm = 0.0f;
	pthread_mutex_lock(&f->state_mutex);
	int ok = rc_tap_add(&f->tap, (double)now / 1e9, &bpm);
	f->tap_ns = now;
	pthread_mutex_unlock(&f->state_mutex);
	if (ok) {
		obs_data_t *d = obs_data_create();
		obs_data_set_double(d, "bpm", round(bpm * 10.0) / 10.0);
		obs_source_update(f->self, d);
		obs_data_release(d);
	}
}

/* ------------------------------------------------------------------------------------------- controller procs */
/* Called by the dock's controller glue on the UI thread. Bends and holds are transient (never settings);
 * keep, shuffle and step write the settings like the dock does. */

static float rc_pad_num(obs_data_t *d, const char *k)
{
	obs_data_item_t *it = obs_data_item_byname(d, k);
	float v = 0.0f;
	if (it && obs_data_item_has_user_value(it)) {
		if (obs_data_item_gettype(it) == OBS_DATA_BOOLEAN)
			v = obs_data_item_get_bool(it) ? 1.0f : 0.0f;
		else if (obs_data_item_gettype(it) == OBS_DATA_NUMBER)
			v = (float)obs_data_item_get_double(it);
	}
	obs_data_item_release(&it);
	return isfinite(v) ? v : 0.0f;
}

/* recur_pad(in string json): {"lx","ly","rx","ry": shaped -1..1 (y up), "smear","flash": 0|1, "pair": 0..3};
 * a missing key is 0, so {} (or a disconnect) releases everything and the bends glide home */
static void rc_proc_pad(void *data, calldata_t *cd)
{
	recur_source *f = data;
	const char *json = calldata_string(cd, "json");
	obs_data_t *d = json && *json ? obs_data_create_from_json(json) : NULL;
	float in[RC_PAD_IN] = {0, 0, 0, 0};
	int smear = 0, flash = 0, pair = 0;
	if (d) {
		static const char *const keys[RC_PAD_IN] = {"lx", "ly", "rx", "ry"};
		for (int i = 0; i < RC_PAD_IN; i++)
			in[i] = rc_clampf(rc_pad_num(d, keys[i]), -1.0f, 1.0f);
		smear = rc_pad_num(d, "smear") != 0.0f;
		flash = rc_pad_num(d, "flash") != 0.0f;
		pair = rc_pad_pair_step((int)rc_pad_num(d, "pair"), 0);
		obs_data_release(d);
	}
	pthread_mutex_lock(&f->state_mutex);
	memcpy(f->pad_in, in, sizeof(in));
	f->pad_smear = smear;
	f->pad_flash = flash;
	f->pad_pair = pair;
	pthread_mutex_unlock(&f->state_mutex);
}

/* recur_keep(in string which): "left" | "right" | "all" — that stick's bend becomes the knobs' values
 * (settings, like a knob edit) and the bend resets in the same tick; it bends again once recentred */
static void rc_proc_keep(void *data, calldata_t *cd)
{
	recur_source *f = data;
	const char *w = calldata_string(cd, "which");
	int bits = !w ? 0
		   : !strcmp(w, "left")  ? RC_PAD_KEEP_LEFT
		   : !strcmp(w, "right") ? RC_PAD_KEEP_RIGHT
		   : !strcmp(w, "all")   ? RC_PAD_KEEP_LEFT | RC_PAD_KEEP_RIGHT
					 : 0;
	pthread_mutex_lock(&f->state_mutex);
	f->pad_keep_req |= bits;
	pthread_mutex_unlock(&f->state_mutex);
}

/* recur_freeze(in bool on): generate + feedback hold; the output pass keeps playing. A preset change ends it. */
static void rc_proc_freeze(void *data, calldata_t *cd)
{
	recur_source *f = data;
	os_atomic_set_long(&f->frozen, calldata_bool(cd, "on") ? 1 : 0);
}

/* recur_shuffle(): the patch's used macros glide to random values over 1 s (an edit) */
static void rc_proc_shuffle(void *data, calldata_t *cd)
{
	(void)cd;
	recur_source *f = data;
	pthread_mutex_lock(&f->state_mutex);
	f->pad_shuffle_req = 1;
	pthread_mutex_unlock(&f->state_mutex);
}

/* recur_hue_kick(): a quarter turn of hue on the output, easing back over ~1 s (kicks add, capped at 1 turn) */
static void rc_proc_hue_kick(void *data, calldata_t *cd)
{
	(void)cd;
	recur_source *f = data;
	pthread_mutex_lock(&f->state_mutex);
	f->pad_kick_req++;
	pthread_mutex_unlock(&f->state_mutex);
}

/* recur_step(in int dpatch, in int dpreset): dpreset steps the presets of the current patch (list order,
 * wrapping; from "(custom)" or an edit, its first); dpatch steps patches alphabetically (those with a
 * preset), landing on the preset last picked there this session, else its first. Applied as a preset
 * pick (the `preset` setting), so it glides like one; picking the selected preset while edited reverts it. */
static void rc_proc_step(void *data, calldata_t *cd)
{
	recur_source *f = data;
	int dpatch = (int)calldata_int(cd, "dpatch"), dpreset = (int)calldata_int(cd, "dpreset");
	if (!dpatch && !dpreset)
		return;
	rc_now now;
	rc_now_get(f, &now);
	recur_preset_list l;
	recur_presets_list(&l);
	rc_pad_preset *pl = l.count ? bzalloc(l.count * sizeof(*pl)) : NULL;
	for (size_t i = 0; i < l.count; i++)
		pl[i] = (rc_pad_preset){l.items[i].id, l.items[i].patch};
	pthread_mutex_lock(&f->state_mutex);
	int edited = !f->ps_id || !f->ps_name || rc_valueset_differs(&f->ps_vals, &now.vals, RC_VALUE_EPS) ||
		     !f->ps_code || strcmp(f->ps_code, now.code) != 0;
	char *cur = f->ps_id && !edited ? bstrdup(f->ps_id) : NULL;
	char *sel = f->ps_id ? bstrdup(f->ps_id) : NULL;
	const char *want = NULL;
	if (dpatch) {
		const char *patch = rc_pad_step_patch(pl, (int)l.count, now.patch, dpatch);
		const char *last = rc_pad_recall(f, patch);
		int listed = 0;
		for (size_t i = 0; last && i < l.count; i++)
			listed |= !strcmp(l.items[i].id, last) && l.items[i].patch && !strcmp(l.items[i].patch, patch);
		want = listed ? last : rc_pad_step_preset(pl, (int)l.count, patch, NULL, 1);
	} else {
		want = rc_pad_step_preset(pl, (int)l.count, now.patch, cur, dpreset);
	}
	char *pick = want ? bstrdup(want) : NULL;
	pthread_mutex_unlock(&f->state_mutex);
	if (pick && sel && !strcmp(pick, sel)) {
		if (edited) {
			os_atomic_set_long(&f->revert_req, 1);
			obs_source_update(f->self, NULL);
		}
	} else if (pick) {
		obs_data_t *d = obs_data_create();
		obs_data_set_string(d, "preset", pick);
		obs_source_update(f->self, d);
		obs_data_release(d);
	}
	bfree(pick);
	bfree(cur);
	bfree(sel);
	bfree(pl);
	recur_presets_list_free(&l);
	rc_now_free(&now);
}

/* recur_audio_feed(in string pattern): "kick120" plays a synthetic 120 BPM kick/snare/hat pattern into the
 * analyser (real audio is ignored meanwhile); "off" stops it. For tests. */
static void rc_proc_audio_feed(void *data, calldata_t *cd)
{
	recur_source *f = data;
	const char *p = calldata_string(cd, "pattern");
	if (!rc_listen_feed(f->listen, p))
		blog(LOG_WARNING, "[recur] recur_audio_feed: unknown pattern '%s'", p ? p : "");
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
	const char *sim_dt = getenv("RECUR_SIM_DT"); /* host tests: a fixed frame time for every step */
	f->forced_dt = sim_dt && *sim_dt ? atof(sim_dt) : 0.0;
	f->forced_dt = f->forced_dt < 0.0 ? 0.0 : f->forced_dt > 1.0 ? 1.0 : f->forced_dt;
	f->sim_seed = rc_sim_seed();
	rc_lfo_init(&f->lfo, (unsigned)(os_gettime_ns() ^ (uintptr_t)f));
	f->pad_rng = (unsigned)(os_gettime_ns() ^ ((uintptr_t)f >> 4)) | 1u;
	f->pad_armed[0] = f->pad_armed[1] = 1;
	for (int i = 0; i < RC_LFO_KEYS; i++)
		rc_lfo_param_set(f, i, rc_lfo_key_get(i)->def);
	f->listen = rc_listen_create();
	f->creating = 1;
	rc_update(f, settings);
	f->creating = 0;
	f->snap_cur = rc_settings_copy(settings);
	signal_handler_connect(obs_get_signal_handler(), "source_rename", rc_on_rename, f);
	proc_handler_t *ph = obs_source_get_proc_handler(source);
	proc_handler_add(ph, "void recur_state(out string json)", rc_proc_state, f);
	proc_handler_add(ph, "void recur_save(in string name, in bool overwrite, out string id, out string error)",
			 rc_proc_save, f);
	proc_handler_add(ph, "void recur_delete(in string id, out bool ok)", rc_proc_delete, f);
	proc_handler_add(ph, "void recur_revert()", rc_proc_revert, f);
	proc_handler_add(ph, "void recur_tap()", rc_proc_tap, f);
	proc_handler_add(ph, "void recur_pad(in string json)", rc_proc_pad, f);
	proc_handler_add(ph, "void recur_keep(in string which)", rc_proc_keep, f);
	proc_handler_add(ph, "void recur_freeze(in bool on)", rc_proc_freeze, f);
	proc_handler_add(ph, "void recur_shuffle()", rc_proc_shuffle, f);
	proc_handler_add(ph, "void recur_hue_kick()", rc_proc_hue_kick, f);
	proc_handler_add(ph, "void recur_step(in int dpatch, in int dpreset)", rc_proc_step, f);
	proc_handler_add(ph, "void recur_audio_feed(in string pattern)", rc_proc_audio_feed, f);
	return f;
}

static void rc_drop_snapshot(recur_source *f)
{
	gs_texrender_destroy(f->snap_tr);
	gs_texrender_destroy(f->out_tr);
	f->snap_tr = f->out_tr = NULL;
	os_atomic_set_long(&f->snapshots, 0);
}

static void rc_destroy_targets(recur_source *f)
{
	gs_texrender_destroy(f->gen_tr);
	gs_texrender_destroy(f->in_tr);
	gs_texrender_destroy(f->fb[0]);
	gs_texrender_destroy(f->fb[1]);
	f->gen_tr = f->in_tr = f->fb[0] = f->fb[1] = NULL;
	f->tw = f->th = 0;
	rc_drop_snapshot(f);
}

static void rc_sim_destroy(recur_source *f)
{
	for (int i = 0; i < RC_SIM_MAX_STATES; i++) {
		gs_texrender_destroy(f->sim_tr[i][0]);
		gs_texrender_destroy(f->sim_tr[i][1]);
		f->sim_tr[i][0] = f->sim_tr[i][1] = NULL;
	}
	f->sim_n = 0;
	f->sim_ok = 0;
}

static void rc_destroy(void *data)
{
	recur_source *f = data;
	signal_handler_disconnect(obs_get_signal_handler(), "source_rename", rc_on_rename, f);
	rc_listen_destroy(f->listen); /* unhooks first: no audio callback reaches it afterwards */
	f->listen = NULL;
	obs_enter_graphics();
	rc_destroy_targets(f);
	rc_sim_destroy(f);
	rc_timers_destroy(f);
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
	rc_token_release(f->preset_tok);
	bfree(f->patch_pending);
	bfree(f->preset_pending);
	bfree(f->preset_seen);
	rc_valueset_free(&f->vals_pending);
	rc_valueset_free(&f->edit_pending);
	rc_token_release(f->edit_tok);
	obs_data_release(f->snap_next);
	obs_data_release(f->snap_cur);
	rc_valueset_free(&f->pub_bend);
	for (size_t i = 0; i < f->pad_nlast; i++) {
		bfree(f->pad_last[i].patch);
		bfree(f->pad_last[i].id);
	}
	bfree(f->pad_last);
	rc_valueset_free(&f->pub_live);
	rc_valueset_free(&f->pub_eff);
	rc_valueset_free(&f->mod_routes);
	bfree(f->pub_ul);
	rc_preset_state_set(f, NULL, NULL, NULL, NULL, NULL, NULL);
	rc_valueset_free(&f->ps_vals);
	rc_morph_stop(f);
	rc_undo_clear(f);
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
	if (stale)
		rc_drop_code_pending(f);
	if (f->edit_tok && now - f->edit_pending_ns > RC_UI_WAIT_NS) {
		stale = 1;
		rc_drop_edit_pending(f);
	}
	if (f->preset_pending && now - f->preset_pending_ns > RC_UI_WAIT_NS) {
		stale = 1;
		bfree(f->preset_pending);
		f->preset_pending = NULL;
		rc_token_release(f->preset_tok);
		f->preset_tok = NULL;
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

/* The values the shaders get: base and the uniforms plus each route's LFO / audio motion (rc_mod_apply: clamped
 * to the control's range, ints whole). Routes whose target the patch lacks are dormant; at most
 * RC_MOD_MAX_ROUTES non-zero routes act. routed[i] (optional) is set for each moved control (index as
 * rc_route_target). Modulation never touches base/uval or the settings. */
#define RC_MOD_ORDER_MAX 256
static int rc_route_cmp(const void *a, const void *b)
{
	return strcmp((*(const rc_value *const *)a)->key, (*(const rc_value *const *)b)->key);
}

/* the controller's bend per core control (-1..1 each, summed per control): sticks, SMEAR on Decay, FLASH
 * on Brightness */
static void rc_pad_bends(const recur_source *f, float bend[RC_C_COUNT])
{
	memset(bend, 0, sizeof(float) * RC_C_COUNT);
	for (int ax = 0; ax < RC_PAD_IN; ax++)
		bend[rc_pad_target(f, ax)] += f->pad_bend[ax];
	bend[RC_C_DECAY] += f->pad_smear_env;
	bend[RC_C_BRIGHTNESS] += RC_PAD_FLASH_AMOUNT * f->pad_flash_env;
}

static void rc_modulated(const recur_source *f, float mb[RC_C_COUNT], float mu[RC_MAX_UNIFORMS],
			 unsigned char *routed)
{
	enum { N = RC_C_COUNT + RC_MAX_UNIFORMS };
	float amt[N][RC_MOD_SOURCES];
	unsigned char hit[N];
	memcpy(mb, f->base, sizeof(f->base));
	for (int i = 0; i < RC_MAX_UNIFORMS; i++)
		mu[i] = f->uval[i][0];
	memset(hit, 0, sizeof(hit));
	if (routed)
		memset(routed, 0, N);
	/* the routes in key order, so which ones act past the cap never depends on how the list was filled */
	const rc_value *order[RC_MOD_ORDER_MAX];
	size_t no = 0;
	for (size_t i = 0; i < f->mod_routes.count && no < RC_MOD_ORDER_MAX; i++)
		order[no++] = &f->mod_routes.items[i];
	qsort(order, no, sizeof(order[0]), rc_route_cmp);
	int n = 0;
	for (size_t i = 0; i < no && n < RC_MOD_MAX_ROUTES; i++) {
		const rc_value *r = order[i];
		int lfo;
		const char *target;
		float a = rc_clampf(r->v[0], -1.0f, 1.0f);
		if (fabsf(a) < 1e-6f || !rc_mod_key_parse(r->key, &lfo, &target))
			continue;
		int t = rc_route_target(f->ulist, target);
		if (t < 0)
			continue;
		if (t >= RC_C_COUNT && !(f->ulist->u[t - RC_C_COUNT].max > f->ulist->u[t - RC_C_COUNT].min))
			continue; /* no range to move within: takes no slot */
		if (!hit[t]) {
			hit[t] = 1;
			memset(amt[t], 0, sizeof(amt[t]));
		}
		amt[t][lfo] += a;
		n++;
	}
	for (int t = 0; t < N; t++) {
		if (!hit[t])
			continue;
		if (t < RC_C_COUNT) {
			const rc_control_def *d = rc_control_def_get((rc_control_id)t);
			mb[t] = rc_mod_apply(mb[t], d->min, d->max, 0, f->mod_src, amt[t]);
		} else {
			const rc_uniform *u = &f->ulist->u[t - RC_C_COUNT];
			if (!(u->max > u->min))
				continue; /* no range to move within */
			mu[t - RC_C_COUNT] = rc_mod_apply(mu[t - RC_C_COUNT], u->min, u->max, u->type == RC_U_INT, f->mod_src, amt[t]);
		}
		if (routed)
			routed[t] = 1;
	}
	/* the controller's bends, after the LFOs: + bend x half the range, clamped (rc_mod_apply's rule).
	 * Core controls only; a macro-bound @int uniform is rounded from its macro as always. */
	float bend[RC_C_COUNT];
	rc_pad_bends(f, bend);
	for (int t = 0; t < RC_C_COUNT; t++) {
		if (bend[t] == 0.0f)
			continue;
		const rc_control_def *d = rc_control_def_get((rc_control_id)t);
		mb[t] = rc_pad_keep(mb[t], bend[t], d->min, d->max, 0);
		if (routed)
			routed[t] = 1;
	}
}

/* (tick) what recur_state reads: the values rendered now and the running uniforms. This thread is the
 * only writer of base/uval/ulist, so reading them here needs no graphics lock. */
static void rc_publish(recur_source *f)
{
	rc_valueset live = {0}, eff = {0};
	rc_values_live(f, &live);
	float mb[RC_C_COUNT], mu[RC_MAX_UNIFORMS];
	unsigned char routed[RC_C_COUNT + RC_MAX_UNIFORMS];
	rc_modulated(f, mb, mu, routed);
	struct dstr k = {0};
	for (int t = 0; t < RC_C_COUNT + RC_MAX_UNIFORMS; t++) {
		if (!routed[t])
			continue;
		if (t < RC_C_COUNT) {
			rc_valueset_set(&eff, rc_control_def_get((rc_control_id)t)->key, 1, &mb[t], RC_LERP_FLOAT);
		} else {
			rc_uniform_key(&k, &f->ulist->u[t - RC_C_COUNT]);
			rc_valueset_set(&eff, k.array, 1, &mu[t - RC_C_COUNT], RC_LERP_FLOAT);
		}
	}
	dstr_free(&k);
	rc_valueset pb = {0};
	float bend[RC_C_COUNT];
	rc_pad_bends(f, bend);
	for (int t = 0; t < RC_C_COUNT; t++)
		if (bend[t] != 0.0f)
			rc_valueset_set(&pb, rc_control_def_get((rc_control_id)t)->key, 1, &bend[t], RC_LERP_FLOAT);
	pthread_mutex_lock(&f->state_mutex);
	rc_valueset_free(&f->pub_bend);
	f->pub_bend = pb;
	f->pub_kick = f->hue_kick;
	f->pub_pair = f->pad_pair;
	rc_valueset_free(&f->pub_live);
	f->pub_live = live;
	rc_valueset_free(&f->pub_eff);
	f->pub_eff = eff;
	memcpy(f->pub_lfo, f->lfo_params, sizeof(f->pub_lfo));
	memcpy(f->pub_lfo_out, f->lfo_out, sizeof(f->pub_lfo_out));
	memcpy(f->pub_lfo_cycle, f->lfo.phase, sizeof(f->pub_lfo_cycle));
	f->pub_beat = f->lfo.beat;
	f->pub_t = f->time;
	f->pub_bpm = f->lfo.bpm;
	if (!f->pub_ok || f->pub_ul_gen != f->ulist_gen) {
		bfree(f->pub_ul);
		f->pub_ul = f->ulist ? bmemdup(f->ulist, sizeof(*f->ulist)) : NULL;
		f->pub_ul_gen = f->ulist_gen;
	}
	f->pub_ok = 1;
	pthread_mutex_unlock(&f->state_mutex);
}

static void rc_tick(void *data, float seconds)
{
	recur_source *f = data;
	/* the settings copy the last update asked the UI thread for */
	pthread_mutex_lock(&f->state_mutex);
	obs_data_t *snap = f->snap_next;
	long snap_epoch = f->snap_next_epoch;
	f->snap_next = NULL;
	pthread_mutex_unlock(&f->state_mutex);
	if (snap) {
		rc_apply_settings(f, snap, snap_epoch);
		obs_data_release(f->snap_cur);
		f->snap_cur = snap;
	} else if (os_atomic_load_long(&f->snap_queued) && !os_atomic_load_long(&rc_ui_ran) &&
		   os_gettime_ns() - f->snap_queued_ns > RC_UI_WAIT_NS) {
		/* no UI thread runs tasks: the settings rule, read here */
		if (!os_atomic_set_long(&rc_ui_missing, 1))
			blog(LOG_WARNING, "[recur] no UI task handler: settings are read on the video thread");
		os_atomic_set_long(&f->snap_queued, 0);
		obs_data_t *st = obs_source_get_settings(f->self);
		rc_apply_settings(f, st, LONG_MAX);
		obs_data_release(f->snap_cur);
		f->snap_cur = st;
	}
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
		if (f->snap_cur)
			rc_read_values(f, f->snap_cur);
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
	/* last: the morph overrides the settings' values read above */
	if (f->morphing) {
		double t = f->morph_dur > 0.0 ? (f->time - f->morph_t0) / f->morph_dur : 1.0;
		rc_valueset cur = {0};
		if (t < 1.0)
			rc_valueset_lerp(&f->morph_from, &f->morph_to, (float)t, &cur);
		obs_enter_graphics();
		rc_values_apply(f, t < 1.0 ? &cur : &f->morph_to);
		obs_leave_graphics();
		rc_valueset_free(&cur);
		if (t >= 1.0)
			rc_morph_stop(f);
	}
	rc_pad_step(f, seconds);
	/* the LFOs, after the morph (it may change their params): a tap puts the beat on a bar start, so
	 * the tap is beat 1 (the beat at the tap moves up to the next whole bar) */
	pthread_mutex_lock(&f->state_mutex);
	uint64_t tap = f->tap_ns;
	f->tap_ns = 0;
	pthread_mutex_unlock(&f->state_mutex);
	if (tap) {
		uint64_t now = os_gettime_ns();
		double ago = now > tap ? (double)(now - tap) / 1e9 : 0.0;
		/* the beat at the tap, as it will read once this tick's step has run */
		double b = f->lfo.beat + ((double)seconds - ago) * (double)f->bpm / 60.0;
		f->lfo.beat += ceil(b / 4.0) * 4.0 - b;
	}
	rc_lfo_step(&f->lfo, f->lfo_params, f->bpm, seconds);
	for (int i = 0; i < RC_LFO_COUNT; i++)
		f->lfo_out[i] = rc_lfo_value(&f->lfo, &f->lfo_params[i], i);
	/* what the source hears this frame: audio uniforms and the LOW/MID/HIGH/FLOW sources */
	rc_listen_tick(f->listen, seconds, &f->aud);
	for (int i = 0; i < RC_LFO_COUNT; i++)
		f->mod_src[i] = f->lfo_out[i];
	for (int i = 0; i < 4; i++)
		f->mod_src[RC_MOD_LOW + i] = f->aud.src[i];
	rc_publish(f);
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
	/* new (cleared) buffers: a freeze would hold an empty picture, so it ends, and stepping restarts */
	os_atomic_set_long(&f->frozen, 0);
	f->frame_no = 0.0;
	f->sim_clear = 1; /* a resize clears the simulation too, fixed-size states included */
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

/* a patch uniform's effect param: the prelude renames HLSL-only keywords (line, point, sample, ...) to
 * rc_kw_<name>, so a uniform with such a name is found under that name */
static gs_eparam_t *rc_param_for(gs_effect_t *e, const char *name)
{
	gs_eparam_t *p = gs_effect_get_param_by_name(e, name);
	if (!p) {
		static const char *const kw[] = {"line", "point", "triangle", "lineadj", "triangleadj", "precise",
						 "sample", "centroid", "noperspective", "groupshared", "snorm", "unorm"};
		for (size_t i = 0; i < sizeof(kw) / sizeof(kw[0]); i++)
			if (!strcmp(name, kw[i])) {
				char buf[64];
				snprintf(buf, sizeof(buf), "rc_kw_%s", name);
				return gs_effect_get_param_by_name(e, buf);
			}
	}
	return p;
}

static void rc_sim_bind(recur_source *f, gs_effect_t *e);

/* every value a pass reads; gs_technique_end clears them all, so this runs before each pass */
static void rc_set_uniforms(recur_source *f, gs_effect_t *e, int w, int h, gs_texture_t *prev, gs_texture_t *gen,
			    gs_texture_t *in)
{
	float dt = f->last_dt;
	/* modulated copies; dt scaling applies to the modulated value */
	float mb[RC_C_COUNT], mu[RC_MAX_UNIFORMS];
	if (f->sim_mod_cached) {
		memcpy(mb, f->sim_mb, sizeof(mb));
		memcpy(mu, f->sim_mu, sizeof(mu));
	} else {
		rc_modulated(f, mb, mu, NULL);
	}
	/* a sim step is one 1/60 s tick, whatever the frame took: per-tick zoom/rotate/decay/hue amounts */
	rc_frame_controls fc = rc_controls_for_frame(mb, f->sim_mod_cached ? (float)(1.0 / 60.0) : dt); /* RC_SIM_TICK */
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
	set_f(e, "iHuePhase", (float)f->hue_phase);
	gs_eparam_t *p = gs_effect_get_param_by_name(e, "iResolution");
	if (p) {
		struct vec2 v;
		vec2_set(&v, (float)w, (float)h);
		gs_effect_set_vec2(p, &v);
	}
	set_f(e, "iFrame", (float)f->frame_no);
	for (int i = 0; i < RC_LFO_COUNT; i++) {
		snprintf(name, sizeof(name), "lfo%d", i + 1);
		set_f(e, name, f->lfo_out[i]);
	}
	/* what the source hears (recur_listen): all 0 with no audio */
	set_f(e, "iLevel", f->aud.level);
	set_f(e, "iBass", f->aud.bass);
	set_f(e, "iMid", f->aud.mid);
	set_f(e, "iHigh", f->aud.high);
	set_f(e, "iOnset", f->aud.onset);
	set_f(e, "iKick", f->aud.kick);
	set_f(e, "iSnare", f->aud.snare);
	set_f(e, "iHat", f->aud.hat);
	set_f(e, "iFlow", f->aud.flow);
	set_f(e, "iAudio", f->aud.active);
	/* transparency is the host's job: patches never handle alpha */
	set_f(e, "rcAlpha", f->alpha);
	set_f(e, "rcAlphaThreshold", f->alpha_threshold);
	set_f(e, "rcAlphaSoftness", f->alpha_softness < 0.01f ? 0.01f : f->alpha_softness);
	set_f(e, "rcHueKick", f->hue_kick); /* the controller's hue kick, a final rotation in turns */
	set_f(e, "iSeed", f->sim_seed);
	if (f->sim.nstates) {
		set_f(e, "iStep", (float)f->sim_istep);
		if (f->sim_ok)
			rc_sim_bind(f, e);
	}

	if (!f->ulist)
		return;
	for (int i = 0; i < f->ulist->count; i++) {
		const rc_uniform *u = &f->ulist->u[i];
		gs_eparam_t *up = rc_param_for(e, u->name);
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
			float v = rc_uniform_value(u, mu[i], fc.macro);
			if (info.type == GS_SHADER_PARAM_INT)
				gs_effect_set_int(up, (int)lroundf(v));
			else
				gs_effect_set_float(up, v);
		}
	}
}

/* ------------------------------------------------------------------------------------------- simulation */

/* every state's latest value, size and texel size; a step's own target is its read side (ping-pong) */
static void rc_sim_bind(recur_source *f, gs_effect_t *e)
{
	char name[48];
	for (int i = 0; i < f->sim.nstates; i++) {
		snprintf(name, sizeof(name), "rcState%d", i);
		set_tex(e, name, gs_texrender_get_texture(f->sim_tr[i][f->sim_read[i]]));
		struct vec2 v;
		snprintf(name, sizeof(name), "%sSize", f->sim.s[i].name);
		gs_eparam_t *p = rc_param_for(e, name);
		vec2_set(&v, (float)f->sim_w[i], (float)f->sim_h[i]);
		if (p)
			gs_effect_set_vec2(p, &v);
		snprintf(name, sizeof(name), "%sTexel", f->sim.s[i].name);
		p = rc_param_for(e, name);
		vec2_set(&v, 1.0f / (float)f->sim_w[i], 1.0f / (float)f->sim_h[i]);
		if (p)
			gs_effect_set_vec2(p, &v);
	}
}

/* Matches the state buffers to the running declarations at a w x h output: new (cleared) buffers when
 * the count, a size or a precision changed, a clear when one is due (resize, fresh start). */
static void rc_sim_prepare(recur_source *f, int w, int h)
{
	const rc_sim_decl *d = &f->sim;
	int same = d->nstates == f->sim_n;
	int sw[RC_SIM_MAX_STATES], sh[RC_SIM_MAX_STATES];
	for (int i = 0; i < d->nstates; i++) {
		rc_sim_state_size(&d->s[i], w, h, &sw[i], &sh[i]);
		same = same && sw[i] == f->sim_w[i] && sh[i] == f->sim_h[i] && d->s[i].full == f->sim_full[i];
	}
	if (!same) {
		rc_sim_destroy(f);
		for (int i = 0; i < d->nstates; i++) {
			enum gs_color_format fmt = d->s[i].full ? GS_RGBA32F : GS_RGBA16F;
			f->sim_tr[i][0] = gs_texrender_create(fmt, GS_ZS_NONE);
			f->sim_tr[i][1] = gs_texrender_create(fmt, GS_ZS_NONE);
			f->sim_w[i] = sw[i];
			f->sim_h[i] = sh[i];
			f->sim_full[i] = d->s[i].full;
		}
		f->sim_n = d->nstates;
		f->sim_clear = 1;
	}
	if (f->sim_clear) {
		for (int i = 0; i < f->sim_n; i++) {
			rc_clear_tr(f->sim_tr[i][0], f->sim_w[i], f->sim_h[i], 0.0f);
			rc_clear_tr(f->sim_tr[i][1], f->sim_w[i], f->sim_h[i], 0.0f);
			f->sim_read[i] = 0;
		}
		f->sim_clear = 0;
		f->sim_acc = 0.0;
		os_atomic_set_long(&f->sim_ticks, 0);
		os_atomic_set_long(&f->sim_frames, 0);
	}
	f->sim_ok = 1;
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

/* Runs the simulation for a stepped frame of dt seconds: fixed 1/60 s ticks, at most 2 per frame (a slow
 * frame catches up, a long stall is dropped); a fresh start ticks at once so its first frame shows a
 * stepped state. Each tick draws the steps in order, a repeated step N times (iStep 0..N-1). */
#define RC_SIM_TICK (1.0 / 60.0)
#define RC_SIM_CATCH_UP 2
static void rc_sim_run(recur_source *f, gs_effect_t *e, int w, int h, double dt, gs_texture_t *prev)
{
	f->sim_acc += dt;
	int ticks = (int)floor(f->sim_acc / RC_SIM_TICK + 1e-6);
	if (ticks < 1 && f->frame_no == 0.0)
		ticks = 1;
	if (ticks > RC_SIM_CATCH_UP)
		ticks = RC_SIM_CATCH_UP;
	f->sim_acc -= ticks * RC_SIM_TICK;
	if (f->sim_acc < 0.0 || f->sim_acc >= RC_SIM_TICK)
		f->sim_acc = f->sim_acc < 0.0 ? 0.0 : fmod(f->sim_acc, RC_SIM_TICK);
	char tech[16];
	rc_modulated(f, f->sim_mb, f->sim_mu, NULL);
	f->sim_mod_cached = ticks > 0;
	for (int t = 0; t < ticks; t++) {
		float tick_time = (float)(f->time - (double)(ticks - 1 - t) * RC_SIM_TICK);
		for (int k = 0; k < f->sim.nsteps; k++) {
			const rc_sim_step *st = &f->sim.st[k];
			int i = st->target;
			snprintf(tech, sizeof(tech), "Step%d", k);
			for (int r = 0; r < st->repeat; r++) {
				f->sim_istep = r;
				rc_set_uniforms(f, e, w, h, prev, gs_texrender_get_texture(f->gen_tr),
						gs_texrender_get_texture(f->in_tr));
				set_f(e, "iDelta", (float)RC_SIM_TICK);
				set_f(e, "iTime", tick_time);
				rc_pass(f->sim_tr[i][1 - f->sim_read[i]], e, tech, f->sim_w[i], f->sim_h[i]);
				f->sim_read[i] = 1 - f->sim_read[i];
			}
		}
	}
	f->sim_istep = 0;
	f->sim_mod_cached = 0;
	os_atomic_set_long(&f->sim_ticks, os_atomic_load_long(&f->sim_ticks) + ticks);
	os_atomic_set_long(&f->sim_frames, os_atomic_load_long(&f->sim_frames) + 1);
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

/* ------------------------------------------------------------------------------------------- render time */

static void rc_gpu_add(recur_source *f, double ms, long kind)
{
	os_atomic_set_long(&f->gpu_kind, kind);
	uint64_t now = os_gettime_ns();
	f->gpu_acc_ms += ms;
	f->gpu_acc_n++;
	if (!f->gpu_win_ns)
		f->gpu_win_ns = now;
	/* the mean of the last whole second; the running mean until the first second is done */
	int window_done = now - f->gpu_win_ns >= 1000000000ULL;
	if (window_done || !f->gpu_published)
		os_atomic_set_long(&f->gpu_us, (long)(f->gpu_acc_ms / f->gpu_acc_n * 1000.0 + 0.5));
	if (window_done) {
		f->gpu_published = 1;
		f->gpu_acc_ms = 0.0;
		f->gpu_acc_n = 0;
		f->gpu_win_ns = now;
	}
}

/* reads back a GPU timer issued RC_TIMERS renders ago (finished by now, so no stall) */
static void rc_timer_collect(recur_source *f, int s)
{
	uint64_t ticks = 0;
	f->timer_live[s] = 0;
	if (!gs_timer_get_data(f->timer[s], &ticks))
		return;
	if (!ticks) {
		/* macOS OpenGL answers timestamp queries with 0: time the CPU side instead */
		if (++f->timer_zero >= 2 * RC_TIMERS && !f->timer_nonzero) {
			rc_timers_destroy(f);
			f->timer_mode = 2;
			if (os_atomic_set_long(&rc_timer_logged, 2) != 2)
				blog(LOG_INFO, "[recur] render time: GPU timer queries read 0; using the CPU clock");
		}
		return;
	}
	f->timer_nonzero = 1;
	double ms;
	if (f->trange[s]) { /* Direct3D: ticks of the range's frequency */
		bool disjoint = false;
		uint64_t freq = 0;
		if (!gs_timer_range_get_data(f->trange[s], &disjoint, &freq) || disjoint || !freq)
			return;
		ms = (double)ticks * 1000.0 / (double)freq;
	} else { /* OpenGL: nanoseconds */
		ms = (double)ticks / 1e6;
	}
	rc_gpu_add(f, ms, 1);
}

/* starts timing a render: a GPU timer slot (>= 0), or -1 to use the CPU clock from *t0 */
static int rc_timer_begin(recur_source *f, uint64_t *t0)
{
	*t0 = os_gettime_ns();
	if (f->timer_mode == 0) {
		f->timer_mode = 1;
		for (int i = 0; i < RC_TIMERS; i++) {
			f->timer[i] = gs_timer_create();
			f->trange[i] = gs_timer_range_create();
			if (!f->timer[i])
				f->timer_mode = 2;
		}
		if (!os_atomic_set_long(&rc_timer_logged, 1))
			blog(LOG_INFO, "[recur] render time: %s", f->timer_mode == 1 ? "GPU timer queries" : "CPU clock");
	}
	if (f->timer_mode != 1)
		return -1;
	int s = f->timer_next;
	f->timer_next = (s + 1) % RC_TIMERS;
	if (f->timer_live[s])
		rc_timer_collect(f, s);
	if (f->timer_mode != 1)
		return -1;
	if (f->trange[s])
		gs_timer_range_begin(f->trange[s]);
	gs_timer_begin(f->timer[s]);
	return s;
}

static void rc_timer_end(recur_source *f, int s, uint64_t t0)
{
	if (s < 0) {
		rc_gpu_add(f, (double)(os_gettime_ns() - t0) / 1e6, 2);
		return;
	}
	gs_timer_end(f->timer[s]);
	if (f->trange[s])
		gs_timer_range_end(f->trange[s]);
	f->timer_live[s] = 1;
}

static void rc_timers_destroy(recur_source *f)
{
	for (int i = 0; i < RC_TIMERS; i++) {
		gs_timer_destroy(f->timer[i]);
		gs_timer_range_destroy(f->trange[i]);
		f->timer[i] = NULL;
		f->trange[i] = NULL;
		f->timer_live[i] = 0;
	}
}

/* ------------------------------------------------------------------------------------------- crossfade */

/* how far the snapshot has faded out, eased (0 = all snapshot) */
static float rc_fade_level(recur_source *f)
{
	double t = f->fade_dur > 0.0 ? (f->time - f->fade_t0) / f->fade_dur : 1.0;
	t = t < 0.0 ? 0.0 : t > 1.0 ? 1.0 : t;
	return (float)(t * t * (3.0 - 2.0 * t));
}

/* draws the crossfade of `snap` (fading out) and `out` with the current effect */
static void rc_crossfade(gs_effect_t *e, gs_texrender_t *target, gs_texture_t *snap, gs_texture_t *out, float a,
			 int w, int h)
{
	set_tex(e, "rcSnapTex", snap);
	set_tex(e, "rcOutTex", out);
	set_f(e, "rcFade", a);
	if (target)
		rc_pass(target, e, "Crossfade", w, h);
	else
		rc_draw(e, "Crossfade", w, h);
}

/* A new patch is about to be installed: snapshot what the previous one shows (with morph > 0) and
 * clear the buffers, so the new patch starts empty under a crossfade. A snapshot still fading (presets
 * stepped quickly) is folded into the new one: one snapshot texture at most. Video thread. */
static void rc_fresh_start(recur_source *f)
{
	os_atomic_set_long(&f->frozen, 0); /* a freeze would hold the cleared buffer */
	obs_enter_graphics();
	gs_effect_t *e = f->effect;
	int w = f->tw, h = f->th;
	if (e && w > 0 && h > 0 && f->fb[0] && f->morph_s > 0.0 && gs_effect_get_technique(e, "Crossfade")) {
		gs_texrender_t *cap = gs_texrender_create(GS_RGBA, GS_ZS_NONE);
		gs_blend_state_push();
		gs_enable_blending(false);
		rc_set_uniforms(f, e, w, h, gs_texrender_get_texture(f->fb[f->fb_read]), gs_texrender_get_texture(f->gen_tr),
				gs_texrender_get_texture(f->in_tr));
		rc_pass(cap, e, "Output", w, h);
		if (f->snap_tr) {
			gs_texrender_t *mix = gs_texrender_create(GS_RGBA, GS_ZS_NONE);
			rc_crossfade(e, mix, gs_texrender_get_texture(f->snap_tr), gs_texrender_get_texture(cap),
				     rc_fade_level(f), w, h);
			gs_texrender_destroy(cap);
			cap = mix;
		}
		gs_blend_state_pop();
		rc_drop_snapshot(f);
		f->snap_tr = cap;
		f->fade_t0 = f->time;
		f->fade_dur = f->morph_s;
		os_atomic_set_long(&f->snapshots, 1);
	} else {
		rc_drop_snapshot(f);
	}
	if (f->fb[0]) {
		rc_clear_tr(f->gen_tr, w, h, 1.0f);
		rc_clear_tr(f->fb[0], w, h, 1.0f);
		rc_clear_tr(f->fb[1], w, h, 1.0f);
		f->fb_read = 0;
	}
	f->frame_no = 0.0;
	f->sim_clear = 1;
	f->sim_seed = rc_sim_seed();
	obs_leave_graphics();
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
	if (f->sim.nstates)
		rc_sim_prepare(f, w, h);
	else if (f->sim_n)
		rc_sim_destroy(f); /* the patch no longer simulates */
	uint64_t t0;
	int slot = rc_timer_begin(f, &t0);

	/* one feedback step per OBS frame, however many times the source is drawn; a first draw before the
	 * first tick steps too, so it does not show the empty buffer */
	int frozen = os_atomic_load_long(&f->frozen) && f->frame_no != 0.0;
	if (frozen) {
		/* FREEZE: generate and feedback hold (hue phase too); the output pass below keeps playing */
		f->stepped_seq = f->tick_seq;
		f->pending_dt = 0.0;
	}
	if (!frozen && (f->stepped_seq != f->tick_seq || f->frame_no == 0.0)) {
		f->stepped_seq = f->tick_seq;
		float dt = (float)f->pending_dt;
		f->pending_dt = 0.0;
		f->last_dt = dt < 0.0f ? 0.0f : dt > 0.1f ? 0.1f : dt;
		if (f->forced_dt > 0.0)
			f->last_dt = (float)f->forced_dt;
		/* the knob sets the speed, never the phase: turning it changes how fast the hue moves, never where it is */
		float mb[RC_C_COUNT], mu[RC_MAX_UNIFORMS];
		rc_modulated(f, mb, mu, NULL);
		f->hue_phase += (double)mb[RC_C_HUESHIFT] * 60.0 * f->last_dt;
		f->hue_phase -= floor(f->hue_phase);

		gs_texture_t *prev = gs_texrender_get_texture(f->fb[f->fb_read]);
		int wr = 1 - f->fb_read;
		gs_blend_state_push();
		gs_enable_blending(false);
		rc_render_input(f, w, h);
		if (f->sim.nstates) /* the simulation ticks before Generate */
			rc_sim_run(f, e, w, h, f->forced_dt > 0.0 ? f->forced_dt : (double)f->last_dt, prev);
		/* gen_tr is the target of Generate, so it is not bound there */
		rc_set_uniforms(f, e, w, h, prev, NULL, gs_texrender_get_texture(f->in_tr));
		rc_pass(f->gen_tr, e, "Generate", w, h);
		rc_set_uniforms(f, e, w, h, prev, gs_texrender_get_texture(f->gen_tr), gs_texrender_get_texture(f->in_tr));
		rc_pass(f->fb[wr], e, "Feedback", w, h);
		gs_blend_state_pop();
		f->fb_read = wr;
		f->frame_no += 1.0;
	}

	float a = f->snap_tr ? rc_fade_level(f) : 1.0f;
	if (f->snap_tr && (a >= 1.0f || !gs_effect_get_technique(e, "Crossfade")))
		rc_drop_snapshot(f);
	rc_set_uniforms(f, e, w, h, gs_texrender_get_texture(f->fb[f->fb_read]), gs_texrender_get_texture(f->gen_tr),
			gs_texrender_get_texture(f->in_tr));
	if (f->snap_tr) {
		/* the new patch's output into out_tr, then the snapshot fading out over it */
		if (!f->out_tr)
			f->out_tr = gs_texrender_create(GS_RGBA, GS_ZS_NONE);
		gs_blend_state_push();
		gs_enable_blending(false);
		rc_pass(f->out_tr, e, "Output", w, h);
		gs_blend_state_pop();
		rc_crossfade(e, NULL, gs_texrender_get_texture(f->snap_tr), gs_texrender_get_texture(f->out_tr), a, w, h);
	} else {
		rc_draw(e, "Output", w, h);
	}
	rc_timer_end(f, slot, t0);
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
