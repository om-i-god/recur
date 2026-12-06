/* rc_lfo: four LFOs per source, a beat clock for the synced ones, tap tempo and the route math that
 * adds LFO motion to a control. Plain C, no OBS: the source steps it on the video clock, the dock uses
 * rc_lfo_shape_at to draw scopes from the published state. */
#pragma once

typedef enum { RC_LFO_SINE, RC_LFO_TRI, RC_LFO_SAW, RC_LFO_SQUARE, RC_LFO_RANDOM, RC_LFO_SHAPES } rc_lfo_shape;
#define RC_LFO_COUNT 4
#define RC_LFO_DIVS 8 /* 8 bars, 4 bars, 2 bars, 1 bar, 1/2, 1/4, 1/8, 1/16 */
/* modulation sources: the four LFOs (-1..1) and four audio sources (0..1, rc_audio via the source) */
#define RC_MOD_SOURCES 8
enum { RC_MOD_LFO1 = 0, RC_MOD_LOW = 4, RC_MOD_MID = 5, RC_MOD_HIGH = 6, RC_MOD_FLOW = 7 };
#define RC_MOD_MAX_ROUTES 24
#define RC_LFO_RATE_MIN 0.01f
#define RC_LFO_RATE_MAX 10.0f
#define RC_BPM_MIN 40.0f
#define RC_BPM_MAX 240.0f

typedef struct {
	int shape, sync, div;
	float rate_hz, phase; /* rate 0.01..10 Hz (free); phase offset 0..1 */
} rc_lfo_params;

typedef struct {
	double phase[RC_LFO_COUNT]; /* cycles; free LFOs accumulate, synced ones follow `beat` */
	float rnd_from[RC_LFO_COUNT], rnd_to[RC_LFO_COUNT];
	unsigned rnd_seed[RC_LFO_COUNT];
	double beat; /* beats since the clock's zero */
	float bpm;   /* the tempo of the last step */
} rc_lfo_state;

/* beat 0, bpm 120, every phase 0; `seed` makes the random LFOs differ per source */
void rc_lfo_init(rc_lfo_state *s, unsigned seed);
/* Advances by dt seconds: beat += dt*bpm/60; a free LFO's phase += dt*rate (a rate change never jumps
 * the output); a synced LFO's phase = beat / rc_lfo_div_beats(div) (a BPM change keeps the beat). A
 * random LFO draws a new target each time its phase (offset included) crosses a whole cycle. */
void rc_lfo_step(rc_lfo_state *s, const rc_lfo_params p[RC_LFO_COUNT], float bpm, double dt);
/* LFO i's output, -1..1, p->phase offset included */
float rc_lfo_value(const rc_lfo_state *s, const rc_lfo_params *p, int i);
/* a shape at any phase (wrapped to 0..1); random eases rnd_from -> rnd_to over the cycle. Pure: the
 * dock's scopes use it too. */
float rc_lfo_shape_at(int shape, double phase, float rnd_from, float rnd_to);
/* beats per cycle of a sync division: 32, 16, 8, 4, 2, 1, 0.5, 0.25 (div clamped to 0..7) */
double rc_lfo_div_beats(int div);

/* Tap tempo: feed tap times (seconds). Returns 1 and sets *bpm (40..240) once there are 2+ taps with no
 * gap over 2 s (the mean of the last 4 intervals); a gap over 2 s (or time going back) restarts and
 * returns 0. On every accepted tap the caller puts the beat on a bar start. */
typedef struct {
	double t[5];
	int n;
} rc_tap;
int rc_tap_add(rc_tap *t, double now, float *bpm);

/* one control under modulation: base + sum(src*amount)*(max-min)/2 over the RC_MOD_SOURCES sources (LFOs
 * -1..1, audio 0..1), clamped to min..max; is_int rounds after modulation (staying in range). A non-finite
 * base gives min; non-finite terms are skipped. */
float rc_mod_apply(float base, float min, float max, int is_int, const float src[RC_MOD_SOURCES],
		   const float amount[RC_MOD_SOURCES]);
