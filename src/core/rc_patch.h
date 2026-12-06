/* rc_patch: assembles a complete .effect from the data/patch templates and a user's patch. */
#pragma once
#include "rc_sim.h"

typedef struct {
	const char *prelude, *def_generate, *def_feedback, *def_output, *passes;
} rc_patch_parts; /* contents of the data/patch files */

typedef struct {
	int has_generate, has_feedback, has_output;
	int user_line0; /* assembled line number where user line 1 sits */
	int user_lines; /* number of lines in the (shimmed) user code */
	int sim_failed; /* the @state/@step/@scatter declarations are bad: sim.error = "line N: msg" */
	rc_sim_decl sim; /* the patch's simulation declarations (nstates 0 = none) */
} rc_patch_info;

/* prelude + [simulation state helpers] + shimmed user code + each missing default stage + passes
   + [simulation step techniques]. The simulation parts exist only when the code declares states
   (rc_sim.h). Malloc'd; NULL on failure (info->sim_failed when the declarations are bad). `info` may be
   NULL. */
char *rc_patch_assemble(const char *user_code, const rc_patch_parts *parts, rc_patch_info *info);

/* Rewrites `<file> (R, C): msg` lines into user-relative positions. Malloc'd; NULL only on OOM. */
char *rc_patch_map_error(const rc_patch_info *info, const char *err);
