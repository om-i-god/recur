/* recur_host_test — loads the Recur plugin into the real libobs, headless, with a throwaway config dir,
 * creates a Recur source and checks it renders, survives broken code and changes resolution.
 *
 *   recur_host_test <recur.plugin | recur.dll> <out_dir> [case]
 * Cases (all, in order, when none is given): default_runs broken_code resize input_late. Each prints
 * "PASS <case>" or "FAIL <case>: why"; exits non-zero on any FAIL. Snapped frames go to <out_dir> as .ppm files.
 * macOS uses /Applications/OBS.app. Windows: run from OBS's bin/64bit with OBS_ROOT=<obs dir> and
 * RECUR_DATA=<staged data dir>. RECUR_VERBOSE=1 prints every log line.
 */
#include <obs.h>
#include <obs-module.h>
#include <graphics/graphics.h>
#include <util/platform.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>

#define OBS_APP "/Applications/OBS.app/Contents"
#define CANVAS_W 1280
#define CANVAS_H 720

static const char *out_dir;
static int compile_failed;
static char last_fail[4096];

static void log_handler(int lvl, const char *fmt, va_list args, void *p)
{
	(void)p;
	char buf[8192];
	vsnprintf(buf, sizeof(buf), fmt, args);
	if (strstr(buf, "[recur] compile failed")) {
		compile_failed = 1;
		snprintf(last_fail, sizeof(last_fail), "%s", buf);
	}
	if (lvl <= LOG_WARNING || strstr(buf, "[recur]") || getenv("RECUR_VERBOSE"))
		printf("%s\n", buf);
}

/* one rendered frame of the source */
typedef struct {
	int w, h;
	uint8_t *rgb; /* w*h*3, NULL when not kept */
	long sum;
} frame;

static void frame_free(frame *f)
{
	free(f->rgb);
	f->rgb = NULL;
}

/* Renders the source once at its own size; keeps the pixels when `keep`. */
static frame render(obs_source_t *src, int keep)
{
	frame fr = {0};
	fr.w = (int)obs_source_get_width(src);
	fr.h = (int)obs_source_get_height(src);
	if (fr.w <= 0 || fr.h <= 0)
		return fr;
	obs_enter_graphics();
	gs_texrender_t *tr = gs_texrender_create(GS_RGBA, GS_ZS_NONE);
	gs_stagesurf_t *stage = keep ? gs_stagesurface_create(fr.w, fr.h, GS_RGBA) : NULL;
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
				fr.rgb = malloc((size_t)fr.w * fr.h * 3);
				for (int y = 0; y < fr.h; y++)
					for (int x = 0; x < fr.w; x++) {
						uint8_t *px = data + y * ls + x * 4, *o = fr.rgb + ((size_t)y * fr.w + x) * 3;
						o[0] = px[0];
						o[1] = px[1];
						o[2] = px[2];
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
	uint64_t now = os_gettime_ns();
	if (!next_due)
		next_due = now;
	next_due += 1000000000ull / 60;
	if (next_due > now)
		os_sleep_ms((uint32_t)((next_due - now) / 1000000));
	else
		next_due = now;
}

/* Renders n frames; returns the last one kept (pixels) so the caller can check it. */
static frame run_frames(obs_source_t *src, int n)
{
	frame last = {0};
	for (int i = 0; i < n; i++) {
		pace();
		frame_free(&last);
		last = render(src, i == n - 1);
	}
	return last;
}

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
	size_t n = strlen(code);
	char *broken = malloc(n + 32);
	const char *p = code;
	for (int i = 0; i < 2 && *p; i++) {
		const char *nl = strchr(p, '\n');
		p = nl ? nl + 1 : p + strlen(p);
	}
	size_t head = (size_t)(p - code);
	memcpy(broken, code, head);
	broken[head] = 0;
	if (head && broken[head - 1] != '\n')
		strcat(broken, "\n");
	strcat(broken, "vec3 x = ;\n");
	strcat(broken, p);
	obs_data_release(cur);

	compile_failed = 0;
	last_fail[0] = 0;
	obs_data_t *s = obs_data_create();
	obs_data_set_string(s, "code", broken);
	obs_source_update(src, s); /* OBS applies video sources' updates on its next video tick */
	obs_data_release(s);
	free(broken);
	frame f = run_frames(src, 30);
	if (!compile_failed || !strstr(last_fail, "line 3")) {
		frame_free(&f);
		if (!compile_failed)
			FAILF(c, "no '[recur] compile failed' log for broken code");
		FAILF(c, "compile-failed log does not mention line 3: %s", last_fail);
	}
	cur = obs_source_get_settings(src);
	int has_err = strstr(obs_data_get_string(cur, "last_error"), "line 3") != NULL;
	obs_data_release(cur);
	if (!has_err) {
		frame_free(&f);
		FAILF(c, "settings last_error does not mention line 3");
	}
	if (!f.rgb || f.sum <= 0) {
		frame_free(&f);
		FAILF(c, "blank frame after broken code");
	}
	write_ppm(&f, "broken");
	frame_free(&f);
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
		if (!f.rgb || f.sum <= 0 || f.w != steps[i].w) {
			frame_free(&f);
			FAILF(c, "res %d: blank or unread frame", steps[i].res);
		}
		write_ppm(&f, steps[i].snap);
		frame_free(&f);
	}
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

int main(int argc, char **argv)
{
	if (argc < 3) {
		fprintf(stderr, "usage: %s recur.plugin out_dir [default_runs|broken_code|resize|input_late]\n", argv[0]);
		return 2;
	}
	const char *plugin = argv[1], *only = argc > 3 ? argv[3] : NULL;
	out_dir = argv[2];
	os_mkdirs(out_dir);
	base_set_log_handler(log_handler, NULL);
	char cfg[1024];
	snprintf(cfg, sizeof(cfg), "%s/obs-config", out_dir);
	os_mkdirs(cfg);
	if (!obs_startup("en-US", cfg, NULL)) {
		printf("FAIL obs_startup\n");
		return 1;
	}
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
	char bin[1024], data[1024];
#ifdef _WIN32
	/* libobs names a module after the text past the last '/', as OBS's own loader passes it */
	snprintf(bin, sizeof(bin), "%s/obs-plugins/64bit/image-source.dll", root);
	snprintf(data, sizeof(data), "%s/data/obs-plugins/image-source", root);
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

	static const struct {
		const char *name;
		void (*fn)(void);
	} cases[] = {{"default_runs", case_default_runs}, {"broken_code", case_broken_code}, {"resize", case_resize}, {"input_late", case_input_late}};
	int ran = 0;
	for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
		/* later cases build on default_runs' source */
		if (only && strcmp(only, cases[i].name) && strcmp(cases[i].name, "default_runs"))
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
	obs_shutdown();
	printf(fails ? "RECUR HOST TEST FAILED (%d)\n" : "RECUR HOST TEST PASSED\n", fails);
	return fails ? 1 : 0;
}
