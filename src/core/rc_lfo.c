#include "core/rc_lfo.h"
#include <math.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/* xorshift32 -> -1..1; a zero state would stay zero, so it is nudged */
static float rc_lfo_rand(unsigned *st)
{
	unsigned x = *st ? *st : 0x9E3779B9u;
	x ^= x << 13;
	x ^= x >> 17;
	x ^= x << 5;
	*st = x;
	return (float)((double)x / 4294967295.0 * 2.0 - 1.0);
}

void rc_lfo_init(rc_lfo_state *s, unsigned seed)
{
	memset(s, 0, sizeof(*s));
	s->bpm = 120.0f;
	for (int i = 0; i < RC_LFO_COUNT; i++) {
		s->rnd_seed[i] = (seed + 1u) * 2654435761u + (unsigned)i * 40503u + 1u;
		s->rnd_from[i] = 0.0f; /* starts at the centre, so a fresh source never jumps */
		s->rnd_to[i] = rc_lfo_rand(&s->rnd_seed[i]);
	}
}

double rc_lfo_div_beats(int div)
{
	static const double beats[RC_LFO_DIVS] = {32, 16, 8, 4, 2, 1, 0.5, 0.25};
	if (div < 0)
		div = 0;
	if (div >= RC_LFO_DIVS)
		div = RC_LFO_DIVS - 1;
	return beats[div];
}

static float rc_clamp_rate(float hz)
{
	return !(hz >= RC_LFO_RATE_MIN) ? RC_LFO_RATE_MIN : hz > RC_LFO_RATE_MAX ? RC_LFO_RATE_MAX : hz;
}

void rc_lfo_step(rc_lfo_state *s, const rc_lfo_params p[RC_LFO_COUNT], float bpm, double dt)
{
	if (!(dt > 0.0))
		dt = 0.0;
	if (!(bpm >= RC_BPM_MIN))
		bpm = RC_BPM_MIN;
	if (bpm > RC_BPM_MAX)
		bpm = RC_BPM_MAX;
	s->bpm = bpm;
	s->beat += dt * bpm / 60.0;
	for (int i = 0; i < RC_LFO_COUNT; i++) {
		double off = isfinite(p[i].phase) ? p[i].phase : 0.0;
		double before = s->phase[i];
		double now = p[i].sync ? s->beat / rc_lfo_div_beats(p[i].div) : before + dt * rc_clamp_rate(p[i].rate_hz);
		/* random: a new target each whole cycle (of the offset phase the output follows), easing from
		 * where the last one ended so the output stays continuous */
		if (floor(now + off) != floor(before + off)) {
			s->rnd_from[i] = s->rnd_to[i];
			s->rnd_to[i] = rc_lfo_rand(&s->rnd_seed[i]);
		}
		/* free phases stay small (precision over a long stream); the wrap is invisible to the shape */
		if (!p[i].sync)
			now -= floor(now);
		s->phase[i] = now;
	}
}

float rc_lfo_shape_at(int shape, double phase, float rnd_from, float rnd_to)
{
	double ph = phase - floor(phase);
	if (!isfinite(ph))
		ph = 0.0;
	switch (shape) {
	case RC_LFO_TRI:
		return (float)(1.0 - 4.0 * fabs(ph - 0.5));
	case RC_LFO_SAW:
		return (float)(2.0 * ph - 1.0);
	case RC_LFO_SQUARE:
		return ph < 0.5 ? 1.0f : -1.0f;
	case RC_LFO_RANDOM: {
		double e = ph * ph * (3.0 - 2.0 * ph);
		return (float)(rnd_from + (rnd_to - rnd_from) * e);
	}
	default:
		return (float)sin(2.0 * M_PI * ph);
	}
}

float rc_lfo_value(const rc_lfo_state *s, const rc_lfo_params *p, int i)
{
	if (i < 0 || i >= RC_LFO_COUNT)
		return 0.0f;
	double off = isfinite(p->phase) ? p->phase : 0.0;
	return rc_lfo_shape_at(p->shape, s->phase[i] + off, s->rnd_from[i], s->rnd_to[i]);
}

int rc_tap_add(rc_tap *t, double now, float *bpm)
{
	if (t->n > 0 && (now - t->t[t->n - 1] > 2.0 || now < t->t[t->n - 1]))
		t->n = 0;
	if (t->n == 5) {
		memmove(t->t, t->t + 1, 4 * sizeof(t->t[0]));
		t->n = 4;
	}
	t->t[t->n++] = now;
	if (t->n < 2)
		return 0;
	double interval = (t->t[t->n - 1] - t->t[0]) / (t->n - 1);
	if (!(interval > 0.0))
		return 0;
	float b = (float)(60.0 / interval);
	*bpm = b < RC_BPM_MIN ? RC_BPM_MIN : b > RC_BPM_MAX ? RC_BPM_MAX : b;
	return 1;
}

float rc_mod_apply(float base, float min, float max, int is_int, const float src[RC_MOD_SOURCES],
		   const float amount[RC_MOD_SOURCES])
{
	if (!isfinite(base))
		return min;
	double sum = 0.0;
	for (int i = 0; i < RC_MOD_SOURCES; i++) {
		double term = (double)src[i] * (double)amount[i];
		if (isfinite(term))
			sum += term;
	}
	double v = base + sum * ((double)max - (double)min) * 0.5;
	/* NaN-safe: a NaN in the feedback buffer would poison every later frame */
	v = !(v >= min) ? min : v > max ? max : v;
	if (is_int) {
		v = floor(v + 0.5);
		/* a fractional range end rounds outside it: step back in */
		if (v > max)
			v -= 1.0;
		if (v < min)
			v += 1.0;
		v = v < min ? min : v > max ? max : v;
	}
	return (float)v;
}
