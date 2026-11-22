/* rc_controls: core controls every patch has, per-frame dt scaling, macro-driven uniforms. */
#pragma once
#include "core/rc_annot.h"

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
