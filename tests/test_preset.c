/* rc_preset tests: value sets, morph lerp, edited detection, core usage, slugs. */
#include "check.h"
#include "core/rc_controls.h"
#include "core/rc_preset.h"
#include <math.h>
#include <string.h>

static int near(float a, float b) { return fabsf(a - b) < 1e-5f; }

static void set1(rc_valueset *s, const char *k, float v, rc_lerp_kind kind)
{
	rc_valueset_set(s, k, 1, &v, kind);
}

static void lerp_float_midpoint(void)
{
	rc_valueset a = {0}, b = {0}, o = {0};
	set1(&a, "zoom", 1.0f, RC_LERP_FLOAT);
	set1(&b, "zoom", 1.02f, RC_LERP_FLOAT);
	rc_valueset_lerp(&a, &b, 0.5f, &o);
	const rc_value *v = rc_valueset_get(&o, "zoom");
	CHECK(v && near(v->v[0], 1.01f), "zoom midpoint");
	rc_valueset_free(&a); rc_valueset_free(&b); rc_valueset_free(&o);
}

static void lerp_colour_rgb(void)
{
	rc_valueset a = {0}, b = {0}, o = {0};
	float ca[3] = {1, 0, 0}, cb[3] = {0, 0, 1};
	rc_valueset_set(&a, "u.tint", 3, ca, RC_LERP_FLOAT);
	rc_valueset_set(&b, "u.tint", 3, cb, RC_LERP_FLOAT);
	rc_valueset_lerp(&a, &b, 0.5f, &o);
	const rc_value *v = rc_valueset_get(&o, "u.tint");
	CHECK(v && v->n == 3 && near(v->v[0], 0.5f) && near(v->v[1], 0) && near(v->v[2], 0.5f), "rgb mid");
	rc_valueset_free(&a); rc_valueset_free(&b); rc_valueset_free(&o);
}

static void lerp_step_switches_at_half(void)
{
	rc_valueset a = {0}, b = {0}, o = {0};
	set1(&a, "u.n", 2, RC_LERP_STEP);
	set1(&b, "u.n", 5, RC_LERP_STEP);
	rc_valueset_lerp(&a, &b, 0.49f, &o);
	CHECK(near(rc_valueset_get(&o, "u.n")->v[0], 2), "before half");
	rc_valueset_free(&o);
	memset(&o, 0, sizeof o);
	rc_valueset_lerp(&a, &b, 0.5f, &o);
	CHECK(near(rc_valueset_get(&o, "u.n")->v[0], 5), "at half");
	rc_valueset_free(&a); rc_valueset_free(&b); rc_valueset_free(&o);
}

static void lerp_key_only_in_b(void)
{
	rc_valueset a = {0}, b = {0}, o = {0};
	set1(&a, "zoom", 1.0f, RC_LERP_FLOAT);
	set1(&b, "zoom", 1.0f, RC_LERP_FLOAT);
	set1(&b, "u.extra", 0.7f, RC_LERP_FLOAT);
	rc_valueset_lerp(&a, &b, 0.1f, &o);
	const rc_value *v = rc_valueset_get(&o, "u.extra");
	CHECK(v && near(v->v[0], 0.7f), "b-only key");
	rc_valueset_free(&a); rc_valueset_free(&b); rc_valueset_free(&o);
}

static void differs(void)
{
	rc_valueset p = {0}, c = {0};
	set1(&p, "decay", 0.97f, RC_LERP_FLOAT);
	set1(&c, "decay", 0.9700001f, RC_LERP_FLOAT);
	CHECK(rc_valueset_differs(&p, &c, 1e-4f) == 0, "noise ignored");
	rc_valueset_free(&c);
	memset(&c, 0, sizeof c);
	set1(&c, "decay", 0.95f, RC_LERP_FLOAT);
	CHECK(rc_valueset_differs(&p, &c, 1e-4f) == 1, "edit detected");
	rc_valueset_free(&c);
	memset(&c, 0, sizeof c);
	CHECK(rc_valueset_differs(&p, &c, 1e-4f) == 1, "missing key differs");
	rc_valueset_free(&p);
}

static void core_usage(void)
{
	const char *code =
		"// uses hueShift here\n"
		"/* saturation too */\n"
		"vec4 f(){ float zoomFactor = zoom * 2.0; return vec4(decay + zoomFactor); }\n";
	unsigned m = rc_core_usage(code);
	CHECK(m == ((1u << RC_C_ZOOM) | (1u << RC_C_DECAY)), "mask %x", m);
	CHECK(rc_core_usage("macro3 + macro1") == ((1u << (RC_C_MACRO1 + 2)) | (1u << RC_C_MACRO1)), "macros");
	CHECK(rc_core_usage(NULL) == 0, "null");
}

static void slug_safe(void)
{
	char o[64];
	rc_preset_slug("Kali \xE2\x80\x94 Deep/../Tunnel", o, sizeof o);
	CHECK(strcmp(o, "kali-deep-tunnel") == 0, "slug '%s'", o);
	rc_preset_slug("", o, sizeof o);
	CHECK(strcmp(o, "preset") == 0, "empty");
	rc_preset_slug("///", o, sizeof o);
	CHECK(strcmp(o, "preset") == 0, "all junk");
	char longn[100];
	memset(longn, 'a', 47); longn[47] = ' '; memset(longn + 48, 'b', 20); longn[68] = 0;
	rc_preset_slug(longn, o, sizeof o);
	CHECK(strlen(o) == 47 && o[46] == 'a', "trunc no trailing dash '%s'", o);
}

static void lerp_aliasing(void)
{
	rc_valueset a = {0}, b = {0};
	set1(&a, "zoom", 1.0f, RC_LERP_FLOAT);
	set1(&b, "zoom", 1.02f, RC_LERP_FLOAT);
	rc_valueset_lerp(&a, &b, 0.5f, &a);
	CHECK(rc_valueset_get(&a, "zoom") && near(rc_valueset_get(&a, "zoom")->v[0], 1.01f), "out==a");
	rc_valueset_free(&a);
	memset(&a, 0, sizeof a);
	set1(&a, "zoom", 1.0f, RC_LERP_FLOAT);
	rc_valueset_lerp(&a, &b, 0.5f, &b);
	CHECK(rc_valueset_get(&b, "zoom") && near(rc_valueset_get(&b, "zoom")->v[0], 1.01f), "out==b");
	rc_valueset_free(&a); rc_valueset_free(&b);
}

static void long_key_rejected(void)
{
	rc_valueset s = {0};
	char k[80];
	memset(k, 'k', 70); k[70] = 0;
	set1(&s, k, 1.0f, RC_LERP_FLOAT);
	set1(&s, k, 2.0f, RC_LERP_FLOAT);
	CHECK(s.count == 0, "count %zu", s.count);
	CHECK(rc_valueset_get(&s, k) == NULL, "get long");
	memset(k, 'k', 63); k[63] = 0;
	set1(&s, k, 1.0f, RC_LERP_FLOAT);
	CHECK(s.count == 1 && rc_valueset_get(&s, k), "63 ok");
	rc_valueset_free(&s);
}

static void lerp_n_mismatch(void)
{
	rc_valueset a = {0}, b = {0}, o = {0};
	float c[3] = {0, 1, 0};
	set1(&a, "u.x", 0.0f, RC_LERP_FLOAT);
	rc_valueset_set(&b, "u.x", 3, c, RC_LERP_FLOAT);
	rc_valueset_lerp(&a, &b, 0.5f, &o);
	const rc_value *v = rc_valueset_get(&o, "u.x");
	CHECK(v && v->n == 3 && near(v->v[1], 1.0f), "mismatch takes b");
	CHECK(rc_valueset_differs(&a, &b, 1e-4f) == 1, "differs on n mismatch");
	rc_valueset_free(&a); rc_valueset_free(&b); rc_valueset_free(&o);
}

static void lerp_route_fades_in(void)
{
	rc_valueset a = {0}, b = {0}, o = {0};
	set1(&a, "zoom", 1.0f, RC_LERP_FLOAT);
	set1(&b, "zoom", 1.0f, RC_LERP_FLOAT);
	set1(&b, "mod.1.zoom", 0.8f, RC_LERP_FLOAT);
	rc_valueset_lerp(&a, &b, 0.5f, &o);
	const rc_value *v = rc_valueset_get(&o, "mod.1.zoom");
	CHECK(v && near(v->v[0], 0.4f), "route fades in: %f", v ? v->v[0] : -1);
	rc_valueset_free(&a); rc_valueset_free(&b); rc_valueset_free(&o);
}

static void lerp_route_fades_out(void)
{
	rc_valueset a = {0}, b = {0}, o = {0};
	set1(&a, "zoom", 1.0f, RC_LERP_FLOAT);
	set1(&a, "mod.1.zoom", 0.8f, RC_LERP_FLOAT);
	set1(&b, "zoom", 1.0f, RC_LERP_FLOAT);
	rc_valueset_lerp(&a, &b, 0.5f, &o);
	const rc_value *v = rc_valueset_get(&o, "mod.1.zoom");
	CHECK(v && near(v->v[0], 0.4f), "route fades out: %f", v ? v->v[0] : -1);
	rc_valueset_free(&o);
	memset(&o, 0, sizeof o);
	rc_valueset_lerp(&a, &b, 1.0f, &o);
	v = rc_valueset_get(&o, "mod.1.zoom");
	CHECK(v && near(v->v[0], 0.0f), "faded out route present at 0");
	/* other a-only keys are still dropped */
	set1(&a, "u.gone", 1.0f, RC_LERP_FLOAT);
	rc_valueset_lerp(&a, &b, 0.5f, &o);
	CHECK(!rc_valueset_get(&o, "u.gone"), "a-only non-route dropped");
	rc_valueset_free(&a); rc_valueset_free(&b); rc_valueset_free(&o);
}

static void differs_absent_route_is_zero(void)
{
	rc_valueset p = {0}, c = {0};
	set1(&p, "zoom", 1.0f, RC_LERP_FLOAT);
	set1(&p, "mod.2.zoom", 0.0f, RC_LERP_FLOAT);
	set1(&c, "zoom", 1.0f, RC_LERP_FLOAT);
	CHECK(rc_valueset_differs(&p, &c, 1e-4f) == 0, "absent route = 0");
	set1(&p, "mod.2.zoom", 0.3f, RC_LERP_FLOAT);
	CHECK(rc_valueset_differs(&p, &c, 1e-4f) == 1, "absent route vs 0.3 differs");
	/* a route only in cur is an edit unless it is 0 */
	rc_valueset_free(&p);
	memset(&p, 0, sizeof p);
	set1(&p, "zoom", 1.0f, RC_LERP_FLOAT);
	set1(&c, "mod.1.zoom", 0.0f, RC_LERP_FLOAT);
	CHECK(rc_valueset_differs(&p, &c, 1e-4f) == 0, "cur-only zero route");
	set1(&c, "mod.1.zoom", 0.5f, RC_LERP_FLOAT);
	CHECK(rc_valueset_differs(&p, &c, 1e-4f) == 1, "cur-only route is an edit");
	rc_valueset_free(&p); rc_valueset_free(&c);
}

static void mod_key_parse(void)
{
	int lfo = -1;
	const char *target = NULL;
	CHECK(rc_mod_key_parse("mod.3.u.foo", &lfo, &target) == 1 && lfo == 2 && target && !strcmp(target, "u.foo"),
	      "mod.3.u.foo");
	CHECK(rc_mod_key_parse("mod.1.zoom", &lfo, &target) == 1 && lfo == 0 && !strcmp(target, "zoom"), "mod.1.zoom");
	CHECK(rc_mod_key_parse("mod.5.zoom", &lfo, &target) == 0, "lfo 5");
	CHECK(rc_mod_key_parse("mod.0.zoom", &lfo, &target) == 0, "lfo 0");
	CHECK(rc_mod_key_parse("mod.1.", &lfo, &target) == 0, "empty target");
	CHECK(rc_mod_key_parse("mod.12.zoom", &lfo, &target) == 0, "two digits");
	CHECK(rc_mod_key_parse("modx", &lfo, &target) == 0, "modx");
	CHECK(rc_mod_key_parse(NULL, &lfo, &target) == 0, "null");
	CHECK(rc_mod_key_parse("mod.2.x", NULL, NULL) == 1, "null outs");
	CHECK(rc_mod_key_parse("mod.low.zoom", &lfo, &target) == 1 && lfo == 4 && !strcmp(target, "zoom"), "mod.low");
	CHECK(rc_mod_key_parse("mod.mid.u.x", &lfo, &target) == 1 && lfo == 5 && !strcmp(target, "u.x"), "mod.mid");
	CHECK(rc_mod_key_parse("mod.high.macro2", &lfo, &target) == 1 && lfo == 6 && !strcmp(target, "macro2"), "mod.high");
	CHECK(rc_mod_key_parse("mod.flow.decay", &lfo, &target) == 1 && lfo == 7 && !strcmp(target, "decay"), "mod.flow");
	CHECK(rc_mod_key_parse("mod.low.", &lfo, &target) == 0, "audio empty target");
	CHECK(rc_mod_key_parse("mod.lowx.zoom", &lfo, &target) == 0, "lowx");
	CHECK(rc_mod_key_parse("mod.bass.zoom", &lfo, &target) == 0, "bass is no source");
	CHECK(rc_mod_key_parse("mod.flow", &lfo, &target) == 0, "flow no dot");
	for (int i = 0; i < 8; i++) {
		char k[32];
		snprintf(k, sizeof k, "mod.%s.zoom", rc_mod_source_key(i));
		CHECK(rc_mod_key_parse(k, &lfo, NULL) == 1 && lfo == i, "source key %d round-trips (%s)", i, k);
	}
	CHECK(rc_mod_source_key(8) == NULL && rc_mod_source_key(-1) == NULL, "source key range");
}

int main(void)
{
	lerp_route_fades_in();
	lerp_route_fades_out();
	differs_absent_route_is_zero();
	mod_key_parse();
	lerp_aliasing();
	long_key_rejected();
	lerp_n_mismatch();
	lerp_float_midpoint();
	lerp_colour_rgb();
	lerp_step_switches_at_half();
	lerp_key_only_in_b();
	differs();
	core_usage();
	slug_safe();
	if (fails) {
		printf("%d failure(s)\n", fails);
		return 1;
	}
	printf("preset: ok\n");
	return 0;
}
