#include "core/rc_pad.h"
#include "core/rc_lfo.h"
#include <math.h>
#include <string.h>

#define RC_PAD_TAU_ATTACK 0.04f
#define RC_PAD_TAU_RELEASE 0.07f /* e^(-0.25/0.07) < 0.03: home within 0.25 s */
#define RC_PAD_ENV_ATTACK 0.1f
#define RC_PAD_ENV_RELEASE 0.3f
#define RC_PAD_KICK_STEP 0.25f
#define RC_PAD_KICK_TAU 0.3f

static float rc_pad_curve(float v)
{
	float a = powf(fabsf(v), RC_PAD_CURVE);
	if (a > 1.0f)
		a = 1.0f;
	return v < 0.0f ? -a : a;
}

void rc_pad_shape(float x, float y, float *ox, float *oy)
{
	*ox = *oy = 0.0f;
	if (!isfinite(x) || !isfinite(y))
		return;
	float m = sqrtf(x * x + y * y);
	if (m < RC_PAD_DEADZONE)
		return;
	float r = (m > 1.0f ? 1.0f : m);
	float scale = (r - RC_PAD_DEADZONE) / (1.0f - RC_PAD_DEADZONE) / m;
	*ox = rc_pad_curve(x * scale);
	*oy = rc_pad_curve(y * scale);
}

float rc_pad_follow(float cur, float target, float dt)
{
	if (!isfinite(cur))
		cur = 0.0f;
	if (!isfinite(target))
		target = 0.0f;
	if (!(dt > 0.0f))
		return cur;
	float tau = target != 0.0f ? RC_PAD_TAU_ATTACK : RC_PAD_TAU_RELEASE;
	float v = target + (cur - target) * expf(-dt / tau);
	if (target == 0.0f && fabsf(v) < 1e-4f)
		v = 0.0f; /* rest exactly, so "any bend" goes quiet */
	return v;
}

float rc_pad_env(float cur, int held, float dt)
{
	if (!isfinite(cur))
		cur = 0.0f;
	if (!(dt > 0.0f))
		return cur;
	cur += held ? dt / RC_PAD_ENV_ATTACK : -dt / RC_PAD_ENV_RELEASE;
	return cur < 0.0f ? 0.0f : cur > 1.0f ? 1.0f : cur;
}

float rc_pad_kick(float cur)
{
	if (!isfinite(cur) || cur < 0.0f)
		cur = 0.0f;
	cur += RC_PAD_KICK_STEP;
	return cur > 1.0f ? 1.0f : cur;
}

float rc_pad_kick_decay(float cur, float dt)
{
	if (!isfinite(cur) || cur <= 0.0f)
		return 0.0f;
	if (!(dt > 0.0f))
		return cur;
	cur *= expf(-dt / RC_PAD_KICK_TAU);
	return cur < 1e-4f ? 0.0f : cur;
}

float rc_pad_keep(float base, float bend, float min, float max, int is_int)
{
	float lfo[RC_MOD_SOURCES] = {bend};
	float amt[RC_MOD_SOURCES] = {1};
	return rc_mod_apply(base, min, max, is_int, lfo, amt);
}

int rc_pad_recentred(float sx, float sy)
{
	return sqrtf(sx * sx + sy * sy) < 0.05f;
}

int rc_pad_pair_step(int pair, int dir)
{
	return (((pair + dir) % 4) + 4) % 4;
}

static int rc_pad_eq(const char *a, const char *b)
{
	return a && b && strcmp(a, b) == 0;
}

const char *rc_pad_step_preset(const rc_pad_preset *l, int n, const char *cur_patch, const char *cur_id,
			       int dir)
{
	int count = 0, at = -1, first = -1;
	for (int i = 0; i < n; i++) {
		if (!rc_pad_eq(l[i].patch, cur_patch) || !l[i].id)
			continue;
		if (first < 0)
			first = i;
		if (at < 0 && rc_pad_eq(l[i].id, cur_id))
			at = count;
		count++;
	}
	if (!count)
		return NULL;
	if (at < 0)
		return l[first].id;
	int want = (((at + dir) % count) + count) % count;
	for (int i = 0, k = 0; i < n; i++) {
		if (!rc_pad_eq(l[i].patch, cur_patch) || !l[i].id)
			continue;
		if (k++ == want)
			return l[i].id;
	}
	return l[first].id;
}

const char *rc_pad_step_patch(const rc_pad_preset *l, int n, const char *cur_patch, int dir)
{
	/* lowest patch overall, and the nearest above/below cur_patch (wrapping) */
	const char *lo = NULL, *hi = NULL, *next = NULL, *prev = NULL, *self = NULL;
	for (int i = 0; i < n; i++) {
		const char *p = l[i].patch;
		if (!p || !l[i].id)
			continue;
		if (!lo || strcmp(p, lo) < 0)
			lo = p;
		if (!hi || strcmp(p, hi) > 0)
			hi = p;
		if (!cur_patch)
			continue;
		int c = strcmp(p, cur_patch);
		if (c == 0)
			self = p;
		else if (c > 0 && (!next || strcmp(p, next) < 0))
			next = p;
		else if (c < 0 && (!prev || strcmp(p, prev) > 0))
			prev = p;
	}
	if (!lo)
		return NULL;
	if (!self)
		return lo;
	if (dir > 0)
		return next ? next : lo;
	if (dir < 0)
		return prev ? prev : hi;
	return self;
}

int rc_pad_chord_down(rc_pad_chord *c, int which)
{
	if (which != RC_CHORD_SELECT && which != RC_CHORD_START)
		return 0;
	c->held[which] = 1;
	if (c->held[1 - which]) {
		c->chorded = 1;
		return 1;
	}
	return 0;
}

int rc_pad_chord_up(rc_pad_chord *c, int which)
{
	if ((which != RC_CHORD_SELECT && which != RC_CHORD_START) || !c->held[which])
		return 0;
	c->held[which] = 0;
	const int tap = !c->chorded;
	if (!c->held[1 - which])
		c->chorded = 0;
	return tap;
}
