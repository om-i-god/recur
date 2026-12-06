#include "rc_patch.h"
#include "rc_shim.h"
#include "rc_str.h"
#include <ctype.h>
#include <stdlib.h>
#include <string.h>

static int is_ident(char c) { return isalnum((unsigned char)c) || c == '_'; }

static const char *skip_ws(const char *p)
{
	while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n')
		p++;
	return p;
}

/* Scans shimmed code (outside comments) for `vec4|float4 <name> (` definitions. */
static void detect_stages(const char *s, rc_patch_info *info)
{
	for (const char *p = s; *p;) {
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
			int prev_ident = w > s && is_ident(w[-1]);
			if (!prev_ident && ((n == 4 && !memcmp(w, "vec4", 4)) || (n == 6 && !memcmp(w, "float4", 6)))) {
				const char *q = skip_ws(p);
				const char *nm = q;
				while (is_ident(*q))
					q++;
				size_t nn = (size_t)(q - nm);
				if (nn && *skip_ws(q) == '(') {
					if (nn == 8 && !memcmp(nm, "generate", 8))
						info->has_generate = 1;
					else if (nn == 8 && !memcmp(nm, "feedback", 8))
						info->has_feedback = 1;
					else if (nn == 9 && !memcmp(nm, "rc_output", 9))
						info->has_output = 1;
				}
			}
		} else {
			p++;
		}
	}
}

/* Appends s with every top-level ';' (outside comments, braces and parens) doubled. OBS's effect parser,
   on a malformed vector initializer such as `vec3 x = ;`, skips to the *next* top-level ';' before
   reporting; with none left it silently drops the rest of the effect. The extra ';' (a no-op at top
   level) keeps the error on the user's own line. Line count is unchanged. */
static void append_guarded(rc_buf *b, const char *s)
{
	int depth = 0;
	const char *run = s;
	for (const char *p = s; *p;) {
		if (p[0] == '/' && p[1] == '/') {
			while (*p && *p != '\n')
				p++;
		} else if (p[0] == '/' && p[1] == '*') {
			p += 2;
			while (*p && !(p[0] == '*' && p[1] == '/'))
				p++;
			if (*p)
				p += 2;
		} else {
			if (*p == '{' || *p == '(')
				depth++;
			else if ((*p == '}' || *p == ')') && depth > 0)
				depth--;
			else if (*p == ';' && depth == 0) {
				rc_buf_appendn(b, run, (size_t)(p + 1 - run));
				rc_buf_append(b, ";");
				run = p + 1;
			}
			p++;
		}
	}
	rc_buf_append(b, run);
}

static void append_lines(rc_buf *b, const char *s)
{
	size_t n = strlen(s);
	rc_buf_appendn(b, s, n);
	if (n && s[n - 1] != '\n')
		rc_buf_append(b, "\n");
}

char *rc_patch_assemble(const char *user_code, const rc_patch_parts *parts, rc_patch_info *info)
{
	rc_patch_info local;
	if (!info)
		info = &local;
	memset(info, 0, sizeof *info);
	if (!user_code || !parts || !parts->prelude || !parts->def_generate || !parts->def_feedback ||
	    !parts->def_output || !parts->passes)
		return NULL;

	if (rc_sim_parse(user_code, &info->sim) != 0) {
		info->sim_failed = 1;
		return NULL;
	}
	char *shimmed = rc_shim_translate(user_code);
	if (!shimmed)
		return NULL;
	detect_stages(shimmed, info);

	rc_buf b;
	rc_buf_init(&b);
	append_lines(&b, parts->prelude);
	rc_sim_emit_states(&info->sim, &b);
	info->user_line0 = rc_count_lines(b.s);
	size_t sl = strlen(shimmed);
	info->user_lines = sl == 0 ? 0 : rc_count_lines(shimmed) - (shimmed[sl - 1] == '\n' ? 1 : 0);
	append_guarded(&b, shimmed);
	if (sl && shimmed[sl - 1] != '\n')
		rc_buf_append(&b, "\n");
	if (!info->has_generate)
		append_lines(&b, parts->def_generate);
	if (!info->has_feedback)
		append_lines(&b, parts->def_feedback);
	if (!info->has_output)
		append_lines(&b, parts->def_output);
	append_lines(&b, parts->passes);
	rc_sim_emit_steps(&info->sim, &b);
	free(shimmed);
	return rc_buf_take(&b);
}

/* Parses "(R, C): " at p (p points at '('). Returns chars consumed or 0. */
static size_t parse_pos(const char *p, int *row, int *col)
{
	char *e;
	if (*p != '(')
		return 0;
	long r = strtol(p + 1, &e, 10);
	if (e == p + 1 || *e != ',')
		return 0;
	const char *c0 = skip_ws(e + 1);
	long c = strtol(c0, &e, 10);
	if (e == c0 || e[0] != ')' || e[1] != ':')
		return 0;
	*row = (int)r;
	*col = (int)c;
	e += 2;
	if (*e == ' ')
		e++;
	return (size_t)(e - p);
}

static void map_line(const rc_patch_info *info, const char *ln, size_t n, rc_buf *out)
{
	for (size_t i = 0; i + 1 < n; i++) {
		int r, c;
		if (ln[i] == ' ' && ln[i + 1] == '(') {
			char tmp[64];
			size_t m = n - i - 1 < sizeof tmp - 1 ? n - i - 1 : sizeof tmp - 1;
			memcpy(tmp, ln + i + 1, m);
			tmp[m] = 0;
			size_t used = parse_pos(tmp, &r, &c);
			if (used) {
				if (r >= info->user_line0 && r < info->user_line0 + info->user_lines)
					rc_buf_printf(out, "line %d, col %d: ", r - info->user_line0 + 1, c);
				else
					rc_buf_printf(out, "internal line %d: ", r);
				rc_buf_appendn(out, ln + i + 1 + used, n - i - 1 - used);
				return;
			}
		}
	}
	rc_buf_appendn(out, ln, n);
}

char *rc_patch_map_error(const rc_patch_info *info, const char *err)
{
	rc_buf b;
	rc_buf_init(&b);
	if (!err)
		return rc_buf_take(&b);
	const char *p = err;
	while (*p) {
		const char *nl = strchr(p, '\n');
		size_t n = nl ? (size_t)(nl - p) : strlen(p);
		map_line(info, p, n, &b);
		if (nl)
			rc_buf_append(&b, "\n");
		p += n + (nl ? 1 : 0);
	}
	return rc_buf_take(&b);
}
