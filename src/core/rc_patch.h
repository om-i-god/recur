/* rc_patch: assembles a complete .effect from the data/patch templates and a user's patch. */
#pragma once

typedef struct {
	const char *prelude, *def_generate, *def_feedback, *def_output, *passes;
} rc_patch_parts; /* contents of the data/patch files */

typedef struct {
	int has_generate, has_feedback, has_output;
	int user_line0; /* assembled line number where user line 1 sits */
	int user_lines; /* number of lines in the (shimmed) user code */
} rc_patch_info;

/* prelude + shimmed user code + each missing default stage + passes. Malloc'd; NULL on failure.
   `info` may be NULL. */
char *rc_patch_assemble(const char *user_code, const rc_patch_parts *parts, rc_patch_info *info);

/* Rewrites `<file> (R, C): msg` lines into user-relative positions. Malloc'd; NULL only on OOM. */
char *rc_patch_map_error(const rc_patch_info *info, const char *err);
