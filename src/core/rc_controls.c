#include "core/rc_controls.h"
#include <math.h>
#include <stddef.h>

#define M(n) {"macro" #n, "Macro " #n, "Macros", 0.5f, 0.0f, 1.0f}
static const rc_control_def defs[RC_C_COUNT] = {
	{"zoom", "Zoom", "Feedback", 1.01f, 0.95f, 1.05f},
	{"rotate", "Rotate", "Feedback", 0.0f, -0.05f, 0.05f},
	{"decay", "Decay", "Feedback", 0.97f, 0.8f, 1.0f},
	{"hueShift", "Hue Shift", "Colour", 0.0f, -0.05f, 0.05f},
	{"saturation", "Saturation", "Colour", 1.0f, 0.0f, 2.0f},
	{"inputMix", "Input Mix", "Source", 0.0f, 0.0f, 1.0f},
	{"brightness", "Brightness", "Output", 1.0f, 0.0f, 2.0f},
	M(1), M(2), M(3), M(4), M(5), M(6), M(7), M(8),
};
#undef M

const rc_control_def *rc_control_def_get(rc_control_id id)
{
	return (id >= 0 && id < RC_C_COUNT) ? &defs[id] : NULL;
}

rc_frame_controls rc_controls_for_frame(const float base[RC_C_COUNT], float dt)
{
	if (!(dt > 0.0f))
		dt = 0.0f;
	if (dt > 0.1f)
		dt = 0.1f;
	float k = dt * 60.0f;
	rc_frame_controls f;
	f.zoom = powf(base[RC_C_ZOOM], k);
	f.rotate = base[RC_C_ROTATE] * k;
	f.decay = powf(base[RC_C_DECAY], k);
	f.hue_shift = base[RC_C_HUESHIFT] * k;
	f.saturation = base[RC_C_SATURATION];
	f.input_mix = base[RC_C_INPUTMIX];
	f.brightness = base[RC_C_BRIGHTNESS];
	for (int i = 0; i < 8; i++)
		f.macro[i] = base[RC_C_MACRO1 + i];
	return f;
}

float rc_uniform_value(const rc_uniform *u, float base, const float macro[8])
{
	if (u->macro >= 1 && u->macro <= 8)
		return u->min + macro[u->macro - 1] * (u->max - u->min);
	return base;
}
