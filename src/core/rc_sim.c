/* rc_sim: parses @state / @step / @scatter declarations. See rc_sim.h. */
#include "rc_sim.h"
#include "rc_annot.h"
#include <ctype.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int fail(rc_sim_decl *out, int line, const char *fmt, ...)
{
	char m[200];
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(m, sizeof m, fmt, ap);
	va_end(ap);
	snprintf(out->error, sizeof out->error, "line %d: %s", line, m);
	return -1;
}

static int is_ident(char c) { return isalnum((unsigned char)c) || c == '_'; }

static const char *skip_ws(const char *p)
{
	while (*p == ' ' || *p == '\t' || *p == '\r')
		p++;
	return p;
}

/* reads a whitespace-separated word into dst; returns its length (0 at end of line) */
static size_t word(const char **p, char *dst, size_t cap)
{
	const char *s = skip_ws(*p);
	size_t n = 0;
	while (s[n] && s[n] != ' ' && s[n] != '\t' && s[n] != '\r')
		n++;
	size_t m = n < cap - 1 ? n : cap - 1;
	memcpy(dst, s, m);
	dst[m] = 0;
	*p = s + n;
	return n;
}

static int valid_name(const char *s)
{
	if (!*s || isdigit((unsigned char)*s))
		return 0;
	for (const char *p = s; *p; p++)
		if (!is_ident(*p))
			return 0;
	return 1;
}

/* names a state may not take: the prelude's, the effect language's types and keywords, the generator's */
static int reserved(const char *s)
{
	static const char *const kw[] = {"float", "float2", "float3", "float4", "int", "int2", "int3", "int4",
		"uint", "bool", "half", "vec2", "vec3", "vec4", "mat2", "mat3", "mat4", "texture", "texture2d",
		"sampler", "sampler_state", "uniform", "in", "out", "inout", "return", "if", "else", "for", "while",
		"do", "break", "continue", "struct", "const", "static", "technique", "pass", "true", "false",
		"Splat", "main", "generate", "feedback", "iStep", "iSeed",
		/* HLSL (D3D11) keywords and GLSL built-ins that compile on one backend only */
		"point", "line", "lineadj", "triangle", "triangleadj", "sample", "linear", "centroid",
		"nointerpolation", "noperspective", "precise", "shared", "groupshared", "register", "packoffset",
		"discard", "switch", "case", "default", "matrix", "vector", "string", "double", "dword",
		"input", "output", "texture2D", "mix", "fract", "mod", "frac", "lerp", "lowp", "mediump",
		"highp", "precision", "attribute", "varying", "layout", "flat", "smooth", NULL};
	if (rc_is_builtin_name(s) || !strncmp(s, "rc", 2) || !strncmp(s, "PS", 2) || !strncmp(s, "VS", 2))
		return 1;
	for (int i = 0; kw[i]; i++)
		if (!strcmp(kw[i], s))
			return 1;
	return 0;
}

static int find_state(const rc_sim_decl *d, const char *name)
{
	for (int i = 0; i < d->nstates; i++)
		if (!strcmp(d->s[i].name, name))
			return i;
	return -1;
}

/* 1 when `code` (outside comments) defines `<type> <fn> (` for one of the types */
static int defines(const char *code, const char *const *types, const char *fn)
{
	size_t fl = strlen(fn);
	for (const char *p = code; *p;) {
		if (p[0] == '/' && p[1] == '/') {
			while (*p && *p != '\n')
				p++;
		} else if (p[0] == '/' && p[1] == '*') {
			p += 2;
			while (*p && !(p[0] == '*' && p[1] == '/'))
				p++;
			if (*p)
				p += 2;
		} else if (is_ident(*p)) {
			const char *w = p;
			while (is_ident(*p))
				p++;
			size_t n = (size_t)(p - w);
			for (int t = 0; types[t]; t++) {
				if (n != strlen(types[t]) || memcmp(w, types[t], n))
					continue;
				const char *q = p;
				while (*q == ' ' || *q == '\t' || *q == '\r' || *q == '\n')
					q++;
				if (strncmp(q, fn, fl) || is_ident(q[fl]))
					continue;
				q += fl;
				while (*q == ' ' || *q == '\t' || *q == '\r' || *q == '\n')
					q++;
				if (*q == '(')
					return 1;
			}
		} else {
			p++;
		}
	}
	return 0;
}

typedef struct {
	char fn[32], src[32], dst[32];
	int line;
} pending;

static int parse_state(rc_sim_decl *out, const char *p, int line)
{
	char name[64], size[64], w[64];
	if (!word(&p, name, sizeof name) || !word(&p, size, sizeof size))
		return fail(out, line, "@state <name> <size> [full] [wrap]: give a name and a size (0.25..1 or WxH)");
	if (!valid_name(name) || strlen(name) > 24)
		return fail(out, line, "'%s' is not a usable state name (letters, digits, _; up to 24)", name);
	if (reserved(name))
		return fail(out, line, "'%s' is a built-in", name);
	if (find_state(out, name) >= 0)
		return fail(out, line, "duplicate state '%s'", name);
	if (out->nstates >= RC_SIM_MAX_STATES)
		return fail(out, line, "too many states (at most 4)");
	rc_sim_state s;
	memset(&s, 0, sizeof s);
	snprintf(s.name, sizeof s.name, "%s", name);
	s.line = line;
	char *e;
	if (strchr(size, 'x')) {
		long a = strtol(size, &e, 10);
		long b = *e == 'x' ? strtol(e + 1, &e, 10) : 0;
		if (*e || a < 1 || b < 1 || a > RC_SIM_MAX_FIXED || b > RC_SIM_MAX_FIXED)
			return fail(out, line, "a fixed size is WxH with each side 1..1024 (got '%s')", size);
		s.fixed_w = (int)a;
		s.fixed_h = (int)b;
	} else {
		float v = strtof(size, &e);
		if (e == size || *e || v < 0.25f || v > 1.0f)
			return fail(out, line, "a scaled size is 0.25..1 of the output (got '%s')", size);
		s.scale = v;
	}
	while (word(&p, w, sizeof w)) {
		if (!strcmp(w, "full"))
			s.full = 1;
		else if (!strcmp(w, "half"))
			s.full = 0;
		else if (!strcmp(w, "wrap"))
			s.wrap = 1;
		else if (!strcmp(w, "clamp"))
			s.wrap = 0;
		else
			return fail(out, line, "unknown word '%s' (a state takes full, half, wrap or clamp)", w);
	}
	out->s[out->nstates++] = s;
	return 0;
}

/* @step fn -> dst [xN]  |  @scatter fn src -> dst [accumulate] */
static int parse_step(rc_sim_decl *out, pending *pd, const char *p, int line, int scatter)
{
	const char *usage = scatter ? "@scatter <fn> <source> -> <target> [accumulate]" : "@step <fn> -> <state> [xN]";
	char fn[64], src[64] = "", arrow[64], dst[64], w[64];
	if (!word(&p, fn, sizeof fn) || (scatter && !word(&p, src, sizeof src)) || !word(&p, arrow, sizeof arrow) ||
	    strcmp(arrow, "->") || !word(&p, dst, sizeof dst))
		return fail(out, line, "write it as %s", usage);
	if (!valid_name(fn) || strlen(fn) > 31)
		return fail(out, line, "'%s' is not a function name", fn);
	if (out->nsteps >= RC_SIM_MAX_STEPS)
		return fail(out, line, "too many steps (at most 12)");
	rc_sim_step st;
	memset(&st, 0, sizeof st);
	snprintf(st.fn, sizeof st.fn, "%s", fn);
	st.repeat = 1;
	st.scatter = scatter;
	st.source = -1;
	st.line = line;
	while (word(&p, w, sizeof w)) {
		if (!scatter && w[0] == 'x' && isdigit((unsigned char)w[1])) {
			char *e;
			long n = strtol(w + 1, &e, 10);
			if (*e || n < 1 || n > RC_SIM_MAX_DRAWS)
				return fail(out, line, "a repeat is x1..64 (got '%s')", w);
			st.repeat = (int)n;
		} else if (scatter && !strcmp(w, "accumulate")) {
			st.accumulate = 1;
		} else if (scatter && !strcmp(w, "clear")) {
			st.accumulate = 0;
		} else {
			return fail(out, line, "unknown word '%s' (write it as %s)", w, usage);
		}
	}
	pending *q = &pd[out->nsteps];
	snprintf(q->fn, sizeof q->fn, "%s", fn);
	snprintf(q->src, sizeof q->src, "%s", src);
	snprintf(q->dst, sizeof q->dst, "%s", dst);
	q->line = line;
	out->st[out->nsteps++] = st;
	return 0;
}

int rc_sim_parse(const char *code, rc_sim_decl *out)
{
	memset(out, 0, sizeof *out);
	if (!code)
		return 0;
	pending pd[RC_SIM_MAX_STEPS];
	int in_block = 0, line = 0;
	for (const char *ln = code; *ln;) {
		const char *eol = strchr(ln, '\n');
		size_t len = eol ? (size_t)(eol - ln) : strlen(ln);
		line++;
		/* a declaration is a line holding only a // comment that starts with @state/@step/@scatter */
		const char *comment = NULL;
		int code_seen = 0;
		for (size_t i = 0; i < len; i++) {
			if (in_block) {
				if (ln[i] == '*' && i + 1 < len && ln[i + 1] == '/') {
					in_block = 0;
					i++;
				}
			} else if (ln[i] == '/' && i + 1 < len && ln[i + 1] == '*') {
				in_block = 1;
				code_seen = 1;
				i++;
			} else if (ln[i] == '/' && i + 1 < len && ln[i + 1] == '/') {
				comment = ln + i + 2;
				break;
			} else if (ln[i] != ' ' && ln[i] != '\t' && ln[i] != '\r') {
				code_seen = 1;
			}
		}
		if (comment && !code_seen) {
			char text[512];
			size_t cl = len - (size_t)(comment - ln);
			cl = cl < sizeof text - 1 ? cl : sizeof text - 1;
			memcpy(text, comment, cl);
			text[cl] = 0;
			const char *p = skip_ws(text);
			int r = 0;
			if (!strncmp(p, "@state", 6) && !is_ident(p[6]))
				r = parse_state(out, p + 6, line);
			else if (!strncmp(p, "@step", 5) && !is_ident(p[5]))
				r = parse_step(out, pd, p + 5, line, 0);
			else if (!strncmp(p, "@scatter", 8) && !is_ident(p[8]))
				r = parse_step(out, pd, p + 8, line, 1);
			if (r)
				return -1;
		}
		if (!eol)
			break;
		ln = eol + 1;
	}

	/* resolve names, now that every state is known */
	static const char *const gather_types[] = {"vec4", "float4", NULL};
	static const char *const splat_types[] = {"Splat", NULL};
	int draws = 0;
	for (int i = 0; i < out->nsteps; i++) {
		rc_sim_step *st = &out->st[i];
		st->target = find_state(out, pd[i].dst);
		if (st->target < 0)
			return fail(out, st->line, "unknown state '%s'", pd[i].dst);
		if (st->scatter) {
			st->source = find_state(out, pd[i].src);
			if (st->source < 0)
				return fail(out, st->line, "unknown state '%s'", pd[i].src);
			if (st->source == st->target)
				return fail(out, st->line, "a scatter's source and target must be different states");
		}
		if (!defines(code, st->scatter ? splat_types : gather_types, st->fn))
			return fail(out, st->line, st->scatter ? "define the scatter function: Splat %s(vec2 uv)"
							       : "define the step function: vec4 %s(vec2 uv)",
				    st->fn);
		draws += st->repeat;
		if (draws > RC_SIM_MAX_DRAWS)
			return fail(out, st->line, "too many draws per tick: at most 64 draws, repeats included");
	}
	for (int i = 0; i < out->nstates; i++) {
		int written = 0;
		for (int k = 0; k < out->nsteps; k++)
			written |= out->st[k].target == i;
		if (!written)
			return fail(out, out->s[i].line, "no step writes '%s'", out->s[i].name);
	}
	if (out->nsteps && !out->nstates)
		return fail(out, out->st[0].line, "declare a state first");
	return 0;
}

int rc_sim_draws(const rc_sim_decl *d)
{
	int n = 0;
	for (int i = 0; i < d->nsteps; i++)
		n += d->st[i].repeat;
	return n;
}

void rc_sim_state_size(const rc_sim_state *s, int w, int h, int *sw, int *sh)
{
	if (s->fixed_w) {
		*sw = s->fixed_w;
		*sh = s->fixed_h;
		return;
	}
	int a = (int)((float)w * s->scale + 0.5f), b = (int)((float)h * s->scale + 0.5f);
	*sw = a < 1 ? 1 : a;
	*sh = b < 1 ? 1 : b;
}

void rc_sim_emit_states(const rc_sim_decl *d, rc_buf *b)
{
	if (!d || !d->nstates)
		return;
	int wrap = 0, scatter = 0;
	for (int i = 0; i < d->nstates; i++)
		wrap |= d->s[i].wrap;
	for (int i = 0; i < d->nsteps; i++)
		scatter |= d->st[i].scatter;
	rc_buf_append(b, "// simulation state, from the patch's @state lines\n");
	if (wrap)
		rc_buf_append(b, "sampler_state rcSimWrap {\n\tFilter    = Linear;\n\tAddressU  = Wrap;\n\tAddressV  = Wrap;\n};\n");
	for (int i = 0; i < d->nstates; i++) {
		const rc_sim_state *s = &d->s[i];
		const char *n = s->name;
		rc_buf_printf(b, "uniform texture2d rcState%d;\nuniform float2 %sSize;\nuniform float2 %sTexel;\n", i, n, n);
		rc_buf_printf(b, "float4 %s(float2 uv) { return rcState%d.SampleLevel(%s, uv, 0.0); }\n", n, i,
			      s->wrap ? "rcSimWrap" : "rcSampler");
		if (s->wrap)
			rc_buf_printf(b, "float4 %sAt(float2 px) { return rcState%d.Load(int3(int2(rc_mod(floor(px), %sSize)), 0)); }\n",
				      n, i, n);
		else
			rc_buf_printf(b,
				      "float4 %sAt(float2 px) { return rcState%d.Load(int3(int2(clamp(floor(px), float2(0.0, 0.0), %sSize - 1.0)), 0)); }\n",
				      n, i, n);
	}
	if (scatter)
		rc_buf_append(b, "struct Splat {\n\tfloat2 pos;\n\tfloat4 color;\n};\n");
	/* agent tables (scatter sources): <name>Rebin hands agents that moved on to the texel they are now in */
	for (int i = 0; i < d->nstates; i++) {
		int source = 0;
		for (int k = 0; k < d->nsteps; k++)
			source |= d->st[k].scatter && d->st[k].source == i;
		if (!source)
			continue;
		const char *n = d->s[i].name;
		rc_buf_printf(b, "float4 %sRebin(float2 uv)\n{\n", n);
		rc_buf_printf(b, "\tfloat2 rcBin = floor(uv * %sSize);\n", n);
		/* own texel first, then the 8 around it from a start that changes per texel and tick, so no direction
		 * always wins a collision (a fixed order combs a colony into lanes) */
		rc_buf_append(b, "\tfloat rcStart = floor(frac(sin(dot(rcBin + frac(iTime * 7.31), float2(12.9898, 78.233))) * 43758.5453) * 8.0);\n");
		rc_buf_append(b, "\tfor (int rcK = 0; rcK < 9; rcK++) {\n");
		rc_buf_append(b, "\t\tfloat rcJ8 = rc_mod(float(rcK) - 1.0 + rcStart, 8.0);\n");
		rc_buf_append(b, "\t\tfloat rcO = rcK == 0 ? 4.0 : (rcJ8 < 4.0 ? rcJ8 : rcJ8 + 1.0);\n");
		rc_buf_append(b, "\t\tfloat2 rcN = rcBin + float2(rc_mod(rcO, 3.0), floor(rcO / 3.0)) - 1.0;\n");
		rc_buf_printf(b, "\t\tfloat4 rcA = %sAt(rc_mod(rcN, %sSize));\n", n, n);
		rc_buf_printf(b, "\t\tfloat2 rcD = floor(frac(rcA.xy) * %sSize) - rcBin;\n", n);
		rc_buf_append(b, "\t\tif (rcA.w > 0.0 && abs(rcD.x) + abs(rcD.y) < 0.5)\n\t\t\treturn rcA;\n\t}\n");
		rc_buf_append(b, "\treturn float4(0.0, 0.0, 0.0, 0.0);\n}\n");
	}
}

void rc_sim_emit_steps(const rc_sim_decl *d, rc_buf *b)
{
	if (!d || !d->nstates)
		return;
	rc_buf_append(b, "\n// simulation steps, from the patch's @step / @scatter lines\n");
	for (int k = 0; k < d->nsteps; k++) {
		const rc_sim_step *st = &d->st[k];
		rc_buf_printf(b, "float4 PSStep%d(VertData v_in) : TARGET\n{\n", k);
		if (!st->scatter) {
			rc_buf_printf(b, "\treturn %s(v_in.uv);\n", st->fn);
		} else {
			/* each target texel sums the splats of the 3x3 agent bins around its own */
			const char *t = d->s[st->target].name, *a = d->s[st->source].name;
			rc_buf_printf(b, "\tfloat2 rcPx = floor(v_in.uv * %sSize);\n", t);
			rc_buf_printf(b, "\tfloat2 rcBin = floor(v_in.uv * %sSize);\n", a);
			if (st->accumulate)
				rc_buf_printf(b, "\tfloat4 rcSum = %sAt(rcPx);\n", t);
			else
				rc_buf_append(b, "\tfloat4 rcSum = float4(0.0, 0.0, 0.0, 0.0);\n");
			rc_buf_append(b, "\tfor (int rcJ = -1; rcJ <= 1; rcJ++) {\n\t\tfor (int rcI = -1; rcI <= 1; rcI++) {\n");
			rc_buf_printf(b, "\t\t\tfloat2 rcB = rc_mod(rcBin + float2(float(rcI), float(rcJ)), %sSize);\n", a);
			rc_buf_printf(b, "\t\t\tSplat rcS = %s((rcB + 0.5) * %sTexel);\n", st->fn, a);
			rc_buf_printf(b, "\t\t\tfloat2 rcD = floor(frac(rcS.pos) * %sSize) - rcPx;\n", t);
			rc_buf_append(b, "\t\t\tif (abs(rcD.x) + abs(rcD.y) < 0.5)\n\t\t\t\trcSum += rcS.color;\n\t\t}\n\t}\n");
			rc_buf_append(b, "\treturn rcSum;\n");
		}
		rc_buf_printf(b, "}\n\ntechnique Step%d\n{\n\tpass\n\t{\n\t\tvertex_shader = VSDefault(v_in);\n"
				 "\t\tpixel_shader  = PSStep%d(v_in);\n\t}\n}\n\n",
			      k, k);
	}
}
