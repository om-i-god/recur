/* Shared test helpers: CHECK, failure counter, data-file reader. */
#pragma once
#include "core/rc_str.h"
#include <stdio.h>
#include <stdlib.h>

static int fails;
#define CHECK(cond, ...)                                  \
	do {                                              \
		if (!(cond)) {                            \
			printf("FAIL %s:%d: ", __FILE__, __LINE__); \
			printf(__VA_ARGS__);              \
			printf("\n");                     \
			fails++;                          \
		}                                         \
	} while (0)

#ifndef RC_DATA_DIR
#define RC_DATA_DIR "data"
#endif

/* Reads RC_DATA_DIR/<rel>; malloc'd, NULL on failure. */
static inline char *read_data(const char *rel)
{
	rc_buf p;
	rc_buf_init(&p);
	rc_buf_append(&p, RC_DATA_DIR "/");
	rc_buf_append(&p, rel);
	char *path = rc_buf_take(&p);
	char *s = rc_read_file(path);
	free(path);
	rc_buf_free(&p);
	return s;
}
