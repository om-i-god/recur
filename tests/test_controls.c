/* rc_controls tests: table, dt scaling, macro-driven uniforms. */
#include "check.h"
#include "core/rc_controls.h"
#include <math.h>
#include <string.h>

static int near(float a, float b) { return fabsf(a - b) < 1e-5f; }

static void base_defaults(float b[RC_C_COUNT])
{
	for (int i = 0; i < RC_C_COUNT; i++)
		b[i] = rc_control_def_get((rc_control_id)i)->def;
}

static void defaults_match_table(void)
{
	CHECK(near(rc_control_def_get(RC_C_ZOOM)->def, 1.01f), "zoom def");
	const rc_control_def *d = rc_control_def_get(RC_C_DECAY);
	CHECK(near(d->min, 0.8f) && near(d->max, 1.0f), "decay range");
	CHECK(strcmp(rc_control_def_get(RC_C_MACRO1 + 2)->label, "Macro 3") == 0, "macro3 label");
	CHECK(strcmp(rc_control_def_get(RC_C_HUESHIFT)->key, "hueShift") == 0, "hueShift key");
	CHECK(rc_control_def_get(RC_C_COUNT) == NULL, "out of range");
}

static void dt_60_identity(void)
{
	float b[RC_C_COUNT];
	base_defaults(b);
	b[RC_C_ROTATE] = 0.02f;
	rc_frame_controls f = rc_controls_for_frame(b, 1.0f / 60.0f);
	CHECK(near(f.zoom, 1.01f), "zoom %f", f.zoom);
	CHECK(near(f.rotate, 0.02f), "rotate %f", f.rotate);
}

static void dt_30_squares(void)
{
	float b[RC_C_COUNT];
	base_defaults(b);
	b[RC_C_ROTATE] = 0.02f;
	rc_frame_controls f = rc_controls_for_frame(b, 1.0f / 30.0f);
	CHECK(near(f.zoom, 1.01f * 1.01f), "zoom %f", f.zoom);
	CHECK(near(f.rotate, 0.04f), "rotate %f", f.rotate);
}

static void dt_spike_clamped(void)
{
	float b[RC_C_COUNT];
	base_defaults(b);
	b[RC_C_ROTATE] = 0.01f;
	rc_frame_controls f = rc_controls_for_frame(b, 1.0f);
	CHECK(fabsf(f.zoom - powf(1.01f, 6.0f)) < 1e-4f, "zoom %f", f.zoom);
	CHECK(near(f.rotate, 0.06f), "rotate %f", f.rotate);
	f = rc_controls_for_frame(b, -1.0f);
	CHECK(near(f.rotate, 0.0f), "neg dt rotate %f", f.rotate);
}

static void unscaled_pass_through(void)
{
	float b[RC_C_COUNT];
	base_defaults(b);
	b[RC_C_SATURATION] = 1.3f;
	b[RC_C_MACRO1 + 4] = 0.7f;
	rc_frame_controls f = rc_controls_for_frame(b, 1.0f / 30.0f);
	CHECK(near(f.saturation, 1.3f), "sat %f", f.saturation);
	CHECK(near(f.macro[4], 0.7f), "macro %f", f.macro[4]);
}

static void macro_drives_uniform(void)
{
	rc_uniform u;
	memset(&u, 0, sizeof u);
	u.min = 0;
	u.max = 2;
	u.macro = 1;
	float m[8] = {0.25f};
	CHECK(near(rc_uniform_value(&u, 9.0f, m), 0.5f), "macro value");
}

static void no_macro_uses_base(void)
{
	rc_uniform u;
	memset(&u, 0, sizeof u);
	u.min = 0;
	u.max = 2;
	float m[8] = {0.25f};
	CHECK(near(rc_uniform_value(&u, 1.7f, m), 1.7f), "base value");
}

static void lfo_key_table(void)
{
	CHECK(rc_lfo_key_index("bpm") == 0 && near(rc_lfo_key_get(0)->def, 120.0f), "bpm first, 120");
	int i = rc_lfo_key_index("lfo2.sync");
	CHECK(i == 1 + RC_LK_FIELDS + RC_LK_SYNC, "lfo2.sync index %d", i);
	CHECK(i >= 0 && rc_lfo_key_get(i)->step && near(rc_lfo_key_get(i)->def, 1.0f), "lfo2 synced, step");
	i = rc_lfo_key_index("lfo4.div");
	CHECK(i >= 0 && near(rc_lfo_key_get(i)->def, 5.0f) && near(rc_lfo_key_get(i)->max, 7.0f), "lfo4 div 1/4");
	i = rc_lfo_key_index("lfo3.shape");
	CHECK(i >= 0 && near(rc_lfo_key_get(i)->def, (float)RC_LFO_RANDOM), "lfo3 random");
	i = rc_lfo_key_index("lfo1.rate");
	CHECK(i >= 0 && near(rc_lfo_key_get(i)->def, 0.1f) && !rc_lfo_key_get(i)->step, "lfo1 0.1 Hz");
	CHECK(rc_lfo_key_index("lfo5.rate") == -1 && rc_lfo_key_index(NULL) == -1, "unknown");
	CHECK(rc_lfo_key_get(RC_LFO_KEYS) == NULL && RC_LFO_KEYS == 21, "count");
}

int main(void)
{
	lfo_key_table();
	defaults_match_table();
	dt_60_identity();
	dt_30_squares();
	dt_spike_clamped();
	unscaled_pass_through();
	macro_drives_uniform();
	no_macro_uses_base();
	if (fails) {
		printf("%d failure(s)\n", fails);
		return 1;
	}
	printf("controls: ok\n");
	return 0;
}
