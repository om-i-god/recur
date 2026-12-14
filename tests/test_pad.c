/* rc_pad tests: stick shaping, spring-back, hold/kick envelopes, keep arithmetic, re-arm, macro pairs,
 * preset-within-patch and patch stepping. */
#include "check.h"
#include "core/rc_pad.h"
#include <math.h>
#include <string.h>

static int near(float a, float b, float eps) { return fabsf(a - b) < eps; }
static int same(const char *a, const char *b) { return a && b && strcmp(a, b) == 0; }

static void shape_deadzone(void)
{
	float x, y;
	rc_pad_shape(0.1f, 0.0f, &x, &y);
	CHECK(x == 0.0f && y == 0.0f, "inside dead zone: %f %f", x, y);
	rc_pad_shape(0.08f, 0.08f, &x, &y);
	CHECK(x == 0.0f && y == 0.0f, "radial dead zone: %f %f", x, y);
	rc_pad_shape(1.0f, 0.0f, &x, &y);
	CHECK(near(x, 1.0f, 1e-5f) && y == 0.0f, "full right: %f %f", x, y);
	rc_pad_shape(0.56f, 0.0f, &x, &y);
	CHECK(near(x, powf(0.5f, 1.6f), 1e-4f), "half after rescale: %f", x);
	rc_pad_shape(0.0f, -0.56f, &x, &y);
	CHECK(near(y, -powf(0.5f, 1.6f), 1e-4f) && x == 0.0f, "sign kept: %f", y);
	rc_pad_shape(1.0f, 1.0f, &x, &y);
	CHECK(fabsf(x) <= 1.0f && fabsf(y) <= 1.0f, "corner stays in range: %f %f", x, y);
	rc_pad_shape(NAN, 0.5f, &x, &y);
	CHECK(x == 0.0f && y == 0.0f, "nan is centre: %f %f", x, y);
}

static void follow_spring_back(void)
{
	float c = 1.0f;
	for (int i = 0; i < 15; i++) /* 0.25 s */
		c = rc_pad_follow(c, 0.0f, 1.0f / 60.0f);
	CHECK(fabsf(c) < 0.05f, "release glides home in 0.25 s: %f", c);
	c = 0.0f;
	for (int i = 0; i < 7; i++) /* ~3 time constants of 0.04 s */
		c = rc_pad_follow(c, 1.0f, 1.0f / 60.0f);
	CHECK(c > 0.9f && c <= 1.0f, "attack follows fast: %f", c);
	c = rc_pad_follow(0.0f, 1.0f, 1.0f / 60.0f);
	CHECK(c > 0.2f, "a push shows on the first frame: %f", c);
	c = rc_pad_follow(0.5f, 0.5f, 0.0f);
	CHECK(c == 0.5f, "dt 0 holds");
	c = rc_pad_follow(0.5f, -1.0f, 10.0f);
	CHECK(near(c, -1.0f, 1e-4f), "big dt lands: %f", c);
}

static void env_attack_release(void)
{
	float e = 0.0f;
	for (int i = 0; i < 6; i++) /* 0.1 s */
		e = rc_pad_env(e, 1, 1.0f / 60.0f);
	CHECK(near(e, 1.0f, 1e-3f), "attack 0.1 s: %f", e);
	e = rc_pad_env(e, 1, 1.0f);
	CHECK(e == 1.0f, "held stays at 1: %f", e);
	e = rc_pad_env(e, 0, 0.15f);
	CHECK(e > 0.3f && e < 0.7f, "release half way: %f", e);
	e = rc_pad_env(e, 0, 0.15f);
	CHECK(near(e, 0.0f, 1e-3f), "release 0.3 s: %f", e);
	e = rc_pad_env(e, 0, 1.0f);
	CHECK(e == 0.0f, "rests at 0: %f", e);
}

static void kick_cap_and_decay(void)
{
	float k = 0.0f;
	k = rc_pad_kick(k);
	CHECK(near(k, 0.25f, 1e-6f), "one kick: %f", k);
	for (int i = 0; i < 4; i++)
		k = rc_pad_kick(k);
	CHECK(near(k, 1.0f, 1e-6f), "capped at one turn: %f", k);
	for (int i = 0; i < 90; i++) /* 1.5 s */
		k = rc_pad_kick_decay(k, 1.0f / 60.0f);
	CHECK(k >= 0.0f && k < 0.02f, "eased home: %f", k);
	k = rc_pad_kick_decay(0.25f, 1.0f / 60.0f);
	CHECK(k < 0.25f && k > 0.2f, "eases, not snaps: %f", k);
}

static void keep_clamps_int(void)
{
	CHECK(rc_pad_keep(7, 0.9f, 0, 8, 1) == 8.0f, "int clamps: %f", rc_pad_keep(7, 0.9f, 0, 8, 1));
	CHECK(near(rc_pad_keep(0.5f, 0.5f, 0, 1, 0), 0.75f, 1e-6f), "float half range");
	CHECK(rc_pad_keep(3, 0.3f, 0, 8, 1) == 4.0f, "int whole: %f", rc_pad_keep(3, 0.3f, 0, 8, 1));
	CHECK(rc_pad_keep(0.2f, -1.0f, 0, 1, 0) == 0.0f, "low edge clamps");
	CHECK(rc_pad_keep(NAN, 0.5f, -1, 1, 0) == -1.0f, "nan base -> min");
}

static void keep_requires_recentre(void)
{
	CHECK(rc_pad_recentred(0.3f, 0.0f) == 0, "held push is not centre");
	CHECK(rc_pad_recentred(0.0f, -0.06f) == 0, "small push is not centre");
	CHECK(rc_pad_recentred(0.01f, 0.02f) == 1, "near centre re-arms");
	CHECK(rc_pad_recentred(0.0f, 0.0f) == 1, "centre re-arms");
}

static void pair_wraps(void)
{
	CHECK(rc_pad_pair_step(3, 1) == 0, "3+1 wraps");
	CHECK(rc_pad_pair_step(0, -1) == 3, "0-1 wraps");
	CHECK(rc_pad_pair_step(1, 1) == 2, "1+1");
	CHECK(rc_pad_pair_step(9, 0) == 1, "out of range folds");
}

static const rc_pad_preset LIST[] = {
	{"tunnel-a", "tunnel"}, {"cells-a", "cells"}, {"tunnel-b", "tunnel"}, {"solo", "moire"},
	{"cells-b", "cells"},   {"tunnel-c", "tunnel"}, {"my-tunnel", "tunnel"}, {"mine", "zebra"},
};
#define NLIST ((int)(sizeof LIST / sizeof LIST[0]))

static void step_preset_wraps(void)
{
	CHECK(same(rc_pad_step_preset(LIST, NLIST, "tunnel", "tunnel-a", 1), "tunnel-b"), "next in patch");
	CHECK(same(rc_pad_step_preset(LIST, NLIST, "tunnel", "tunnel-b", 1), "tunnel-c"), "skips other patches");
	CHECK(same(rc_pad_step_preset(LIST, NLIST, "tunnel", "tunnel-c", 1), "my-tunnel"), "user preset in group");
	CHECK(same(rc_pad_step_preset(LIST, NLIST, "tunnel", "my-tunnel", 1), "tunnel-a"), "wraps forward");
	CHECK(same(rc_pad_step_preset(LIST, NLIST, "tunnel", "tunnel-a", -1), "my-tunnel"), "wraps back");
	CHECK(same(rc_pad_step_preset(LIST, NLIST, "cells", "cells-b", -1), "cells-a"), "prev");
}

static void step_preset_single(void)
{
	CHECK(same(rc_pad_step_preset(LIST, NLIST, "moire", "solo", 1), "solo"), "single stays");
	CHECK(same(rc_pad_step_preset(LIST, NLIST, "moire", "solo", -1), "solo"), "single stays back");
	CHECK(same(rc_pad_step_preset(LIST, NLIST, "zebra", "mine", 1), "mine"), "only user preset");
}

static void step_preset_unknown(void)
{
	CHECK(same(rc_pad_step_preset(LIST, NLIST, "tunnel", NULL, 1), "tunnel-a"), "custom -> first");
	CHECK(same(rc_pad_step_preset(LIST, NLIST, "tunnel", "nope", -1), "tunnel-a"), "unknown -> first");
	CHECK(same(rc_pad_step_preset(LIST, NLIST, "tunnel", "cells-a", 1), "tunnel-a"), "other patch's id -> first");
	CHECK(rc_pad_step_preset(LIST, NLIST, "empty", "x", 1) == NULL, "patch without presets -> NULL");
	CHECK(rc_pad_step_preset(LIST, NLIST, NULL, "x", 1) == NULL, "no patch -> NULL");
	CHECK(rc_pad_step_preset(LIST, 0, "tunnel", NULL, 1) == NULL, "empty list -> NULL");
}

static void step_patch_order(void)
{
	/* alphabetical: cells, moire, tunnel, zebra */
	CHECK(same(rc_pad_step_patch(LIST, NLIST, "cells", 1), "moire"), "next patch");
	CHECK(same(rc_pad_step_patch(LIST, NLIST, "moire", 1), "tunnel"), "next patch 2");
	CHECK(same(rc_pad_step_patch(LIST, NLIST, "zebra", 1), "cells"), "wraps forward");
	CHECK(same(rc_pad_step_patch(LIST, NLIST, "cells", -1), "zebra"), "wraps back");
	CHECK(same(rc_pad_step_patch(LIST, NLIST, "tunnel", -1), "moire"), "prev patch");
}

static void step_patch_unknown(void)
{
	CHECK(same(rc_pad_step_patch(LIST, NLIST, "empty", 1), "cells"), "unknown -> first");
	CHECK(same(rc_pad_step_patch(LIST, NLIST, NULL, -1), "cells"), "none -> first");
	CHECK(rc_pad_step_patch(LIST, 0, "cells", 1) == NULL, "empty list -> NULL");
	static const rc_pad_preset one[] = {{"a", "only"}, {"b", "only"}};
	CHECK(same(rc_pad_step_patch(one, 2, "only", 1), "only"), "one patch stays");
}

static void chord_taps_fire_on_release(void)
{
	rc_pad_chord c = {0};
	CHECK(rc_pad_chord_down(&c, RC_CHORD_SELECT) == 0, "select press is not a chord");
	CHECK(rc_pad_chord_up(&c, RC_CHORD_SELECT) == 1, "select tap acts on release");
	CHECK(rc_pad_chord_down(&c, RC_CHORD_START) == 0, "start press is not a chord");
	CHECK(rc_pad_chord_up(&c, RC_CHORD_START) == 1, "start tap acts on release");
	CHECK(rc_pad_chord_up(&c, RC_CHORD_START) == 0, "a release without a press does nothing");
}

static void chord_toggles_and_swallows(void)
{
	rc_pad_chord c = {0};
	CHECK(rc_pad_chord_down(&c, RC_CHORD_SELECT) == 0, "first of the pair");
	CHECK(rc_pad_chord_down(&c, RC_CHORD_START) == 1, "second completes the chord");
	CHECK(rc_pad_chord_up(&c, RC_CHORD_SELECT) == 0, "select after a chord does not act");
	CHECK(rc_pad_chord_up(&c, RC_CHORD_START) == 0, "start after a chord does not act");
	/* the other order, and a second press while one is still held toggles again */
	CHECK(rc_pad_chord_down(&c, RC_CHORD_START) == 0, "start first");
	CHECK(rc_pad_chord_down(&c, RC_CHORD_SELECT) == 1, "select completes it");
	CHECK(rc_pad_chord_up(&c, RC_CHORD_SELECT) == 0, "swallowed");
	CHECK(rc_pad_chord_down(&c, RC_CHORD_SELECT) == 1, "again while start is held");
	CHECK(rc_pad_chord_up(&c, RC_CHORD_SELECT) == 0, "swallowed");
	CHECK(rc_pad_chord_up(&c, RC_CHORD_START) == 0, "start held through chords does not act");
	/* all up: taps work again */
	CHECK(rc_pad_chord_down(&c, RC_CHORD_SELECT) == 0 && rc_pad_chord_up(&c, RC_CHORD_SELECT) == 1,
	      "a tap after the chord acts");
}

int main(void)
{
	chord_taps_fire_on_release();
	chord_toggles_and_swallows();
	shape_deadzone();
	follow_spring_back();
	env_attack_release();
	kick_cap_and_decay();
	keep_clamps_int();
	keep_requires_recentre();
	pair_wraps();
	step_preset_wraps();
	step_preset_single();
	step_preset_unknown();
	step_patch_order();
	step_patch_unknown();
	if (fails) {
		printf("%d failure(s)\n", fails);
		return 1;
	}
	printf("pad: ok\n");
	return 0;
}
