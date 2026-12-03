/* rc_controls: core controls every patch has, per-frame dt scaling, macro-driven uniforms. */
#pragma once
#include "core/rc_annot.h"
#include "core/rc_lfo.h"

typedef enum {
	RC_C_ZOOM,
	RC_C_ROTATE,
	RC_C_DECAY,
	RC_C_HUESHIFT,
	RC_C_SATURATION,
	RC_C_INPUTMIX,
	RC_C_BRIGHTNESS,
	RC_C_MACRO1,
	RC_C_MACRO8 = RC_C_MACRO1 + 7,
	RC_C_COUNT
} rc_control_id;

typedef struct {
	const char *key, *label, *group;
	float def, min, max;
} rc_control_def;

typedef struct {
	float zoom, rotate, decay, hue_shift, saturation, input_mix, brightness, macro[8];
} rc_frame_controls;

/* NULL if id is out of range. */
const rc_control_def *rc_control_def_get(rc_control_id id);
/* Scales per-1/60 s controls by dt (clamped to [0, 0.1]). */
rc_frame_controls rc_controls_for_frame(const float base[RC_C_COUNT], float dt);
/* Macro-driven uniforms map macro[0..1] onto [min,max]; otherwise base. */
float rc_uniform_value(const rc_uniform *u, float base, const float macro[8]);

/* LFO parameters as settings / value-set keys: index 0 is "bpm", then "lfo<N>.<field>" at
 * 1 + (N-1)*RC_LK_FIELDS + field. STEP keys (shape, sync, div) are whole numbers and switch, not glide,
 * in a morph. */
typedef enum { RC_LK_SHAPE, RC_LK_RATE, RC_LK_SYNC, RC_LK_DIV, RC_LK_PHASE, RC_LK_FIELDS } rc_lfo_field;
#define RC_LFO_KEYS (1 + RC_LFO_COUNT * RC_LK_FIELDS)
typedef struct {
	const char *key;
	float def, min, max;
	int step;
} rc_lfo_key;

/* NULL if i is out of range */
const rc_lfo_key *rc_lfo_key_get(int i);
/* index of `key` in the table, or -1 */
int rc_lfo_key_index(const char *key);
