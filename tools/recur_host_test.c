/* recur_host_test — loads the Recur plugin into the real libobs, headless, with a throwaway config dir,
 * creates a Recur source and checks it renders, survives broken code and changes resolution.
 *
 *   recur_host_test <recur.plugin | recur.dll> <out_dir> [case]
 * Cases (all, in order, when none is given): default_runs broken_code broken_from_start resize input_late
 * uniforms_exposed uniform_kinds input_used input_removed input_renamed alpha_mode input_cycle all_patches dark_input
 * presets_apply preset_edited morph_same_patch morph_retarget preset_save legacy_scene preset_cancel settings_race lfo_routes pad_bends
 * sim_engine audio_react sim_stability live_presets.
 * Each prints
 * "PASS <case>" or "FAIL <case>: why"; exits non-zero on any FAIL. Snapped frames go to <out_dir> as .ppm files.
 * macOS uses /Applications/OBS.app. Windows: run from OBS's bin/64bit with OBS_ROOT=<obs dir> and
 * RECUR_DATA=<staged data dir>. RECUR_VERBOSE=1 prints every log line; RECUR_FRAME_MS=1 prints all_patches'
 * per-frame times; RECUR_PRESET_FRAMES=n renders n frames (default 15) after each preset in presets_apply
 * before its snap (preset_<stem>.ppm); RECUR_PRESET_ONLY=text limits it (and live_presets) to the ids containing text;
 * RECUR_STATE_DUMP=1 also writes each preset's raw recur_state JSON to <out_dir>/state_<stem>.json (the dock
 * preview's fixtures). RECUR_PATCH_ONLY=<id>[,<id>...] limits all_patches to those patches (shipped or not; input
 * patches among them also run with the test picture); RECUR_INPUT_MIX=<0..1> sets Input Mix for those input runs
 * (default 0.5). RECUR_NO_BUDGET=1 skips the 8 ms frame budget (a software GPU, or OBS running alongside):
 * every patch must still compile, render and move. RECUR_SIM_DT=<s> gives each source created while it is set a
 * fixed frame time (sim_engine and sim_stability set it themselves); sim_engine reads its fixtures from
 * tools/sim_fixtures (or RECUR_FIXTURES=<dir>). sim_stability runs every patch with a "// @state" line (or
 * those RECUR_PATCH_ONLY names) for 600 frames (RECUR_STAB_FRAMES=n) at 1/30 s with the kick120 feed, at macro min, macro max and
 * LFO 1 on Zoom/Rotate, snapping stab_<id>_<min|max|lfo>. On a software GPU (D3D11 on the Microsoft Basic Render
 * Driver / WARP, or RECUR_SOFTWARE_GPU=1) the frame-rate-dependent checks print SKIP: hue_phase, and
 * dark_input's datamosh smear and slitscan history (its seeding is still checked).
 */
#include <obs.h>
#include <obs-module.h>
#include <graphics/graphics.h>
#include <util/platform.h>
#include <util/threading.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <math.h>
#include <ctype.h>

#define OBS_APP "/Applications/OBS.app/Contents"
#define CANVAS_W 1280
#define CANVAS_H 720
#define HOST_BASE_ALLOCS 2
#ifndef RECUR_FIXTURES
#define RECUR_FIXTURES "tools/sim_fixtures"
#endif /* bmem allocations this harness leaves after obs_shutdown without Recur */

static const char *out_dir;
static char data_dir[1024]; /* the plugin's data folder (holds patches/) */
static int compile_failed;
static int cycle_refused;
static int compiled_ok;
static int compile_fail_count;
static char last_fail[4096];

/* 1 on a software GPU (D3D11's Microsoft Basic Render Driver, i.e. WARP, or RECUR_SOFTWARE_GPU=1): frames
 * take hundreds of ms there, so checks of frame-rate-dependent motion are skipped (see software_gpu()) */
static int warp_adapter;

static void log_handler(int lvl, const char *fmt, va_list args, void *p)
{
	(void)p;
	char buf[8192];
	vsnprintf(buf, sizeof(buf), fmt, args);
	if (strstr(buf, "Microsoft Basic Render Driver"))
		warp_adapter = 1;
	if (strstr(buf, "contains this Recur source"))
		cycle_refused++;
	if (strstr(buf, "[recur] compiled "))
		compiled_ok++;
	if (strstr(buf, "[recur] compile failed")) {
		compile_failed = 1;
		compile_fail_count++;
		snprintf(last_fail, sizeof(last_fail), "%s", buf);
	}
	if (lvl <= LOG_WARNING || strstr(buf, "[recur]") || getenv("RECUR_VERBOSE"))
		printf("%s\n", buf);
}

/* The harness's UI thread is main. Like OBS's handler (Qt::AutoConnection), a task queued on main runs
 * in place, at once; one queued from another thread waits here and runs between frames (pace).
 * `ui_hold` keeps queued tasks waiting, to see what is (not) written before they run. */
typedef struct {
	obs_task_t task;
	void *param;
} ui_task;
static pthread_mutex_t ui_mutex;
static ui_task ui_q[4096];
static int ui_n, ui_hold;
static pthread_t ui_thread;

static void ui_handler(obs_task_t task, void *param, bool wait)
{
	if (wait || pthread_equal(pthread_self(), ui_thread)) { /* `wait` is not used by Recur */
		task(param);
		return;
	}
	pthread_mutex_lock(&ui_mutex);
	if (ui_n < (int)(sizeof(ui_q) / sizeof(ui_q[0])))
		ui_q[ui_n++] = (ui_task){task, param};
	else
		printf("UI task queue full; task dropped\n");
	pthread_mutex_unlock(&ui_mutex);
}

static void ui_drain(void)
{
	while (!ui_hold) {
		ui_task t[64];
		pthread_mutex_lock(&ui_mutex);
		int n = ui_n < 64 ? ui_n : 64;
		memcpy(t, ui_q, sizeof(ui_task) * (size_t)n);
		memmove(ui_q, ui_q + n, sizeof(ui_task) * (size_t)(ui_n - n));
		ui_n -= n;
		pthread_mutex_unlock(&ui_mutex);
		if (!n)
			return;
		for (int i = 0; i < n; i++)
			t[i].task(t[i].param);
	}
}

/* one rendered frame of the source */
typedef struct {
	int w, h;
	uint8_t *rgb; /* w*h*3, NULL when not kept */
	uint8_t *alpha; /* w*h, kept with rgb */
	long sum;
} frame;

static void frame_free(frame *f)
{
	free(f->rgb);
	free(f->alpha);
	f->rgb = NULL;
	f->alpha = NULL;
}

/* Renders the source once at its own size; keeps the pixels when `keep`. With `ms`, stores the wall
 * time of the render plus the readback map (the GPU work has finished once the map returns). */
static frame render_timed(obs_source_t *src, int keep, double *ms)
{
	frame fr = {0};
	fr.w = (int)obs_source_get_width(src);
	fr.h = (int)obs_source_get_height(src);
	if (fr.w <= 0 || fr.h <= 0)
		return fr;
	obs_enter_graphics();
	gs_texrender_t *tr = gs_texrender_create(GS_RGBA, GS_ZS_NONE);
	gs_stagesurf_t *stage = keep ? gs_stagesurface_create(fr.w, fr.h, GS_RGBA) : NULL;
	uint64_t t0 = os_gettime_ns(); /* the harness's own target and stage surface are not timed */
	if (gs_texrender_begin(tr, fr.w, fr.h)) {
		struct vec4 clear;
		vec4_zero(&clear);
		gs_clear(GS_CLEAR_COLOR, &clear, 0, 0);
		gs_ortho(0, (float)fr.w, 0, (float)fr.h, -100, 100);
		obs_source_video_render(src);
		gs_texrender_end(tr);
		uint8_t *data;
		uint32_t ls;
		if (stage) {
			gs_stage_texture(stage, gs_texrender_get_texture(tr));
			if (gs_stagesurface_map(stage, &data, &ls)) {
				if (ms)
					*ms = (double)(os_gettime_ns() - t0) / 1e6;
				fr.rgb = malloc((size_t)fr.w * fr.h * 3);
				fr.alpha = malloc((size_t)fr.w * fr.h);
				for (int y = 0; y < fr.h; y++)
					for (int x = 0; x < fr.w; x++) {
						uint8_t *px = data + y * ls + x * 4, *o = fr.rgb + ((size_t)y * fr.w + x) * 3;
						o[0] = px[0];
						o[1] = px[1];
						o[2] = px[2];
						fr.alpha[(size_t)y * fr.w + x] = px[3];
						fr.sum += px[0] + px[1] + px[2];
					}
				gs_stagesurface_unmap(stage);
			}
		}
	}
	gs_stagesurface_destroy(stage);
	gs_texrender_destroy(tr);
	obs_leave_graphics();
	return fr;
}

static frame render(obs_source_t *src, int keep)
{
	return render_timed(src, keep, NULL);
}

static void write_ppm(const frame *f, const char *name)
{
	char path[1200];
	snprintf(path, sizeof(path), "%s/%s.ppm", out_dir, name);
	FILE *fp = fopen(path, "wb");
	if (!fp)
		return;
	fprintf(fp, "P6\n%d %d\n255\n", f->w, f->h);
	fwrite(f->rgb, 1, (size_t)f->w * f->h * 3, fp);
	fclose(fp);
}

/* paces frames at 60 fps so OBS's video thread ticks the source between renders */
static uint64_t next_due;
static void pace(void)
{
	ui_drain();
	uint64_t now = os_gettime_ns();
	if (!next_due)
		next_due = now;
	next_due += 1000000000ull / 60;
	if (next_due > now)
		os_sleep_ms((uint32_t)((next_due - now) / 1000000));
	else
		next_due = now;
}

/* Renders n frames; returns the last one kept (pixels) so the caller can check it. With `blank`, every
 * frame is read back and *blank counts the unread or all-black ones. */
static frame run_frames_counted(obs_source_t *src, int n, int *blank)
{
	frame last = {0};
	if (blank)
		*blank = 0;
	for (int i = 0; i < n; i++) {
		pace();
		frame_free(&last);
		last = render(src, blank || i == n - 1);
		if (blank && (!last.rgb || last.sum <= 0))
			(*blank)++;
	}
	return last;
}

static frame run_frames(obs_source_t *src, int n)
{
	return run_frames_counted(src, n, NULL);
}

/* OBS's video clock (ns): what the source's ticks are timed by. While the video thread lags (a software GPU)
 * it falls behind wall time, so timing windows are measured on it, not on os_gettime_ns(). */
static uint64_t obs_now(void)
{
	return obs_get_video_frame_time();
}

/* The source's time for one feedback step: OBS's clock since the last step, clamped to 0.1 s as the source
 * clamps it (so a stall never jumps the picture). On a software GPU every frame is a clamped step, so
 * time-based motion runs slower than the clock; checks of that motion count step time, not clock time. */
#define RC_STEP_MAX_S 0.1
static double step_s(uint64_t *t)
{
	uint64_t now = obs_now();
	double dt = (double)(now - *t) / 1e9;
	*t = now;
	return dt > RC_STEP_MAX_S ? RC_STEP_MAX_S : dt;
}

/* Waits `sec` of OBS's clock with no render of the source (OBS's video thread keeps ticking it), running
 * queued UI tasks: for timing windows a slow GPU would overshoot if they were counted in frames. */
static void wait_s(double sec)
{
	uint64_t end = obs_now() + (uint64_t)(sec * 1e9);
	while (obs_now() < end)
		pace();
}

/* Renders frames for `sec` of OBS's clock (at least one); returns the last one kept. Frame counts assume
 * 60 fps; on a software GPU a frame can take a few hundred ms, and the source's clocks are OBS's. */
static frame run_for(obs_source_t *src, double sec)
{
	uint64_t end = obs_now() + (uint64_t)(sec * 1e9);
	frame last = {0};
	do {
		pace();
		frame_free(&last);
		last = render(src, 1);
	} while (obs_now() < end);
	return last;
}

static int software_gpu(void)
{
	const char *e = getenv("RECUR_SOFTWARE_GPU");
	return warp_adapter || (e && *e && strcmp(e, "0") != 0);
}
#define SOFTWARE_GPU_SKIP "software GPU (WARP), frame timing not representative"

static int fails;
#define FAILF(c, ...)                         \
	do {                                  \
		printf("FAIL %s: ", c);       \
		printf(__VA_ARGS__);          \
		printf("\n");                 \
		fails++;                      \
		return;                       \
	} while (0)

static obs_source_t *src;

static void set_int(const char *k, long long v)
{
	obs_data_t *s = obs_data_create();
	obs_data_set_int(s, k, v);
	obs_source_update(src, s);
	obs_data_release(s);
}

static void case_default_runs(void)
{
	const char *c = "default_runs";
	compile_failed = 0;
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "patch", "default.glsl");
	src = obs_source_create("recur_source", "recur", s, NULL);
	obs_data_release(s);
	if (!src)
		FAILF(c, "obs_source_create(recur_source) returned NULL");
	obs_set_output_source(0, src);
	if (obs_source_get_width(src) != 1280 || obs_source_get_height(src) != 720)
		FAILF(c, "size %ux%u, want 1280x720", obs_source_get_width(src), obs_source_get_height(src));
	frame f30 = run_frames(src, 30);
	frame f120 = run_frames(src, 90);
	if (compile_failed)
		FAILF(c, "compile failed: %s", last_fail);
	if (!f30.rgb || !f120.rgb)
		FAILF(c, "could not read frames back");
	write_ppm(&f30, "default_30");
	write_ppm(&f120, "default_120");
	long long diff = 0, max = (long long)f30.w * f30.h * 3 * 255;
	for (size_t i = 0; i < (size_t)f30.w * f30.h * 3; i++)
		diff += abs((int)f30.rgb[i] - (int)f120.rgb[i]);
	long s30 = f30.sum, s120 = f120.sum;
	frame_free(&f30);
	frame_free(&f120);
	if (s30 <= 0 || s120 <= 0)
		FAILF(c, "blank frame (sum30 %ld, sum120 %ld)", s30, s120);
	if (diff * 100 <= max)
		FAILF(c, "frames 30 and 120 barely differ (%.3f%% of max)", 100.0 * (double)diff / (double)max);
	printf("PASS %s (frame diff %.2f%% of max)\n", c, 100.0 * (double)diff / (double)max);
}

static volatile long prop_refreshes;
static void on_update_properties(void *p, calldata_t *cd)
{
	(void)p;
	(void)cd;
	prop_refreshes++;
}

/* `code` with `line` inserted as line n (1-based); malloc'd */
static char *insert_line(const char *code, int n, const char *line)
{
	char *out = malloc(strlen(code) + strlen(line) + 4);
	const char *p = code;
	for (int i = 0; i < n - 1 && *p; i++) {
		const char *nl = strchr(p, '\n');
		p = nl ? nl + 1 : p + strlen(p);
	}
	size_t head = (size_t)(p - code);
	memcpy(out, code, head);
	out[head] = 0;
	if (head && out[head - 1] != '\n')
		strcat(out, "\n");
	strcat(out, line);
	strcat(out, "\n");
	strcat(out, p);
	return out;
}

/* whether the properties panel of `s` shows an error mentioning `want` */
static int panel_error_of(obs_source_t *s, const char *want)
{
	obs_properties_t *props = obs_source_properties(s);
	obs_property_t *ep = props ? obs_properties_get(props, "last_error") : NULL;
	int shown = ep && obs_property_visible(ep) && obs_property_long_description(ep) &&
		    strstr(obs_property_long_description(ep), want);
	obs_properties_destroy(props);
	return shown;
}

static int panel_error_has(const char *want)
{
	return panel_error_of(src, want);
}

/* the text of a shipped patch (malloc'd by bmem), or NULL */
static char *read_patch(const char *name)
{
	char path[1200];
	snprintf(path, sizeof(path), "%s/patches/%s", data_dir, name);
	return os_quick_read_utf8_file(path);
}

static void case_broken_code(void)
{
	const char *c = "broken_code";
	if (!src)
		FAILF(c, "no source (default_runs must run first)");
	obs_data_t *cur = obs_source_get_settings(src);
	const char *code = obs_data_get_string(cur, "code");
	if (!code || !*code) {
		obs_data_release(cur);
		FAILF(c, "settings 'code' is empty; the source should hold the running patch text");
	}
	/* the default patch with `vec3 x = ;` inserted as line 3 */
	char *good = bstrdup(code);
	char *broken = insert_line(good, 3, "vec3 x = ;");
	obs_data_release(cur);

	compile_failed = 0;
	last_fail[0] = 0;
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "code", broken);
	obs_source_update(src, s); /* OBS applies video sources' updates on its next video tick */
	obs_data_release(s);
	free(broken);
	/* the video thread applies a copy of the settings the UI thread takes: let that copy happen (the
	 * compile waits for the code to rest, so no error is written yet) */
	frame f0 = run_frames(src, 3);
	frame_free(&f0);
	/* settings are written on the UI thread only: held UI tasks leave last_error untouched */
	ui_hold = 1;
	int blank = 0;
	frame f = run_frames_counted(src, 30, &blank);
	cur = obs_source_get_settings(src);
	int early_err = *obs_data_get_string(cur, "last_error") != 0;
	obs_data_release(cur);
	int panel_early = panel_error_has("line 3");
	ui_hold = 0;
	ui_drain();
	if (!compile_failed || !strstr(last_fail, "line 3")) {
		frame_free(&f);
		bfree(good);
		if (!compile_failed)
			FAILF(c, "no '[recur] compile failed' log for broken code");
		FAILF(c, "compile-failed log does not mention line 3: %s", last_fail);
	}
	if (early_err || !panel_early) {
		frame_free(&f);
		bfree(good);
		FAILF(c, "with UI tasks held: settings last_error set %d (want 0), panel shows error %d (want 1)",
		      early_err, panel_early);
	}
	cur = obs_source_get_settings(src);
	int has_err = strstr(obs_data_get_string(cur, "last_error"), "line 3") != NULL;
	obs_data_release(cur);
	if (!has_err) {
		frame_free(&f);
		bfree(good);
		FAILF(c, "settings last_error does not mention line 3 once UI tasks ran");
	}
	if (blank) {
		frame_free(&f);
		bfree(good);
		FAILF(c, "%d of 30 frames blank or unread after broken code", blank);
	}
	write_ppm(&f, "broken");
	frame_free(&f);
	if (!panel_error_has("line 3")) {
		bfree(good);
		FAILF(c, "the properties do not show the shader error");
	}

	/* two more broken edits inside the debounce window: the first is never compiled (the code did not
	 * rest), only the error text changes, so the panel rebuilds once, after the code rests, showing the
	 * latest error */
	signal_handler_t *sh = obs_source_get_signal_handler(src);
	signal_handler_connect(sh, "update_properties", on_update_properties, NULL);
	prop_refreshes = 0;
	compile_fail_count = 0;
	char *b4 = insert_line(good, 1, "vec3 y = ;"), *b5 = insert_line(good, 2, "vec3 z = ;");
	bfree(good);
	obs_data_t *e = obs_data_create();
	obs_data_set_string(e, "code", b4);
	obs_source_update(src, e);
	wait_s(0.1);
	obs_data_set_string(e, "code", b5);
	obs_source_update(src, e);
	obs_data_release(e);
	free(b4);
	free(b5);
	wait_s(0.2); /* still inside the window */
	long early = prop_refreshes;
	f = run_for(src, 1.0); /* 1.0 s after the last edit */
	frame_free(&f);
	long total = prop_refreshes;
	int compiles = compile_fail_count;
	signal_handler_disconnect(sh, "update_properties", on_update_properties, NULL);
	cur = obs_source_get_settings(src);
	int latest = strstr(obs_data_get_string(cur, "last_error"), "line 2,") != NULL;
	obs_data_release(cur);
	if (compiles != 1)
		FAILF(c, "two edits 0.1 s apart compiled %d times, want 1 (compiles wait for the code to rest)",
		      compiles);
	if (early != 0 || total != 1)
		FAILF(c, "error-text edits refreshed the panel %ld times inside the window, %ld in all; want 0 then 1",
		      early, total);
	if (!latest || !panel_error_has("line 2,"))
		FAILF(c, "after the window the shown error is not the latest (line 2)");
	printf("PASS %s (error-text refreshes debounced: %ld)\n", c, total);
}

/* saved code that does not compile, from the very first frame (an OBS restart with broken work): the
 * shipped patch stands in, the user's code and its error stay */
static void case_broken_from_start(void)
{
	const char *c = "broken_from_start";
	char *text = read_patch("default.glsl");
	if (!text)
		FAILF(c, "could not read patches/default.glsl");
	char *broken = insert_line(text, 3, "vec3 x = ;");
	bfree(text);
	compile_failed = 0;
	last_fail[0] = 0;
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "patch", "default.glsl");
	obs_data_set_string(s, "code", broken);
	obs_source_t *bs = obs_source_create("recur_source", "broken_start", s, NULL);
	obs_data_release(s);
	if (!bs) {
		free(broken);
		FAILF(c, "obs_source_create returned NULL");
	}
	int blank = 0;
	frame f = run_frames_counted(bs, 30, &blank);
	obs_data_t *st = obs_source_get_settings(bs);
	int kept = !strcmp(obs_data_get_string(st, "code"), broken);
	int has_err = strstr(obs_data_get_string(st, "last_error"), "line 3") != NULL;
	obs_data_release(st);
	int panel = panel_error_of(bs, "line 3");
	free(broken);
	if (f.rgb)
		write_ppm(&f, "broken_start");
	frame_free(&f);
	obs_source_release(bs);
	if (!compile_failed)
		FAILF(c, "no '[recur] compile failed' log");
	if (blank)
		FAILF(c, "%d of 30 frames blank or unread: nothing stands in for code that never compiled", blank);
	if (!kept)
		FAILF(c, "the saved code was replaced");
	if (!has_err || !panel)
		FAILF(c, "the error is not kept (settings %d, panel %d)", has_err, panel);
	printf("PASS %s\n", c);
}

static void case_resize(void)
{
	const char *c = "resize";
	if (!src)
		FAILF(c, "no source (default_runs must run first)");
	static const struct {
		int res, w, h;
		const char *snap;
	} steps[] = {{720, 1280, 720, "resize_720"}, {1080, 1920, 1080, "resize_1080"}, {540, 960, 540, "resize_540"}};
	for (int i = 0; i < 3; i++) {
		set_int("res", steps[i].res);
		frame f = run_frames(src, 20);
		uint32_t w = obs_source_get_width(src), h = obs_source_get_height(src);
		if ((int)w != steps[i].w || (int)h != steps[i].h) {
			frame_free(&f);
			FAILF(c, "res %d: source is %ux%u, want %dx%d", steps[i].res, w, h, steps[i].w, steps[i].h);
		}
		if (!f.rgb || f.sum <= 0 || f.w != steps[i].w || f.h != steps[i].h) {
			frame_free(&f);
			FAILF(c, "res %d: blank or unread frame", steps[i].res);
		}
		write_ppm(&f, steps[i].snap);
		frame_free(&f);
	}
	/* custom sizes are capped at 4096 */
	obs_data_t *s = obs_data_create();
	obs_data_set_int(s, "res", -1);
	obs_data_set_int(s, "res_w", 5000);
	obs_data_set_int(s, "res_h", 300);
	obs_source_update(src, s);
	obs_data_release(s);
	frame f = run_frames(src, 5);
	uint32_t cw = obs_source_get_width(src), ch = obs_source_get_height(src);
	int fok = f.rgb && f.sum > 0 && f.w == 4096 && f.h == 300;
	frame_free(&f);
	obs_properties_t *props = obs_source_properties(src);
	obs_property_t *pw = obs_properties_get(props, "res_w"), *ph = obs_properties_get(props, "res_h");
	int wmax = pw ? obs_property_int_max(pw) : 0, hmax = ph ? obs_property_int_max(ph) : 0;
	obs_properties_destroy(props);
	set_int("res", 720);
	f = run_frames(src, 3);
	frame_free(&f);
	if (cw != 4096 || ch != 300 || !fok)
		FAILF(c, "custom 5000x300: source is %ux%u (frame ok %d), want 4096x300", cw, ch, fok);
	if (wmax != 4096 || hmax != 4096)
		FAILF(c, "custom size property max %dx%d, want 4096x4096", wmax, hmax);
	printf("PASS %s\n", c);
}

/* input named before it exists (as on scene-collection load) must be picked up once it appears */
static void case_input_late(void)
{
	const char *c = "input_late";
	if (!src)
		FAILF(c, "no source (default_runs must run first)");
	obs_data_t *s = obs_data_create();
	obs_data_set_int(s, "res", 720);
	obs_data_set_string(s, "input_source", "late");
	obs_data_set_double(s, "inputMix", 1.0);
	obs_source_update(src, s);
	obs_data_release(s);
	frame f = run_frames(src, 10);
	frame_free(&f);

	obs_data_t *cs = obs_data_create();
	obs_data_set_int(cs, "color", 0xFFFF00FF); /* ABGR: magenta */
	obs_data_set_int(cs, "width", 1280);
	obs_data_set_int(cs, "height", 720);
	obs_source_t *late = obs_source_create("color_source_v3", "late", cs, NULL);
	obs_data_release(cs);
	if (!late)
		FAILF(c, "could not create color_source_v3");
	f = run_frames(src, 30);
	int ok = f.rgb != NULL, r = 0, g = 0, b = 0;
	if (ok) {
		const uint8_t *px = f.rgb + ((size_t)(f.h / 2) * f.w + f.w / 2) * 3;
		r = px[0];
		g = px[1];
		b = px[2];
		write_ppm(&f, "input_late");
	}
	frame_free(&f);
	obs_source_remove(late);
	obs_source_release(late);
	if (!ok)
		FAILF(c, "could not read frame back");
	if (!(r > 150 && b > 150 && g < 100))
		FAILF(c, "centre pixel (%d, %d, %d) is not magenta: the late input was never picked up", r, g, b);
	printf("PASS %s (centre %d, %d, %d)\n", c, r, g, b);
}

static void set_str(const char *k, const char *v)
{
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, k, v);
	obs_source_update(src, s);
	obs_data_release(s);
}

static void set_dbl(const char *k, double v)
{
	obs_data_t *s = obs_data_create();
	obs_data_set_double(s, k, v);
	obs_source_update(src, s);
	obs_data_release(s);
}

static void set_bool(const char *k, bool v)
{
	obs_data_t *s = obs_data_create();
	obs_data_set_bool(s, k, v);
	obs_source_update(src, s);
	obs_data_release(s);
}

/* empty code reloads the chosen patch (default.glsl) */
/* code that defines no stage, so the built-in generate/feedback/output run (three soft orbs on black): the
 * known, mostly dark frame the uniform and transparency cases build on (default.glsl has its own look) */
static void reload_default(void)
{
	set_str("code", "// built-in stages\n");
	frame f = run_frames(src, 3);
	frame_free(&f);
}

static obs_data_t *rstate(obs_source_t *s);

/* the item of recur_state array `arr` whose `field` is `val` (addref'd), or NULL */
static obs_data_t *st_find(obs_data_t *st, const char *arr, const char *field, const char *val)
{
	obs_data_array_t *a = st ? obs_data_get_array(st, arr) : NULL;
	obs_data_t *hit = NULL;
	for (size_t i = 0; a && i < obs_data_array_count(a) && !hit; i++) {
		obs_data_t *it = obs_data_array_item(a, i);
		if (!strcmp(obs_data_get_string(it, field), val))
			hit = it;
		else
			obs_data_release(it);
	}
	obs_data_array_release(a);
	return hit;
}

/* a patch-declared uniform becomes a control: macro-driven ones label their macro in recur_state and get
 * no control of their own; the properties list carries no sliders (the dock plays them) */
static void case_uniforms_exposed(void)
{
	const char *c = "uniforms_exposed";
	if (!src)
		FAILF(c, "no source (default_runs must run first)");
	reload_default();
	obs_data_t *cur = obs_source_get_settings(src);
	const char *code = obs_data_get_string(cur, "code");
	static const char *extra = "\nuniform float warp = 0.3; // @range 0 2 @macro 1 @label \"Warp\"\n"
				   "// @group Look\n"
				   "uniform float glow = 0.5; // @range 0 1 @label \"Glow\"\n";
	char *patched = malloc(strlen(code) + strlen(extra) + 1);
	strcpy(patched, code);
	strcat(patched, extra);
	obs_data_release(cur);
	compile_failed = 0;
	set_str("code", patched);
	free(patched);
	frame f = run_frames(src, 30); /* edits compile once the code rests (0.3 s) */
	frame_free(&f);
	if (compile_failed)
		FAILF(c, "patch with `warp` did not compile: %s", last_fail);
	obs_data_t *st = rstate(src);
	if (!st)
		FAILF(c, "no recur_state");
	obs_data_t *m1 = st_find(st, "macros", "label", "Warp");
	int m1_used = m1 && obs_data_get_bool(m1, "used") && obs_data_get_int(m1, "n") == 1;
	obs_data_t *uw = st_find(st, "uniforms", "key", "u.warp"), *ug = st_find(st, "uniforms", "key", "u.glow");
	int glow_ok = ug && !strcmp(obs_data_get_string(ug, "label"), "Glow") &&
		      !strcmp(obs_data_get_string(ug, "group"), "Look") && obs_data_get_double(ug, "max") == 1.0;
	obs_data_release(m1);
	obs_data_release(uw);
	obs_data_release(ug);
	obs_data_release(st);
	obs_properties_t *props = obs_source_properties(src);
	if (!props)
		FAILF(c, "obs_source_properties returned NULL");
	int sliders = obs_properties_get(props, "u.glow") || obs_properties_get(props, "zoom") ||
		      obs_properties_get(props, "macro1");
	int has_err = obs_properties_get(props, "last_error") != NULL &&
		      obs_property_visible(obs_properties_get(props, "last_error"));
	int kept = obs_properties_get(props, "preset") &&
		   obs_properties_get(props, "code") && obs_properties_get(props, "input_source") &&
		   obs_properties_get(props, "res");
	obs_properties_destroy(props);
	if (!m1_used)
		FAILF(c, "recur_state macro 1 is not labelled 'Warp' and used");
	if (uw)
		FAILF(c, "recur_state lists macro-bound u.warp as its own control");
	if (!glow_ok)
		FAILF(c, "recur_state has no u.glow labelled 'Glow' in group 'Look' with max 1");
	if (sliders)
		FAILF(c, "the properties list still has control sliders");
	if (!kept)
		FAILF(c, "the properties list lacks preset/code/input/resolution");
	if (has_err)
		FAILF(c, "the shader error line is visible with no error");
	printf("PASS %s\n", c);
}

/* toggle-float, bool and colour uniforms reach the shader: each colours its half of the frame */
static const char *kinds_patch = "uniform float flag = 1.0; // @toggle\n"
				 "uniform bool lit = true;\n"
				 "uniform vec3 tint = vec3(1.0, 0.0, 1.0); // @color\n"
				 "vec4 output(vec2 uv) {\n"
				 "    vec3 right = lit ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, 1.0);\n"
				 "    return vec4(uv.x < 0.5 ? tint * flag : right, 1.0);\n"
				 "}\n";

static void px_at(const frame *f, int x, int y, int *rgb)
{
	const uint8_t *p = f->rgb + ((size_t)y * f->w + x) * 3;
	rgb[0] = p[0];
	rgb[1] = p[1];
	rgb[2] = p[2];
}

/* pixel matches a 0/1 colour within a margin */
static int px_is(const int *rgb, int r, int g, int b)
{
	int want[3] = {r, g, b};
	for (int i = 0; i < 3; i++)
		if (want[i] ? rgb[i] < 200 : rgb[i] > 50)
			return 0;
	return 1;
}

static void case_uniform_kinds(void)
{
	const char *c = "uniform_kinds";
	compile_failed = 0;
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "code", kinds_patch);
	obs_source_t *ks = obs_source_create("recur_source", "kinds", s, NULL);
	obs_data_release(s);
	if (!ks)
		FAILF(c, "obs_source_create returned NULL");
	static const struct {
		int flag, lit;
		long long tint; /* ABGR */
		int l[3], r[3];
		const char *what;
	} steps[] = {
		{1, 1, -1, {1, 0, 1}, {0, 1, 0}, "defaults (toggle on, bool true, magenta)"},
		{0, 0, 0xFF00FFFFLL, {0, 0, 0}, {0, 0, 1}, "toggle off, bool false"},
		{1, 0, 0xFF00FFFFLL, {1, 1, 0}, {0, 0, 1}, "toggle on, tint yellow"},
	};
	char why[256] = "";
	for (size_t i = 0; i < sizeof(steps) / sizeof(steps[0]) && !*why; i++) {
		if (i) {
			obs_data_t *u = obs_data_create();
			obs_data_set_bool(u, "u.flag", steps[i].flag);
			obs_data_set_bool(u, "u.lit", steps[i].lit);
			obs_data_set_int(u, "u.tint", steps[i].tint);
			obs_source_update(ks, u);
			obs_data_release(u);
		}
		frame f = run_frames(ks, 10);
		if (!f.rgb) {
			snprintf(why, sizeof(why), "%s: could not read frame back", steps[i].what);
		} else {
			int l[3], r[3];
			px_at(&f, f.w / 4, f.h / 2, l);
			px_at(&f, 3 * f.w / 4, f.h / 2, r);
			if (!px_is(l, steps[i].l[0], steps[i].l[1], steps[i].l[2]) ||
			    !px_is(r, steps[i].r[0], steps[i].r[1], steps[i].r[2]))
				snprintf(why, sizeof(why), "%s: left (%d, %d, %d) right (%d, %d, %d)", steps[i].what, l[0],
					 l[1], l[2], r[0], r[1], r[2]);
			if (i == 0)
				write_ppm(&f, "uniform_kinds");
		}
		frame_free(&f);
	}
	obs_data_t *st = rstate(ks);
	obs_data_t *pf = st_find(st, "uniforms", "key", "u.flag"), *pl = st_find(st, "uniforms", "key", "u.lit"),
		   *pt = st_find(st, "uniforms", "key", "u.tint");
	int kinds_ok = pf && pl && pt && !strcmp(obs_data_get_string(pf, "type"), "bool") &&
		       !strcmp(obs_data_get_string(pl, "type"), "bool") && !strcmp(obs_data_get_string(pt, "type"), "color");
	obs_data_release(pf);
	obs_data_release(pl);
	obs_data_release(pt);
	obs_data_release(st);
	obs_source_release(ks);
	if (compile_failed)
		FAILF(c, "kinds patch did not compile: %s", last_fail);
	if (*why)
		FAILF(c, "%s", why);
	if (!kinds_ok)
		FAILF(c, "recur_state should list u.flag/u.lit as bool and u.tint as color");
	printf("PASS %s\n", c);
}

/* iHuePhase: the hue phase the host accumulates from Hue Shift (turns, wrapped to 0..1). It holds still at
 * Hue Shift 0, moves by about 60 * hueShift turns a second, and a knob move changes its speed without a
 * jump (an iTime-scaled hue would leap by 60 * the change * seconds since start) */
static const char *hue_patch = "vec4 output(vec2 uv) { return vec4(iHuePhase, 0.0, 0.0, 1.0); }\n";

static double hue_red(obs_source_t *s)
{
	frame f = run_frames(s, 1);
	double r = -1.0;
	if (f.rgb) {
		int rgb[3];
		px_at(&f, f.w / 2, f.h / 2, rgb);
		r = rgb[0] / 255.0;
	}
	frame_free(&f);
	return r;
}

static void case_hue_phase(void)
{
	const char *c = "hue_phase";
	if (software_gpu()) {
		printf("SKIP %s: %s\n", c, SOFTWARE_GPU_SKIP);
		return;
	}
	compile_failed = 0;
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "code", hue_patch);
	obs_data_set_double(s, "hueShift", 0.0);
	obs_source_t *hs = obs_source_create("recur_source", "hue_phase_test", s, NULL);
	obs_data_release(s);
	if (!hs)
		FAILF(c, "obs_source_create returned NULL");
	frame f = run_frames(hs, 20);
	frame_free(&f);
	double still = hue_red(hs);
	char why[300] = "";
	if (compile_failed)
		snprintf(why, sizeof(why), "hue patch did not compile: %s", last_fail);
	else if (still < 0.0 || still > 0.01)
		snprintf(why, sizeof(why), "iHuePhase %.3f at Hue Shift 0, want 0", still);
	/* Hue Shift 0.003 is 0.003 turns per 60 fps frame: 0.18 turns a second (under one 8-bit step a frame
	 * at 60 fps). The phase follows the source's step time, so the expectation is built from each frame's own step:
	 * a slow (software) GPU takes bigger steps per frame but turns at the same rate. */
	double prev = -1.0, maxstep = 0.0, moved = 0.0, want = 0.0, rate = 0.18;
	if (!*why) {
		obs_data_t *d = obs_data_create();
		obs_data_set_double(d, "hueShift", 0.003);
		obs_source_update(hs, d);
		obs_data_release(d);
		prev = hue_red(hs);
		uint64_t t = obs_now();
		for (int i = 0; i < 90; i++) {
			if (i == 45) {
				d = obs_data_create();
				obs_data_set_double(d, "hueShift", 0.0015);
				obs_source_update(hs, d);
				obs_data_release(d);
			}
			double r = hue_red(hs);
			double dt = step_s(&t);
			want += (i < 45 ? 0.18 : 0.09) * dt;
			double step = r - prev;
			step -= floor(step + 0.5); /* wrapped into [-0.5, 0.5) */
			moved += step;
			/* one frame may not jump further than twice what its own duration accounts for */
			double over = fabs(step) - 2.0 * rate * dt;
			if (over > maxstep)
				maxstep = over;
			rate = i < 44 ? 0.18 : 0.09;
			prev = r;
		}
		/* at 60 fps: 45 frames at 0.18 turns/s + 45 at 0.09, about 0.2 turns */
		if (maxstep > 0.03)
			snprintf(why, sizeof(why), "iHuePhase jumped %.3f turns past its rate in one frame", maxstep);
		else if (fabs(moved - want) > 0.3 * want + 0.02)
			snprintf(why, sizeof(why), "iHuePhase moved %.3f turns over 90 frames, want about %.3f", moved, want);
	}
	obs_source_release(hs);
	if (*why)
		FAILF(c, "%s", why);
	printf("PASS %s (moved %.3f turns, want %.3f; max step past its rate %.4f)\n", c, moved, want, maxstep);
}

static obs_source_t *in_src;

/* the chosen input source shows through with inputMix 1 */
static void case_input_used(void)
{
	const char *c = "input_used";
	if (!src)
		FAILF(c, "no source (default_runs must run first)");
	obs_data_t *cs = obs_data_create();
	obs_data_set_int(cs, "color", 0xFFFF00FF); /* ABGR: magenta */
	obs_data_set_int(cs, "width", 1280);
	obs_data_set_int(cs, "height", 720);
	in_src = obs_source_create("color_source_v3", "in", cs, NULL);
	obs_data_release(cs);
	if (!in_src)
		FAILF(c, "could not create color_source_v3");
	set_str("input_source", "in");
	set_dbl("inputMix", 1.0);
	frame f = run_frames(src, 30);
	int ok = f.rgb != NULL, r = 0, g = 0, b = 0;
	if (ok) {
		const uint8_t *px = f.rgb + ((size_t)(f.h / 2) * f.w + f.w / 2) * 3;
		r = px[0];
		g = px[1];
		b = px[2];
		write_ppm(&f, "input_used");
	}
	frame_free(&f);
	if (!ok)
		FAILF(c, "could not read frame back");
	if (!(r > 150 && b > 150 && g < 100))
		FAILF(c, "centre pixel (%d, %d, %d) is not magenta", r, g, b);
	/* Recur is the channel-0 output (shown + active), so its bound input is too, and stops being when unbound */
	int showing = obs_source_showing(in_src), active = obs_source_active(in_src);
	if (!showing || !active)
		FAILF(c, "bound input under a shown Recur: showing %d active %d, want both", showing, active);
	set_str("input_source", "");
	f = run_frames(src, 5);
	frame_free(&f);
	showing = obs_source_showing(in_src);
	active = obs_source_active(in_src);
	set_str("input_source", "in"); /* bound again for input_removed */
	f = run_frames(src, 5);
	frame_free(&f);
	if (showing || active)
		FAILF(c, "unbound input still showing %d active %d", showing, active);
	printf("PASS %s (centre %d, %d, %d; input shown+active while bound)\n", c, r, g, b);
}

/* the input goes away while in use: no crash, the source keeps rendering */
static void case_input_removed(void)
{
	const char *c = "input_removed";
	if (!src)
		FAILF(c, "no source (default_runs must run first)");
	if (in_src) {
		obs_source_remove(in_src);
		obs_source_release(in_src);
		in_src = NULL;
	}
	frame f = run_frames(src, 30);
	long sum = f.sum;
	int ok = f.rgb != NULL;
	if (ok)
		write_ppm(&f, "input_removed");
	frame_free(&f);
	if (!ok)
		FAILF(c, "could not read frame back");
	if (sum <= 0)
		FAILF(c, "blank frame after the input was removed");
	printf("PASS %s\n", c);
}

/* the bound input is renamed: the saved settings follow, so a restart (re-created from them) binds it */
static void case_input_renamed(void)
{
	const char *c = "input_renamed";
	obs_data_t *cs = obs_data_create();
	obs_data_set_int(cs, "color", 0xFFFF00FF); /* ABGR: magenta */
	obs_data_set_int(cs, "width", 1280);
	obs_data_set_int(cs, "height", 720);
	obs_source_t *in = obs_source_create("color_source_v3", "ren_in", cs, NULL);
	obs_data_release(cs);
	if (!in)
		FAILF(c, "could not create color_source_v3");
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "input_source", "ren_in");
	obs_data_set_double(s, "inputMix", 1.0);
	obs_source_t *rs = obs_source_create("recur_source", "rename_test", s, NULL);
	obs_data_release(s);
	frame f = run_frames(rs, 10);
	frame_free(&f);
	obs_source_set_name(in, "ren_in_renamed");
	f = run_frames(rs, 10);
	frame_free(&f);
	obs_data_t *saved = obs_save_source(rs);
	obs_data_t *st = obs_data_get_obj(saved, "settings");
	char name[128];
	snprintf(name, sizeof(name), "%s", obs_data_get_string(st, "input_source"));
	obs_data_release(st);
	obs_source_release(rs);
	ui_drain();
	obs_source_t *rs2 = obs_load_source(saved);
	obs_data_release(saved);
	f = run_frames(rs2, 30);
	int rgb[3] = {0, 0, 0}, ok = f.rgb != NULL;
	if (ok)
		px_at(&f, f.w / 2, f.h / 2, rgb);
	frame_free(&f);
	obs_source_release(rs2);
	obs_source_remove(in);
	obs_source_release(in);
	if (strcmp(name, "ren_in_renamed") != 0)
		FAILF(c, "saved input_source is '%s', want 'ren_in_renamed'", name);
	if (!ok || !px_is(rgb, 1, 0, 1))
		FAILF(c, "re-created source's centre (%d, %d, %d) is not the magenta input", rgb[0], rgb[1], rgb[2]);
	printf("PASS %s\n", c);
}

/* transparency: dark areas key out and bright ones stay when on; fully opaque when off. The threshold
 * splits the built-in stages' frame (most of it is near black, a quarter has luma above 0.05). */
static void case_alpha_mode(void)
{
	const char *c = "alpha_mode";
	if (!src)
		FAILF(c, "no source (default_runs must run first)");
	set_str("input_source", "");
	set_dbl("inputMix", 0.0);
	reload_default();
	obs_data_t *s = obs_data_create();
	obs_data_set_bool(s, "alpha", true);
	obs_data_set_double(s, "alpha_threshold", 0.02);
	obs_data_set_double(s, "alpha_softness", 0.02);
	obs_source_update(src, s);
	obs_data_release(s);
	frame f = run_frames(src, 60);
	if (!f.alpha) {
		frame_free(&f);
		FAILF(c, "could not read frame back");
	}
	size_t n = (size_t)f.w * f.h, clear = 0, solid = 0;
	for (size_t i = 0; i < n; i++) {
		clear += f.alpha[i] < 50;
		solid += f.alpha[i] > 200;
	}
	frame_free(&f);
	double pct = 100.0 * (double)clear / (double)n, spct = 100.0 * (double)solid / (double)n;
	if (clear * 5 < n || solid * 10 < n)
		FAILF(c, "alpha on: %.1f%% of pixels have alpha < 50 (want >= 20%%), %.1f%% alpha > 200 (want >= 10%%)",
		      pct, spct);

	set_bool("alpha", false);
	f = run_frames(src, 10);
	if (!f.alpha) {
		frame_free(&f);
		FAILF(c, "could not read frame back");
	}
	size_t opaque = 0;
	for (size_t i = 0; i < n && i < (size_t)f.w * f.h; i++)
		opaque += f.alpha[i] == 255;
	size_t m = (size_t)f.w * f.h;
	frame_free(&f);
	if (opaque != m)
		FAILF(c, "alpha off: %zu of %zu pixels are not opaque", m - opaque, m);
	printf("PASS %s (%.1f%% keyed out, %.1f%% kept)\n", c, pct, spct);
}

/* the input is a scene that contains this Recur: refused, no recursion, the source keeps rendering */
static void case_input_cycle(void)
{
	const char *c = "input_cycle";
	if (!src)
		FAILF(c, "no source (default_runs must run first)");
	obs_scene_t *scene = obs_scene_create("cycle");
	obs_sceneitem_t *item = obs_scene_add(scene, src);
	if (!item) {
		obs_scene_release(scene);
		FAILF(c, "could not add the Recur source to a scene");
	}
	/* scenes are offered as inputs */
	obs_properties_t *props = obs_source_properties(src);
	obs_property_t *lp = obs_properties_get(props, "input_source");
	int listed = 0;
	for (size_t i = 0; lp && i < obs_property_list_item_count(lp); i++)
		listed |= !strcmp(obs_property_list_item_string(lp, i), "cycle");
	obs_properties_destroy(props);
	cycle_refused = 0;
	set_str("input_source", "cycle");
	frame f = run_frames(src, 30);
	long sum = f.sum;
	int ok = f.rgb != NULL;
	frame_free(&f);
	int scene_active = obs_source_active(obs_scene_get_source(scene));
	set_str("input_source", "");
	f = run_frames(src, 3);
	frame_free(&f);
	obs_sceneitem_remove(item);
	obs_source_remove(obs_scene_get_source(scene));
	obs_scene_release(scene);
	if (!ok || sum <= 0)
		FAILF(c, "blank or unread frame with a cyclic input");
	if (cycle_refused != 1)
		FAILF(c, "want exactly one 'contains this Recur source' log, got %d", cycle_refused);
	if (scene_active)
		FAILF(c, "the scene was activated as Recur's input");
	if (!listed)
		FAILF(c, "the scene 'cycle' is not in the input list");
	printf("PASS %s\n", c);
}

/* percentage of the maximum possible difference between two frames of the same size */
static double frame_diff_pct(const frame *a, const frame *b)
{
	long long diff = 0, max = (long long)a->w * a->h * 3 * 255;
	for (size_t i = 0; i < (size_t)a->w * a->h * 3; i++)
		diff += abs((int)a->rgb[i] - (int)b->rgb[i]);
	return 100.0 * (double)diff / (double)max;
}

#define PATCH_BUDGET_MS 8.0

static int cmp_dbl(const void *a, const void *b)
{
	double x = *(const double *)a, y = *(const double *)b;
	return x < y ? -1 : x > y;
}

/* Runs one shipped patch on its own Recur source (not the output, so this harness draws it alone and
 * the timing covers the whole feedback step): 120 frames at 720p, each read back. Returns 0 on pass,
 * 1 when only the time budget failed, -1 otherwise. */
static int run_patch(const char *name, const char *input, const char *snap, double *mean_ms, double *median_ms,
		     char *why, size_t wn)
{
	compile_failed = 0;
	compiled_ok = 0;
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "patch", name);
	obs_data_set_int(s, "res", 720);
	if (input) {
		obs_data_set_string(s, "input_source", input);
		obs_data_set_double(s, "inputMix", getenv("RECUR_INPUT_MIX") ? atof(getenv("RECUR_INPUT_MIX")) : 0.5);
	}
	obs_source_t *ps = obs_source_create("recur_source", "patch_under_test", s, NULL);
	obs_data_release(s);
	if (!ps) {
		snprintf(why, wn, "obs_source_create returned NULL");
		return -1;
	}
	frame f30 = {0}, f120 = {0};
	double total = 0.0, times[100];
	int timed = 0, unread = 0;
	for (int i = 1; i <= 120; i++) {
		pace();
		double ms = 0.0;
		frame f = render_timed(ps, 1, &ms);
		if (!f.rgb)
			unread++;
		if (getenv("RECUR_FRAME_MS"))
			printf("%.2f%s", ms, i % 20 ? " " : "\n");
		if (i > 20) {
			total += ms;
			times[timed++] = ms;
		}
		if (i == 30)
			f30 = f;
		else if (i == 120)
			f120 = f;
		else
			frame_free(&f);
	}
	obs_source_release(ps);
	int rc = -1;
	*mean_ms = timed ? total / timed : 0.0;
	qsort(times, (size_t)timed, sizeof(double), cmp_dbl);
	*median_ms = timed ? times[timed / 2] : 0.0;
	if (compile_failed)
		snprintf(why, wn, "compile failed: %s", last_fail);
	else if (!compiled_ok)
		snprintf(why, wn, "no '[recur] compiled' log");
	else if (unread || !f30.rgb || !f120.rgb || f30.w != 1280 || f30.h != 720)
		snprintf(why, wn, "frames unread or not 1280x720 (%d unread)", unread);
	else if (f30.sum <= 0 || f120.sum <= 0)
		snprintf(why, wn, "blank frame (sum30 %ld, sum120 %ld)", f30.sum, f120.sum);
	/* a software GPU takes big uneven steps, and a thin-line patch (harmonograph) changes well under 1 % of
	 * the frame there (0.78-0.87 % seen); 0.25 % still catches a frozen picture, which reads 0 */
	else if (frame_diff_pct(&f30, &f120) <= (software_gpu() ? 0.25 : 1.0))
		snprintf(why, wn, "frames 30 and 120 barely differ (%.3f%% of max)", frame_diff_pct(&f30, &f120));
	else if (*mean_ms > PATCH_BUDGET_MS && !getenv("RECUR_NO_BUDGET")) {
		snprintf(why, wn, "mean frame %.2f ms (median %.2f) over the %.1f ms budget", *mean_ms, *median_ms,
			 PATCH_BUDGET_MS);
		rc = 1;
	} else
		rc = 0;
	if (f120.rgb)
		write_ppm(&f120, snap);
	frame_free(&f30);
	frame_free(&f120);
	return rc;
}

/* run_patch, retried up to twice when only the budget failed: another app's GPU load can spike single
 * frames by tens of ms; the best mean of the attempts is the patch's own cost. Prints the result. */
static int check_patch(const char *name, const char *input, const char *snap, const char *what)
{
	char why[4200] = "";
	double mean = 0.0, median = 0.0;
	int rc = 1, attempt = 0;
	while (rc == 1 && attempt < 3) {
		attempt++;
		rc = run_patch(name, input, snap, &mean, &median, why, sizeof(why));
	}
	if (rc)
		printf("  %s: FAIL %s\n", what, why);
	else
		printf("  %s: mean %.2f ms/frame, median %.2f (frames 21-120, 720p; attempt %d)\n", what, mean, median,
		       attempt);
	return rc ? 1 : 0;
}

/* a 640x360 24-bit BMP: hue bands across, a bright ring and dark bars, so a kaleidoscope of it reads;
 * with `split`, a pure black (0, 0, 0) band down the middle half, flat bright amber either side */
static int write_test_bmp(const char *path, int split)
{
	const int w = 640, h = 360, row = w * 3;
	FILE *fp = fopen(path, "wb");
	if (!fp)
		return -1;
	uint8_t hdr[54] = {'B', 'M'};
	uint32_t size = 54 + (uint32_t)(row * h);
	memcpy(hdr + 2, &size, 4);
	hdr[10] = 54;
	hdr[14] = 40;
	memcpy(hdr + 18, &w, 4);
	memcpy(hdr + 22, &h, 4);
	hdr[26] = 1;
	hdr[28] = 24;
	fwrite(hdr, 1, 54, fp);
	uint8_t *line = malloc((size_t)row);
	for (int y = h - 1; y >= 0; y--) { /* bottom-up */
		for (int x = 0; x < w; x++) {
			float hue = (float)x / (float)w * 6.0f, f = hue - (float)(int)hue;
			float rgb[3];
			switch ((int)hue % 6) {
			case 0: rgb[0] = 1, rgb[1] = f, rgb[2] = 0; break;
			case 1: rgb[0] = 1 - f, rgb[1] = 1, rgb[2] = 0; break;
			case 2: rgb[0] = 0, rgb[1] = 1, rgb[2] = f; break;
			case 3: rgb[0] = 0, rgb[1] = 1 - f, rgb[2] = 1; break;
			case 4: rgb[0] = f, rgb[1] = 0, rgb[2] = 1; break;
			default: rgb[0] = 1, rgb[1] = 0, rgb[2] = 1 - f; break;
			}
			float dx = (float)x - 420.0f, dy = (float)y - 150.0f, d = dx * dx + dy * dy;
			int ring = d > 70.0f * 70.0f && d < 90.0f * 90.0f, bar = (y / 30) % 3 == 0 && x < 300;
			for (int k = 0; k < 3; k++) {
				static const float amber[3] = {1.0f, 0.8f, 0.15f};
				float v = split ? (x >= w / 4 && x < 3 * w / 4 ? 0.0f : amber[k]) : ring ? 1.0f : bar ? rgb[k] * 0.15f : rgb[k];
				line[x * 3 + 2 - k] = (uint8_t)(v * 255.0f); /* BGR */
			}
		}
		fwrite(line, 1, (size_t)row, fp);
	}
	free(line);
	fclose(fp);
	return 0;
}

/* 1 if `id` is one of the comma-separated ids in `list` */
static int id_listed(const char *list, const char *id)
{
	size_t n = strlen(id);
	for (const char *p = list; *p;) {
		size_t len = strcspn(p, ",");
		if (len == n && strncmp(p, id, n) == 0)
			return 1;
		p += len;
		if (*p == ',')
			p++;
	}
	return 0;
}

/* every shipped patch compiles, is alive (not blank, not static) and fits the frame budget at 720p */
static void case_all_patches(void)
{
	const char *c = "all_patches";
	char pat[1200];
	snprintf(pat, sizeof(pat), "%s/patches/*.glsl", data_dir);
	os_glob_t *g = NULL;
	if (os_glob(pat, 0, &g) != 0 || !g->gl_pathc) {
		if (g)
			os_globfree(g);
		FAILF(c, "no %s", pat);
	}
	/* nothing else renders while patches are timed: the output channel is cleared and restored after */
	obs_set_output_source(0, NULL);
	int bad = 0, n = 0;
	/* every shipped patch; input = also run with a test picture bound as its input */
	static const struct {
		const char *id;
		int input;
	} shipped[] = {{"default", 0},  {"kali", 0},     {"warp", 0},     {"mirror", 1},     {"reaction", 0},
		       {"marble", 0},   {"truchet", 0},  {"cells", 0},    {"plasma", 0},     {"tunnel", 0},
		       {"flame", 0},    {"julia", 0},    {"datamosh", 1}, {"slitscan", 1},   {"pixelsort", 1},
		       {"crt", 1},      {"ink", 0},      {"hyperspace", 0}, {"chrome", 0},   {"mandala", 0},
		       {"aurora", 0}, {"caustics", 0}, {"lightning", 0}, {"dunes", 0}, {"harmonograph", 0},
		       {"edgeglow", 1}, {"vector", 0}, {"lattice", 0}, {"hyperbolic", 0}, {"moire", 0},
		       {"dither", 0}, {"lavalamp", 0}, {"galaxy", 0}, {"topo", 0},
		       {"circuit", 0}, {"waves", 0}, {"thermal", 1}, {"life", 0}, {"fireworks", 0},
		       {"bokeh", 0}, {"horizon", 0}, {"frost", 0}, {"shatter", 1}, 
		       {"ribbons", 0}, {"halftone", 1}, {"ascii", 1}, {"rain", 1},
		       {"turing", 0}, {"lenia", 0},
		       {"erosion", 0}, {"snowflake", 0},
		       {"physarum", 0}, {"murmuration", 0},
		       {"smoke", 0}, {"liquefy", 1}, {"wake", 1},
		       {"stainedglass", 0}, {"oilslick", 0}, {"ferrofluid", 0}, {"guilloche", 0}, {"cymatics", 0},
		       {"paperlayers", 0}, {"soapfilm", 0}, {"neonsign", 0}, {"plankton", 0}, {"silk", 0},
		       {"nebula", 0}, {"supernova", 0}, {"clouds", 0}, {"glowforest", 0}, {"coral", 0}, {"jellyfish", 0}, {"kinetic", 0}, {"discoball", 0}, {"lasers", 0}, {"glassmarbles", 0}, {"geode", 0}, {"lavaflow", 0}, {"origami", 0}, {"feathers", 0}, {"lanterns", 0},
		       {"mandelbulb", 0}, {"mandelbox", 0}, {"menger", 0}, {"apollonian", 0}, {"quatjulia", 0}, {"gyroid", 0}, {"fractalflame", 0}, {"attractor", 0}, {"kleinian", 0}, {"hopf", 0}, {"tesseract", 0}, {"quasicrystal", 0}};
	const size_t n_shipped = sizeof(shipped) / sizeof(shipped[0]);
	/* RECUR_PATCH_ONLY=<id>[,<id>...]: only those patches (shipped or not); no missing-patch check */
	const char *only = getenv("RECUR_PATCH_ONLY");
	for (size_t k = 0; !only && k < n_shipped; k++) {
		char want[64];
		snprintf(want, sizeof(want), "%s.glsl", shipped[k].id);
		int found = 0;
		for (size_t i = 0; i < g->gl_pathc; i++) {
			const char *path = g->gl_pathv[i].path;
			const char *name = strrchr(path, '/') ? strrchr(path, '/') + 1 : path;
			found |= strcmp(name, want) == 0;
		}
		if (!found) {
			printf("  %s: FAIL missing from the plugin's patches/\n", want);
			bad++;
		}
	}
	for (size_t i = 0; i < g->gl_pathc; i++) {
		const char *path = g->gl_pathv[i].path;
		const char *name = strrchr(path, '/') ? strrchr(path, '/') + 1 : path;
		char snap[256];
		snprintf(snap, sizeof(snap), "%.*s", (int)(strcspn(name, ".")), name);
		if (only && !id_listed(only, snap))
			continue;
		bad += check_patch(name, NULL, snap, name);
		n++;
	}
	os_globfree(g);

	/* the input-processing looks are snapped (<patch>_input) and timed with a test picture bound as
	 * their input (Recur refuses other Recur sources as inputs, so a generated image file stands in
	 * for a camera) */
	char img[1200];
	snprintf(img, sizeof(img), "%s/test_input.bmp", out_dir);
	obs_source_t *pic = NULL;
	if (write_test_bmp(img, 0) == 0) {
		obs_data_t *s = obs_data_create();
		obs_data_set_string(s, "file", img);
		pic = obs_source_create("image_source", "test_picture", s, NULL);
		obs_data_release(s);
	}
	if (pic) {
		for (size_t k = 0; k < n_shipped; k++) {
			if (!shipped[k].input || (only && !id_listed(only, shipped[k].id)))
				continue;
			char file[64], snap[64], what[128];
			snprintf(file, sizeof(file), "%s.glsl", shipped[k].id);
			snprintf(snap, sizeof(snap), "%s_input", shipped[k].id);
			snprintf(what, sizeof(what), "%s + input (its render timed too)", file);
			bad += check_patch(file, "test_picture", snap, what);
		}
		obs_source_remove(pic);
		obs_source_release(pic);
	} else {
		printf("  input patches + input: FAIL could not make the test picture source\n");
		bad++;
	}
	obs_set_output_source(0, src);
	if (bad)
		FAILF(c, "%d failures (%d patches found)", bad, n);
	if (getenv("RECUR_NO_BUDGET"))
		printf("PASS %s (%d patches; frame budget not checked: RECUR_NO_BUDGET)\n", c, n);
	else
		printf("PASS %s (%d patches within %.1f ms)\n", c, n, PATCH_BUDGET_MS);
}

/* fraction of pixels in columns [x0, x1) whose brightest channel is above `lo` (or, with lo < 0,
 * at or below -lo) */
static double frac_px(const frame *f, int x0, int x1, int lo)
{
	long n = 0, hit = 0;
	for (int y = 0; y < f->h; y++)
		for (int x = x0; x < x1; x++, n++) {
			const uint8_t *p = f->rgb + ((size_t)y * f->w + x) * 3;
			int m = p[0] > p[1] ? (p[0] > p[2] ? p[0] : p[2]) : (p[1] > p[2] ? p[1] : p[2]);
			hit += lo >= 0 ? m > lo : m <= -lo;
		}
	return n ? (double)hit / (double)n : 0.0;
}

/* Patches that keep their history in the feedback buffer and seed it from an empty (cleared) buffer
 * must not mistake true black for empty. Input: a pure black band down the middle half (where the
 * slit sweeps), bright amber either side, Input Mix 0. Both must self-seed (frame 3 already shows the
 * bright sides); slitscan's black history must reach the live bright right edge; datamosh's bright
 * blocks must smear into the black band. */
static void case_dark_input(void)
{
	const char *c = "dark_input";
	char img[1200];
	snprintf(img, sizeof(img), "%s/dark_input.bmp", out_dir);
	if (write_test_bmp(img, 1) != 0)
		FAILF(c, "could not write %s", img);
	obs_data_t *is = obs_data_create();
	obs_data_set_string(is, "file", img);
	obs_source_t *pic = obs_source_create("image_source", "dark_picture", is, NULL);
	obs_data_release(is);
	if (!pic)
		FAILF(c, "could not make the image source");
	static const char *const patches[] = {"slitscan", "datamosh"};
	int bad = 0;
	for (size_t k = 0; k < sizeof(patches) / sizeof(patches[0]); k++) {
		char file[64], snap[64];
		snprintf(file, sizeof(file), "%s.glsl", patches[k]);
		snprintf(snap, sizeof(snap), "dark_%s", patches[k]);
		obs_data_t *s = obs_data_create();
		obs_data_set_string(s, "patch", file);
		obs_data_set_int(s, "res", 720);
		obs_data_set_string(s, "input_source", "dark_picture");
		obs_data_set_double(s, "inputMix", 0.0);
		obs_source_t *ps = obs_source_create("recur_source", "dark_under_test", s, NULL);
		obs_data_release(s);
		/* frame 3, then the frame at 2 s of the source's step time (120 frames at 60 fps): the smear moves
		 * by the step's delta, so a slow GPU's frames are judged after the same travel */
		frame f3 = {0}, f120 = {0};
		uint64_t t = obs_now();
		double stepped = 0.0;
		for (int i = 1; ps && (i <= 3 || stepped < 2.0); i++) {
			pace();
			frame_free(&f120);
			frame f = render(ps, 1);
			stepped += step_s(&t);
			if (i == 3)
				f3 = f;
			else
				f120 = f;
		}
		obs_source_release(ps);
		if (!f3.rgb || !f120.rgb) {
			printf("  %s: FAIL frames unread\n", file);
			bad++;
		} else {
			int w = f120.w;
			double seeded = frac_px(&f3, w * 4 / 5, w, 100);
			double kept = !strcmp(patches[k], "slitscan") ? frac_px(&f120, w * 4 / 5, w, -24)
								     : frac_px(&f120, w * 3 / 10, w * 7 / 10, 64);
			const char *what = !strcmp(patches[k], "slitscan") ? "black history over the bright edge"
									   : "bright smear into the black band";
			/* the old empty test scored 15% (slitscan) and 1.5% (datamosh); fixed, 100% and ~9% */
			/* the seeding is checked everywhere; the smear / history at 2 s depends on frame timing */
			int timed_ok = kept > (!strcmp(patches[k], "slitscan") ? 0.5 : 0.04);
			int ok = seeded > 0.5 && (timed_ok || software_gpu());
			printf("  %s: %s seeded %.1f%% bright at frame 3, %s %.1f%% after 2 s of steps%s\n", file,
			       ok ? "ok" : "FAIL", seeded * 100.0, what, kept * 100.0,
			       software_gpu() && !timed_ok ? " (not judged: " SOFTWARE_GPU_SKIP ")" : "");
			if (software_gpu())
				printf("SKIP dark_input %s: %s\n", what, SOFTWARE_GPU_SKIP);
			bad += !ok;
			write_ppm(&f120, snap);
		}
		frame_free(&f3);
		frame_free(&f120);
	}
	obs_source_remove(pic);
	obs_source_release(pic);
	if (bad)
		FAILF(c, "%d of 2 patches mistake black for an empty buffer", bad);
	printf("PASS %s\n", c);
}

/* ------------------------------------------------------------------------------------- presets + procs */

/* the source's recur_state JSON, parsed; NULL when the proc is missing */
static obs_data_t *rstate(obs_source_t *s)
{
	calldata_t cd = {0};
	obs_data_t *d = NULL;
	if (proc_handler_call(obs_source_get_proc_handler(s), "recur_state", &cd)) {
		const char *j = calldata_string(&cd, "json");
		d = j ? obs_data_create_from_json(j) : NULL;
	}
	calldata_free(&cd);
	return d;
}

/* RECUR_STATE_DUMP: the raw recur_state JSON to <out_dir>/<name>.json */
static void dump_state(obs_source_t *s, const char *name)
{
	if (!getenv("RECUR_STATE_DUMP"))
		return;
	calldata_t cd = {0};
	if (proc_handler_call(obs_source_get_proc_handler(s), "recur_state", &cd)) {
		const char *j = calldata_string(&cd, "json");
		char path[1024];
		snprintf(path, sizeof(path), "%s/%s.json", out_dir, name);
		FILE *fp = j ? fopen(path, "wb") : NULL;
		if (fp) {
			fputs(j, fp);
			fclose(fp);
		}
	}
	calldata_free(&cd);
}

static const char *st_str(obs_data_t *st, const char *k)
{
	return st ? obs_data_get_string(st, k) : "";
}

static int st_edited(obs_source_t *s)
{
	obs_data_t *st = rstate(s);
	int e = st ? obs_data_get_bool(st, "edited") : -1;
	obs_data_release(st);
	return e;
}

/* recur_save(name, overwrite) -> id, error */
static void rsave(obs_source_t *s, const char *name, bool overwrite, char *id, size_t idn, char *err, size_t errn)
{
	calldata_t cd = {0};
	calldata_set_string(&cd, "name", name);
	calldata_set_bool(&cd, "overwrite", overwrite);
	id[0] = err[0] = 0;
	if (!proc_handler_call(obs_source_get_proc_handler(s), "recur_save", &cd)) {
		snprintf(err, errn, "(no recur_save proc)");
	} else {
		const char *i = calldata_string(&cd, "id"), *e = calldata_string(&cd, "error");
		snprintf(id, idn, "%s", i ? i : "");
		snprintf(err, errn, "%s", e ? e : "");
	}
	calldata_free(&cd);
}

static int rdelete(obs_source_t *s, const char *id)
{
	calldata_t cd = {0};
	calldata_set_string(&cd, "id", id);
	int ok = proc_handler_call(obs_source_get_proc_handler(s), "recur_delete", &cd) && calldata_bool(&cd, "ok");
	calldata_free(&cd);
	return ok;
}

static int rrevert(obs_source_t *s)
{
	calldata_t cd = {0};
	int ok = proc_handler_call(obs_source_get_proc_handler(s), "recur_revert", &cd);
	calldata_free(&cd);
	return ok;
}

static void set_preset(obs_source_t *s, const char *id)
{
	obs_data_t *d = obs_data_create();
	obs_data_set_string(d, "preset", id);
	obs_source_update(s, d);
	obs_data_release(d);
}

static obs_source_t *preset_source(const char *name, const char *id, double morph)
{
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "preset", id);
	obs_data_set_double(s, "morph", morph);
	obs_data_set_int(s, "res", 720);
	obs_source_t *ps = obs_source_create("recur_source", name, s, NULL);
	obs_data_release(s);
	return ps;
}

/* min/max of a control key from recur_state (core, macros, uniforms); 0 when unknown */
static int st_range(obs_data_t *st, const char *key, double *mn, double *mx, char *type, size_t tn)
{
	/* LFO params (rc_controls' key table) and routes: a route's target must be routable on the patch */
	static const struct {
		const char *suffix;
		double mn, mx;
	} lk[] = {{"shape", 0, 4}, {"rate", 0.01, 10}, {"sync", 0, 1}, {"div", 0, 7}, {"phase", 0, 1}};
	snprintf(type, tn, "float");
	if (!strcmp(key, "bpm")) {
		*mn = 40.0;
		*mx = 240.0;
		return 1;
	}
	if (!strncmp(key, "lfo", 3) && key[3] >= '1' && key[3] <= '4' && key[4] == '.') {
		for (size_t i = 0; i < sizeof(lk) / sizeof(lk[0]); i++)
			if (!strcmp(key + 5, lk[i].suffix)) {
				*mn = lk[i].mn;
				*mx = lk[i].mx;
				return 1;
			}
		return 0;
	}
	if (!strncmp(key, "mod.", 4)) {
		/* mod.<1-4>.<target> (LFOs) or mod.<low|mid|high|flow>.<target> (audio) */
		static const char *const srcs[] = {"1", "2", "3", "4", "low", "mid", "high", "flow"};
		const char *target = NULL;
		for (size_t i = 0; i < sizeof(srcs) / sizeof(srcs[0]) && !target; i++) {
			size_t n = strlen(srcs[i]);
			if (!strncmp(key + 4, srcs[i], n) && key[4 + n] == '.')
				target = key + 5 + n;
		}
		if (!target || !*target)
			return 0;
		obs_data_t *hit = st_find(st, "routable", "key", target);
		obs_data_release(hit);
		*mn = -1.0;
		*mx = 1.0;
		return hit != NULL;
	}
	if (!strncmp(key, "macro", 5) && key[5] >= '1' && key[5] <= '8' && !key[6]) {
		*mn = 0.0;
		*mx = 1.0;
		snprintf(type, tn, "float");
		return 1;
	}
	static const char *const arrs[] = {"core", "uniforms"};
	for (int a = 0; a < 2; a++) {
		obs_data_array_t *arr = obs_data_get_array(st, arrs[a]);
		for (size_t i = 0; arr && i < obs_data_array_count(arr); i++) {
			obs_data_t *it = obs_data_array_item(arr, i);
			int hit = !strcmp(obs_data_get_string(it, "key"), key);
			if (hit) {
				*mn = obs_data_get_double(it, "min");
				*mx = obs_data_get_double(it, "max");
				snprintf(type, tn, "%s", a ? obs_data_get_string(it, "type") : "float");
			}
			obs_data_release(it);
			if (hit) {
				obs_data_array_release(arr);
				return 1;
			}
		}
		obs_data_array_release(arr);
	}
	return 0;
}

/* every key of the preset file is a live control within its range, and every control's settings value is
 * within range; *why set on failure */
static int check_ranges(obs_source_t *ps, obs_data_t *st, obs_data_t *file, char *why, size_t wn)
{
	const double eps = 1e-6;
	obs_data_t *vals = obs_data_get_obj(file, "values");
	int bad = 0;
	for (obs_data_item_t *it = vals ? obs_data_first(vals) : NULL; it && !bad; obs_data_item_next(&it)) {
		const char *k = obs_data_item_get_name(it);
		double mn, mx, v[3];
		char type[16];
		int n = 1;
		if (!st_range(st, k, &mn, &mx, type, sizeof(type))) {
			snprintf(why, wn, "file key '%s' is not a control of the patch (or is macro-bound)", k);
			bad = 1;
			break;
		}
		if (obs_data_item_gettype(it) == OBS_DATA_ARRAY) {
			obs_data_array_t *a = obs_data_item_get_array(it);
			n = (int)obs_data_array_count(a);
			for (int c = 0; c < n && c < 3; c++) {
				obs_data_t *e = obs_data_array_item(a, (size_t)c);
				v[c] = obs_data_get_double(e, "");
				obs_data_release(e);
			}
			obs_data_array_release(a);
			mn = 0.0, mx = 1.0;
		} else if (obs_data_item_gettype(it) == OBS_DATA_BOOLEAN) {
			v[0] = obs_data_item_get_bool(it);
		} else {
			v[0] = obs_data_item_get_double(it);
		}
		for (int c = 0; c < n && c < 3; c++)
			if (v[c] < mn - eps || v[c] > mx + eps) {
				snprintf(why, wn, "file %s = %g is outside [%g, %g]", k, v[c], mn, mx);
				bad = 1;
			}
	}
	obs_data_release(vals);
	if (bad)
		return 0;
	/* settings: core controls + macros + every listed patch uniform */
	obs_data_t *set = obs_source_get_settings(ps);
	static const char *const arrs[] = {"core", "uniforms"};
	for (int a = 0; a < 2 && !bad; a++) {
		obs_data_array_t *arr = obs_data_get_array(st, arrs[a]);
		for (size_t i = 0; arr && i < obs_data_array_count(arr) && !bad; i++) {
			obs_data_t *it = obs_data_array_item(arr, i);
			const char *k = obs_data_get_string(it, "key"), *t = obs_data_get_string(it, "type");
			double mn = obs_data_get_double(it, "min"), mx = obs_data_get_double(it, "max"), v;
			if (!strcmp(t, "color") || !strcmp(t, "bool")) {
				v = mn; /* ints / bools are in range by construction */
			} else {
				v = obs_data_get_double(set, k);
			}
			if (v < mn - eps || v > mx + eps) {
				snprintf(why, wn, "settings %s = %g is outside [%g, %g]", k, v, mn, mx);
				bad = 1;
			}
			obs_data_release(it);
		}
		obs_data_array_release(arr);
	}
	for (int m = 1; m <= 8 && !bad; m++) {
		char k[16];
		snprintf(k, sizeof(k), "macro%d", m);
		double v = obs_data_get_double(set, k);
		if (v < -eps || v > 1 + eps) {
			snprintf(why, wn, "settings %s = %g is outside [0, 1]", k, v);
			bad = 1;
		}
	}
	obs_data_release(set);
	return !bad;
}

/* every shipped preset applies: compiles, renders, values in range, not edited */
static void case_presets_apply(void)
{
	const char *c = "presets_apply";
	char pat[1200];
	snprintf(pat, sizeof(pat), "%s/presets/*.json", data_dir);
	os_glob_t *g = NULL;
	if (os_glob(pat, 0, &g) != 0 || !g->gl_pathc) {
		if (g)
			os_globfree(g);
		FAILF(c, "no %s", pat);
	}
	obs_source_t *ps = preset_source("preset_apply_test", "factory/default", 0.0);
	if (!ps) {
		os_globfree(g);
		FAILF(c, "obs_source_create returned NULL");
	}
	frame f = run_frames(ps, 3);
	frame_free(&f);
	int bad = 0, n = 0;
	for (size_t i = 0; i < g->gl_pathc; i++) {
		const char *path = g->gl_pathv[i].path;
		const char *base = strrchr(path, '/') ? strrchr(path, '/') + 1 : path;
		char id[256], why[512] = "";
		snprintf(id, sizeof(id), "factory/%.*s", (int)(strlen(base) - 5), base);
		if (getenv("RECUR_PRESET_ONLY") && !strstr(id, getenv("RECUR_PRESET_ONLY")))
			continue;
		obs_data_t *file = obs_data_create_from_json_file(path);
		n++;
		if (!file) {
			printf("  %s: FAIL not valid JSON\n", id);
			bad++;
			continue;
		}
		compile_failed = 0;
		set_preset(ps, id);
		/* morph 0: a new patch starts from cleared buffers with no crossfade, so its first frames may
		 * be empty; from the sixth on it must show something */
		f = run_frames(ps, 5);
		frame_free(&f);
		int blank = 0, more = getenv("RECUR_PRESET_FRAMES") ? atoi(getenv("RECUR_PRESET_FRAMES")) : 15;
		f = run_frames_counted(ps, more > 0 ? more : 15, &blank);
		ui_drain();
		obs_data_t *st = rstate(ps);
		obs_data_t *set = obs_source_get_settings(ps);
		if (!st)
			snprintf(why, sizeof(why), "no recur_state");
		else if (compile_failed)
			snprintf(why, sizeof(why), "compile failed: %s", last_fail);
		else if (blank || !f.rgb || f.sum <= 0)
			snprintf(why, sizeof(why), "%d of frames 6-20 blank", blank);
		else if (strcmp(st_str(st, "preset"), id) != 0)
			snprintf(why, sizeof(why), "state preset '%s'", st_str(st, "preset"));
		else if (strcmp(st_str(st, "preset_name"), obs_data_get_string(file, "name")) != 0)
			snprintf(why, sizeof(why), "state preset_name '%s', file name '%s'", st_str(st, "preset_name"),
				 obs_data_get_string(file, "name"));
		else if (strcmp(obs_data_get_string(set, "patch"), obs_data_get_string(file, "patch")) != 0)
			snprintf(why, sizeof(why), "settings patch '%s', file patch '%s'", obs_data_get_string(set, "patch"),
				 obs_data_get_string(file, "patch"));
		else if (obs_data_get_bool(st, "edited"))
			snprintf(why, sizeof(why), "edited right after applying");
		else
			check_ranges(ps, st, file, why, sizeof(why));
		if (*why) {
			printf("  %s: FAIL %s\n", id, why);
			bad++;
		} else {
			/* settled: the preset's own cost (a warning, not a failure: presets may push a patch) */
			double total = 0.0;
			int nt = 30;
			for (int k = 0; k < nt; k++) {
				pace();
				double ms = 0.0;
				frame tf = render_timed(ps, 1, &ms);
				frame_free(&tf);
				total += ms;
			}
			double mean = total / nt;
			if (mean > PATCH_BUDGET_MS)
				printf("  %s: WARN mean %.2f ms/frame over the %.1f ms budget\n", id, mean, PATCH_BUDGET_MS);
			else
				printf("  %s: mean %.2f ms/frame\n", id, mean);
			char snap[300];
			snprintf(snap, sizeof(snap), "preset_%.*s", (int)(strlen(base) - 5), base);
			write_ppm(&f, snap);
			snprintf(snap, sizeof(snap), "state_%.*s", (int)(strlen(base) - 5), base);
			dump_state(ps, snap);
		}
		frame_free(&f);
		obs_data_release(set);
		obs_data_release(st);
		obs_data_release(file);
	}
	os_globfree(g);
	obs_source_release(ps);
	if (bad)
		FAILF(c, "%d of %d presets fail", bad, n);
	printf("PASS %s (%d presets)\n", c, n);
}

/* a knob turned away from the preset marks it edited; revert clears it */
static void case_preset_edited(void)
{
	const char *c = "preset_edited";
	obs_source_t *ps = preset_source("edited_test", "factory/kali", 0.0);
	if (!ps)
		FAILF(c, "obs_source_create returned NULL");
	frame f = run_frames(ps, 30);
	frame_free(&f);
	int e0 = st_edited(ps);
	obs_data_t *st = rstate(ps);
	double gpu = st ? obs_data_get_double(st, "gpu_ms") : -1;
	char gpu_kind[16];
	snprintf(gpu_kind, sizeof(gpu_kind), "%s", st ? obs_data_get_string(st, "gpu_ms_kind") : "");
	obs_data_array_t *core = st ? obs_data_get_array(st, "core") : NULL;
	obs_data_array_t *macros = st ? obs_data_get_array(st, "macros") : NULL;
	size_t ncore = core ? obs_data_array_count(core) : 0, nmac = macros ? obs_data_array_count(macros) : 0;
	obs_data_array_release(core);
	obs_data_array_release(macros);
	obs_data_release(st);
	obs_data_t *d = obs_data_create();
	obs_data_set_double(d, "zoom", 1.03);
	obs_source_update(ps, d);
	obs_data_release(d);
	f = run_frames(ps, 5);
	frame_free(&f);
	int e1 = st_edited(ps);
	int rv = rrevert(ps);
	f = run_frames(ps, 5);
	frame_free(&f);
	ui_drain();
	int e2 = st_edited(ps);
	obs_data_t *set = obs_source_get_settings(ps);
	double zoom = obs_data_get_double(set, "zoom");
	obs_data_release(set);
	obs_source_release(ps);
	if (e0 != 0)
		FAILF(c, "edited %d right after selecting factory/kali, want 0", e0);
	if (ncore != 7 || nmac != 8)
		FAILF(c, "state lists %zu core controls and %zu macros, want 7 and 8", ncore, nmac);
	if (!(gpu > 0.0))
		FAILF(c, "gpu_ms %g, want > 0 after 30 frames", gpu);
	if (strcmp(gpu_kind, "gpu") != 0 && strcmp(gpu_kind, "cpu") != 0)
		FAILF(c, "gpu_ms_kind '%s', want gpu or cpu", gpu_kind);
#ifdef __APPLE__
	if (strcmp(gpu_kind, "cpu") != 0) /* macOS OpenGL timer queries read 0: the CPU clock stands in */
		FAILF(c, "gpu_ms_kind '%s' on macOS OpenGL, want cpu", gpu_kind);
#endif
	if (e1 != 1)
		FAILF(c, "edited %d after zoom changed, want 1", e1);
	if (!rv)
		FAILF(c, "no recur_revert proc");
	if (e2 != 0 || zoom > 1.029)
		FAILF(c, "after revert edited %d zoom %g, want 0 and the preset's zoom", e2, zoom);
	printf("PASS %s (gpu_ms %.2f, %s)\n", c, gpu, gpu_kind);
}

/* a numeric value of the state's `values` */
static int st_value(obs_data_t *st, const char *key, double *v)
{
	obs_data_t *vals = obs_data_get_obj(st, "values");
	int has = vals && obs_data_has_user_value(vals, key);
	if (has)
		*v = obs_data_get_double(vals, key);
	obs_data_release(vals);
	return has;
}

/* same patch: values glide over the morph time */
static void case_morph_same_patch(void)
{
	const char *c = "morph_same_patch";
	char p1[1200], p2[1200];
	snprintf(p1, sizeof(p1), "%s/presets/kali.json", data_dir);
	snprintf(p2, sizeof(p2), "%s/presets/kali-deep-tunnel.json", data_dir);
	obs_data_t *a = obs_data_create_from_json_file(p1), *b = obs_data_create_from_json_file(p2);
	obs_data_t *av = a ? obs_data_get_obj(a, "values") : NULL, *bv = b ? obs_data_get_obj(b, "values") : NULL;
	char key[64] = "";
	double va = 0, vb = 0;
	for (obs_data_item_t *it = bv ? obs_data_first(bv) : NULL; it; obs_data_item_next(&it)) {
		const char *k = obs_data_item_get_name(it);
		if (*key || obs_data_item_gettype(it) != OBS_DATA_NUMBER || !obs_data_has_user_value(av, k))
			continue;
		double x = obs_data_get_double(av, k), y = obs_data_item_get_double(it);
		if (fabs(x - y) > 0.05 * (fabs(x) + fabs(y) + 1e-3)) {
			snprintf(key, sizeof(key), "%s", k);
			va = x;
			vb = y;
		}
	}
	obs_data_release(av);
	obs_data_release(bv);
	obs_data_release(a);
	obs_data_release(b);
	if (!*key)
		FAILF(c, "kali.json and kali-deep-tunnel.json share no clearly different numeric key");
	obs_source_t *ps = preset_source("morph_test", "factory/kali", 2.0);
	if (!ps)
		FAILF(c, "obs_source_create returned NULL");
	frame f = run_frames(ps, 20);
	frame_free(&f);
	set_preset(ps, "factory/kali-deep-tunnel");
	f = run_for(ps, 1.0);
	frame_free(&f);
	obs_data_t *st = rstate(ps);
	double mid = 0;
	int has = st && st_value(st, key, &mid);
	int edited = st ? obs_data_get_bool(st, "edited") : -1;
	obs_data_release(st);
	f = run_for(ps, 1.25);
	frame_free(&f);
	st = rstate(ps);
	double end = 0;
	st_value(st, key, &end);
	obs_data_release(st);
	obs_source_release(ps);
	if (!has)
		FAILF(c, "state values have no '%s'", key);
	double lo = va < vb ? va : vb, hi = va < vb ? vb : va;
	if (!(mid > lo + 1e-6 && mid < hi - 1e-6))
		FAILF(c, "%s after 1 s of a 2 s morph is %g, want strictly between %g and %g", key, mid, va, vb);
	if (fabs(end - vb) > 1e-4)
		FAILF(c, "%s after the morph is %g, want %g", key, end, vb);
	if (edited != 0)
		FAILF(c, "edited %d mid-morph, want 0", edited);
	printf("PASS %s (%s %g -> %g, %g at 1 s)\n", c, key, va, vb, mid);
}

/* patch changes in quick succession: no black frame, one snapshot at most, none once settled */
static void case_morph_retarget(void)
{
	const char *c = "morph_retarget";
	obs_source_t *ps = preset_source("retarget_test", "factory/kali", 2.0);
	if (!ps)
		FAILF(c, "obs_source_create returned NULL");
	frame f = run_frames(ps, 60);
	long prev = f.sum;
	frame_free(&f);
	static const char *const ids[] = {"factory/warp", "factory/mirror", "factory/kali-deep-tunnel"};
	int max_snaps = 0, blank = 0;
	double worst = 1e9;
	for (int k = 0; k < 3; k++) {
		set_preset(ps, ids[k]);
		for (int i = 0; i < 9; i++) {
			pace();
			f = render(ps, 1);
			if (!f.rgb || f.sum <= 0)
				blank++;
			else if (prev > 0 && (double)f.sum / (double)prev < worst)
				worst = (double)f.sum / (double)prev;
			prev = f.sum;
			if (k == 2 && i == 8)
				write_ppm(&f, "morph_retarget");
			frame_free(&f);
			obs_data_t *st = rstate(ps);
			int sn = st ? (int)obs_data_get_int(st, "snapshots") : 99;
			obs_data_release(st);
			if (sn > max_snaps)
				max_snaps = sn;
		}
	}
	f = run_frames(ps, 150);
	frame_free(&f);
	obs_data_t *st = rstate(ps);
	int settled = st ? (int)obs_data_get_int(st, "snapshots") : 99;
	int has_key = st && obs_data_has_user_value(st, "snapshots");
	char cur[256];
	snprintf(cur, sizeof(cur), "%s", st_str(st, "preset"));
	obs_data_release(st);
	obs_source_release(ps);
	if (!has_key)
		FAILF(c, "recur_state has no 'snapshots'");
	if (blank)
		FAILF(c, "%d blank frames while stepping presets", blank);
	if (worst < 0.35)
		FAILF(c, "a frame dropped to %.0f%% of the previous one's brightness (a jump to black)", worst * 100.0);
	if (max_snaps > 1 || settled != 0)
		FAILF(c, "snapshots alive: max %d while stepping (want <= 1), %d once settled (want 0)", max_snaps, settled);
	if (strcmp(cur, ids[2]) != 0)
		FAILF(c, "preset '%s', want %s", cur, ids[2]);
	printf("PASS %s (darkest step %.0f%% of the frame before)\n", c, worst * 100.0);
}

/* path of a user preset file in the throwaway config */
static void user_preset_path(char *out, size_t n, const char *stem)
{
	snprintf(out, n, "%s/obs-config/recur/presets/%s.json", out_dir, stem);
}

static void case_preset_save(void)
{
	const char *c = "preset_save";
	char dir[1200], path[1200], id[256], err[512];
	snprintf(dir, sizeof(dir), "%s/obs-config/recur/presets", out_dir);
	static const char *const stale[] = {"my-look", "kali", "evil", "con-preset", "other"};
	for (size_t i = 0; i < sizeof(stale) / sizeof(stale[0]); i++) {
		user_preset_path(path, sizeof(path), stale[i]);
		os_unlink(path);
	}
	char factory[1200];
	snprintf(factory, sizeof(factory), "%s/presets/kali.json", data_dir);
	char *factory_before = os_quick_read_utf8_file(factory);
	obs_source_t *ps = preset_source("save_test", "factory/kali", 0.0);
	if (!ps) {
		bfree(factory_before);
		FAILF(c, "obs_source_create returned NULL");
	}
	frame f = run_frames(ps, 10);
	frame_free(&f);
	char why[600] = "";

	rsave(ps, "My Look", false, id, sizeof(id), err, sizeof(err));
	user_preset_path(path, sizeof(path), "my-look");
	obs_data_t *st = rstate(ps);
	int listed = 0;
	obs_data_array_t *arr = st ? obs_data_get_array(st, "presets") : NULL;
	for (size_t i = 0; arr && i < obs_data_array_count(arr); i++) {
		obs_data_t *it = obs_data_array_item(arr, i);
		listed |= !strcmp(obs_data_get_string(it, "id"), "user/my-look") && obs_data_get_bool(it, "user") &&
			  !strcmp(obs_data_get_string(it, "name"), "My Look");
		obs_data_release(it);
	}
	obs_data_array_release(arr);
	if (strcmp(id, "user/my-look") != 0 || *err)
		snprintf(why, sizeof(why), "save 'My Look': id '%s' error '%s', want user/my-look and none", id, err);
	else if (!os_file_exists(path))
		snprintf(why, sizeof(why), "no %s", path);
	else if (!listed)
		snprintf(why, sizeof(why), "user/my-look not listed as a user preset named 'My Look'");
	else if (strcmp(st_str(st, "preset"), "user/my-look") != 0 || obs_data_get_bool(st, "edited"))
		snprintf(why, sizeof(why), "after save: preset '%s' edited %d, want user/my-look, 0", st_str(st, "preset"),
			 (int)obs_data_get_bool(st, "edited"));
	obs_data_release(st);

	if (!*why) {
		rsave(ps, "My Look", false, id, sizeof(id), err, sizeof(err));
		if (!*err)
			snprintf(why, sizeof(why), "saving 'My Look' again without overwrite gave no error (id '%s')", id);
	}
	if (!*why) {
		rsave(ps, "my-look", false, id, sizeof(id), err, sizeof(err));
		if (!*err)
			snprintf(why, sizeof(why), "'my-look' (same file as 'My Look') without overwrite gave no error");
	}
	if (!*why) {
		rsave(ps, "My Look", true, id, sizeof(id), err, sizeof(err));
		if (*err || strcmp(id, "user/my-look") != 0)
			snprintf(why, sizeof(why), "overwrite 'My Look': id '%s' error '%s'", id, err);
	}
	if (!*why) {
		rsave(ps, "../../evil", false, id, sizeof(id), err, sizeof(err));
		char esc1[1200], esc2[1200];
		snprintf(esc1, sizeof(esc1), "%s/obs-config/evil.json", out_dir);
		snprintf(esc2, sizeof(esc2), "%s/obs-config/recur/evil.json", out_dir);
		user_preset_path(path, sizeof(path), "evil");
		if (*err || strncmp(id, "user/", 5) != 0 || strchr(id + 5, '/') || strstr(id, ".."))
			snprintf(why, sizeof(why), "'../../evil': id '%s' error '%s'", id, err);
		else if (os_file_exists(esc1) || os_file_exists(esc2) || !os_file_exists(path))
			snprintf(why, sizeof(why), "'../../evil' was not written as %s", path);
	}
	if (!*why) {
		rsave(ps, "CON", false, id, sizeof(id), err, sizeof(err));
		if (*err || strcmp(id, "user/con-preset") != 0)
			snprintf(why, sizeof(why), "'CON': id '%s' error '%s', want user/con-preset", id, err);
	}
	if (!*why) {
		set_preset(ps, "factory/kali");
		f = run_frames(ps, 5);
		frame_free(&f);
		rsave(ps, "Kali", true, id, sizeof(id), err, sizeof(err));
		char *factory_after = os_quick_read_utf8_file(factory);
		user_preset_path(path, sizeof(path), "kali");
		if (*err || strcmp(id, "user/kali") != 0 || !os_file_exists(path))
			snprintf(why, sizeof(why), "save 'Kali' over factory/kali: id '%s' error '%s'", id, err);
		else if (!factory_before || !factory_after || strcmp(factory_before, factory_after) != 0)
			snprintf(why, sizeof(why), "the factory kali.json changed");
		bfree(factory_after);
	}
	if (!*why) {
		if (rdelete(ps, "factory/kali") || !os_file_exists(factory))
			snprintf(why, sizeof(why), "recur_delete(factory/kali) was not refused");
	}
	if (!*why) {
		user_preset_path(path, sizeof(path), "my-look");
		if (!rdelete(ps, "user/my-look") || os_file_exists(path))
			snprintf(why, sizeof(why), "recur_delete(user/my-look) did not delete %s", path);
	}
	if (!*why) {
		if (rdelete(ps, "user/../../evil"))
			snprintf(why, sizeof(why), "recur_delete(user/../../evil) was accepted");
	}
	bfree(factory_before);
	obs_source_release(ps);
	ui_drain();
	if (*why)
		FAILF(c, "%s", why);
	printf("PASS %s\n", c);
}

/* a plan-1 scene (patch + edited code + values, no preset) loads untouched and reads "(custom)"; a fresh
 * source starts on the default preset */
static void case_legacy_scene(void)
{
	const char *c = "legacy_scene";
	char *text = read_patch("warp.glsl");
	if (!text)
		FAILF(c, "could not read patches/warp.glsl");
	char *edited = insert_line(text, 1, "// my edit");
	bfree(text);
	compile_failed = 0;
	compiled_ok = 0;
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "patch", "warp.glsl");
	obs_data_set_string(s, "code", edited);
	obs_data_set_double(s, "zoom", 1.02);
	obs_source_t *ls = obs_source_create("recur_source", "legacy", s, NULL);
	obs_data_release(s);
	if (!ls) {
		free(edited);
		FAILF(c, "obs_source_create returned NULL");
	}
	int blank = 0;
	frame f = run_frames_counted(ls, 30, &blank);
	frame_free(&f);
	ui_drain();
	obs_data_t *st = rstate(ls);
	obs_data_t *set = obs_source_get_settings(ls);
	char why[600] = "";
	if (!st)
		snprintf(why, sizeof(why), "no recur_state");
	else if (compile_failed || !compiled_ok)
		snprintf(why, sizeof(why), "the edited code did not compile: %s", last_fail);
	else if (blank)
		snprintf(why, sizeof(why), "%d blank frames", blank);
	else if (strcmp(obs_data_get_string(set, "code"), edited) != 0)
		snprintf(why, sizeof(why), "the edited code was replaced");
	else if (fabs(obs_data_get_double(set, "zoom") - 1.02) > 1e-9)
		snprintf(why, sizeof(why), "zoom is %g, want 1.02", obs_data_get_double(set, "zoom"));
	else if (strcmp(st_str(st, "preset_name"), "(custom)") != 0)
		snprintf(why, sizeof(why), "preset_name '%s', want (custom)", st_str(st, "preset_name"));
	else if (strcmp(st_str(st, "patch"), "warp.glsl") != 0)
		snprintf(why, sizeof(why), "patch '%s', want warp.glsl", st_str(st, "patch"));
	obs_data_release(set);
	obs_data_release(st);
	obs_source_release(ls);
	free(edited);
	if (!*why) {
		obs_source_t *fresh = obs_source_create("recur_source", "fresh", NULL, NULL);
		f = run_frames(fresh, 5);
		frame_free(&f);
		ui_drain();
		st = fresh ? rstate(fresh) : NULL;
		set = fresh ? obs_source_get_settings(fresh) : NULL;
		if (!st || strcmp(st_str(st, "preset"), "factory/default") != 0 ||
		    strcmp(obs_data_get_string(set, "preset"), "factory/default") != 0)
			snprintf(why, sizeof(why), "a fresh source: state preset '%s', settings preset '%s', want factory/default",
				 st_str(st, "preset"), set ? obs_data_get_string(set, "preset") : "");
		obs_data_release(set);
		obs_data_release(st);
		obs_source_release(fresh);
	}
	if (*why)
		FAILF(c, "%s", why);
	printf("PASS %s\n", c);
}

/* the modulated value of `key` from recur_state's `effective` (routed controls only); 0 when not routed */
static int st_effective(obs_source_t *s, const char *key, double *v)
{
	obs_data_t *st = rstate(s);
	obs_data_t *eff = st ? obs_data_get_obj(st, "effective") : NULL;
	int has = eff && obs_data_has_user_value(eff, key);
	if (has)
		*v = obs_data_get_double(eff, key);
	obs_data_release(eff);
	obs_data_release(st);
	return has;
}

/* the first route (mod.*) user value of `s`'s settings, or "" */
static void settings_route(obs_source_t *s, char *out, size_t n)
{
	obs_data_t *set = obs_source_get_settings(s);
	out[0] = 0;
	for (obs_data_item_t *it = obs_data_first(set); it; obs_data_item_next(&it))
		if (!out[0] && obs_data_item_has_user_value(it) && !strncmp(obs_data_item_get_name(it), "mod.", 4))
			snprintf(out, n, "%s", obs_data_item_get_name(it));
	obs_data_release(set);
}

/* spread of `key`'s modulated value over three snapshots `gap` s apart (-1 when it is not routed) */
static double effective_spread(obs_source_t *s, const char *key, double gap)
{
	double lo = 1e9, hi = -1e9;
	for (int i = 0; i < 3; i++) {
		frame f = run_for(s, gap);
		frame_free(&f);
		double v;
		if (!st_effective(s, key, &v))
			return -1.0;
		lo = v < lo ? v : lo;
		hi = v > hi ? v : hi;
	}
	return hi - lo;
}

/* An LFO routed to Zoom moves the rendered zoom, never the setting; a preset with no routes stops it (the
 * old routes are cleared from the settings); a saved preset carries its routes; a round-4 preset (no LFO
 * keys) is not edited and does not move. */
static void case_lfo_routes(void)
{
	const char *c = "lfo_routes";
	obs_source_t *ps = preset_source("lfo_test", "factory/default", 0.0);
	if (!ps)
		FAILF(c, "obs_source_create returned NULL");
	frame f = run_frames(ps, 5);
	frame_free(&f);
	ui_drain();
	obs_data_t *set = obs_source_get_settings(ps);
	double zoom0 = obs_data_get_double(set, "zoom");
	obs_data_release(set);
	obs_data_t *d = obs_data_create();
	obs_data_set_double(d, "mod.1.zoom", 1.0);
	obs_data_set_double(d, "lfo1.rate", 2.0);
	obs_source_update(ps, d);
	obs_data_release(d);
	f = run_frames(ps, 60);
	frame_free(&f);
	ui_drain();
	char why[600] = "", route[128];
	double spread = effective_spread(ps, "zoom", 0.15);
	obs_data_t *st = rstate(ps);
	set = obs_source_get_settings(ps);
	double zoom1 = obs_data_get_double(set, "zoom");
	double rmn, rmx;
	char rty[16];
	int routable = st && st_range(st, "mod.1.zoom", &rmn, &rmx, rty, sizeof(rty)) &&
		       st_range(st, "mod.2.macro3", &rmn, &rmx, rty, sizeof(rty)) &&
		       !st_range(st, "mod.1.u.nosuch", &rmn, &rmx, rty, sizeof(rty));
	obs_data_t *mod = st ? obs_data_get_obj(st, "mod") : NULL;
	obs_data_array_t *lfos = mod ? obs_data_get_array(mod, "lfos") : NULL;
	size_t nlfo = lfos ? obs_data_array_count(lfos) : 0;
	obs_data_array_release(lfos);
	double bpm = mod ? obs_data_get_double(mod, "bpm") : 0;
	obs_data_release(mod);
	int edited = st ? obs_data_get_bool(st, "edited") : -1;
	obs_data_release(st);
	obs_data_release(set);
	if (!(spread > 0.01))
		snprintf(why, sizeof(why), "routed zoom spread %g over 3 snapshots, want > 0.01", spread);
	else if (fabs(zoom1 - zoom0) > 1e-9)
		snprintf(why, sizeof(why), "settings zoom changed %g -> %g under modulation", zoom0, zoom1);
	else if (nlfo != 4 || fabs(bpm - 120.0) > 1e-6)
		snprintf(why, sizeof(why), "state mod has %zu lfos at bpm %g, want 4 at 120", nlfo, bpm);
	else if (edited != 1)
		snprintf(why, sizeof(why), "edited %d after adding a route, want 1", edited);
	else if (!routable)
		snprintf(why, sizeof(why), "state routable does not list zoom and macro3 (or lists u.nosuch)");

	/* saved with its route */
	char id[256] = "", err[512] = "";
	if (!*why) {
		rsave(ps, "LFO Route Test", true, id, sizeof(id), err, sizeof(err));
		if (!*id)
			snprintf(why, sizeof(why), "recur_save failed: %s", err);
	}
	/* a preset with no routes: no motion, no route left in the settings */
	if (!*why) {
		set_preset(ps, "factory/plasma");
		f = run_frames(ps, 10);
		frame_free(&f);
		ui_drain();
		f = run_frames(ps, 5);
		frame_free(&f);
		settings_route(ps, route, sizeof(route));
		double v;
		if (*route)
			snprintf(why, sizeof(why), "after factory/plasma the settings still hold %s", route);
		else if (st_effective(ps, "zoom", &v))
			snprintf(why, sizeof(why), "after factory/plasma zoom is still modulated (%g)", v);
		else if (st_edited(ps) != 0)
			snprintf(why, sizeof(why), "factory/plasma edited right after applying");
	}
	/* the saved preset brings its route back */
	if (!*why) {
		set_preset(ps, id);
		f = run_frames(ps, 10);
		frame_free(&f);
		ui_drain();
		spread = effective_spread(ps, "zoom", 0.15);
		set = obs_source_get_settings(ps);
		double amt = obs_data_get_double(set, "mod.1.zoom"), rate = obs_data_get_double(set, "lfo1.rate");
		obs_data_release(set);
		if (!(spread > 0.01) || fabs(amt - 1.0) > 1e-6 || fabs(rate - 2.0) > 1e-6)
			snprintf(why, sizeof(why), "saved preset %s: spread %g, mod.1.zoom %g, lfo1.rate %g", id, spread, amt, rate);
		else if (st_edited(ps) != 0)
			snprintf(why, sizeof(why), "saved routed preset edited right after applying");
	}
	/* a round-4 preset: unmodulated and not edited */
	if (!*why) {
		set_preset(ps, "factory/ink-storm");
		f = run_frames(ps, 10);
		frame_free(&f);
		ui_drain();
		f = run_frames(ps, 5);
		frame_free(&f);
		settings_route(ps, route, sizeof(route));
		double v;
		int e = st_edited(ps);
		if (e != 0)
			snprintf(why, sizeof(why), "factory/ink-storm edited %d after a routed preset, want 0", e);
		else if (*route)
			snprintf(why, sizeof(why), "after factory/ink-storm the settings still hold %s", route);
		else if (st_effective(ps, "zoom", &v))
			snprintf(why, sizeof(why), "factory/ink-storm zoom is modulated (%g)", v);
	}
	if (*id)
		rdelete(ps, id);
	obs_source_release(ps);
	if (*why)
		FAILF(c, "%s", why);
	printf("PASS %s (zoom spread %.4f)\n", c, spread);
}

/* ------------------------------------------------------------------------------------------ controller */

static int rcall_str(obs_source_t *s, const char *proc, const char *arg, const char *val)
{
	calldata_t cd = {0};
	if (arg)
		calldata_set_string(&cd, arg, val);
	int ok = proc_handler_call(obs_source_get_proc_handler(s), proc, &cd);
	calldata_free(&cd);
	return ok;
}

static int rpad(obs_source_t *s, const char *json)
{
	return rcall_str(s, "recur_pad", "json", json);
}

static int rfreeze(obs_source_t *s, bool on)
{
	calldata_t cd = {0};
	calldata_set_bool(&cd, "on", on);
	int ok = proc_handler_call(obs_source_get_proc_handler(s), "recur_freeze", &cd);
	calldata_free(&cd);
	return ok;
}

static int rstep(obs_source_t *s, int dpatch, int dpreset)
{
	calldata_t cd = {0};
	calldata_set_int(&cd, "dpatch", dpatch);
	calldata_set_int(&cd, "dpreset", dpreset);
	int ok = proc_handler_call(obs_source_get_proc_handler(s), "recur_step", &cd);
	calldata_free(&cd);
	return ok;
}

/* the rendered value of a core control: its modulated value when moved, else the live one */
static double st_rendered(obs_source_t *s, const char *key)
{
	double v = NAN;
	if (st_effective(s, key, &v))
		return v;
	obs_data_t *st = rstate(s);
	if (!st || !st_value(st, key, &v))
		v = NAN;
	obs_data_release(st);
	return v;
}

static double settings_dbl(obs_source_t *s, const char *key)
{
	obs_data_t *set = obs_source_get_settings(s);
	double v = obs_data_get_double(set, key);
	obs_data_release(set);
	return v;
}

/* recur_state's "pad" object (NULL when missing) */
static obs_data_t *st_pad(obs_source_t *s)
{
	obs_data_t *st = rstate(s);
	obs_data_t *pad = st ? obs_data_get_obj(st, "pad") : NULL;
	obs_data_release(st);
	return pad;
}

static void frames(obs_source_t *s, int n)
{
	frame f = run_frames(s, n);
	frame_free(&f);
	ui_drain();
}

/* The controller procs: a stick bends Zoom (rendered value moves, the setting never does); keep writes the
 * bent value into the setting with no jump and the held push does not re-apply until the stick recentres;
 * released (or disconnected) bends glide home; SMEAR bends Decay; freeze holds the frame and any preset
 * change ends it; shuffle is an edit; the hue kick eases out; presets list their patch. */
static void case_pad_bends(void)
{
	const char *c = "pad_bends";
	obs_source_t *ps = preset_source("pad_test", "factory/default", 0.0);
	if (!ps)
		FAILF(c, "obs_source_create returned NULL");
	char why[600] = "";
	frames(ps, 5);
	double base = settings_dbl(ps, "zoom");
	if (!rpad(ps, "{\"ly\":0.5}")) {
		obs_source_release(ps);
		FAILF(c, "no recur_pad proc");
	}
	frames(ps, 20);
	double bent = st_rendered(ps, "zoom");
	double want = base + 0.5 * (1.05 - 0.95) / 2.0;
	if (!(fabs(bent - want) < 2e-3))
		snprintf(why, sizeof(why), "zoom bent to %g, want ~%g (base %g)", bent, want, base);
	else if (fabs(settings_dbl(ps, "zoom") - base) > 1e-9)
		snprintf(why, sizeof(why), "a bend wrote the zoom setting (%g -> %g)", base, settings_dbl(ps, "zoom"));
	else if (st_edited(ps) != 0)
		snprintf(why, sizeof(why), "a bend reads as an edit");
	/* the bend shows in the state */
	if (!*why) {
		obs_data_t *pad = st_pad(ps);
		obs_data_t *bend = pad ? obs_data_get_obj(pad, "bend") : NULL;
		double b = bend ? obs_data_get_double(bend, "zoom") : 0.0;
		if (!pad)
			snprintf(why, sizeof(why), "recur_state has no pad");
		else if (!(fabs(b - 0.5) < 0.01))
			snprintf(why, sizeof(why), "state pad.bend.zoom %g, want 0.5", b);
		obs_data_release(bend);
		obs_data_release(pad);
	}
	/* keep: the setting takes the bent value, the picture does not jump */
	if (!*why) {
		bent = st_rendered(ps, "zoom");
		rcall_str(ps, "recur_keep", "which", "left");
		frames(ps, 3);
		double kept = settings_dbl(ps, "zoom"), after = st_rendered(ps, "zoom");
		if (!(fabs(kept - bent) < 1e-3))
			snprintf(why, sizeof(why), "keep wrote zoom %g, want the bent %g", kept, bent);
		else if (!(fabs(after - bent) < 1e-3))
			snprintf(why, sizeof(why), "keep jumped the rendered zoom %g -> %g", bent, after);
		else if (st_edited(ps) != 1)
			snprintf(why, sizeof(why), "keep is not an edit");
		base = kept;
	}
	/* still held: no new bend until the stick recentres */
	if (!*why) {
		rpad(ps, "{\"ly\":0.5}");
		frames(ps, 20);
		double v = st_rendered(ps, "zoom");
		if (!(fabs(v - base) < 1e-3))
			snprintf(why, sizeof(why), "the held push re-applied after keep: zoom %g, base %g", v, base);
	}
	if (!*why) {
		rpad(ps, "{}");
		frames(ps, 3);
		rpad(ps, "{\"ly\":0.5}");
		frames(ps, 20);
		double v = st_rendered(ps, "zoom");
		if (!(v > base + 0.01))
			snprintf(why, sizeof(why), "recentred stick does not bend again: zoom %g, base %g", v, base);
	}
	/* released: back to base within 30 frames */
	if (!*why) {
		rpad(ps, "{}");
		frames(ps, 30);
		double v = st_rendered(ps, "zoom");
		if (!(fabs(v - base) < 1e-3))
			snprintf(why, sizeof(why), "released bend not home after 30 frames: zoom %g, base %g", v, base);
	}
	/* disconnect mid-bend and mid-SMEAR: both glide home within 0.5 s */
	if (!*why) {
		double decay0 = settings_dbl(ps, "decay");
		rpad(ps, "{\"lx\":-1,\"smear\":1}");
		frames(ps, 20);
		double rot = st_rendered(ps, "rotate"), dec = st_rendered(ps, "decay");
		double dwant = decay0 + 0.1 > 1.0 ? 1.0 : decay0 + 0.1; /* +1 x half of 0.8..1, clamped */
		if (!(rot < -0.03) || !(fabs(dec - dwant) < 2e-3))
			snprintf(why, sizeof(why), "lx -1 + smear: rotate %g, decay %g (base %g, want %g)", rot, dec, decay0,
				 dwant);
		rpad(ps, "{\"connected\":false}");
		frame f = run_for(ps, 0.5);
		frame_free(&f);
		ui_drain();
		rot = st_rendered(ps, "rotate");
		dec = st_rendered(ps, "decay");
		if (!*why && (!(fabs(rot - settings_dbl(ps, "rotate")) < 1e-3) || !(fabs(dec - decay0) < 1e-3)))
			snprintf(why, sizeof(why), "disconnect: rotate %g, decay %g not home after 0.5 s", rot, dec);
	}
	/* the right stick bends the current pair (pair 1 = macros 3 and 4): a macro near its edge clamps, and
	 * keep writes the clamped value */
	if (!*why) {
		obs_data_t *d = obs_data_create();
		obs_data_set_double(d, "macro3", 0.9);
		obs_source_update(ps, d);
		obs_data_release(d);
		frames(ps, 3);
		rpad(ps, "{\"ry\":1,\"rx\":-0.5,\"pair\":1}");
		frames(ps, 20);
		double m3 = st_rendered(ps, "macro3"), m4 = st_rendered(ps, "macro4"), m4s = settings_dbl(ps, "macro4");
		if (!(fabs(m3 - 1.0) < 1e-4) || !(fabs(m4 - (m4s - 0.25)) < 2e-3))
			snprintf(why, sizeof(why), "pair 1 bends: macro3 %g (want 1), macro4 %g (want %g)", m3, m4, m4s - 0.25);
		rcall_str(ps, "recur_keep", "which", "right");
		frames(ps, 3);
		if (!*why && !(fabs(settings_dbl(ps, "macro3") - 1.0) < 1e-6))
			snprintf(why, sizeof(why), "kept macro3 %g, want 1 (clamped)", settings_dbl(ps, "macro3"));
		rpad(ps, "{}");
		frames(ps, 3);
	}
	/* back to the unedited preset (from an edited one, ◀▶ land on the patch's first preset, which here is
	 * the selected one: that step would be a revert) */
	if (!*why) {
		rrevert(ps);
		frames(ps, 5);
		if (st_edited(ps) != 0)
			snprintf(why, sizeof(why), "still edited after revert");
	}
	/* freeze: with nothing moving, the picture holds */
	if (!*why) {
		frames(ps, 10);
		rfreeze(ps, true);
		frame a = run_frames(ps, 3);
		frame b = run_frames(ps, 10);
		obs_data_t *pad = st_pad(ps);
		int frozen = pad && obs_data_get_bool(pad, "frozen");
		obs_data_release(pad);
		if (!a.rgb || !b.rgb)
			snprintf(why, sizeof(why), "frozen frames not read back");
		else if (frame_diff_pct(&a, &b) != 0.0)
			snprintf(why, sizeof(why), "frozen snaps differ by %.4f%%", frame_diff_pct(&a, &b));
		else if (!frozen)
			snprintf(why, sizeof(why), "state pad.frozen false while frozen");
		write_ppm(&b, "pad_frozen");
		frame_free(&a);
		frame_free(&b);
	}
	/* a new render size clears the buffers: the freeze ends (it would hold an empty picture) */
	if (!*why) {
		obs_data_t *d = obs_data_create();
		obs_data_set_int(d, "res", 540);
		obs_source_update(ps, d);
		frames(ps, 5);
		obs_data_t *pad = st_pad(ps);
		if (pad && obs_data_get_bool(pad, "frozen"))
			snprintf(why, sizeof(why), "a resize did not end the freeze");
		obs_data_release(pad);
		obs_data_set_int(d, "res", 720);
		obs_source_update(ps, d);
		obs_data_release(d);
		frames(ps, 10);
		rfreeze(ps, true); /* frozen again for the preset step below */
		frames(ps, 3);
	}
	/* a preset step within the patch ends the freeze */
	char was[256] = "";
	if (!*why) {
		obs_data_t *st = rstate(ps);
		snprintf(was, sizeof(was), "%s", st_str(st, "preset"));
		obs_data_release(st);
		rstep(ps, 0, 1);
		frames(ps, 5);
		st = rstate(ps);
		const char *now = st_str(st, "preset");
		obs_data_t *pad = st ? obs_data_get_obj(st, "pad") : NULL;
		int frozen = pad && obs_data_get_bool(pad, "frozen");
		if (!strcmp(now, was))
			snprintf(why, sizeof(why), "recur_step 0 1 stayed on %s", now);
		else if (strcmp(st_str(st, "patch"), "default.glsl") != 0)
			snprintf(why, sizeof(why), "recur_step 0 1 left the patch: %s -> %s", was, now);
		else if (frozen)
			snprintf(why, sizeof(why), "a preset change did not end the freeze");
		obs_data_release(pad);
		obs_data_release(st);
		frame a = run_frames(ps, 3);
		frame b = run_frames(ps, 10);
		if (!*why && a.rgb && b.rgb && frame_diff_pct(&a, &b) == 0.0)
			snprintf(why, sizeof(why), "the picture stays frozen after a preset step");
		frame_free(&a);
		frame_free(&b);
	}
	/* shuffle: an edit, written to the settings */
	if (!*why) {
		if (st_edited(ps) != 0)
			snprintf(why, sizeof(why), "stepped preset edited before shuffle");
		rcall_str(ps, "recur_shuffle", NULL, NULL);
		frames(ps, 3);
		obs_data_t *set = obs_source_get_settings(ps);
		int written = obs_data_has_user_value(set, "macro1");
		obs_data_release(set);
		if (!*why && st_edited(ps) != 1)
			snprintf(why, sizeof(why), "shuffle is not an edit");
		else if (!*why && !written)
			snprintf(why, sizeof(why), "shuffle wrote no macro1 setting");
	}
	/* hue kick: up at once, eased out after 1.5 s */
	if (!*why) {
		rcall_str(ps, "recur_hue_kick", NULL, NULL);
		frames(ps, 2);
		obs_data_t *pad = st_pad(ps);
		double k0 = pad ? obs_data_get_double(pad, "kick") : 0;
		obs_data_release(pad);
		frame f = run_for(ps, 1.5);
		frame_free(&f);
		pad = st_pad(ps);
		double k1 = pad ? obs_data_get_double(pad, "kick") : 1;
		obs_data_release(pad);
		/* two frames on a software GPU can take most of the kick's ease-out: only its end is checked there */
		if ((!(k0 > 0.1) && !software_gpu()) || !(k0 > 0.0) || !(k1 < 0.02))
			snprintf(why, sizeof(why), "hue kick %g then %g after 1.5 s, want > 0.1 then < 0.02", k0, k1);
	}
	/* freeze, then the next patch: freeze ends, the new patch renders and moves */
	if (!*why) {
		rfreeze(ps, true);
		frames(ps, 3);
		rstep(ps, 1, 0);
		frames(ps, 5);
		obs_data_t *st = rstate(ps);
		obs_data_t *pad = st ? obs_data_get_obj(st, "pad") : NULL;
		if (!strcmp(st_str(st, "patch"), "default.glsl"))
			snprintf(why, sizeof(why), "recur_step 1 0 stayed on default.glsl");
		else if (pad && obs_data_get_bool(pad, "frozen"))
			snprintf(why, sizeof(why), "a patch change did not end the freeze");
		obs_data_release(pad);
		obs_data_release(st);
		frame a = run_frames(ps, 10);
		frame b = run_frames(ps, 20);
		if (!*why && (!a.rgb || !b.rgb || frame_diff_pct(&a, &b) == 0.0))
			snprintf(why, sizeof(why), "the next patch does not move after a frozen step");
		if (b.rgb)
			write_ppm(&b, "pad_next_patch");
		frame_free(&a);
		frame_free(&b);
	}
	/* every preset entry carries its patch */
	if (!*why) {
		obs_data_t *st = rstate(ps);
		obs_data_array_t *pl = st ? obs_data_get_array(st, "presets") : NULL;
		size_t n = pl ? obs_data_array_count(pl) : 0, missing = 0;
		for (size_t i = 0; i < n; i++) {
			obs_data_t *e = obs_data_array_item(pl, i);
			if (!*obs_data_get_string(e, "patch"))
				missing++;
			obs_data_release(e);
		}
		obs_data_array_release(pl);
		obs_data_release(st);
		if (!n || missing)
			snprintf(why, sizeof(why), "%zu of %zu presets[] entries lack a patch", missing, n);
	}
	obs_source_release(ps);
	if (*why)
		FAILF(c, "%s", why);
	printf("PASS %s\n", c);
}

/* the properties dialog's Cancel replays the settings from before it opened (clear + update): edits
 * made before then survive, through a chain of preset changes, from a preset and from "(custom)" */
/* The UI thread rewrites the settings (presets with routes, knob writes, a dialog's Cancel) as fast as it can
 * while OBS's video thread applies the source's deferred updates: no crash, and it still renders. Before the
 * fix the graphics thread walked the settings while the UI thread freed items in them (SIGABRT, rare). */
static void case_settings_race(void)
{
	const char *c = "settings_race";
	obs_source_t *rs = preset_source("race_test", "factory/ascii-live", 0.0);
	if (!rs)
		FAILF(c, "obs_source_create returned NULL");
	frame f = run_frames(rs, 5);
	frame_free(&f);
	ui_drain();
	obs_data_t *saved = obs_data_create();
	obs_data_t *cur = obs_source_get_settings(rs);
	obs_data_apply(saved, cur);
	obs_data_release(cur);
	static const char *ids[] = {"factory/ascii-corrupt", "factory/aurora-live", "factory/kali", "factory/ascii-live"};
	const double secs = getenv("RECUR_RACE_S") ? atof(getenv("RECUR_RACE_S")) : 8.0;
	uint64_t end = os_gettime_ns() + (uint64_t)(secs * 1e9);
	char key[64], code[64];
	int n = 0;
	while (os_gettime_ns() < end) {
		switch (n % 4) {
		case 0:
			set_preset(rs, ids[(n / 4) % 4]);
			break;
		case 1: {
			obs_data_t *d = obs_data_create();
			snprintf(key, sizeof(key), "mod.lfo%d.macro%d", 1 + n % 4, 1 + (n / 3) % 8);
			obs_data_set_double(d, key, (n % 7) / 7.0);
			snprintf(code, sizeof(code), "// %*d", 1 + n % 40, n);
			obs_data_set_double(d, "zoom", 1.0 + (n % 5) * 0.01);
			obs_source_update(rs, d);
			obs_data_release(d);
			break;
		}
		case 2: {
			obs_data_t *st = obs_source_get_settings(rs); /* the dialog edits the live settings */
			obs_data_unset_user_value(st, key);
			obs_data_set_string(st, "last_error", code);
			obs_data_release(st);
			obs_source_update(rs, NULL);
			break;
		}
		default:
			obs_source_reset_settings(rs, saved); /* Cancel */
		}
		n++;
		ui_drain();
		if (n % 64 == 0)
			os_sleep_ms(1);
	}
	obs_source_reset_settings(rs, saved);
	int blank = 0;
	f = run_frames_counted(rs, 30, &blank);
	frame_free(&f);
	ui_drain();
	obs_data_release(saved);
	obs_source_release(rs);
	if (blank > 2)
		FAILF(c, "%d blank frames of 30 after the race", blank);
	printf("PASS %s (%d settings writes in %.0f s)\n", c, n, secs);
}

static void case_preset_cancel(void)
{
	const char *c = "preset_cancel";
	char why[600] = "";
	obs_source_t *ps = preset_source("cancel_test", "factory/kali", 0.0);
	if (!ps)
		FAILF(c, "obs_source_create returned NULL");
	frame f = run_frames(ps, 10);
	frame_free(&f);
	obs_data_t *d = obs_data_create();
	obs_data_set_double(d, "zoom", 1.03);
	obs_data_set_double(d, "macro2", 0.9);
	obs_source_update(ps, d);
	obs_data_release(d);
	f = run_frames(ps, 5);
	frame_free(&f);
	ui_drain();
	/* the dialog opens: OBS keeps a copy of the settings */
	obs_data_t *old = obs_data_create();
	obs_data_t *cur = obs_source_get_settings(ps);
	obs_data_apply(old, cur);
	obs_data_release(cur);
	char *old_code = bstrdup(obs_data_get_string(old, "code"));
	set_preset(ps, "factory/warp");
	f = run_frames(ps, 10);
	frame_free(&f);
	set_preset(ps, "factory/mirror");
	f = run_frames(ps, 10);
	frame_free(&f);
	ui_drain();
	obs_source_reset_settings(ps, old); /* Cancel */
	int blank = 0;
	f = run_frames_counted(ps, 20, &blank);
	frame_free(&f);
	ui_drain();
	obs_data_t *set = obs_source_get_settings(ps);
	obs_data_t *st = rstate(ps);
	if (fabs(obs_data_get_double(set, "zoom") - 1.03) > 1e-9 || fabs(obs_data_get_double(set, "macro2") - 0.9) > 1e-9)
		snprintf(why, sizeof(why), "after Cancel zoom %g macro2 %g, want the edits 1.03 and 0.9",
			 obs_data_get_double(set, "zoom"), obs_data_get_double(set, "macro2"));
	else if (strcmp(obs_data_get_string(set, "preset"), "factory/kali") != 0 ||
		 strcmp(obs_data_get_string(set, "patch"), "kali.glsl") != 0 ||
		 strcmp(obs_data_get_string(set, "code"), old_code) != 0)
		snprintf(why, sizeof(why), "after Cancel preset '%s' patch '%s' (code kept %d)",
			 obs_data_get_string(set, "preset"), obs_data_get_string(set, "patch"),
			 !strcmp(obs_data_get_string(set, "code"), old_code));
	else if (!st || strcmp(st_str(st, "preset_name"), "Kali") != 0 || !obs_data_get_bool(st, "edited"))
		snprintf(why, sizeof(why), "after Cancel state '%s' edited %d, want Kali, edited",
			 st_str(st, "preset_name"), st ? (int)obs_data_get_bool(st, "edited") : -1);
	else if (blank)
		snprintf(why, sizeof(why), "%d blank frames after Cancel", blank);
	else {
		double z = 0;
		if (!st_value(st, "zoom", &z) || fabs(z - 1.03) > 1e-5)
			snprintf(why, sizeof(why), "after Cancel the render uses zoom %g, want 1.03", z);
	}
	obs_data_release(st);
	obs_data_release(set);
	obs_data_release(old);
	bfree(old_code);
	obs_source_release(ps);

	/* "(custom)": a plan-1 scene with edited code picks a preset, then Cancel */
	if (!*why) {
		char *text = read_patch("warp.glsl");
		char *edited = text ? insert_line(text, 1, "// my edit") : NULL;
		bfree(text);
		obs_data_t *s = obs_data_create();
		obs_data_set_string(s, "patch", "warp.glsl");
		obs_data_set_string(s, "code", edited ? edited : "");
		obs_data_set_double(s, "zoom", 1.02);
		obs_source_t *ls = obs_source_create("recur_source", "cancel_custom", s, NULL);
		obs_data_release(s);
		f = run_frames(ls, 5);
		frame_free(&f);
		ui_drain();
		old = obs_data_create();
		cur = obs_source_get_settings(ls);
		obs_data_apply(old, cur);
		obs_data_release(cur);
		set_preset(ls, "factory/kali");
		f = run_frames(ls, 10);
		frame_free(&f);
		ui_drain();
		obs_source_reset_settings(ls, old);
		f = run_frames(ls, 10);
		frame_free(&f);
		ui_drain();
		set = obs_source_get_settings(ls);
		st = rstate(ls);
		if (!edited || strcmp(obs_data_get_string(set, "code"), edited) != 0 ||
		    fabs(obs_data_get_double(set, "zoom") - 1.02) > 1e-9 || strcmp(obs_data_get_string(set, "patch"), "warp.glsl"))
			snprintf(why, sizeof(why), "custom + Cancel: code kept %d zoom %g patch '%s'",
				 edited && !strcmp(obs_data_get_string(set, "code"), edited), obs_data_get_double(set, "zoom"),
				 obs_data_get_string(set, "patch"));
		else if (strcmp(st_str(st, "preset_name"), "(custom)") != 0)
			snprintf(why, sizeof(why), "custom + Cancel: preset_name '%s', want (custom)", st_str(st, "preset_name"));
		obs_data_release(st);
		obs_data_release(set);
		obs_data_release(old);
		obs_source_release(ls);
		free(edited);
	}
	ui_drain();
	if (*why)
		FAILF(c, "%s", why);
	printf("PASS %s\n", c);
}

/* the properties dialog's Defaults (clear + update) selects the default preset, not edited; Cancel then
 * replays the settings from before (a user preset with its own code and an edited zoom): code, preset
 * and edit all come back */
static void case_defaults_cancel(void)
{
	const char *c = "defaults_cancel";
	char path[1200], id[256], err[512], why[600] = "";
	user_preset_path(path, sizeof(path), "my-code");
	os_unlink(path);
	obs_source_t *ps = preset_source("defaults_test", "factory/kali", 0.0);
	if (!ps)
		FAILF(c, "obs_source_create returned NULL");
	frame f = run_frames(ps, 10);
	frame_free(&f);
	ui_drain();
	obs_data_t *set = obs_source_get_settings(ps);
	char *code = insert_line(obs_data_get_string(set, "code"), 1, "// my code");
	obs_data_release(set);
	obs_data_t *d = obs_data_create();
	obs_data_set_string(d, "code", code);
	obs_source_update(ps, d);
	obs_data_release(d);
	f = run_frames(ps, 40); /* the edit compiles once it rests */
	frame_free(&f);
	rsave(ps, "My Code", false, id, sizeof(id), err, sizeof(err));
	f = run_frames(ps, 5);
	frame_free(&f);
	ui_drain();
	d = obs_data_create();
	obs_data_set_double(d, "zoom", 1.03);
	obs_source_update(ps, d);
	obs_data_release(d);
	f = run_frames(ps, 5);
	frame_free(&f);
	ui_drain();
	if (strcmp(id, "user/my-code") != 0 || *err)
		snprintf(why, sizeof(why), "save 'My Code': id '%s' error '%s'", id, err);
	/* the dialog opens: OBS keeps a copy of the settings */
	obs_data_t *old = obs_data_create();
	set = obs_source_get_settings(ps);
	obs_data_apply(old, set);
	/* Defaults */
	obs_data_clear(set);
	obs_data_release(set);
	obs_source_update(ps, NULL);
	f = run_frames(ps, 20);
	frame_free(&f);
	ui_drain();
	obs_data_t *st = rstate(ps);
	if (!*why && (!st || strcmp(st_str(st, "preset"), "factory/default") != 0 || obs_data_get_bool(st, "edited")))
		snprintf(why, sizeof(why), "after Defaults state preset '%s' edited %d, want factory/default, not edited",
			 st_str(st, "preset"), st ? (int)obs_data_get_bool(st, "edited") : -1);
	obs_data_release(st);
	/* Cancel */
	obs_source_reset_settings(ps, old);
	int blank = 0;
	f = run_frames_counted(ps, 20, &blank);
	frame_free(&f);
	ui_drain();
	set = obs_source_get_settings(ps);
	st = rstate(ps);
	if (*why) {
		/* the first failure stands */
	} else if (strcmp(obs_data_get_string(set, "code"), code) != 0)
		snprintf(why, sizeof(why), "after Cancel the preset's own code was replaced (patch '%s')",
			 obs_data_get_string(set, "patch"));
	else if (strcmp(obs_data_get_string(set, "preset"), "user/my-code") != 0 ||
		 fabs(obs_data_get_double(set, "zoom") - 1.03) > 1e-9)
		snprintf(why, sizeof(why), "after Cancel preset '%s' zoom %g, want user/my-code and 1.03",
			 obs_data_get_string(set, "preset"), obs_data_get_double(set, "zoom"));
	else if (!st || strcmp(st_str(st, "preset_name"), "My Code") != 0 || !obs_data_get_bool(st, "edited") ||
		 strcmp(st_str(st, "patch"), "kali.glsl") != 0)
		snprintf(why, sizeof(why), "after Cancel state '%s' edited %d patch '%s', want My Code, edited, kali.glsl",
			 st_str(st, "preset_name"), st ? (int)obs_data_get_bool(st, "edited") : -1, st_str(st, "patch"));
	else if (blank)
		snprintf(why, sizeof(why), "%d blank frames after Cancel", blank);
	obs_data_release(st);
	obs_data_release(set);
	obs_data_release(old);
	rdelete(ps, "user/my-code");
	/* settings that change the patch and bring their own code (a replay the undo ring no longer holds)
	 * keep that code; only a patch's unedited text is replaced by the new patch's */
	if (!*why) {
		d = obs_data_create();
		obs_data_set_string(d, "preset", "");
		obs_data_set_string(d, "patch", "warp.glsl");
		obs_data_set_string(d, "code", code);
		obs_source_update(ps, d);
		obs_data_release(d);
		f = run_frames(ps, 10);
		frame_free(&f);
		ui_drain();
		set = obs_source_get_settings(ps);
		if (strcmp(obs_data_get_string(set, "code"), code) != 0)
			snprintf(why, sizeof(why), "a patch change with its own code: the code was replaced by %s",
				 obs_data_get_string(set, "patch"));
		obs_data_release(set);
	}
	free(code);
	obs_source_release(ps);
	ui_drain();
	if (*why)
		FAILF(c, "%s", why);
	printf("PASS %s\n", c);
}

/* a saved scene that selected a preset and then turned knobs reloads with its edits: the preset is
 * adopted, its values are not applied over the scene's, and it reads as edited. `with_code`: the scene
 * as Recur saves it (patch + code); without, only the preset and the edited values */
static void scene_reload_check(int with_code, char *why, size_t wn)
{
	char *text = read_patch("kali.glsl");
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "preset", "factory/kali");
	if (with_code) {
		obs_data_set_string(s, "patch", "kali.glsl");
		obs_data_set_string(s, "code", text ? text : "");
	}
	obs_data_set_double(s, "zoom", 1.03);
	obs_data_set_double(s, "u.swirl", 0.02);
	compile_failed = 0;
	obs_source_t *rs = obs_source_create("recur_source", "scene_reload", s, NULL);
	obs_data_release(s);
	if (!rs) {
		snprintf(why, wn, "obs_source_create returned NULL");
		bfree(text);
		return;
	}
	int blank = 0;
	frame f = run_frames_counted(rs, 30, &blank);
	frame_free(&f);
	ui_drain();
	obs_data_t *set = obs_source_get_settings(rs);
	obs_data_t *st = rstate(rs);
	double z = 0, sw = 0;
	const char *what = with_code ? "with code" : "preset + values only";
	if (!st)
		snprintf(why, wn, "%s: no recur_state", what);
	else if (compile_failed)
		snprintf(why, wn, "%s: compile failed: %s", what, last_fail);
	else if (blank)
		snprintf(why, wn, "%s: %d blank frames", what, blank);
	else if (fabs(obs_data_get_double(set, "zoom") - 1.03) > 1e-9 || fabs(obs_data_get_double(set, "u.swirl") - 0.02) > 1e-9)
		snprintf(why, wn, "%s: settings zoom %g u.swirl %g, want the scene's 1.03 and 0.02", what,
			 obs_data_get_double(set, "zoom"), obs_data_get_double(set, "u.swirl"));
	else if (!st_value(st, "zoom", &z) || !st_value(st, "u.swirl", &sw) || fabs(z - 1.03) > 1e-5 ||
		 fabs(sw - 0.02) > 1e-5)
		snprintf(why, wn, "%s: the render uses zoom %g u.swirl %g, want 1.03 and 0.02", what, z, sw);
	else if (strcmp(st_str(st, "preset"), "factory/kali") != 0 || strcmp(st_str(st, "preset_name"), "Kali") != 0 ||
		 !obs_data_get_bool(st, "edited"))
		snprintf(why, wn, "%s: state preset '%s' name '%s' edited %d, want factory/kali, Kali, edited", what,
			 st_str(st, "preset"), st_str(st, "preset_name"), (int)obs_data_get_bool(st, "edited"));
	else if (with_code && text && strcmp(obs_data_get_string(set, "code"), text) != 0)
		snprintf(why, wn, "%s: the scene's code was replaced", what);
	obs_data_release(st);
	obs_data_release(set);
	obs_source_release(rs);
	bfree(text);
}

static void case_scene_reload(void)
{
	const char *c = "scene_reload";
	char why[600] = "";
	scene_reload_check(1, why, sizeof(why));
	if (!*why)
		scene_reload_check(0, why, sizeof(why));
	ui_drain();
	if (*why)
		FAILF(c, "%s", why);
	printf("PASS %s\n", c);
}

/* ------------------------------------------------------------------------------------------ simulations */

static void set_env(const char *k, const char *v)
{
#ifdef _WIN32
	_putenv_s(k, v ? v : "");
#else
	if (v)
		setenv(k, v, 1);
	else
		unsetenv(k);
#endif
}

/* a fixture from tools/sim_fixtures (malloc'd), or NULL */
static char *read_fixture(const char *name)
{
	char path[1200];
	const char *dir = getenv("RECUR_FIXTURES") ? getenv("RECUR_FIXTURES") : RECUR_FIXTURES;
	snprintf(path, sizeof(path), "%s/%s", dir, name);
	return os_quick_read_utf8_file(path);
}

/* a source running `code` with RECUR_SIM_DT = dt (the source reads it when created) */
static obs_source_t *sim_source(const char *name, const char *code, const char *dt)
{
	set_env("RECUR_SIM_DT", dt);
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "code", code);
	obs_data_set_double(s, "morph", 1.0);
	obs_source_t *ss = obs_source_create("recur_source", name, s, NULL);
	obs_data_release(s);
	set_env("RECUR_SIM_DT", NULL);
	return ss;
}

/* recur_state's sim counters: states declared, ticks and stepped frames since the buffers were cleared */
static void sim_counts(obs_source_t *s, long *states, long *ticks, long *frames)
{
	*states = *ticks = *frames = -1;
	obs_data_t *st = rstate(s);
	obs_data_t *sim = st ? obs_data_get_obj(st, "sim") : NULL;
	if (sim) {
		*states = (long)obs_data_get_int(sim, "states");
		*ticks = (long)obs_data_get_int(sim, "ticks");
		*frames = (long)obs_data_get_int(sim, "frames");
	}
	obs_data_release(sim);
	obs_data_release(st);
}

/* renders n frames and reads the centre pixel of the last */
static int sim_px(obs_source_t *s, int n, int rgb[3], const char *snap)
{
	frame f = run_frames(s, n);
	ui_drain();
	if (!f.rgb)
		return 0;
	px_at(&f, f.w / 2, f.h / 2, rgb);
	if (snap)
		write_ppm(&f, snap);
	frame_free(&f);
	return 1;
}

/* The simulation engine (tools/sim_fixtures): ticks follow a fixed 1/60 s whatever the frame time and
 * catch up at most 2 per frame; a repeated step runs its draws with iStep 0..N-1; splats add up exactly
 * (also across bins); freeze holds the state, a resize clears it; code with other declarations rebuilds
 * the buffers; a bad declaration is reported on its user line while the old code keeps running; a patch
 * change crossfades from the simulation's last picture; a patch without declarations has no sim. */
static void case_sim_engine(void)
{
	const char *c = "sim_engine";
	char *gather = read_fixture("gather.glsl"), *gather2 = read_fixture("gather2.glsl"),
	     *scatter = read_fixture("scatter.glsl");
	char why[512] = "";
	obs_source_t *ss = NULL;
	long states, t0, f0, t1, f1;
	int px[3];
	compile_failed = 0;
	if (!gather || !gather2 || !scatter) {
		snprintf(why, sizeof(why), "fixtures not found (RECUR_FIXTURES / tools/sim_fixtures)");
		goto done;
	}
	/* a patch without declarations: no simulation at all */
	if (src) {
		sim_counts(src, &states, &t0, &f0);
		if (states != 0 || t0 != 0) {
			snprintf(why, sizeof(why), "default patch: sim states %ld ticks %ld, want 0 0", states, t0);
			goto done;
		}
	}
	/* ticks per stepped frame at a forced frame time */
	static const struct {
		const char *dt;
		long per_frame;
	} rates[] = {{"0.0166666667", 1}, {"0.0333333333", 2}, {"0.1", 2}};
	for (size_t i = 0; i < sizeof(rates) / sizeof(rates[0]); i++) {
		ss = sim_source("sim_gather", gather, rates[i].dt);
		if (!ss || compile_failed) {
			snprintf(why, sizeof(why), "gather fixture did not compile: %s", last_fail);
			goto done;
		}
		frames(ss, 10);
		sim_counts(ss, &states, &t0, &f0);
		if (!sim_px(ss, 30, px, NULL)) {
			snprintf(why, sizeof(why), "dt %s: no frame", rates[i].dt);
			goto done;
		}
		sim_counts(ss, &states, &t1, &f1);
		if (states != 2 || f1 - f0 < (software_gpu() ? 5 : 20) || t1 - t0 != rates[i].per_frame * (f1 - f0)) {
			snprintf(why, sizeof(why), "dt %s: %ld ticks over %ld stepped frames (states %ld), want %ld per frame",
				 rates[i].dt, t1 - t0, f1 - f0, states, rates[i].per_frame);
			goto done;
		}
		/* the GPU's own count agrees: r = ticks, g = 5 draws per tick, b = last iStep (4) * 50 */
		if (px[0] != t1 % 256 || px[1] != (5 * t1) % 256 || abs(px[2] - 200) > 1) {
			snprintf(why, sizeof(why), "dt %s: pixel (%d, %d, %d), want (%ld, %ld, 200)", rates[i].dt, px[0], px[1],
				 px[2], t1 % 256, (5 * t1) % 256);
			goto done;
		}
		if (i + 1 < sizeof(rates) / sizeof(rates[0])) {
			obs_source_release(ss);
			ss = NULL;
		}
	}
	/* freeze holds the simulation; release resumes it */
	rfreeze(ss, true);
	frames(ss, 3);
	sim_counts(ss, &states, &t0, &f0);
	sim_px(ss, 10, px, NULL);
	sim_counts(ss, &states, &t1, &f1);
	if (t1 != t0 || px[0] != t1 % 256) {
		snprintf(why, sizeof(why), "frozen: ticks %ld -> %ld, pixel r %d", t0, t1, px[0]);
		goto done;
	}
	rfreeze(ss, false);
	frames(ss, 10);
	sim_counts(ss, &states, &t1, &f1);
	if (t1 <= t0) {
		snprintf(why, sizeof(why), "unfrozen: ticks stay at %ld", t1);
		goto done;
	}
	/* a resize clears the state (fixed-size buffers too) */
	frames(ss, 30);
	sim_counts(ss, &states, &t0, &f0);
	obs_data_t *u = obs_data_create();
	obs_data_set_int(u, "res", 540);
	obs_source_update(ss, u);
	obs_data_release(u);
	sim_px(ss, 4, px, NULL);
	sim_counts(ss, &states, &t1, &f1);
	if (obs_source_get_width(ss) != 960 || t1 >= t0 || t1 > 12 || px[0] != t1 % 256) {
		snprintf(why, sizeof(why), "resize: ticks %ld -> %ld (pixel r %d, width %u), want a cleared count", t0, t1,
			 px[0], obs_source_get_width(ss));
		goto done;
	}
	/* other declarations under the running source: buffers rebuilt (cleared), no stale texture */
	frames(ss, 60);
	sim_counts(ss, &states, &t0, &f0);
	u = obs_data_create();
	obs_data_set_string(u, "code", gather2);
	obs_source_update(ss, u);
	obs_data_release(u);
	frame fr = run_for(ss, 1.0);
	frame_free(&fr);
	sim_px(ss, 2, px, "sim_gather2");
	sim_counts(ss, &states, &t1, &f1);
	if (compile_failed || states != 3 || px[1] != 77 || px[0] != t1 % 256 || t1 >= t0 + 50) {
		snprintf(why, sizeof(why), "code swap: states %ld, pixel (%d, %d, %d), ticks %ld -> %ld (compile %s)", states,
			 px[0], px[1], px[2], t0, t1, compile_failed ? last_fail : "ok");
		goto done;
	}
	/* a bad declaration: reported on its user line; the running simulation goes on */
	char *bad = insert_line(gather, 4, "// @step tick -> nowhere");
	u = obs_data_create();
	obs_data_set_string(u, "code", bad);
	obs_source_update(ss, u);
	obs_data_release(u);
	free(bad);
	fr = run_for(ss, 1.2);
	frame_free(&fr);
	sim_counts(ss, &states, &t0, &f0);
	sim_px(ss, 5, px, NULL);
	sim_counts(ss, &states, &t1, &f1);
	if (!panel_error_of(ss, "line 4: unknown state 'nowhere'") || states != 3 || t1 <= t0 || px[1] != 77) {
		snprintf(why, sizeof(why), "bad declaration: error shown %d, states %ld, ticks %ld -> %ld, g %d",
			 panel_error_of(ss, "line 4: unknown state 'nowhere'"), states, t0, t1, px[1]);
		goto done;
	}
	compile_failed = 0;
	u = obs_data_create();
	obs_data_set_string(u, "code", gather);
	obs_source_update(ss, u);
	obs_data_release(u);
	fr = run_for(ss, 1.0);
	frame_free(&fr);
	sim_px(ss, 2, px, NULL);
	sim_counts(ss, &states, &t1, &f1);
	if (compile_failed || states != 2 || abs(px[2] - 200) > 1 || px[0] != t1 % 256) {
		snprintf(why, sizeof(why), "swap back: states %ld, pixel (%d, %d, %d)", states, px[0], px[1], px[2]);
		goto done;
	}
	/* an edit that keeps the declarations keeps the simulation running (like a preset of the same patch) */
	frames(ss, 20);
	sim_counts(ss, &states, &t0, &f0);
	size_t gl = strlen(gather);
	char *edited = malloc(gl + 32);
	snprintf(edited, gl + 32, "%s// an edit\n", gather);
	u = obs_data_create();
	obs_data_set_string(u, "code", edited);
	obs_source_update(ss, u);
	obs_data_release(u);
	free(edited);
	int before = compiled_ok;
	fr = run_for(ss, 1.0);
	frame_free(&fr);
	sim_counts(ss, &states, &t1, &f1);
	/* kept = the count carries on from where it was (a software GPU manages few frames in that second) */
	if (compiled_ok == before || compile_failed || t1 <= t0 + (software_gpu() ? 0 : 20)) {
		snprintf(why, sizeof(why), "same declarations edited: ticks %ld -> %ld (recompiled %d), want them kept",
			 t0, t1, compiled_ok - before);
		goto done;
	}
	obs_source_release(ss);

	/* splats: every agent's 0.5 lands exactly once, cleared and accumulated */
	ss = sim_source("sim_scatter", scatter, "0.0166666667");
	if (!ss || compile_failed) {
		snprintf(why, sizeof(why), "scatter fixture did not compile: %s", last_fail);
		goto done;
	}
	for (int i = 0; i < 3 && !*why; i++) {
		sim_px(ss, 7, px, i ? NULL : "sim_scatter");
		if (abs(px[0] - 128) > 1 || abs(px[1] - 128) > 1 || abs(px[2] - 128) > 1)
			snprintf(why, sizeof(why), "scatter: density sum %d, accumulated gain %d, agents / 2 %d, want 128 128 128",
				 px[0], px[1], px[2]);
	}
	if (*why)
		goto done;
	/* a patch change crossfades from the simulation's picture, then the sim is gone */
	u = obs_data_create();
	obs_data_set_string(u, "patch", "cells.glsl");
	obs_data_set_string(u, "code", "");
	obs_source_update(ss, u);
	obs_data_release(u);
	sim_px(ss, 1, px, "sim_crossfade");
	if (abs(px[0] - 128) > 8 || abs(px[1] - 128) > 8 || abs(px[2] - 128) > 8) {
		snprintf(why, sizeof(why), "crossfade: first frame (%d, %d, %d), want the sim's (128, 128, 128) fading", px[0],
			 px[1], px[2]);
		goto done;
	}
	fr = run_for(ss, 1.3);
	frame_free(&fr);
	sim_counts(ss, &states, &t1, &f1);
	sim_px(ss, 1, px, NULL);
	if (states != 0 || (abs(px[0] - 128) <= 2 && abs(px[1] - 128) <= 2 && abs(px[2] - 128) <= 2))
		snprintf(why, sizeof(why), "after the crossfade: states %ld, pixel (%d, %d, %d)", states, px[0], px[1], px[2]);
done:
	obs_source_release(ss);
	bfree(gather);
	bfree(gather2);
	bfree(scatter);
	if (*why)
		FAILF(c, "%s", why);
	printf("PASS %s\n", c);
}

static obs_module_t *load(const char *bin, const char *data)
{
	obs_module_t *mod = NULL;
	int r = obs_open_module(&mod, bin, data);
	if (r != MODULE_SUCCESS || !obs_init_module(mod)) {
		printf("FAIL load %s (%d)\n", bin, r);
		exit(1);
	}
	return mod;
}

/* the Properties list opens the dock (a button) and no longer carries the glide slider; the glide
 * time rides in recur_state for the dock's GLIDE knob */
static void case_properties_open_dock(void)
{
	const char *c = "properties_open_dock";
	obs_source_t *ps = preset_source("open_dock_test", "factory/default", 3.5);
	if (!ps)
		FAILF(c, "obs_source_create returned NULL");
	frame f0 = run_frames(ps, 2);
	frame_free(&f0);
	obs_data_t *st = rstate(ps);
	int has = st && obs_data_has_user_value(st, "morph");
	double m = st ? obs_data_get_double(st, "morph") : -1.0;
	obs_data_release(st);
	obs_properties_t *props = obs_source_properties(ps);
	obs_property_t *b = props ? obs_properties_get(props, "open_dock") : NULL;
	int is_btn = b && obs_property_get_type(b) == OBS_PROPERTY_BUTTON;
	int has_morph = props && obs_properties_get(props, "morph") != NULL;
	int first = 0;
	if (props) {
		obs_property_t *it = obs_properties_first(props);
		first = it && !strcmp(obs_property_name(it), "open_dock");
	}
	/* pressing it with no dock loaded must be harmless */
	if (b)
		obs_property_button_clicked(b, ps);
	obs_properties_destroy(props);
	obs_source_release(ps);
	if (!has)
		FAILF(c, "recur_state has no 'morph'");
	if (m < 3.49 || m > 3.51)
		FAILF(c, "recur_state morph %.2f, want 3.5", m);
	if (!is_btn)
		FAILF(c, "the properties list has no 'open_dock' button");
	if (!first)
		FAILF(c, "'open_dock' is not the first property");
	if (has_morph)
		FAILF(c, "the properties list still has the 'morph' slider");
	printf("PASS %s\n", c);
}

/* ------------------------------------------------------------------------------------------------- audio */

/* a test audio source: an audio-only input whose thread plays a 120 BPM kick (a 55 Hz thump every 0.5 s)
 * through obs_source_output_audio, so Recur's capture callback hears it like any OBS audio source */
static void *tone_create(obs_data_t *settings, obs_source_t *source)
{
	(void)settings;
	return source;
}
static void tone_destroy(void *data) { (void)data; }
static const char *tone_name(void *unused)
{
	(void)unused;
	return "Recur test tone";
}
static struct obs_source_info tone_info = {
	.id = "recur_test_tone",
	.type = OBS_SOURCE_TYPE_INPUT,
	.output_flags = OBS_SOURCE_AUDIO,
	.get_name = tone_name,
	.create = tone_create,
	.destroy = tone_destroy,
};
static volatile long tone_run;
static obs_source_t *tone_src; /* the thread's own reference */
static pthread_t tone_thr;

static void *tone_thread(void *arg)
{
	(void)arg;
	float L[480];
	double t = 0;
	while (os_atomic_load_long(&tone_run)) {
		for (int i = 0; i < 480; i++) {
			float bt = (float)fmod(t, 0.5);
			L[i] = 0.02f * sinf(6.2831853f * 330.0f * (float)fmod(t, 1.0)) +
			       0.9f * expf(-bt * 9.0f) * sinf(6.2831853f * 55.0f * (float)fmod(t, 1.0));
			t += 1.0 / 48000;
		}
		struct obs_source_audio a = {0};
		a.data[0] = (const uint8_t *)L;
		a.data[1] = (const uint8_t *)L;
		a.frames = 480;
		a.speakers = SPEAKERS_STEREO;
		a.format = AUDIO_FORMAT_FLOAT_PLANAR;
		a.samples_per_sec = 48000;
		a.timestamp = os_gettime_ns();
		obs_source_output_audio(tone_src, &a);
		os_sleep_ms(10);
	}
	obs_source_release(tone_src);
	tone_src = NULL;
	return NULL;
}

/* recur_state's "audio" object (NULL when missing) */
static obs_data_t *st_audio(obs_source_t *s)
{
	obs_data_t *st = rstate(s);
	obs_data_t *a = st ? obs_data_get_obj(st, "audio") : NULL;
	obs_data_release(st);
	return a;
}

static int rfeed(obs_source_t *s, const char *pattern)
{
	return rcall_str(s, "recur_audio_feed", "pattern", pattern);
}

/* what the source hears over `sec` of OBS's clock (one sample per frame): the max of `key`, and of the
 * effective value of `eff` (when given; *lo its min) */
static double audio_watch(obs_source_t *s, double sec, const char *key, const char *eff, double *eff_lo, double *eff_hi)
{
	double mx = 0;
	if (eff_lo)
		*eff_lo = 1e9;
	if (eff_hi)
		*eff_hi = -1e9;
	uint64_t end = obs_now() + (uint64_t)(sec * 1e9);
	do {
		frame f = run_frames(s, 1);
		frame_free(&f);
		obs_data_t *a = st_audio(s);
		double v = a ? obs_data_get_double(a, key) : 0;
		obs_data_release(a);
		mx = v > mx ? v : mx;
		double e;
		if (eff && st_effective(s, eff, &e)) {
			*eff_lo = e < *eff_lo ? e : *eff_lo;
			*eff_hi = e > *eff_hi ? e : *eff_hi;
		}
	} while (obs_now() < end);
	return mx;
}

/* the audio values that must rest at 0 with no sound */
static double audio_sum(obs_data_t *a)
{
	static const char *const k[] = {"active", "low", "mid", "high", "flow", "kick", "snare", "hat", "level"};
	double sum = 0;
	for (size_t i = 0; a && i < sizeof(k) / sizeof(k[0]); i++)
		sum += fabs(obs_data_get_double(a, k[i]));
	return sum;
}

/* Recur listens. Silence (no audio source): every audio value and uniform is 0, so the picture is exactly
 * what it was before audio existed (a probe patch that paints the audio uniforms stays black). The
 * synthetic kick120 feed moves the uniforms (kick > 0.3 within 1 s); a LOW route pulses Zoom's rendered value
 * on the kicks (falling back between them; LOW keeps a bass floor while bass plays) and glides back to the
 * base once the sound stops, never touching the settings. A real audio source is heard
 * through the capture callback, its rename is followed (and saved), and removing it while hooked crashes
 * nothing: values glide to 0. */
static void case_audio_react(void)
{
	const char *c = "audio_react";
	char why[600] = "";
	static const char *probe = "// paints the audio uniforms: black when they are all 0\n"
				   "vec4 generate(vec2 uv)\n{\n"
				   "    return vec4(iKick + iSnare + iHat, iFlow + iAudio, iLevel + iBass + iMid + iHigh + iOnset, 1.0);\n"
				   "}\n";
	obs_data_t *d = obs_data_create();
	obs_data_set_string(d, "code", probe);
	obs_data_set_int(d, "res", 720);
	obs_source_t *ps = obs_source_create("recur_source", "audio_probe", d, NULL);
	obs_data_release(d);
	if (!ps)
		FAILF(c, "obs_source_create returned NULL");
	frame f = run_frames(ps, 30);
	ui_drain();
	long sum0 = f.sum;
	int read0 = f.rgb != NULL;
	frame_free(&f);
	obs_data_t *a = st_audio(ps);
	obs_data_t *set = obs_source_get_settings(ps);
	if (!a)
		snprintf(why, sizeof(why), "recur_state has no audio object");
	else if (strcmp(obs_data_get_string(a, "source"), "Desktop Audio") != 0 ||
		 strcmp(obs_data_get_string(set, "audio_source"), "Desktop Audio") != 0)
		snprintf(why, sizeof(why), "default audio source '%s' (settings '%s'), want Desktop Audio",
			 obs_data_get_string(a, "source"), obs_data_get_string(set, "audio_source"));
	else if (obs_data_get_bool(a, "hooked"))
		snprintf(why, sizeof(why), "hooked with no audio source in this host");
	else if (audio_sum(a) != 0.0)
		snprintf(why, sizeof(why), "silence: audio values sum to %g, want exactly 0", audio_sum(a));
	else if (!read0 || sum0 != 0)
		snprintf(why, sizeof(why), "silence: the audio-uniform probe is not black (sum %ld)", sum0);
	else if (fabs(obs_data_get_double(set, "audio_sens") - 1.0) > 1e-9 || fabs(obs_data_get_double(set, "audio_bass") - 1.0) > 1e-9)
		snprintf(why, sizeof(why), "audio_sens/audio_bass defaults are not 1");
	obs_data_release(set);
	obs_data_release(a);

	/* the synthetic pattern: the uniforms move */
	double kick = 0, flow = 0;
	long sum1 = 0;
	if (!*why) {
		if (!rfeed(ps, "kick120"))
			snprintf(why, sizeof(why), "recur_audio_feed proc missing");
		else {
			kick = audio_watch(ps, 1.0, "kick", NULL, NULL, NULL);
			flow = audio_watch(ps, 0.5, "flow", NULL, NULL, NULL);
			f = run_frames(ps, 1);
			sum1 = f.sum;
			if (f.rgb)
				write_ppm(&f, "audio_probe_fed");
			frame_free(&f);
			a = st_audio(ps);
			int feeding = a && obs_data_get_bool(a, "feeding");
			obs_data_release(a);
			if (!(kick > 0.3))
				snprintf(why, sizeof(why), "kick120: kick peaked at %g within 1 s, want > 0.3", kick);
			else if (!(flow > 0.1))
				snprintf(why, sizeof(why), "kick120: flow peaked at %g, want > 0.1", flow);
			else if (!feeding)
				snprintf(why, sizeof(why), "state audio.feeding is false while fed");
			else if (sum1 <= 0)
				snprintf(why, sizeof(why), "kick120: the audio-uniform probe stayed black");
		}
	}
	rfeed(ps, "off");
	obs_source_release(ps);

	/* LOW -> Zoom: the rendered zoom moves on the kicks and returns between them; settings untouched */
	obs_source_t *rs = NULL;
	double zlo = 0, zhi = 0, zoom0 = 0, base = 0;
	if (!*why) {
		rs = preset_source("audio_route", "factory/default", 0.0);
		frames(rs, 10);
		set = obs_source_get_settings(rs);
		zoom0 = obs_data_get_double(set, "zoom");
		obs_data_release(set);
		obs_data_t *st = rstate(rs);
		if (!st || !st_value(st, "zoom", &base))
			base = zoom0;
		obs_data_release(st);
		d = obs_data_create();
		obs_data_set_double(d, "mod.low.zoom", 0.5);
		obs_source_update(rs, d);
		obs_data_release(d);
		frames(rs, 5);
		double v;
		if (st_effective(rs, "zoom", &v) && fabs(v - base) > 1e-6)
			snprintf(why, sizeof(why), "LOW route moved zoom in silence (%g vs base %g)", v, base);
	}
	if (!*why) {
		rfeed(rs, "kick120");
		audio_watch(rs, 1.0, "low", NULL, NULL, NULL); /* the analyser finds its range */
		audio_watch(rs, 2.0, "low", "zoom", &zlo, &zhi);
		rfeed(rs, "off");
		/* the sound stops: the route glides back to the base */
		double rlo = 0, rhi = 0, zend = 0;
		audio_watch(rs, 3.0, "low", NULL, NULL, NULL);
		audio_watch(rs, 0.2, "low", "zoom", &rlo, &rhi);
		zend = rhi;
		set = obs_source_get_settings(rs);
		double zoom1 = obs_data_get_double(set, "zoom");
		int extra = obs_data_has_user_value(set, "mod.low.mid") || obs_data_has_user_value(set, "audio_source");
		obs_data_release(set);
		obs_data_t *st = rstate(rs);
		double rv = 0;
		int listed = st && st_value(st, "mod.low.zoom", &rv) && fabs(rv - 0.5) < 1e-6;
		obs_data_release(st);
		if (!(zhi - base > 0.01))
			snprintf(why, sizeof(why), "LOW->zoom: rendered zoom peaked %g over base %g, want > +0.01", zhi, base);
		else if (!(zhi - zlo > 0.35 * (zhi - base)))
			snprintf(why, sizeof(why), "LOW->zoom does not pulse (falls back only %g of its %g rise between kicks)",
				 zhi - zlo, zhi - base);
		else if (!(fabs(zend - base) < 0.002))
			snprintf(why, sizeof(why), "LOW->zoom did not return to base %g 3 s after the sound stopped (%g)", base, zend);
		else if (fabs(zoom1 - zoom0) > 1e-9 || extra)
			snprintf(why, sizeof(why), "settings changed under audio modulation (zoom %g -> %g, extra keys %d)", zoom0, zoom1, extra);
		else if (!listed)
			snprintf(why, sizeof(why), "recur_state values do not list mod.low.zoom = 0.5");
	}

	/* a real audio source: heard through the capture callback, rename followed, removal survived */
	double heard = 0, after = 1;
	if (!*why) {
		obs_register_source(&tone_info);
		obs_source_t *tone = obs_source_create("recur_test_tone", "aud_tone", NULL, NULL);
		tone_src = obs_source_get_ref(tone);
		os_atomic_set_long(&tone_run, 1);
		pthread_create(&tone_thr, NULL, tone_thread, NULL);
		d = obs_data_create();
		obs_data_set_string(d, "audio_source", "aud_tone");
		obs_source_update(rs, d);
		obs_data_release(d);
		/* a software GPU reads the state every few hundred ms and can miss every 0.15 s kick: it watches
		 * `active`, which eases up while sound arrives */
		heard = audio_watch(rs, software_gpu() ? 4.0 : 1.5, software_gpu() ? "active" : "kick", NULL, NULL, NULL);
		a = st_audio(rs);
		int hooked = a && obs_data_get_bool(a, "hooked");
		obs_data_release(a);
		obs_source_set_name(tone, "aud_tone_renamed");
		frames(rs, 10);
		ui_drain();
		set = obs_source_get_settings(rs);
		char nm[128];
		snprintf(nm, sizeof(nm), "%s", obs_data_get_string(set, "audio_source"));
		obs_data_release(set);
		frames(rs, 5);
		a = st_audio(rs);
		int still = a && obs_data_get_bool(a, "hooked");
		obs_data_release(a);
		/* removed while hooked and still playing */
		obs_source_remove(tone);
		obs_source_release(tone);
		frames(rs, 20);
		os_atomic_set_long(&tone_run, 0);
		pthread_join(tone_thr, NULL);
		audio_watch(rs, 4.0, "low", NULL, NULL, NULL);
		a = st_audio(rs);
		after = audio_sum(a);
		int gone = a && !obs_data_get_bool(a, "hooked");
		double low = a ? obs_data_get_double(a, "low") : 1, act = a ? obs_data_get_double(a, "active") : 1;
		obs_data_release(a);
		if (!hooked)
			snprintf(why, sizeof(why), "not hooked to the test tone source");
		else if (!(heard > (software_gpu() ? 0.05 : 0.3)))
			snprintf(why, sizeof(why), "the test tone's %s peaked at %g through the capture callback, want > %g",
				 software_gpu() ? "activity" : "kicks", heard, software_gpu() ? 0.05 : 0.3);
		else if (strcmp(nm, "aud_tone_renamed") != 0 || !still)
			snprintf(why, sizeof(why), "rename: settings audio_source '%s', hooked %d", nm, still);
		else if (!gone)
			snprintf(why, sizeof(why), "still hooked after the audio source was removed");
		else if (!(low < 0.02 && act < 0.1))
			snprintf(why, sizeof(why), "4 s after removal low %g active %g, want gliding to 0", low, act);
	}
	obs_source_release(rs);
	if (*why)
		FAILF(c, "%s", why);
	printf("PASS %s (kick %.2f, flow %.2f, zoom %.3f..%.3f over base %.3f, tone %.2f, after removal %.3f)\n", c,
	       kick, flow, zlo, zhi, base, heard, after);
}

/* ------------------------------------------------------------------------------------------ sim stability */

/* Renders the source once into a full-float target and reads it back: `out` gets the 8-bit picture (clamped)
 * and *bad the pixels, of a sampled grid (every 4th pixel each way), with a non-finite channel. 0 when the
 * float readback is unavailable (out is then left empty). */
static int render_f32(obs_source_t *s, frame *out, long *bad, long *sampled)
{
	frame fr = {0};
	*bad = *sampled = 0;
	*out = fr;
	fr.w = (int)obs_source_get_width(s);
	fr.h = (int)obs_source_get_height(s);
	if (fr.w <= 0 || fr.h <= 0)
		return 0;
	int ok = 0;
	obs_enter_graphics();
	gs_texrender_t *tr = gs_texrender_create(GS_RGBA32F, GS_ZS_NONE);
	gs_stagesurf_t *stage = gs_stagesurface_create(fr.w, fr.h, GS_RGBA32F);
	if (tr && stage && gs_texrender_begin(tr, fr.w, fr.h)) {
		struct vec4 clear;
		vec4_zero(&clear);
		gs_clear(GS_CLEAR_COLOR, &clear, 0, 0);
		gs_ortho(0, (float)fr.w, 0, (float)fr.h, -100, 100);
		obs_source_video_render(s);
		gs_texrender_end(tr);
		uint8_t *data;
		uint32_t ls;
		gs_stage_texture(stage, gs_texrender_get_texture(tr));
		if (gs_stagesurface_map(stage, &data, &ls)) {
			ok = 1;
			fr.rgb = malloc((size_t)fr.w * fr.h * 3);
			fr.alpha = malloc((size_t)fr.w * fr.h);
			for (int y = 0; y < fr.h; y++)
				for (int x = 0; x < fr.w; x++) {
					const float *px = (const float *)(data + (size_t)y * ls) + (size_t)x * 4;
					uint8_t *o = fr.rgb + ((size_t)y * fr.w + x) * 3;
					if (!(x & 3) && !(y & 3)) {
						(*sampled)++;
						*bad += !isfinite(px[0]) || !isfinite(px[1]) || !isfinite(px[2]) || !isfinite(px[3]);
					}
					for (int k = 0; k < 4; k++) {
						float v = isfinite(px[k]) ? px[k] : 0.0f;
						v = v < 0.0f ? 0.0f : v > 1.0f ? 1.0f : v;
						uint8_t b = (uint8_t)(v * 255.0f + 0.5f);
						if (k < 3) {
							o[k] = b;
							fr.sum += b;
						} else
							fr.alpha[(size_t)y * fr.w + x] = b;
					}
				}
			gs_stagesurface_unmap(stage);
		}
	}
	gs_stagesurface_destroy(stage);
	gs_texrender_destroy(tr);
	obs_leave_graphics();
	if (ok)
		*out = fr;
	return ok;
}

/* standard deviation of the frame's luma (0..1) */
static double luma_sd(const frame *f)
{
	double s = 0, s2 = 0;
	size_t n = (size_t)f->w * f->h;
	for (size_t i = 0; i < n; i++) {
		const uint8_t *p = f->rgb + i * 3;
		double l = (0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]) / 255.0;
		s += l;
		s2 += l * l;
	}
	double m = s / (double)n, v = s2 / (double)n - m * m;
	return v > 0 ? sqrt(v) : 0.0;
}

/* 1 when the patch code calls input() outside comments */
static int reads_input(const char *code)
{
	for (const char *p = code; *p; p++) {
		if (p[0] == '/' && p[1] == '/') {
			p += strcspn(p, "\n");
			if (!*p)
				break;
		} else if (p[0] == '/' && p[1] == '*') {
			const char *e = strstr(p + 2, "*/");
			if (!e)
				break;
			p = e + 1;
		} else if (!strncmp(p, "input", 5) && (p == code || !(isalnum((unsigned char)p[-1]) || p[-1] == '_'))) {
			const char *q = p + 5;
			while (*q == ' ' || *q == '\t')
				q++;
			if (*q == '(')
				return 1;
		}
	}
	return 0;
}

/* 1 when a line of the code starts with "// @state" (leading blanks allowed) */
static int declares_state(const char *code)
{
	for (const char *p = code; p && *p; p = strchr(p, '\n') ? strchr(p, '\n') + 1 : NULL) {
		const char *q = p + strspn(p, " \t");
		if (!strncmp(q, "// @state", 9))
			return 1;
	}
	return 0;
}

/* 600 by default; RECUR_STAB_FRAMES=n runs n (at least 20): CI's software GPU renders at 60-500 ms a frame */
static int stab_frames(void)
{
	const char *e = getenv("RECUR_STAB_FRAMES");
	int n = e ? atoi(e) : 600;
	return n < 20 ? (e ? 20 : 600) : n;
}
#define STAB_FRAMES stab_frames()
#define STAB_DT "0.0333333333"
static const char *const stab_settings[] = {"min", "max", "lfo"};

/* One stability run: patch `file` at RECUR_SIM_DT 1/30 with the kick120 feed for STAB_FRAMES frames, under
 * setting k (0 every macro at its minimum, 1 at its maximum, 2 defaults + LFO 1 routed +1 to Zoom and -1 to
 * Rotate), then checks the last ten frames. Returns 0 on pass with `sum` filled, else 1 with `why`. */
static int stab_run(const char *file, const char *id, int k, const char *input, char *sum, size_t sn, char *why,
		    size_t wn)
{
	const char *setting = stab_settings[k];
	char prev_dt[64] = "";
	int had_dt = getenv("RECUR_SIM_DT") != NULL;
	if (had_dt)
		snprintf(prev_dt, sizeof(prev_dt), "%s", getenv("RECUR_SIM_DT"));
	compile_failed = 0;
	compiled_ok = 0;
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "patch", file);
	obs_data_set_int(s, "res", 720);
	if (input) {
		/* Input Mix keeps its default (RECUR_INPUT_MIX sets it): every patch blends input() through it, so
		 * the picture reaches only the patches that read it for themselves */
		obs_data_set_string(s, "input_source", input);
		if (getenv("RECUR_INPUT_MIX"))
			obs_data_set_double(s, "inputMix", atof(getenv("RECUR_INPUT_MIX")));
	}
	for (int m = 1; k < 2 && m <= 8; m++) {
		char key[16];
		snprintf(key, sizeof(key), "macro%d", m);
		obs_data_set_double(s, key, k ? 1.0 : 0.0);
	}
	set_env("RECUR_SIM_DT", STAB_DT);
	char name[160];
	snprintf(name, sizeof(name), "stab_%s_%s", id, setting);
	obs_source_t *ps = obs_source_create("recur_source", name, s, NULL);
	set_env("RECUR_SIM_DT", had_dt ? prev_dt : NULL);
	obs_data_release(s);
	*why = 0;
	if (!ps) {
		snprintf(why, wn, "obs_source_create returned NULL");
		return 1;
	}
	if (k == 2) {
		obs_data_t *d = obs_data_create();
		obs_data_set_double(d, "mod.1.zoom", 1.0);
		obs_data_set_double(d, "mod.1.rotate", -1.0);
		obs_source_update(ps, d);
		obs_data_release(d);
	}
	if (!rfeed(ps, "kick120")) {
		snprintf(why, wn, "recur_audio_feed proc missing");
		obs_source_release(ps);
		return 1;
	}
	frame keep[11] = {{0}}; /* frames 590..600 (600 read back in full float) */
	int unread = 0, black = 0, white = 0, float_ok = 0;
	long nonfinite = 0, sampled = 0;
	for (int i = 1; i <= STAB_FRAMES; i++) {
		pace();
		int slot = i - (STAB_FRAMES - 10);
		if (i == STAB_FRAMES) {
			float_ok = render_f32(ps, &keep[slot], &nonfinite, &sampled);
			if (!float_ok)
				keep[slot] = render(ps, 1);
		} else if (slot >= 0) {
			keep[slot] = render(ps, 1);
		} else {
			frame f = render(ps, 0);
			frame_free(&f);
		}
		if (slot >= 0) {
			const frame *f = &keep[slot];
			if (!f->rgb || f->w != 1280 || f->h != 720)
				unread++;
			else if (f->sum <= 0)
				black++;
			else if (f->sum >= (long)f->w * f->h * 3 * 255)
				white++;
		}
	}
	ui_drain();
	/* the controls the run meant to hold */
	double route = 0.0, mv = -1.0;
	int routed = k != 2 || st_effective(ps, "zoom", &route);
	int held = 1;
	obs_data_t *set = obs_source_get_settings(ps);
	for (int m = 1; k < 2 && m <= 8; m++) {
		char key[16];
		snprintf(key, sizeof(key), "macro%d", m);
		mv = obs_data_get_double(set, key);
		held &= fabs(mv - (k ? 1.0 : 0.0)) < 1e-6;
	}
	obs_data_release(set);
	rfeed(ps, "off");
	obs_source_release(ps);

	frame *a = &keep[0], *b = &keep[10];
	double sd = b->rgb ? luma_sd(b) : 0.0, mov = 0.0;
	if (a->rgb && b->rgb && a->w == b->w && a->h == b->h)
		mov = frame_diff_pct(a, b);
	if (compile_failed)
		snprintf(why, wn, "compile failed: %s", last_fail);
	else if (!compiled_ok)
		snprintf(why, wn, "no '[recur] compiled' log");
	else if (!held)
		snprintf(why, wn, "macros did not hold their %s", setting);
	else if (!routed)
		snprintf(why, wn, "LFO 1 -> zoom route not applied");
	else if (unread)
		snprintf(why, wn, "%d of the last 11 frames unread or not 1280x720", unread);
	else if (nonfinite)
		snprintf(why, wn, "NaN/inf in %ld of %ld sampled pixels of frame %d", nonfinite, sampled, STAB_FRAMES);
	else if (black || white)
		snprintf(why, wn, "of the last 11 frames %d all black, %d all white (NaN/inf blow-up)", black, white);
	else if (!(sd > 0.02))
		snprintf(why, wn, "uniform: luma stddev %.4f at frame %d, want > 0.02", sd, STAB_FRAMES);
	else if (!(mov > 0.05))
		snprintf(why, wn, "frozen: frames %d and %d differ %.4f%% of max, want > 0.05%%", STAB_FRAMES - 10,
			 STAB_FRAMES, mov);
	snprintf(sum, sn, "%s sd %.3f mv %.2f%%%s", setting, sd, mov, float_ok ? "" : " (8-bit)");
	if (b->rgb) {
		char snap[200];
		snprintf(snap, sizeof(snap), "stab_%s_%s", id, setting);
		write_ppm(b, snap);
	}
	for (int i = 0; i < 11; i++)
		frame_free(&keep[i]);
	return *why ? 1 : 0;
}

/* Review Focus 5: every simulation patch (one with a "// @state" line; RECUR_PATCH_ONLY=<id>[,<id>...] limits
 * them) survives 600 frames at a fixed 1/30 s frame time with the kick120 feed playing, at every macro's
 * minimum, every macro's maximum and with LFO 1 routed hard to Zoom and Rotate: no NaN/inf (no non-finite
 * sampled pixel, no frame all black or all white), not uniform (luma stddev > 0.02), still moving (frames 10
 * apart differ). Patches that call input() run with the test picture bound. Snaps stab_<id>_<setting>. */
static void case_sim_stability(void)
{
	const char *c = "sim_stability";
	char pat[1200];
	snprintf(pat, sizeof(pat), "%s/patches/*.glsl", data_dir);
	os_glob_t *g = NULL;
	if (os_glob(pat, 0, &g) != 0 || !g->gl_pathc) {
		if (g)
			os_globfree(g);
		FAILF(c, "no %s", pat);
	}
	const char *only = getenv("RECUR_PATCH_ONLY");
	obs_set_output_source(0, NULL);
	obs_source_t *pic = NULL;
	int bad = 0, n = 0;
	for (size_t i = 0; i < g->gl_pathc; i++) {
		const char *path = g->gl_pathv[i].path;
		const char *file = strrchr(path, '/') ? strrchr(path, '/') + 1 : path;
		char id[128];
		snprintf(id, sizeof(id), "%.*s", (int)strcspn(file, "."), file);
		if (only && !id_listed(only, id))
			continue;
		char *code = os_quick_read_utf8_file(path);
		int sim = code && declares_state(code), inp = sim && reads_input(code);
		bfree(code);
		if (!sim)
			continue;
		n++;
		if (inp && !pic) {
			char img[1200];
			snprintf(img, sizeof(img), "%s/test_input.bmp", out_dir);
			if (write_test_bmp(img, 0) == 0) {
				obs_data_t *s = obs_data_create();
				obs_data_set_string(s, "file", img);
				pic = obs_source_create("image_source", "test_picture", s, NULL);
				obs_data_release(s);
			}
			if (!pic) {
				printf("  %s: FAIL could not make the test picture source\n", id);
				bad++;
				continue;
			}
		}
		char line[600] = "";
		int pbad = 0;
		for (int k = 0; k < 3; k++) {
			char sum[128], why[4200];
			if (stab_run(file, id, k, inp ? "test_picture" : NULL, sum, sizeof(sum), why, sizeof(why))) {
				printf("  %s [%s%s]: FAIL %s\n", id, stab_settings[k], inp ? ", input" : "", why);
				pbad++;
			}
			size_t l = strlen(line);
			snprintf(line + l, sizeof(line) - l, "%s%s", k ? " | " : "", sum);
		}
		if (!pbad)
			printf("  %s%s: %s\n", id, inp ? " (input)" : "", line);
		bad += pbad;
	}
	os_globfree(g);
	if (pic) {
		obs_source_remove(pic);
		obs_source_release(pic);
	}
	obs_set_output_source(0, src);
	if (bad)
		FAILF(c, "%d failing runs over %d sim patches", bad, n);
	if (!n)
		printf("PASS %s (no sim patches)\n", c);
	else
		printf("PASS %s (%d sim patches x min/max/lfo, %d frames at 1/30 s with kick120)\n", c, n, STAB_FRAMES);
}

/* Every -live preset plays the music. Three sources start together and render in lockstep: the -live
 * preset fed kick120, the same preset in silence and the patch's base preset in silence (OBS's tick held while
 * they are made and while each frame renders, so all three see the same time). In silence every routed
 * knob's rendered value is its own setting and the picture is the base preset's, pixel for pixel; fed, every
 * route moves its knob and the picture moves more than 0.5% (mean over the frame) away from the silent one.
 * Snaps: live_<stem>.ppm (fed) and live_<stem>_silence.ppm. */
#define LIVE_ROUTES 24
/* A gate on OBS's video tick: closed, the video thread waits in a tick callback (before it lists the sources
 * to tick, outside the graphics context) until it opens, so sources made or rendered meanwhile share ticks. */
static pthread_mutex_t gate_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t gate_cv = PTHREAD_COND_INITIALIZER;
static int gate_want, gate_held, gate_added;
static void gate_tick(void *p, float seconds)
{
	(void)p;
	(void)seconds;
	pthread_mutex_lock(&gate_mu);
	if (gate_want) {
		gate_held = 1;
		pthread_cond_broadcast(&gate_cv);
		while (gate_want)
			pthread_cond_wait(&gate_cv, &gate_mu);
		gate_held = 0;
	}
	pthread_mutex_unlock(&gate_mu);
}
static void tick_gate_close(void)
{
	if (!gate_added) {
		obs_add_tick_callback(gate_tick, NULL);
		gate_added = 1;
	}
	pthread_mutex_lock(&gate_mu);
	gate_want = 1;
	while (!gate_held)
		pthread_cond_wait(&gate_cv, &gate_mu);
	pthread_mutex_unlock(&gate_mu);
}
static void tick_gate_open(void)
{
	pthread_mutex_lock(&gate_mu);
	gate_want = 0;
	pthread_cond_broadcast(&gate_cv);
	pthread_mutex_unlock(&gate_mu);
}
static void case_live_presets(void)
{
	const char *c = "live_presets";
	char pat[1200];
	snprintf(pat, sizeof(pat), "%s/presets/*-live.json", data_dir);
	os_glob_t *g = NULL;
	if (os_glob(pat, 0, &g) != 0 || !g->gl_pathc) {
		if (g)
			os_globfree(g);
		FAILF(c, "no %s", pat);
	}
	int bad = 0, n = 0;
	double worst_move = 1e9, worst_base = 0;
	char worst_move_id[128] = "", worst_base_id[128] = "";
	for (size_t i = 0; i < g->gl_pathc; i++) {
		const char *path = g->gl_pathv[i].path;
		const char *base = strrchr(path, '/') ? strrchr(path, '/') + 1 : path;
		char stem[128], id[256], base_id[256], why[600] = "";
		snprintf(stem, sizeof(stem), "%.*s", (int)(strlen(base) - 5), base);
		if (getenv("RECUR_PRESET_ONLY") && !strstr(stem, getenv("RECUR_PRESET_ONLY")))
			continue;
		snprintf(id, sizeof(id), "factory/%s", stem);
		snprintf(base_id, sizeof(base_id), "factory/%.*s", (int)(strlen(stem) - 5), stem);
		obs_data_t *file = obs_data_create_from_json_file(path);
		n++;
		/* the routes: mod.<low|mid|high|flow>.<key> */
		char keys[LIVE_ROUTES][64];
		double lo[LIVE_ROUTES], hi[LIVE_ROUTES];
		int nr = 0, srcs = 0;
		obs_data_t *vals = file ? obs_data_get_obj(file, "values") : NULL;
		for (obs_data_item_t *it = vals ? obs_data_first(vals) : NULL; it; obs_data_item_next(&it)) {
			const char *k = obs_data_item_get_name(it);
			static const char *const src_names[] = {"mod.low.", "mod.mid.", "mod.high.", "mod.flow."};
			for (int s = 0; s < 4; s++)
				if (!strncmp(k, src_names[s], strlen(src_names[s])) && nr < LIVE_ROUTES) {
					srcs |= 1 << s;
					snprintf(keys[nr], sizeof(keys[nr]), "%s", k + strlen(src_names[s]));
					lo[nr] = 1e9;
					hi[nr] = -1e9;
					nr++;
				}
		}
		obs_data_release(vals);
		int nsrc = !!(srcs & 1) + !!(srcs & 2) + !!(srcs & 4) + !!(srcs & 8);
		if (!file || nsrc < 2) {
			printf("  %s: FAIL %s\n", stem, !file ? "not valid JSON" : "fewer than 2 audio sources routed");
			obs_data_release(file);
			bad++;
			continue;
		}
		obs_data_release(file);
		/* the three share one clock: created with OBS's video tick held, so the same ticks reach all three */
		tick_gate_close();
		obs_source_t *fed = preset_source("live_fed", id, 0.0);
		obs_source_t *quiet = preset_source("live_quiet", id, 0.0);
		obs_source_t *plain = preset_source("live_base", base_id, 0.0);
		tick_gate_open();
		if (!fed || !quiet || !plain) {
			printf("  %s: FAIL obs_source_create returned NULL\n", stem);
			bad++;
			obs_source_release(fed);
			obs_source_release(quiet);
			obs_source_release(plain);
			continue;
		}
		compile_failed = 0;
		rfeed(fed, "kick120");
		/* 1.5 s for the analyser to find its range, then ten snapshots 0.1 s apart (a 120 BPM beat is 0.5 s) */
		double move = 0, off_base = 0, eff_quiet = 0;
		frame ff = {0}, fq = {0};
		uint64_t start = obs_now();
		int snaps = 0;
		while (snaps < 10) {
			pace();
			double t = (double)(obs_now() - start) / 1e9;
			int snap = t >= 1.5 + 0.1 * snaps;
			frame_free(&ff);
			frame_free(&fq);
			/* no tick between the three renders: each sees the same time */
			tick_gate_close();
			ff = render(fed, snap);
			fq = render(quiet, snap);
			frame fp = render(plain, snap);
			tick_gate_open();
			if (t >= 1.0)
				for (int r = 0; r < nr; r++) {
					double v;
					if (st_effective(fed, keys[r], &v)) {
						lo[r] = v < lo[r] ? v : lo[r];
						hi[r] = v > hi[r] ? v : hi[r];
					}
				}
			if (snap) {
				snaps++;
				if (ff.rgb && fq.rgb && fp.rgb && ff.w == fq.w && fq.w == fp.w && ff.h == fq.h && fq.h == fp.h) {
					double m = frame_diff_pct(&ff, &fq), b = frame_diff_pct(&fq, &fp);
					move = m > move ? m : move;
					off_base = b > off_base ? b : off_base;
				}
				obs_data_t *qset = obs_source_get_settings(quiet);
				for (int r = 0; r < nr; r++) {
					double v;
					if (st_effective(quiet, keys[r], &v)) {
						double d = fabs(v - obs_data_get_double(qset, keys[r]));
						eff_quiet = d > eff_quiet ? d : eff_quiet;
					}
				}
				obs_data_release(qset);
			}
			frame_free(&fp);
		}
		rfeed(fed, "off");
		ui_drain();
		char still[64] = "";
		for (int r = 0; r < nr && !still[0]; r++)
			if (!(hi[r] - lo[r] > 1e-4))
				snprintf(still, sizeof(still), "%s", keys[r]);
		if (compile_failed)
			snprintf(why, sizeof(why), "compile failed: %s", last_fail);
		else if (!ff.rgb || !fq.rgb || ff.sum <= 0 || fq.sum <= 0)
			snprintf(why, sizeof(why), "blank frames");
		else if (eff_quiet > 1e-6)
			snprintf(why, sizeof(why), "in silence a routed knob renders %g away from its setting", eff_quiet);
		else if (still[0])
			snprintf(why, sizeof(why), "fed kick120, the route to %s never moved", still);
		else if (!(off_base < 0.01))
			snprintf(why, sizeof(why), "in silence the picture is %.3f%% away from the base preset's, want the same picture",
				 off_base);
		else if (!(move > 0.5))
			snprintf(why, sizeof(why), "fed kick120, the picture moved only %.2f%% from silence, want > 0.5%%", move);
		char snap[300];
		snprintf(snap, sizeof(snap), "live_%s", stem);
		if (ff.rgb)
			write_ppm(&ff, snap);
		snprintf(snap, sizeof(snap), "live_%s_silence", stem);
		if (fq.rgb)
			write_ppm(&fq, snap);
		frame_free(&ff);
		frame_free(&fq);
		obs_source_release(fed);
		obs_source_release(quiet);
		obs_source_release(plain);
		if (*why) {
			printf("  %s: FAIL %s\n", stem, why);
			bad++;
		} else {
			printf("  %s: moved %.2f%% from silence (silence vs base %.3f%%), %d routes\n", stem, move, off_base, nr);
			if (move < worst_move) {
				worst_move = move;
				snprintf(worst_move_id, sizeof(worst_move_id), "%s", stem);
			}
			if (off_base >= worst_base) {
				worst_base = off_base;
				snprintf(worst_base_id, sizeof(worst_base_id), "%s", stem);
			}
		}
	}
	os_globfree(g);
	if (bad)
		FAILF(c, "%d of %d -live presets fail", bad, n);
	printf("PASS %s (%d presets; least motion %.2f%% %s, largest silence-vs-base %.3f%% %s)\n", c, n, worst_move,
	       worst_move_id, worst_base, worst_base_id);
}

/* 1 when `name` is one of the comma-separated case names in `list` */
static int case_listed(const char *list, const char *name)
{
	size_t n = strlen(name);
	for (const char *p = list; *p;) {
		const char *e = strchr(p, ',');
		size_t len = e ? (size_t)(e - p) : strlen(p);
		if (len == n && !strncmp(p, name, n))
			return 1;
		if (!e)
			break;
		p = e + 1;
	}
	return 0;
}

int main(int argc, char **argv)
{
	if (argc < 3) {
		fprintf(stderr, "usage: %s recur.plugin out_dir [case]\n", argv[0]);
		return 2;
	}
	const char *plugin = argv[1], *only = argc > 3 ? argv[3] : NULL;
	out_dir = argv[2];
	os_mkdirs(out_dir);
	base_set_log_handler(log_handler, NULL);
	pthread_mutex_init(&ui_mutex, NULL);
	ui_thread = pthread_self();
	char cfg[1024];
	snprintf(cfg, sizeof(cfg), "%s/obs-config", out_dir);
	os_mkdirs(cfg);
	if (!obs_startup("en-US", cfg, NULL)) {
		printf("FAIL obs_startup\n");
		return 1;
	}
	obs_set_ui_task_handler(ui_handler);
#ifdef _WIN32
	const char *root = getenv("OBS_ROOT");
	if (!root) {
		printf("FAIL: set OBS_ROOT to the OBS folder (the one containing bin/ and data/)\n");
		return 1;
	}
	char dp[1024];
	snprintf(dp, sizeof(dp), "%s/data/libobs/", root);
	obs_add_data_path(dp);
#else
	obs_add_data_path(OBS_APP "/Frameworks/libobs.framework/Versions/A/Resources/");
#endif
	struct obs_audio_info ai = {.samples_per_sec = 48000, .speakers = SPEAKERS_STEREO};
	obs_reset_audio(&ai);
	struct obs_video_info vi = {0};
#ifdef _WIN32
	vi.graphics_module = "libobs-d3d11";
#else
	vi.graphics_module = OBS_APP "/Frameworks/libobs-opengl.dylib";
#endif
	vi.fps_num = 60;
	vi.fps_den = 1;
	vi.base_width = vi.output_width = CANVAS_W;
	vi.base_height = vi.output_height = CANVAS_H;
	vi.output_format = VIDEO_FORMAT_NV12;
	vi.colorspace = VIDEO_CS_709;
	vi.range = VIDEO_RANGE_PARTIAL;
	vi.scale_type = OBS_SCALE_BICUBIC;
	vi.gpu_conversion = true;
	if (obs_reset_video(&vi) != OBS_VIDEO_SUCCESS) {
		printf("FAIL obs_reset_video\n");
		return 1;
	}
	if (software_gpu())
		printf("software GPU (%s): frame-rate-dependent checks are skipped\n",
		       warp_adapter ? "D3D11 adapter is the Microsoft Basic Render Driver" : "RECUR_SOFTWARE_GPU");
	char bin[1024], data[1024];
#ifdef _WIN32
	/* libobs names a module after the text past the last '/', as OBS's own loader passes it */
	/* OBS 33+: core/<module>/<module>.dll + data; older: obs-plugins/64bit + data/obs-plugins/<module> */
	snprintf(bin, sizeof(bin), "%s/core/image-source/image-source.dll", root);
	snprintf(data, sizeof(data), "%s/core/image-source/data", root);
	if (!os_file_exists(bin)) {
		snprintf(bin, sizeof(bin), "%s/obs-plugins/64bit/image-source.dll", root);
		snprintf(data, sizeof(data), "%s/data/obs-plugins/image-source", root);
	}
	load(bin, data); /* color_source_v3 for input_late */
	snprintf(bin, sizeof(bin), "%s", plugin);
	snprintf(data, sizeof(data), "%s", getenv("RECUR_DATA") ? getenv("RECUR_DATA") : "data");
	for (char *q = bin; *q; q++)
		if (*q == '\\')
			*q = '/';
	for (char *q = data; *q; q++)
		if (*q == '\\')
			*q = '/';
#else
	load(OBS_APP "/PlugIns/image-source.plugin/Contents/MacOS/image-source",
	     OBS_APP "/PlugIns/image-source.plugin/Contents/Resources"); /* color_source_v3 for input_late */
	snprintf(bin, sizeof(bin), "%s/Contents/MacOS/recur", plugin);
	snprintf(data, sizeof(data), "%s/Contents/Resources", plugin);
#endif
	load(bin, data);
	snprintf(data_dir, sizeof(data_dir), "%s", data);

	static const struct {
		const char *name;
		void (*fn)(void);
	} cases[] = {{"default_runs", case_default_runs},
		       {"broken_code", case_broken_code},
		       {"broken_from_start", case_broken_from_start},
		       {"resize", case_resize},
		       {"input_late", case_input_late},
		       {"uniforms_exposed", case_uniforms_exposed},
		       {"uniform_kinds", case_uniform_kinds},
		       {"hue_phase", case_hue_phase},
		       {"input_used", case_input_used},
		       {"input_removed", case_input_removed},
		       {"input_renamed", case_input_renamed},
		       {"alpha_mode", case_alpha_mode},
		       {"input_cycle", case_input_cycle},
		       {"all_patches", case_all_patches},
		       {"dark_input", case_dark_input},
		       {"presets_apply", case_presets_apply},
		       {"preset_edited", case_preset_edited},
		       {"morph_same_patch", case_morph_same_patch},
		       {"morph_retarget", case_morph_retarget},
		       {"preset_save", case_preset_save},
		       {"legacy_scene", case_legacy_scene},
		       {"preset_cancel", case_preset_cancel},
		       {"settings_race", case_settings_race},
		       {"defaults_cancel", case_defaults_cancel},
		       {"scene_reload", case_scene_reload},
		       {"properties_open_dock", case_properties_open_dock},
		       {"lfo_routes", case_lfo_routes},
		       {"pad_bends", case_pad_bends},
		       {"sim_engine", case_sim_engine},
		       {"audio_react", case_audio_react},
		       {"sim_stability", case_sim_stability},
		       {"live_presets", case_live_presets}};
	int ran = 0;
	for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
		/* later cases build on default_runs' source */
		if (only && !case_listed(only, cases[i].name) && strcmp(cases[i].name, "default_runs"))
			continue;
		cases[i].fn();
		ran++;
	}
	if (!ran) {
		printf("FAIL: unknown case %s\n", only);
		fails++;
	}

	obs_set_output_source(0, NULL);
	obs_source_release(src);
	ui_drain();
	obs_shutdown();
	/* what OBS reports as "Number of memory leaks" on quit: the module must free its globals on unload.
	 * This harness without Recur loaded leaves HOST_BASE_ALLOCS (libobs 33.0.1 + image-source). */
	long leaks = bnum_allocs();
	if (leaks > HOST_BASE_ALLOCS) {
		printf("FAIL shutdown: %ld bmem allocations left after obs_shutdown, want %d\n", leaks, HOST_BASE_ALLOCS);
		fails++;
	}
	printf(fails ? "RECUR HOST TEST FAILED (%d)\n" : "RECUR HOST TEST PASSED\n", fails);
	return fails ? 1 : 0;
}
