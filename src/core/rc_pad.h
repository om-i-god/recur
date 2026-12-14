/* rc_pad: the game controller's math. Plain C, no OBS, no SDL: stick shaping, the bend smoother and
 * spring-back, SMEAR/FLASH hold envelopes, the hue-kick envelope, keep arithmetic, and preset/patch
 * stepping over the preset list. The source steps the envelopes on the video clock; the dock glue
 * shapes sticks before sending them. */
#pragma once

#define RC_PAD_DEADZONE 0.12f
#define RC_PAD_CURVE 1.6f

/* stick (x,y in -1..1, y up positive) -> shaped (radial dead zone rescaled to 0..1, then sign*|v|^1.6
 * per axis). Non-finite input is centre. */
void rc_pad_shape(float x, float y, float *ox, float *oy);
/* one-pole follow toward target: tau 0.04 s while target != 0, a ~0.25 s glide home when target == 0 */
float rc_pad_follow(float cur, float target, float dt);
/* hold envelope for SMEAR/FLASH, 0..1: linear attack over 0.1 s while held, release over 0.3 s */
float rc_pad_env(float cur, int held, float dt);
/* hue kick: one kick adds 0.25 turn (capped at 1.0) ... */
float rc_pad_kick(float cur);
/* ... and eases back to 0 over ~1 s (exponential, tau 0.3 s) */
float rc_pad_kick_decay(float cur, float dt);
/* keep: base + bend*(max-min)/2, clamped, rounded whole if is_int (rc_mod_apply's rule) */
float rc_pad_keep(float base, float bend, float min, float max, int is_int);
/* re-arm after keep: 1 when the shaped stick is back within 0.05 of centre */
int rc_pad_recentred(float sx, float sy);
/* macro pair 0..3 stepped by dir, wrapping */
int rc_pad_pair_step(int pair, int dir);

typedef struct {
	const char *id, *patch;
} rc_pad_preset; /* list order = preset list order */
/* L/R: the preset dir steps away from cur_id among cur_patch's presets (list order, wrapping); a
 * NULL/unknown cur_id gives that patch's first; NULL when the patch has none. */
const char *rc_pad_step_preset(const rc_pad_preset *l, int n, const char *cur_patch, const char *cur_id,
			       int dir);
/* ◀▶: the patch (style) after/before cur_patch in alphabetical order among patches with >= 1 preset
 * (wrapping); an unknown/NULL cur_patch gives the first; NULL for an empty list. */
const char *rc_pad_step_patch(const rc_pad_preset *l, int n, const char *cur_patch, int dir);

/* Select + Start pressed together hands the controller between Recur and Text Animation. On their own,
 * Select and Start act on release, and only when the other was not pressed while they were held. */
typedef struct {
	unsigned char held[2]; /* RC_CHORD_SELECT, RC_CHORD_START */
	unsigned char chorded; /* a chord happened since both were last up */
} rc_pad_chord;
enum { RC_CHORD_SELECT = 0, RC_CHORD_START = 1 };
/* a press: 1 when it completes the chord (hand the controller over now) */
int rc_pad_chord_down(rc_pad_chord *c, int which);
/* a release: 1 when that button's own job should run (a tap, not part of a chord) */
int rc_pad_chord_up(rc_pad_chord *c, int which);
