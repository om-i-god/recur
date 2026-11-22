#include "core/rc_str.h"
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void rc_buf_init(rc_buf *b)
{
	b->cap = 64;
	b->len = 0;
	b->s = malloc(b->cap);
	if (!b->s) {
		b->cap = 0;
		return;
	}
	b->s[0] = 0;
}

void rc_buf_free(rc_buf *b)
{
	free(b->s);
	b->s = NULL;
	b->len = b->cap = 0;
}

static int reserve(rc_buf *b, size_t extra)
{
	if (!b->s)
		rc_buf_init(b);
	if (!b->s)
		return 0;
	size_t need = b->len + extra + 1;
	if (need <= b->cap)
		return 1;
	size_t cap = b->cap ? b->cap : 64;
	while (cap < need)
		cap *= 2;
	char *p = realloc(b->s, cap);
	if (!p)
		return 0;
	b->s = p;
	b->cap = cap;
	return 1;
}

void rc_buf_appendn(rc_buf *b, const char *s, size_t n)
{
	if (!reserve(b, n))
		return;
	memcpy(b->s + b->len, s, n);
	b->len += n;
	b->s[b->len] = 0;
}

void rc_buf_append(rc_buf *b, const char *s)
{
	rc_buf_appendn(b, s, strlen(s));
}

void rc_buf_printf(rc_buf *b, const char *fmt, ...)
{
	va_list ap, ap2;
	va_start(ap, fmt);
	va_copy(ap2, ap);
	int n = vsnprintf(NULL, 0, fmt, ap);
	va_end(ap);
	if (n > 0 && reserve(b, (size_t)n)) {
		vsnprintf(b->s + b->len, (size_t)n + 1, fmt, ap2);
		b->len += (size_t)n;
	}
	va_end(ap2);
}

char *rc_buf_take(rc_buf *b)
{
	char *s = b->s;
	b->s = NULL;
	b->len = b->cap = 0;
	rc_buf_init(b);
	return s;
}

char *rc_read_file(const char *path)
{
	FILE *f = fopen(path, "rb");
	if (!f)
		return NULL;
	rc_buf b;
	rc_buf_init(&b);
	char tmp[4096];
	size_t n;
	while ((n = fread(tmp, 1, sizeof tmp, f)) > 0)
		rc_buf_appendn(&b, tmp, n);
	fclose(f);
	return rc_buf_take(&b);
}

int rc_count_lines(const char *s)
{
	int n = 1;
	for (; *s; s++)
		if (*s == '\n')
			n++;
	return n;
}
