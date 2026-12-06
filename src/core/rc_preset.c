#include "core/rc_preset.h"
#include "core/rc_controls.h"
#include <ctype.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

void rc_valueset_set(rc_valueset *s, const char *key, int n, const float *v, rc_lerp_kind kind)
{
	if (!s || !key || !v || strlen(key) >= sizeof s->items[0].key)
		return;
	if (n < 1) n = 1;
	if (n > 3) n = 3;
	rc_value *it = NULL;
	for (size_t i = 0; i < s->count; i++)
		if (strcmp(s->items[i].key, key) == 0) { it = &s->items[i]; break; }
	if (!it) {
		if (s->count == s->cap) {
			size_t nc = s->cap ? s->cap * 2 : 16;
			rc_value *p = realloc(s->items, nc * sizeof *p);
			if (!p) return;
			s->items = p;
			s->cap = nc;
		}
		it = &s->items[s->count++];
		memset(it, 0, sizeof *it);
		strncpy(it->key, key, sizeof it->key - 1);
	}
	it->n = n;
	it->kind = kind;
	for (int i = 0; i < 3; i++)
		it->v[i] = i < n ? v[i] : 0.0f;
}

const rc_value *rc_valueset_get(const rc_valueset *s, const char *key)
{
	if (!s || !key) return NULL;
	for (size_t i = 0; i < s->count; i++)
		if (strcmp(s->items[i].key, key) == 0) return &s->items[i];
	return NULL;
}

void rc_valueset_free(rc_valueset *s)
{
	if (!s) return;
	free(s->items);
	s->items = NULL;
	s->count = s->cap = 0;
}

static const char *const rc_mod_src_keys[8] = {"1", "2", "3", "4", "low", "mid", "high", "flow"};

const char *rc_mod_source_key(int src)
{
	return src >= 0 && src < 8 ? rc_mod_src_keys[src] : NULL;
}

int rc_mod_key_parse(const char *key, int *lfo, const char **target)
{
	if (!key || strncmp(key, "mod.", 4) != 0)
		return 0;
	for (int i = 0; i < 8; i++) {
		size_t n = strlen(rc_mod_src_keys[i]);
		if (strncmp(key + 4, rc_mod_src_keys[i], n) != 0 || key[4 + n] != '.' || !key[5 + n])
			continue;
		if (lfo)
			*lfo = i;
		if (target)
			*target = key + 5 + n;
		return 1;
	}
	return 0;
}

void rc_valueset_lerp(const rc_valueset *a, const rc_valueset *b, float t, rc_valueset *out)
{
	if (!out) return;
	rc_valueset tmp = {0};
	if (!b) {
		rc_valueset_free(out);
		return;
	}
	if (t < 0) t = 0;
	if (t > 1) t = 1;
	for (size_t i = 0; i < b->count; i++) {
		const rc_value *vb = &b->items[i];
		const rc_value *va = rc_valueset_get(a, vb->key);
		float r[3];
		if (!va && vb->n == 1 && rc_mod_key_parse(vb->key, NULL, NULL)) {
			/* a route only in b fades in from amount 0 */
			r[0] = vb->v[0] * t;
			r[1] = r[2] = 0.0f;
		} else if (!va || va->n != vb->n) {
			memcpy(r, vb->v, sizeof r);
		} else if (vb->kind == RC_LERP_STEP) {
			memcpy(r, t >= 0.5f ? vb->v : va->v, sizeof r);
		} else {
			for (int k = 0; k < 3; k++)
				r[k] = va->v[k] + (vb->v[k] - va->v[k]) * t;
		}
		rc_valueset_set(&tmp, vb->key, vb->n, r, vb->kind);
	}
	/* a route only in a fades out to amount 0 (and stays, at 0, so the glide's end reads as no route) */
	for (size_t i = 0; a && i < a->count; i++) {
		const rc_value *va = &a->items[i];
		if (va->n != 1 || !rc_mod_key_parse(va->key, NULL, NULL) || rc_valueset_get(b, va->key))
			continue;
		float r = va->v[0] * (1.0f - t);
		rc_valueset_set(&tmp, va->key, 1, &r, RC_LERP_FLOAT);
	}
	rc_valueset_free(out);
	*out = tmp;
}

int rc_valueset_differs(const rc_valueset *preset, const rc_valueset *cur, float eps)
{
	if (!preset) return 0;
	for (size_t i = 0; i < preset->count; i++) {
		const rc_value *p = &preset->items[i];
		const rc_value *c = rc_valueset_get(cur, p->key);
		if (!c && p->n == 1 && rc_mod_key_parse(p->key, NULL, NULL)) {
			/* no route in cur = amount 0 */
			if (fabsf(p->v[0]) > eps) return 1;
			continue;
		}
		if (!c || c->n != p->n) return 1;
		for (int k = 0; k < p->n; k++)
			if (fabsf(p->v[k] - c->v[k]) > eps) return 1;
	}
	/* a route only in cur (one the preset does not have) differs once it moves anything */
	for (size_t i = 0; cur && i < cur->count; i++) {
		const rc_value *c = &cur->items[i];
		if (c->n == 1 && rc_mod_key_parse(c->key, NULL, NULL) && !rc_valueset_get(preset, c->key) &&
		    fabsf(c->v[0]) > eps)
			return 1;
	}
	return 0;
}

static int ident_ch(int c) { return isalnum((unsigned char)c) || c == '_'; }

unsigned rc_core_usage(const char *code)
{
	unsigned mask = 0;
	if (!code) return 0;
	const char *p = code;
	while (*p) {
		if (p[0] == '/' && p[1] == '/') {
			while (*p && *p != '\n') p++;
		} else if (p[0] == '/' && p[1] == '*') {
			p += 2;
			while (*p && !(p[0] == '*' && p[1] == '/')) p++;
			if (*p) p += 2;
		} else if (ident_ch(*p)) {
			const char *s = p;
			while (ident_ch(*p)) p++;
			size_t len = (size_t)(p - s);
			if (!isdigit((unsigned char)*s)) {
				for (int i = 0; i < RC_C_COUNT; i++) {
					const rc_control_def *d = rc_control_def_get((rc_control_id)i);
					if (d && strlen(d->key) == len && memcmp(d->key, s, len) == 0)
						mask |= 1u << i;
				}
			}
		} else {
			p++;
		}
	}
	return mask;
}

void rc_preset_slug(const char *name, char *out, size_t outn)
{
	if (!out || outn == 0) return;
	char tmp[64];
	size_t n = 0;
	int pending = 0;
	for (const char *p = name ? name : ""; *p && n < 48; p++) {
		unsigned char c = (unsigned char)*p;
		if (c < 128 && isalnum(c)) {
			if (pending && n > 0) tmp[n++] = '-';
			pending = 0;
			if (n < 48) tmp[n++] = (char)tolower(c);
		} else {
			pending = 1;
		}
	}
	while (n > 0 && tmp[n - 1] == '-') n--;
	if (n == 0) { memcpy(tmp, "preset", 6); n = 6; }
	if (n > outn - 1) n = outn - 1;
	memcpy(out, tmp, n);
	out[n] = 0;
}
