/* rc_shim: rewrites GLSL-style patch code into OBS's HLSL-flavoured effect dialect. */
#pragma once

/* Returns a malloc'd translation with exactly the same number of lines as `code`. */
char *rc_shim_translate(const char *code);
