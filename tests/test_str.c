/* rc_str tests: buffer growth, printf, take, line counting, file reading. */
#include "check.h"
#include <stdlib.h>
#include <string.h>

static void append_grows(void)
{
	rc_buf b;
	rc_buf_init(&b);
	for (int i = 0; i < 10000; i++)
		rc_buf_append(&b, "ab");
	CHECK(b.len == 20000, "len %zu", b.len);
	CHECK(strcmp(b.s + b.len - 2, "ab") == 0, "tail");
	CHECK(b.s[b.len] == 0, "terminated");
	rc_buf_free(&b);
}

static void printf_formats(void)
{
	rc_buf b;
	rc_buf_init(&b);
	rc_buf_printf(&b, "%d-%s", 7, "x");
	CHECK(strcmp(b.s, "7-x") == 0, "got %s", b.s);
	rc_buf_printf(&b, "|%0200d", 1); /* longer than any small stack buffer */
	CHECK(b.len == 3 + 1 + 200, "len %zu", b.len);
	rc_buf_free(&b);
}

static void take_resets(void)
{
	rc_buf b;
	rc_buf_init(&b);
	rc_buf_append(&b, "hello");
	char *s = rc_buf_take(&b);
	CHECK(strcmp(s, "hello") == 0, "taken %s", s);
	CHECK(b.len == 0 && b.s && b.s[0] == 0, "reset");
	rc_buf_append(&b, "again");
	CHECK(strcmp(b.s, "again") == 0, "reusable");
	free(s);
	rc_buf_free(&b);
}

static void count_lines(void)
{
	CHECK(rc_count_lines("") == 1, "empty");
	CHECK(rc_count_lines("a\nb") == 2, "a\\nb");
	CHECK(rc_count_lines("a\n") == 2, "a\\n");
}

static void read_missing_is_null(void)
{
	CHECK(rc_read_file("/nonexistent/recur/nope.txt") == NULL, "missing file");
}

int main(void)
{
	append_grows();
	printf_formats();
	take_resets();
	count_lines();
	read_missing_is_null();
	if (!fails)
		printf("ok\n");
	return fails ? 1 : 0;
}
