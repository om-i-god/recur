/* rc_preset: preset value sets, morph lerp, edited detection, core-usage scan, safe slugs. */
#pragma once
#include <stddef.h>

typedef enum { RC_LERP_FLOAT, RC_LERP_STEP } rc_lerp_kind;
typedef struct {
	char key[64];
	int n; /* 1, or 3 for colour */
	float v[3];
	rc_lerp_kind kind;
} rc_value;
typedef struct {
	rc_value *items;
	size_t count, cap;
} rc_valueset;

/* Adds or replaces `key`. n is clamped to 1..3. Keys of 64+ chars are rejected (no-op). */
void rc_valueset_set(rc_valueset *s, const char *key, int n, const float *v, rc_lerp_kind kind);
const rc_value *rc_valueset_get(const rc_valueset *s, const char *key);
void rc_valueset_free(rc_valueset *s);
/* out = a->b at t in [0,1]; keys only in b take b's value; STEP switches at t >= 0.5.
 * out is replaced (previous contents freed); out may alias a or b. Keys only in a are dropped.
 * Route keys (mod.L.<target>) are the exception: one missing on a side counts as amount 0, so a route
 * fades in (only in b) or out (only in a, kept in out down to 0) over the glide instead of jumping. */
void rc_valueset_lerp(const rc_valueset *a, const rc_valueset *b, float t, rc_valueset *out);
/* 1 if any key of `preset` differs from `cur` by more than eps (absolute, per component);
 * a key absent from `cur` counts as differing. Keys only in `cur` are ignored. Route keys (mod.L.<target>)
 * absent on either side count as amount 0 there: a route added to or dropped from `cur` is an edit. */
int rc_valueset_differs(const rc_valueset *preset, const rc_valueset *cur, float eps);
/* 1 if `key` is a route key "mod.<source>.<target>" with a non-empty target, source 1-4 (the LFOs) or
 * low|mid|high|flow (audio): *lfo = the source index 0..7 (RC_MOD_SOURCES order), *target points into key.
 * 0 otherwise (outputs untouched). */
int rc_mod_key_parse(const char *key, int *lfo, const char **target);
/* the <source> part of a route key for source index 0..7 ("1".."4", "low", "mid", "high", "flow"), or NULL */
const char *rc_mod_source_key(int src);
/* bitmask over rc_control_id: bit set if `code` references that core control as a whole-word
 * identifier outside comments. */
unsigned rc_core_usage(const char *code);
/* name -> safe file stem: [a-z0-9-] only, lowercased, runs of other chars become one '-',
 * max 48, never empty ("preset"). */
void rc_preset_slug(const char *name, char *out, size_t outn);
