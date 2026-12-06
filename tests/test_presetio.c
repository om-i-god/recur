/* rc_presetio tests: preset JSON read/write. */
#include "check.h"
#include "core/rc_presetio.h"
#include <math.h>
#include <string.h>

static int near(float a, float b) { return fabsf(a - b) < 1e-6f; }

static void parses_full_preset(void)
{
	const char *j = "{\n"
			"  \"name\": \"Kali \xE2\x80\x94 Deep\",\n"
			"  \"patch\": \"kali.glsl\",\n"
			"  \"values\": { \"zoom\": 1.012, \"rotate\": -2.5e-3, \"u.on\": true, \"u.off\": false,\n"
			"              \"u.tint\": [1.0, 0.4, 0.8], \"macro1\": 0 },\n"
			"  \"tags\": [\"fractal\", {\"x\": [1, 2]}],\n"
			"  \"code\": \"a\\n\\\"b\\\"\\\\ \\u00e9 \\ud83d\\ude00 \\/\"\n"
			"}\n";
	rc_preset_doc d = {0};
	char err[128] = "";
	int r = rc_preset_parse(j, &d, err, sizeof(err));
	CHECK(r == 0, "parse ok (%s)", err);
	if (r)
		return;
	CHECK(!strcmp(d.name, "Kali \xE2\x80\x94 Deep"), "name '%s'", d.name);
	CHECK(!strcmp(d.patch, "kali.glsl"), "patch");
	CHECK(d.code && !strcmp(d.code, "a\n\"b\"\\ \xC3\xA9 \xF0\x9F\x98\x80 /"), "code escapes '%s'", d.code);
	const rc_value *v = rc_valueset_get(&d.values, "zoom");
	CHECK(v && v->n == 1 && near(v->v[0], 1.012f), "zoom");
	v = rc_valueset_get(&d.values, "rotate");
	CHECK(v && near(v->v[0], -0.0025f), "rotate exponent");
	v = rc_valueset_get(&d.values, "u.on");
	CHECK(v && v->v[0] == 1.0f, "true -> 1");
	v = rc_valueset_get(&d.values, "u.off");
	CHECK(v && v->v[0] == 0.0f, "false -> 0");
	v = rc_valueset_get(&d.values, "u.tint");
	CHECK(v && v->n == 3 && near(v->v[1], 0.4f) && near(v->v[2], 0.8f), "colour");
	CHECK(d.values.count == 6, "6 values, got %zu", d.values.count);
	rc_preset_doc_free(&d);
}

static void rejects_bad(void)
{
	static const char *const bad[] = {
		"{\"patch\": \"a.glsl\", \"values\": {}}",                     /* no name */
		"{\"name\": \"x\", \"values\": {}}",                           /* no patch */
		"{\"name\": \"x\", \"patch\": \"a.glsl\", \"values\": {\"u.c\": [1, 2]}}", /* colour of 2 */
		"{\"name\": \"x\", \"patch\": \"a.glsl\",\n \"values\": {\"zoom\": }}", /* syntax */
		"{\"name\": \"x\", \"patch\": \"a.glsl\", \"values\": {\"zoom\": \"1\"}}", /* string value */
		"{\"name\": \"x\", \"patch\": \"a.glsl\"} trailing",
		"",
	};
	for (size_t i = 0; i < sizeof(bad) / sizeof(bad[0]); i++) {
		rc_preset_doc d = {0};
		char err[128] = "";
		CHECK(rc_preset_parse(bad[i], &d, err, sizeof(err)) != 0 && *err, "bad %zu accepted", i);
		rc_preset_doc_free(&d);
	}
	rc_preset_doc d = {0};
	char err[128] = "";
	rc_preset_parse("{\"name\": \"x\", \"patch\": \"a.glsl\",\n \"values\": {\"zoom\": }}", &d, err, sizeof(err));
	CHECK(strstr(err, "line 2") != NULL, "error names line 2: '%s'", err);
	rc_preset_doc_free(&d);
}

static void round_trip(void)
{
	rc_preset_doc a = {0}, b = {0};
	a.name = strdup("Tab\there \"q\" \xE2\x80\x94");
	a.patch = strdup("warp.glsl");
	a.code = strdup("line1\nline2\r\n\x01");
	float z = 1.0125f, c[3] = {0.25f, 0.5f, 1.0f}, s = 7.0f;
	rc_valueset_set(&a.values, "zoom", 1, &z, RC_LERP_FLOAT);
	rc_valueset_set(&a.values, "u.tint", 3, c, RC_LERP_FLOAT);
	rc_valueset_set(&a.values, "u.steps", 1, &s, RC_LERP_STEP);
	char *j = rc_preset_write(&a);
	char err[128] = "";
	CHECK(j && rc_preset_parse(j, &b, err, sizeof(err)) == 0, "reparse (%s)\n%s", err, j ? j : "");
	if (b.name) {
		CHECK(!strcmp(a.name, b.name) && !strcmp(a.patch, b.patch) && b.code && !strcmp(a.code, b.code),
		      "strings round trip");
		CHECK(!rc_valueset_differs(&a.values, &b.values, 0.0f) && b.values.count == 3, "values round trip");
	}
	free(j);
	rc_preset_doc_free(&a);
	rc_preset_doc_free(&b);
	rc_preset_doc n = {0};
	n.name = strdup("n");
	n.patch = strdup("p.glsl");
	j = rc_preset_write(&n);
	CHECK(j && !strstr(j, "\"code\""), "no code key when code is NULL");
	free(j);
	rc_preset_doc_free(&n);
}

/* hostile input: each fails cleanly, or parses to finite values */
static void hostile(void)
{
	char deep[400] = "{\"name\": \"x\", \"patch\": \"a.glsl\", \"tags\": ";
	for (int i = 0; i < 40; i++)
		strcat(deep, "[");
	for (int i = 0; i < 40; i++)
		strcat(deep, "]");
	strcat(deep, "}");
	static char digits[600];
	strcpy(digits, "{\"name\": \"x\", \"patch\": \"a.glsl\", \"values\": {\"zoom\": ");
	for (int i = 0; i < 400; i++)
		strcat(digits, "9");
	strcat(digits, "}}");
	const char *fail[] = {
		deep,
		"{\"name\": \"abc",                                         /* unterminated string */
		"{\"name\": \"abc\\",                                       /* trailing backslash */
		"{\"name\": \"x\", \"patch\": \"a.glsl\", \"values\": {\"zoom\": 1e999}}", /* inf */
		"{\"name\": \"x\", \"patch\": \"a.glsl\", \"values\": {\"zoom\": 1e300}}", /* not a float */
		digits,                                                        /* 400 digits: inf */
		"{\"name\": \"x\", \"patch\": \"a.glsl\", \"values\": {\"u.c\": [1, 1e999, 0]}}",
	};
	for (size_t i = 0; i < sizeof(fail) / sizeof(fail[0]); i++) {
		rc_preset_doc d = {0};
		char err[128] = "";
		int r = rc_preset_parse(fail[i], &d, err, sizeof(err));
		CHECK(r != 0 && *err, "hostile %zu accepted", i);
		CHECK(!d.name && !d.values.count, "hostile %zu left output behind", i);
		rc_preset_doc_free(&d);
	}
	/* 0e999 is zero; \u0000 becomes U+FFFD (no NUL inside a C string) */
	rc_preset_doc d = {0};
	char err[128] = "";
	int r = rc_preset_parse("{\"name\": \"a\\u0000b\", \"patch\": \"a.glsl\", \"values\": {\"zoom\": 0e999}}", &d,
				err, sizeof(err));
	CHECK(r == 0, "0e999 / \\u0000 parse (%s)", err);
	if (!r) {
		const rc_value *v = rc_valueset_get(&d.values, "zoom");
		CHECK(v && v->v[0] == 0.0f && isfinite(v->v[0]), "0e999 is 0");
		CHECK(!strcmp(d.name, "a\xEF\xBF\xBD" "b"), "\\u0000 -> U+FFFD, got '%s'", d.name);
	}
	rc_preset_doc_free(&d);
}

/* LFO params and routes are ordinary values: they survive write/read */
static void lfo_keys_round_trip(void)
{
	const char *j = "{\"name\": \"r\", \"patch\": \"ink.glsl\", \"values\": {\"lfo1.shape\": 4, \"mod.1.zoom\": 0.3,"
			" \"bpm\": 96, \"mod.4.u.speed\": -0.25}}";
	rc_preset_doc a = {0}, b = {0};
	char err[128] = "";
	CHECK(rc_preset_parse(j, &a, err, sizeof(err)) == 0, "parse (%s)", err);
	char *w = rc_preset_write(&a);
	CHECK(w && rc_preset_parse(w, &b, err, sizeof(err)) == 0, "reparse (%s)", err);
	const rc_value *v = rc_valueset_get(&b.values, "lfo1.shape");
	CHECK(v && near(v->v[0], 4.0f), "lfo1.shape");
	v = rc_valueset_get(&b.values, "mod.1.zoom");
	CHECK(v && near(v->v[0], 0.3f), "mod.1.zoom");
	v = rc_valueset_get(&b.values, "mod.4.u.speed");
	CHECK(v && near(v->v[0], -0.25f), "mod.4.u.speed");
	CHECK(b.values.count == 4, "4 values, got %zu", b.values.count);
	free(w);
	rc_preset_doc_free(&a);
	rc_preset_doc_free(&b);
}

/* audio routes (mod.low|mid|high|flow.<key>) are ordinary values too; a preset without them is unchanged */
static void audio_route_keys_round_trip(void)
{
	const char *j = "{\"name\": \"a\", \"patch\": \"ink.glsl\", \"values\": {\"mod.low.zoom\": 0.4,"
			" \"mod.mid.macro2\": -0.2, \"mod.high.u.sparkle\": 0.6, \"mod.flow.hueShift\": 0.1, \"mod.2.zoom\": 0.5}}";
	rc_preset_doc a = {0}, b = {0};
	char err[128] = "";
	CHECK(rc_preset_parse(j, &a, err, sizeof(err)) == 0, "parse (%s)", err);
	char *w = rc_preset_write(&a);
	CHECK(w && rc_preset_parse(w, &b, err, sizeof(err)) == 0, "reparse (%s)", err);
	static const char *const keys[] = {"mod.low.zoom", "mod.mid.macro2", "mod.high.u.sparkle", "mod.flow.hueShift", "mod.2.zoom"};
	static const float want[] = {0.4f, -0.2f, 0.6f, 0.1f, 0.5f};
	for (int i = 0; i < 5; i++) {
		const rc_value *v = rc_valueset_get(&b.values, keys[i]);
		CHECK(v && near(v->v[0], want[i]), "%s round-trips", keys[i]);
	}
	CHECK(b.values.count == 5, "5 values, got %zu", b.values.count);
	free(w);
	rc_preset_doc_free(&a);
	rc_preset_doc_free(&b);

	/* an old preset (LFO routes only) parses to exactly its own keys: no audio keys appear */
	const char *old = "{\"name\": \"o\", \"patch\": \"ink.glsl\", \"values\": {\"zoom\": 1.02, \"mod.1.zoom\": 0.3}}";
	rc_preset_doc o = {0};
	CHECK(rc_preset_parse(old, &o, err, sizeof(err)) == 0, "old parse (%s)", err);
	CHECK(o.values.count == 2 && rc_valueset_get(&o.values, "mod.1.zoom") && !rc_valueset_get(&o.values, "mod.low.zoom"),
	      "old preset unchanged (%zu values)", o.values.count);
	rc_preset_doc_free(&o);
}

int main(void)
{
	lfo_keys_round_trip();
	audio_route_keys_round_trip();
	hostile();
	parses_full_preset();
	rejects_bad();
	round_trip();
	if (fails) {
		printf("%d failure(s)\n", fails);
		return 1;
	}
	printf("presetio: ok\n");
	return 0;
}
