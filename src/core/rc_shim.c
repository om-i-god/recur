/* rc_shim: token-aware GLSL -> OBS effect rewrites. See rc_shim.h. */
#include "core/rc_shim.h"
#include "core/rc_str.h"
#include <stdlib.h>
#include <string.h>

typedef enum { T_WS, T_IDENT, T_NUM, T_PUNCT, T_COMMENT, T_STRING } tok_kind;

typedef struct {
	tok_kind kind;
	const char *p;
	size_t n;
} tok;

typedef struct {
	tok *t;
	int count, cap;
} toks;

static int is_id_start(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'; }
static int is_digit(char c) { return c >= '0' && c <= '9'; }
static int is_id_char(char c) { return is_id_start(c) || is_digit(c); }

static void push(toks *ts, tok_kind k, const char *p, size_t n)
{
	if (ts->count == ts->cap) {
		ts->cap = ts->cap ? ts->cap * 2 : 256;
		ts->t = realloc(ts->t, sizeof(tok) * ts->cap);
	}
	ts->t[ts->count].kind = k;
	ts->t[ts->count].p = p;
	ts->t[ts->count].n = n;
	ts->count++;
}

static void tokenize(const char *s, toks *ts)
{
	ts->t = NULL;
	ts->count = ts->cap = 0;
	size_t i = 0;
	while (s[i]) {
		size_t st = i;
		char c = s[i];
		if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
			while (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n')
				i++;
			push(ts, T_WS, s + st, i - st);
		} else if (c == '/' && s[i + 1] == '/') {
			while (s[i] && s[i] != '\n')
				i++;
			push(ts, T_COMMENT, s + st, i - st);
		} else if (c == '/' && s[i + 1] == '*') {
			i += 2;
			while (s[i] && !(s[i] == '*' && s[i + 1] == '/'))
				i++;
			if (s[i])
				i += 2;
			push(ts, T_COMMENT, s + st, i - st);
		} else if (c == '"') {
			i++;
			while (s[i] && s[i] != '"' && s[i] != '\n') {
				if (s[i] == '\\' && s[i + 1] && s[i + 1] != '\n')
					i++;
				i++;
			}
			if (s[i] == '"')
				i++;
			push(ts, T_STRING, s + st, i - st);
		} else if (is_id_start(c)) {
			while (is_id_char(s[i]))
				i++;
			push(ts, T_IDENT, s + st, i - st);
		} else if (is_digit(c) || (c == '.' && is_digit(s[i + 1]))) {
			int hex = c == '0' && (s[i + 1] == 'x' || s[i + 1] == 'X');
			i++;
			while (is_id_char(s[i]) || s[i] == '.' ||
			       ((s[i] == '+' || s[i] == '-') && !hex && (s[i - 1] == 'e' || s[i - 1] == 'E')))
				i++;
			push(ts, T_NUM, s + st, i - st);
		} else {
			i++;
			push(ts, T_PUNCT, s + st, 1);
		}
	}
}

static int is_word(const tok *t, const char *w) { return t->kind == T_IDENT && strlen(w) == t->n && !memcmp(t->p, w, t->n); }
static int is_punct(const tok *t, char c) { return t->kind == T_PUNCT && t->p[0] == c; }
static int skippable(const tok *t) { return t->kind == T_WS || t->kind == T_COMMENT; }

/* index of the next non-whitespace/comment token at or after i (count if none) */
static int next_sig(const toks *ts, int i)
{
	while (i < ts->count && skippable(&ts->t[i]))
		i++;
	return i;
}

/* ts[open] is '('. Returns the matching ')' index or -1; *args = number of top-level args
 * (0 when empty), counted by top-level commas. */
static int match_paren(const toks *ts, int open, int *args)
{
	int depth = 0, commas = 0, nonempty = 0;
	for (int i = open; i < ts->count; i++) {
		const tok *t = &ts->t[i];
		if (t->kind == T_PUNCT) {
			char c = t->p[0];
			if (c == '(' || c == '[' || c == '{') {
				depth++;
				if (depth > 1)
					nonempty = 1;
			} else if (c == ')' || c == ']' || c == '}') {
				depth--;
				if (depth == 0) {
					*args = nonempty ? commas + 1 : 0;
					return i;
				}
			} else if (c == ',' && depth == 1) {
				commas++;
			} else if (depth >= 1) {
				nonempty = 1;
			}
		} else if (depth >= 1 && !skippable(t)) {
			nonempty = 1;
		}
	}
	return -1;
}

static void emit_range(const toks *ts, int i, int end, rc_buf *out);

static void emit_tok(const tok *t, rc_buf *out) { rc_buf_appendn(out, t->p, t->n); }

/* newlines inside ts[from..to) are kept so line numbers survive dropped text */
static void emit_newlines(const toks *ts, int from, int to, rc_buf *out)
{
	for (int k = from; k < to; k++)
		for (size_t j = 0; j < ts->t[k].n; j++)
			if (ts->t[k].p[j] == '\n')
				rc_buf_append(out, "\n");
}

static void emit_range(const toks *ts, int i, int end, rc_buf *out)
{
	while (i < end) {
		const tok *t = &ts->t[i];
		if (t->kind != T_IDENT) {
			emit_tok(t, out);
			i++;
			continue;
		}
		if (is_word(t, "input")) {
			rc_buf_append(out, "rc_input");
			i++;
			continue;
		}
		if (is_word(t, "output")) {
			rc_buf_append(out, "rc_output");
			i++;
			continue;
		}
		if (is_word(t, "mod")) {
			int n = next_sig(ts, i + 1);
			if (n < end && is_punct(&ts->t[n], '(')) {
				rc_buf_append(out, "rc_mod");
				i++;
				continue;
			}
		}
		int vecn = (t->n == 4 && !memcmp(t->p, "vec", 3) && t->p[3] >= '2' && t->p[3] <= '4') ? t->p[3] - '0' : 0;
		if (vecn || is_word(t, "atan")) {
			int open = next_sig(ts, i + 1);
			int args = 0, close = -1;
			if (open < end && is_punct(&ts->t[open], '('))
				close = match_paren(ts, open, &args);
			if (close >= 0 && close < end) {
				if (vecn && args == 1) {
					/* not a (floatN) cast: OBS's GLSL backend passes casts through as invalid GLSL */
					rc_buf_append(out, "((");
					emit_newlines(ts, i + 1, open, out);
					emit_range(ts, open + 1, close, out);
					rc_buf_printf(out, ") * float%d(1.0%s))", vecn,
						      vecn == 2 ? ", 1.0" : vecn == 3 ? ", 1.0, 1.0" : ", 1.0, 1.0, 1.0");
					i = close + 1;
					continue;
				}
				if (!vecn && args == 2) {
					rc_buf_append(out, "atan2");
					i++;
					continue;
				}
			}
		}
		if (is_word(t, "uniform")) {
			/* uniform <type> <name> [= init] ; -> drop the initializer, vec3 -> float3 */
			emit_tok(t, out);
			i++;
			int ty = next_sig(ts, i);
			if (ty < end && ts->t[ty].kind == T_IDENT) {
				emit_range(ts, i, ty, out);
				if (is_word(&ts->t[ty], "vec3"))
					rc_buf_append(out, "float3");
				else
					emit_tok(&ts->t[ty], out);
				i = ty + 1;
				int nm = next_sig(ts, i);
				if (nm < end && ts->t[nm].kind == T_IDENT) {
					emit_range(ts, i, nm + 1, out);
					i = nm + 1;
					int eq = next_sig(ts, i);
					if (eq < end && is_punct(&ts->t[eq], '=')) {
						int depth = 0, k = eq + 1;
						for (; k < end; k++) {
							const tok *u = &ts->t[k];
							if (u->kind != T_PUNCT)
								continue;
							char c = u->p[0];
							if (c == '(' || c == '[' || c == '{')
								depth++;
							else if (c == ')' || c == ']' || c == '}')
								depth--;
							else if (c == ';' && depth <= 0)
								break;
						}
						emit_newlines(ts, i, k, out);
						i = k;
					}
				}
			}
			continue;
		}
		emit_tok(t, out);
		i++;
	}
}

char *rc_shim_translate(const char *code)
{
	toks ts;
	rc_buf out;
	rc_buf_init(&out);
	tokenize(code, &ts);
	emit_range(&ts, 0, ts.count, &out);
	free(ts.t);
	return rc_buf_take(&out);
}
