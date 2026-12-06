/* Recur — listening: one OBS audio source (chosen by name, default "Desktop Audio") feeds the rc_audio
 * analyser; each tick turns it into the patch uniforms and the LOW/MID/HIGH/FLOW mod sources.
 *
 * Threads: OBS's audio thread pushes samples (the analyser's own mutex guards its ring); hooking, the
 * analyser update and the synthetic feed run on the video thread (rc_listen_tick); settings, the feed proc
 * and status may come from any thread (the listener's mutex). Destroy unhooks before freeing anything, so
 * no audio callback ever reaches a freed listener. */
#pragma once
#include <obs-module.h>
#include "core/rc_lfo.h"

typedef struct rc_listen rc_listen;

/* What a frame hears. Every value is 0 with no audio (no source, a missing one, or silence that has
 * lasted). */
typedef struct {
	float level, bass, mid, high, onset; /* iLevel iBass iMid iHigh iOnset: auto-gained 0..1 */
	float kick, snare, hat;              /* iKick iSnare iHat: hit envelopes 0..1 (jump, decay ~0.07-0.15 s) */
	float flow;                          /* iFlow: smooth overall energy 0..1 (glides; x active) */
	float active;                        /* iAudio: 0..1, eases to 1 while sound is present */
	float src[4];                        /* LOW MID HIGH FLOW mod sources, 0..1 */
} rc_listen_out;

/* the listener's published state, for recur_state */
typedef struct {
	char *source; /* bstrdup'd setting name ("" none) */
	int hooked;   /* bound to a live audio source */
	int feeding;  /* a synthetic pattern is playing */
	float sens, gain[3];
	rc_listen_out out;
} rc_listen_status;

rc_listen *rc_listen_create(void);
void rc_listen_destroy(rc_listen *l);
void rc_listen_defaults(obs_data_t *st);
/* the "Audio" properties group (source list + sensitivity/gains) */
void rc_listen_properties(obs_properties_t *props);
/* reads audio_source / audio_sens / audio_bass / audio_mid / audio_high (any thread) */
void rc_listen_settings(rc_listen *l, obs_data_t *st);
/* video thread: (re)hook as needed, run the analyser for dt seconds, fill *out */
void rc_listen_tick(rc_listen *l, float dt, rc_listen_out *out);
/* "kick120": a synthetic 120 BPM kick/snare/hat pattern into the analyser (tests); "off" stops it.
 * Returns 0 for an unknown pattern. Any thread. */
int rc_listen_feed(rc_listen *l, const char *pattern);
/* the hooked source was renamed: returns 1 (and follows the new name) when it is ours */
int rc_listen_renamed(rc_listen *l, obs_source_t *s, const char *prev_name, const char *new_name);
void rc_listen_get_status(rc_listen *l, rc_listen_status *st);
void rc_listen_status_free(rc_listen_status *st);
