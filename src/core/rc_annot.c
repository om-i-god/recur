#include "rc_annot.h"
#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *const builtins[] = {
	"zoom", "rotate", "decay", "hueShift", "saturation", "inputMix", "brightness",
	"macro1", "macro2", "macro3", "macro4", "macro5", "macro6", "macro7", "macro8",
	"iTime", "iDelta", "iHuePhase", "iResolution", "iFrame", "iLevel", "iBass", "iMid", "iHigh", "iOnset",
	"iKick", "iSnare", "iHat", "iFlow", "iAudio",
	"lfo1", "lfo2", "lfo3", "lfo4", "ViewProj", "prevTex", "genTex", "inputTex",
	"iStep", "iSeed",
	"rcAlpha", "rcAlphaThreshold", "rcAlphaSoftness", "rcHueKick",
	/* prelude helpers, stage samplers and types (input/output: the names patch authors write) */
	"prev", "gen", "input", "output", "rc_input", "rc_output", "rot", "hsv2rgb", "rgb2hsv", "hue_rotate",
	"noise", "palette", "luma", "rc_mod", "rc_hash", "rcSampler", "VSDefault", "VertData", NULL};

int rc_is_builtin_name(const char *name)
{
	for (int i = 0; builtins[i]; i++)
		if (strcmp(builtins[i], name) == 0)
			return 1;
	return 0;
}

static int fail(rc_uniform_list *out, int line, const char *msg)
{
	snprintf(out->error, sizeof out->error, "line %d: %s", line, msg);
	return -1;
}

static const char *skip_ws(const char *p)
{
	while (*p == ' ' || *p == '\t' || *p == '\r')
		p++;
	return p;
}

static int is_ident(char c) { return isalnum((unsigned char)c) || c == '_'; }

/* Reads an identifier at *p into dst (cap bytes). Returns length (0 if none, -1 if too long). */
static int read_ident(const char **p, char *dst, size_t cap)
{
	const char *s = *p;
	size_t n = 0;
	while (is_ident(s[n]))
		n++;
	if (n >= cap)
		return -1;
	memcpy(dst, s, n);
	dst[n] = 0;
	*p = s + n;
	return (int)n;
}

static int read_float(const char **p, float *v)
{
	char *end;
	*p = skip_ws(*p);
	float f = strtof(*p, &end);
	if (end == *p)
		return 0;
	*v = f;
	*p = end;
	return 1;
}

typedef struct {
	int has_range, has_color, has_toggle, has_int, has_step, has_label, has_group;
	float rmin, rmax, step;
	int macro; /* -1 = invalid */
	char label[48], group[32];
} annots;

/* Copies the trimmed text in [s, e) of a comment into dst. */
static void copy_trim(char *dst, size_t cap, const char *s, const char *e)
{
	while (s < e && isspace((unsigned char)*s))
		s++;
	while (e > s && isspace((unsigned char)e[-1]))
		e--;
	size_t n = (size_t)(e - s);
	if (n >= cap)
		n = cap - 1;
	memcpy(dst, s, n);
	dst[n] = 0;
}

/* Parses "@word args..." sequences out of a // comment body. Returns 0 or -1 with *msg. */
static int parse_comment(const char *c, annots *a, const char **msg)
{
	memset(a, 0, sizeof *a);
	while ((c = strchr(c, '@')) != NULL) {
		c++;
		char key[16];
		if (read_ident(&c, key, sizeof key) <= 0)
			continue;
		if (!strcmp(key, "range")) {
			if (!read_float(&c, &a->rmin) || !read_float(&c, &a->rmax)) {
				*msg = "@range needs two numbers";
				return -1;
			}
			if (a->rmax <= a->rmin) {
				*msg = "@range min must be below max";
				return -1;
			}
			a->has_range = 1;
		} else if (!strcmp(key, "step")) {
			if (!read_float(&c, &a->step) || a->step <= 0) {
				*msg = "@step needs a positive number";
				return -1;
			}
			a->has_step = 1;
		} else if (!strcmp(key, "macro")) {
			float m;
			a->macro = read_float(&c, &m) && m >= 1 && m <= 8 && m == floorf(m) ? (int)m : -1;
		} else if (!strcmp(key, "label")) {
			c = skip_ws(c);
			if (*c != '"') {
				*msg = "@label needs a quoted string";
				return -1;
			}
			const char *e = strchr(c + 1, '"');
			if (!e) {
				*msg = "unterminated @label string";
				return -1;
			}
			copy_trim(a->label, sizeof a->label, c + 1, e);
			a->has_label = 1;
			c = e + 1;
		} else if (!strcmp(key, "group")) {
			const char *e = strchr(c, '@');
			if (!e)
				e = c + strlen(c);
			copy_trim(a->group, sizeof a->group, c, e);
			a->has_group = a->group[0] != 0;
			c = e;
		} else if (!strcmp(key, "color")) {
			a->has_color = 1;
		} else if (!strcmp(key, "toggle")) {
			a->has_toggle = 1;
		} else if (!strcmp(key, "int")) {
			a->has_int = 1;
		}
	}
	return 0;
}

static int parse_decl(const char *p, int line, const annots *a, const char *group, rc_uniform_list *out)
{
	char type[16], name[64];
	rc_uniform u;
	memset(&u, 0, sizeof u);
	u.line = line;
	p = skip_ws(p);
	if (read_ident(&p, type, sizeof type) <= 0)
		return fail(out, line, "unsupported uniform type");
	p = skip_ws(p);
	int nl = read_ident(&p, name, sizeof name);
	if (nl <= 0 || (size_t)nl >= sizeof u.name)
		return fail(out, line, nl < 0 || nl >= (int)sizeof u.name ? "uniform name too long" : "missing uniform name");

	int is_vec3 = 0;
	if (!strcmp(type, "float"))
		u.type = RC_U_FLOAT;
	else if (!strcmp(type, "int"))
		u.type = RC_U_INT;
	else if (!strcmp(type, "bool"))
		u.type = RC_U_BOOL;
	else if (!strcmp(type, "vec3"))
		is_vec3 = 1;
	else
		return fail(out, line, "unsupported uniform type");
	if (is_vec3) {
		if (!a->has_color)
			return fail(out, line, "vec3 uniforms need @color");
		u.type = RC_U_COLOR;
	} else if (a->has_color) {
		return fail(out, line, "@color needs a vec3 uniform");
	}
	if (a->macro < 0)
		return fail(out, line, "@macro must be 1..8");
	strcpy(u.name, name);

	if (rc_is_builtin_name(name)) {
		char m[96];
		snprintf(m, sizeof m, "'%s' is a built-in", name);
		return fail(out, line, m);
	}
	for (int i = 0; i < out->count; i++)
		if (!strcmp(out->u[i].name, name)) {
			char m[96];
			snprintf(m, sizeof m, "duplicate uniform '%s'", name);
			return fail(out, line, m);
		}
	if (out->count >= RC_MAX_UNIFORMS)
		return fail(out, line, "too many uniforms (max 32)");

	/* defaults, then optional initializer */
	if (u.type == RC_U_COLOR)
		u.def[0] = u.def[1] = u.def[2] = 1;
	p = skip_ws(p);
	if (*p == '=') {
		p = skip_ws(p + 1);
		if (u.type == RC_U_COLOR) {
			if (strncmp(p, "vec3", 4) != 0)
				return fail(out, line, "vec3 initializer must be vec3(a, b, c)");
			p = skip_ws(p + 4);
			if (*p++ != '(')
				return fail(out, line, "vec3 initializer must be vec3(a, b, c)");
			for (int i = 0; i < 3; i++) {
				if (!read_float(&p, &u.def[i]))
					return fail(out, line, "vec3 initializer must be vec3(a, b, c)");
				p = skip_ws(p);
				if (i < 2 && *p++ != ',')
					return fail(out, line, "vec3 initializer must be vec3(a, b, c)");
			}
			if (*p != ')')
				return fail(out, line, "vec3 initializer must be vec3(a, b, c)");
		} else if (!strncmp(p, "true", 4) && !is_ident(p[4])) {
			u.def[0] = 1;
		} else if (!strncmp(p, "false", 5) && !is_ident(p[5])) {
			u.def[0] = 0;
		} else if (!read_float(&p, &u.def[0])) {
			return fail(out, line, "bad initializer");
		}
	}

	if (a->has_toggle && u.type == RC_U_FLOAT)
		u.type = RC_U_BOOL;
	if (a->has_int && u.type == RC_U_FLOAT)
		u.type = RC_U_INT;

	snprintf(u.label, sizeof u.label, "%s", a->has_label ? a->label : name);
	snprintf(u.group, sizeof u.group, "%s", group);
	u.macro = a->macro;

	if (a->has_range) {
		u.min = a->rmin;
		u.max = a->rmax;
	} else if (u.type == RC_U_INT) {
		u.min = 0;
		u.max = 10;
	} else if (u.type == RC_U_BOOL || u.type == RC_U_COLOR) {
		u.min = 0;
		u.max = 1;
	} else {
		u.min = fminf(0, 2 * u.def[0]);
		u.max = fmaxf(1, 2 * u.def[0]);
	}
	if (a->has_step)
		u.step = a->step;
	else if (u.type == RC_U_INT || u.type == RC_U_BOOL)
		u.step = 1;
	else
		u.step = (u.max - u.min) / 1000.0f;

	out->u[out->count++] = u;
	return 0;
}

int rc_annot_parse(const char *code, rc_uniform_list *out)
{
	char group[32] = "Patch";
	int in_block = 0, line = 0;
	memset(out, 0, sizeof *out);
	if (!code)
		return 0;

	while (*code) {
		const char *eol = strchr(code, '\n');
		size_t len = eol ? (size_t)(eol - code) : strlen(code);
		line++;

		/* split into code (block comments blanked) and trailing // comment */
		char *cs = malloc(len + 1);
		const char *comment = NULL;
		size_t n = 0;
		for (size_t i = 0; i < len; i++) {
			if (in_block) {
				if (code[i] == '*' && i + 1 < len && code[i + 1] == '/') {
					in_block = 0;
					i++;
					cs[n++] = ' ';
				}
			} else if (code[i] == '/' && i + 1 < len && code[i + 1] == '*') {
				in_block = 1;
				i++;
			} else if (code[i] == '/' && i + 1 < len && code[i + 1] == '/') {
				comment = code + i + 2;
				break;
			} else {
				cs[n++] = code[i];
			}
		}
		cs[n] = 0;
		char cbuf[512];
		annots a;
		memset(&a, 0, sizeof a);
		const char *msg = NULL;
		const char *cp = NULL; /* comment text to parse for annotations, if this line takes any */
		const char *p = skip_ws(cs);
		int is_decl = !strncmp(p, "uniform", 7) && (p[7] == ' ' || p[7] == '\t');
		if (comment && (is_decl || (!*p && !strncmp(skip_ws(comment), "@group", 6)))) {
			size_t cl = len - (size_t)(comment - code);
			if (cl >= sizeof cbuf)
				cl = sizeof cbuf - 1;
			memcpy(cbuf, comment, cl);
			cbuf[cl] = 0;
			cp = cbuf;
		}
		if (cp && parse_comment(cp, &a, &msg) != 0) {
			free(cs);
			return fail(out, line, msg);
		}
		if (!*p) {
			if (a.has_group)
				snprintf(group, sizeof group, "%s", a.group);
		} else if (is_decl) {
			if (parse_decl(p + 7, line, &a, a.has_group ? a.group : group, out) != 0) {
				free(cs);
				return -1;
			}
		}
		free(cs);
		if (!eol)
			break;
		code = eol + 1;
	}
	return 0;
}
