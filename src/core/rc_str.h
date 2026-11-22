/* rc_str: growable NUL-terminated string buffer + small text helpers. */
#pragma once
#include <stddef.h>

typedef struct {
	char *s; /* always NUL-terminated after rc_buf_init */
	size_t len, cap;
} rc_buf;

void rc_buf_init(rc_buf *b);
void rc_buf_free(rc_buf *b);
void rc_buf_append(rc_buf *b, const char *s);
void rc_buf_appendn(rc_buf *b, const char *s, size_t n);
void rc_buf_printf(rc_buf *b, const char *fmt, ...);
char *rc_buf_take(rc_buf *b);         /* returns s, leaves b empty+valid */
char *rc_read_file(const char *path); /* malloc'd NUL-terminated, NULL on failure */
int rc_count_lines(const char *s);    /* number of '\n' + 1; "" -> 1 */
