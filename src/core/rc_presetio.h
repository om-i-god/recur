/* rc_presetio: preset files as JSON — a small reader/writer for the preset schema (no OBS). libobs's
 * obs_data drops arrays of plain numbers, which colours ([r, g, b]) are, so presets are read here. */
#pragma once
#include <stddef.h>
#include "core/rc_preset.h"

typedef struct {
	char *name, *patch, *code; /* malloc'd; code is NULL when the file has none */
	rc_valueset values;        /* numbers and true/false as n = 1, [r, g, b] as n = 3; kind FLOAT */
} rc_preset_doc;

/* Parses a preset object: `name` and `patch` strings required, `values` an object of numbers, booleans
 * and 3-number arrays, `code` an optional string; other keys (tags) are skipped. 0 ok; -1 with
 * err = "line N: msg" (out is freed). */
int rc_preset_parse(const char *json, rc_preset_doc *out, char *err, size_t errn);
void rc_preset_doc_free(rc_preset_doc *d);
/* Pretty JSON for `d` (malloc'd, NULL on OOM); `code` is written only when non-NULL. */
char *rc_preset_write(const rc_preset_doc *d);
