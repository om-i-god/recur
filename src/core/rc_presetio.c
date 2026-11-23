#include "core/rc_presetio.h"
#include "core/rc_str.h"
#include <float.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
	const char *s, *p;
	char *err;
	size_t errn;
	int failed;
} jp;

static int jfail(jp *j, const char *msg)
{
	if (!j->failed) {
		int line = 1;
		for (const char *q = j->s; q < j->p && *q; q++)
			line += *q == '\n';
		if (j->err && j->errn)
			snprintf(j->err, j->errn, "line %d: %s", line, msg);
		j->failed = 1;
	}
	return -1;
}

static void ws(jp *j)
{
	while (*j->p == ' ' || *j->p == '\t' || *j->p == '\n' || *j->p == '\r')
		j->p++;
}

static int lit(jp *j, char c)
{
	ws(j);
	if (*j->p != c)
		return 0;
	j->p++;
	return 1;
}

static int hex4(const char *p, unsigned *out)
{
	unsigned v = 0;
	for (int i = 0; i < 4; i++) {
		char c = p[i];
		v <<= 4;
		if (c >= '0' && c <= '9')
			v |= (unsigned)(c - '0');
		else if (c >= 'a' && c <= 'f')
			v |= (unsigned)(c - 'a' + 10);
		else if (c >= 'A' && c <= 'F')
			v |= (unsigned)(c - 'A' + 10);
		else
			return 0;
	}
	*out = v;
	return 1;
}

static void put_utf8(rc_buf *b, unsigned cp)
{
	char u[5] = {0};
	if (cp < 0x80) {
		u[0] = (char)cp;
	} else if (cp < 0x800) {
		u[0] = (char)(0xC0 | (cp >> 6));
		u[1] = (char)(0x80 | (cp & 0x3F));
	} else if (cp < 0x10000) {
		u[0] = (char)(0xE0 | (cp >> 12));
		u[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
		u[2] = (char)(0x80 | (cp & 0x3F));
	} else {
		u[0] = (char)(0xF0 | (cp >> 18));
		u[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
		u[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
		u[3] = (char)(0x80 | (cp & 0x3F));
	}
	rc_buf_append(b, u);
}

/* a JSON string; *out malloc'd (NULL to skip) */
static int jstring(jp *j, char **out)
{
	if (!lit(j, '"'))
		return jfail(j, "expected a string");
	rc_buf b;
	rc_buf_init(&b);
	char one[2] = {0};
	for (;;) {
		char c = *j->p;
		if (!c || c == '\n') {
			rc_buf_free(&b);
			return jfail(j, "unterminated string");
		}
		j->p++;
		if (c == '"')
			break;
		if (c != '\\') {
			one[0] = c;
			rc_buf_append(&b, one);
			continue;
		}
		c = *j->p;
		if (!c) { /* a backslash ending the text: never step past the terminator */
			rc_buf_free(&b);
			return jfail(j, "unterminated string");
		}
		j->p++;
		switch (c) {
		case '"': rc_buf_append(&b, "\""); break;
		case '\\': rc_buf_append(&b, "\\"); break;
		case '/': rc_buf_append(&b, "/"); break;
		case 'b': rc_buf_append(&b, "\b"); break;
		case 'f': rc_buf_append(&b, "\f"); break;
		case 'n': rc_buf_append(&b, "\n"); break;
		case 'r': rc_buf_append(&b, "\r"); break;
		case 't': rc_buf_append(&b, "\t"); break;
		case 'u': {
			unsigned cp, lo;
			if (!hex4(j->p, &cp)) {
				rc_buf_free(&b);
				return jfail(j, "bad \\u escape");
			}
			j->p += 4;
			if (cp >= 0xD800 && cp < 0xDC00 && j->p[0] == '\\' && j->p[1] == 'u' && hex4(j->p + 2, &lo) &&
			    lo >= 0xDC00 && lo < 0xE000) {
				cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
				j->p += 6;
			} else if (cp >= 0xD800 && cp < 0xE000) {
				cp = 0xFFFD;
			}
			if (cp == 0)
				cp = 0xFFFD; /* no NULs inside C strings */
			put_utf8(&b, cp);
			break;
		}
		default: rc_buf_free(&b); return jfail(j, "bad escape");
		}
	}
	if (out)
		*out = rc_buf_take(&b);
	rc_buf_free(&b);
	return 0;
}

/* a JSON number, parsed without the C locale (strtod would read "1,5" under a comma locale) */
static int jnumber(jp *j, double *out)
{
	ws(j);
	const char *p = j->p;
	double sign = 1.0, v = 0.0;
	if (*p == '-') {
		sign = -1.0;
		p++;
	}
	if (*p < '0' || *p > '9')
		return jfail(j, "expected a number");
	while (*p >= '0' && *p <= '9')
		v = v * 10.0 + (*p++ - '0');
	if (*p == '.') {
		p++;
		if (*p < '0' || *p > '9')
			return jfail(j, "bad number");
		double scale = 0.1;
		while (*p >= '0' && *p <= '9') {
			v += (*p++ - '0') * scale;
			scale *= 0.1;
		}
	}
	if (*p == 'e' || *p == 'E') {
		p++;
		int es = 1, e = 0;
		if (*p == '+' || *p == '-')
			es = *p++ == '-' ? -1 : 1;
		if (*p < '0' || *p > '9')
			return jfail(j, "bad exponent");
		while (*p >= '0' && *p <= '9' && e < 400)
			e = e * 10 + (*p++ - '0');
		while (*p >= '0' && *p <= '9')
			p++;
		double m = 1.0;
		for (int i = 0; i < e; i++)
			m *= 10.0;
		if (v != 0.0) /* 0e999 is 0, not 0 * inf */
			v = es > 0 ? v * m : v / m;
	}
	if (!isfinite(v))
		return jfail(j, "number out of range");
	j->p = p;
	*out = sign * v;
	return 0;
}

static int jword(jp *j, const char *w)
{
	ws(j);
	size_t n = strlen(w);
	if (strncmp(j->p, w, n) != 0)
		return 0;
	j->p += n;
	return 1;
}

static int jskip(jp *j, int depth)
{
	ws(j);
	if (depth > 32)
		return jfail(j, "nested too deeply");
	char c = *j->p;
	if (c == '"')
		return jstring(j, NULL);
	if (c == '{' || c == '[') {
		char close = c == '{' ? '}' : ']';
		j->p++;
		if (lit(j, close))
			return 0;
		do {
			if (c == '{') {
				if (jstring(j, NULL) || (!lit(j, ':') && jfail(j, "expected ':'")))
					return -1;
			}
			if (jskip(j, depth + 1))
				return -1;
		} while (lit(j, ','));
		return lit(j, close) ? 0 : jfail(j, c == '{' ? "expected ',' or '}'" : "expected ',' or ']'");
	}
	if (jword(j, "true") || jword(j, "false") || jword(j, "null"))
		return 0;
	double d;
	return jnumber(j, &d);
}

static int jvalues(jp *j, rc_valueset *vs)
{
	if (!lit(j, '{'))
		return jfail(j, "`values` must be an object");
	if (lit(j, '}'))
		return 0;
	do {
		char *key = NULL;
		if (jstring(j, &key))
			return -1;
		if (!lit(j, ':')) {
			free(key);
			return jfail(j, "expected ':'");
		}
		ws(j);
		float v[3] = {0, 0, 0};
		int n = 1;
		double d;
		if (jword(j, "true")) {
			v[0] = 1.0f;
		} else if (jword(j, "false")) {
			v[0] = 0.0f;
		} else if (lit(j, '[')) {
			n = 0;
			do {
				if (n == 3 || jnumber(j, &d) || fabs(d) > FLT_MAX) {
					free(key);
					return jfail(j, "a colour is [r, g, b]");
				}
				v[n++] = (float)d;
			} while (lit(j, ','));
			if (!lit(j, ']') || n != 3) {
				free(key);
				return jfail(j, "a colour is [r, g, b]");
			}
		} else if (*j->p == '-' || (*j->p >= '0' && *j->p <= '9')) {
			if (jnumber(j, &d)) {
				free(key);
				return -1;
			}
			if (fabs(d) > FLT_MAX) {
				free(key);
				return jfail(j, "number out of range");
			}
			v[0] = (float)d;
		} else {
			free(key);
			return jfail(j, "a value is a number, true/false or [r, g, b]");
		}
		rc_valueset_set(vs, key, n, v, RC_LERP_FLOAT);
		free(key);
	} while (lit(j, ','));
	return lit(j, '}') ? 0 : jfail(j, "expected ',' or '}'");
}

void rc_preset_doc_free(rc_preset_doc *d)
{
	if (!d)
		return;
	free(d->name);
	free(d->patch);
	free(d->code);
	rc_valueset_free(&d->values);
	memset(d, 0, sizeof(*d));
}

int rc_preset_parse(const char *json, rc_preset_doc *out, char *err, size_t errn)
{
	jp j = {json ? json : "", json ? json : "", err, errn, 0};
	memset(out, 0, sizeof(*out));
	if (err && errn)
		err[0] = 0;
	if (!strncmp(j.p, "\xEF\xBB\xBF", 3)) /* a BOM */
		j.p += 3;
	int r = 0;
	if (!lit(&j, '{')) {
		r = jfail(&j, "a preset is a JSON object");
	} else if (!lit(&j, '}')) {
		do {
			char *key = NULL;
			if (jstring(&j, &key) || (!lit(&j, ':') && jfail(&j, "expected ':'"))) {
				free(key);
				r = -1;
				break;
			}
			char **dst = !strcmp(key, "name") ? &out->name : !strcmp(key, "patch") ? &out->patch
								      : !strcmp(key, "code") ? &out->code : NULL;
			if (dst) {
				free(*dst);
				*dst = NULL;
				r = jstring(&j, dst);
			} else if (!strcmp(key, "values")) {
				rc_valueset_free(&out->values);
				r = jvalues(&j, &out->values);
			} else {
				r = jskip(&j, 0);
			}
			free(key);
		} while (!r && lit(&j, ','));
		if (!r && !lit(&j, '}'))
			r = jfail(&j, "expected ',' or '}'");
	}
	ws(&j);
	if (!r && *j.p)
		r = jfail(&j, "text after the preset object");
	if (!r && (!out->name || !*out->name))
		r = jfail(&j, "the preset has no `name`");
	if (!r && (!out->patch || !*out->patch))
		r = jfail(&j, "the preset has no `patch`");
	if (r)
		rc_preset_doc_free(out);
	return r ? -1 : 0;
}

static void put_str(rc_buf *b, const char *s)
{
	rc_buf_append(b, "\"");
	char tmp[8] = {0};
	for (const unsigned char *p = (const unsigned char *)(s ? s : ""); *p; p++) {
		switch (*p) {
		case '"': rc_buf_append(b, "\\\""); break;
		case '\\': rc_buf_append(b, "\\\\"); break;
		case '\n': rc_buf_append(b, "\\n"); break;
		case '\r': rc_buf_append(b, "\\r"); break;
		case '\t': rc_buf_append(b, "\\t"); break;
		default:
			if (*p < 0x20) {
				snprintf(tmp, sizeof(tmp), "\\u%04x", *p);
			} else {
				tmp[0] = (char)*p;
				tmp[1] = 0;
			}
			rc_buf_append(b, tmp);
		}
	}
	rc_buf_append(b, "\"");
}

/* shortest round-tripping float text, '.' whatever the locale */
static void put_num(rc_buf *b, float v)
{
	char t[48];
	for (int prec = 6; prec <= 9; prec++) {
		snprintf(t, sizeof(t), "%.*g", prec, (double)v);
		for (char *c = t; *c; c++)
			if (*c == ',')
				*c = '.';
		jp j = {t, t, NULL, 0, 0};
		double d;
		if (!jnumber(&j, &d) && (float)d == v)
			break;
	}
	rc_buf_append(b, t);
}

char *rc_preset_write(const rc_preset_doc *d)
{
	rc_buf b;
	rc_buf_init(&b);
	rc_buf_append(&b, "{\n  \"name\": ");
	put_str(&b, d->name);
	rc_buf_append(&b, ",\n  \"patch\": ");
	put_str(&b, d->patch);
	rc_buf_append(&b, ",\n  \"values\": {");
	for (size_t i = 0; i < d->values.count; i++) {
		const rc_value *v = &d->values.items[i];
		rc_buf_append(&b, i ? ",\n    " : "\n    ");
		put_str(&b, v->key);
		rc_buf_append(&b, ": ");
		if (v->n == 3) {
			rc_buf_append(&b, "[");
			for (int c = 0; c < 3; c++) {
				if (c)
					rc_buf_append(&b, ", ");
				put_num(&b, v->v[c]);
			}
			rc_buf_append(&b, "]");
		} else {
			put_num(&b, v->v[0]);
		}
	}
	rc_buf_append(&b, d->values.count ? "\n  }" : "}");
	if (d->code) {
		rc_buf_append(&b, ",\n  \"code\": ");
		put_str(&b, d->code);
	}
	rc_buf_append(&b, "\n}\n");
	return rc_buf_take(&b);
}
