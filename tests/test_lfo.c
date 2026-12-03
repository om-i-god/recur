/* rc_lfo tests: shapes, continuity across rate changes, beat sync, random smoothing, route math, tap tempo. */
#include "check.h"
#include "core/rc_lfo.h"
#include <math.h>
#include <string.h>

static int near(float a, float b, float eps) { return fabsf(a - b) < eps; }

static void params_free(rc_lfo_params p[RC_LFO_COUNT], int shape, float hz)
{
	memset(p, 0, sizeof(rc_lfo_params) * RC_LFO_COUNT);
	for (int i = 0; i < RC_LFO_COUNT; i++) {
		p[i].shape = shape;
		p[i].rate_hz = hz;
	}
}

static void shapes_at_quarter(void)
{
	CHECK(near(rc_lfo_shape_at(RC_LFO_SINE, 0.25, 0, 0), 1.0f, 1e-5f), "sine 0.25");
	CHECK(near(rc_lfo_shape_at(RC_LFO_TRI, 0.0, 0, 0), -1.0f, 1e-5f), "tri 0");
	CHECK(near(rc_lfo_shape_at(RC_LFO_TRI, 0.5, 0, 0), 1.0f, 1e-5f), "tri 0.5");
	CHECK(near(rc_lfo_shape_at(RC_LFO_SAW, 0.0, 0, 0), -1.0f, 1e-5f), "saw 0");
	CHECK(near(rc_lfo_shape_at(RC_LFO_SAW, 0.999, 0, 0), 1.0f, 0.01f), "saw 0.999");
	CHECK(near(rc_lfo_shape_at(RC_LFO_SQUARE, 0.1, 0, 0), 1.0f, 1e-5f), "square 0.1");
	CHECK(near(rc_lfo_shape_at(RC_LFO_SQUARE, 0.6, 0, 0), -1.0f, 1e-5f), "square 0.6");
	/* random eases from -> to over the cycle */
	CHECK(near(rc_lfo_shape_at(RC_LFO_RANDOM, 0.0, -0.5f, 0.5f), -0.5f, 1e-5f), "rnd start");
	CHECK(near(rc_lfo_shape_at(RC_LFO_RANDOM, 0.5, -0.5f, 0.5f), 0.0f, 1e-5f), "rnd mid");
	/* phases outside 0..1 wrap */
	CHECK(near(rc_lfo_shape_at(RC_LFO_SINE, 1.25, 0, 0), 1.0f, 1e-5f), "sine wraps");
	CHECK(near(rc_lfo_shape_at(RC_LFO_SINE, -0.75, 0, 0), 1.0f, 1e-5f), "sine wraps negative");
}

static void rate_change_continuous(void)
{
	rc_lfo_state s;
	rc_lfo_params p[RC_LFO_COUNT];
	rc_lfo_init(&s, 1);
	params_free(p, RC_LFO_SINE, 1.0f);
	for (int i = 0; i < 30; i++)
		rc_lfo_step(&s, p, 120, 0.01);
	float before = rc_lfo_value(&s, &p[0], 0);
	p[0].rate_hz = 7.0f;
	rc_lfo_step(&s, p, 120, 0.001);
	float after = rc_lfo_value(&s, &p[0], 0);
	CHECK(fabsf(after - before) < 0.05f, "rate jump %f -> %f", before, after);
	/* BPM change: a free LFO is unaffected, the beat keeps its place */
	double beat = s.beat;
	rc_lfo_step(&s, p, 60, 0.0);
	CHECK(fabs(s.beat - beat) < 1e-9, "bpm change keeps beat");
}

static void sync_follows_beat(void)
{
	rc_lfo_state s;
	rc_lfo_params p[RC_LFO_COUNT];
	rc_lfo_init(&s, 1);
	params_free(p, RC_LFO_SAW, 1.0f);
	p[0].sync = 1;
	p[0].div = 3; /* 1 bar = 4 beats */
	CHECK(fabs(rc_lfo_div_beats(3) - 4.0) < 1e-9, "1 bar = 4 beats");
	CHECK(fabs(rc_lfo_div_beats(0) - 32.0) < 1e-9 && fabs(rc_lfo_div_beats(7) - 0.25) < 1e-9, "div ends");
	for (int i = 0; i < 100; i++)
		rc_lfo_step(&s, p, 120, 0.01);
	double f = s.phase[0] - floor(s.phase[0]);
	CHECK(fabs(f - 0.5) < 1e-6, "phase after 1 s at 120 = %f", f);
	for (int i = 0; i < 100; i++)
		rc_lfo_step(&s, p, 60, 0.01);
	f = s.phase[0] - floor(s.phase[0]);
	CHECK(fabs(f - 0.75) < 1e-6, "phase after +1 s at 60 = %f", f);
	CHECK(near(s.bpm, 60, 1e-6f), "state bpm %f", s.bpm);
}

static void random_smooth_bounded(void)
{
	rc_lfo_state s;
	rc_lfo_params p[RC_LFO_COUNT];
	rc_lfo_init(&s, 7);
	params_free(p, RC_LFO_RANDOM, 3.0f);
	float prev = rc_lfo_value(&s, &p[0], 0), lo = 1, hi = -1, maxd = 0;
	for (int i = 0; i < 10000; i++) {
		rc_lfo_step(&s, p, 120, 1.0 / 60.0);
		float v = rc_lfo_value(&s, &p[0], 0);
		if (v < lo) lo = v;
		if (v > hi) hi = v;
		if (fabsf(v - prev) > maxd) maxd = fabsf(v - prev);
		prev = v;
	}
	CHECK(lo >= -1.0f && hi <= 1.0f, "range %f..%f", lo, hi);
	CHECK(maxd < 0.2f, "max step %f", maxd);
	CHECK(hi - lo > 1.0f, "random actually moves (%f..%f)", lo, hi);
}

static void phase_offset(void)
{
	rc_lfo_state s;
	rc_lfo_params p[RC_LFO_COUNT];
	rc_lfo_init(&s, 1);
	params_free(p, RC_LFO_SINE, 1.0f);
	p[1].phase = 0.25f;
	CHECK(near(rc_lfo_value(&s, &p[0], 0), 0.0f, 1e-5f), "no offset");
	CHECK(near(rc_lfo_value(&s, &p[1], 1), 1.0f, 1e-5f), "quarter offset");
}

static void route_clamps(void)
{
	float l[RC_LFO_COUNT] = {1, 0, 0, 0}, a[RC_LFO_COUNT] = {1, 0, 0, 0};
	CHECK(rc_mod_apply(0.95f, 0, 1, 0, l, a) == 1.0f, "clamps to max");
	float ln[RC_LFO_COUNT] = {-1, 0, 0, 0};
	CHECK(rc_mod_apply(0.05f, 0, 1, 0, ln, a) == 0.0f, "clamps to min");
	CHECK(rc_mod_apply(NAN, 0.2f, 1, 0, l, a) == 0.2f, "NaN base -> min");
	float lnan[RC_LFO_COUNT] = {NAN, 0, 0, 0};
	float r = rc_mod_apply(0.5f, 0, 1, 0, lnan, a);
	CHECK(r >= 0.0f && r <= 1.0f, "NaN lfo stays in range (%f)", r);
}

static void route_int_rounds(void)
{
	float l[RC_LFO_COUNT] = {0.3f, 0, 0, 0}, a[RC_LFO_COUNT] = {0.5f, 0, 0, 0};
	CHECK(rc_mod_apply(2, 0, 8, 1, l, a) == 3.0f, "int rounds: %f", rc_mod_apply(2, 0, 8, 1, l, a));
	float r = rc_mod_apply(2, 0, 8, 0, l, a);
	CHECK(near(r, 2.6f, 1e-5f), "float keeps fraction: %f", r);
}

static void route_sums(void)
{
	float l[RC_LFO_COUNT] = {0.5f, 0.5f, 0, 0}, a[RC_LFO_COUNT] = {0.5f, -0.5f, 0, 0};
	CHECK(near(rc_mod_apply(0.4f, 0, 1, 0, l, a), 0.4f, 1e-6f), "cancel");
	float a2[RC_LFO_COUNT] = {0.5f, 0.5f, 0, 0};
	CHECK(near(rc_mod_apply(0.4f, 0, 1, 0, l, a2), 0.65f, 1e-6f), "sum");
}

static void tap_tempo(void)
{
	rc_tap t;
	memset(&t, 0, sizeof t);
	float bpm = 0;
	CHECK(rc_tap_add(&t, 0.0, &bpm) == 0, "first tap alone");
	CHECK(rc_tap_add(&t, 0.5, &bpm) == 1 && near(bpm, 120, 1e-3f), "second tap: %f", bpm);
	rc_tap_add(&t, 1.0, &bpm);
	CHECK(rc_tap_add(&t, 1.5, &bpm) == 1 && near(bpm, 120, 1e-3f), "fourth tap: %f", bpm);
	CHECK(rc_tap_add(&t, 4.0, &bpm) == 0, "gap > 2 s restarts");
	CHECK(rc_tap_add(&t, 4.25, &bpm) == 1 && near(bpm, 240, 1e-3f), "fresh run: %f", bpm);
	CHECK(rc_tap_add(&t, 4.26, &bpm) == 1 && bpm <= 240.0f, "clamped: %f", bpm);
}

int main(void)
{
	shapes_at_quarter();
	rate_change_continuous();
	sync_follows_beat();
	random_smooth_bounded();
	phase_offset();
	route_clamps();
	route_int_rounds();
	route_sums();
	tap_tempo();
	if (fails) {
		printf("%d failure(s)\n", fails);
		return 1;
	}
	printf("lfo: ok\n");
	return 0;
}
