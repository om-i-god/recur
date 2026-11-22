/* rc_shim: rewrites GLSL-style patch code into OBS's HLSL-flavoured effect dialect.
 *
 * Single-argument vecN(x) is a scalar splat only, rewritten as ((x) * floatN(1.0, ...)) (valid in both
 * HLSL and OBS's GLSL backend, which cannot take casts). The shim has no types, so a vector argument is
 * not truncated: write truncation as a swizzle (v4.xyz, v3.xy), never vec3(v4). */
#pragma once

/* Returns a malloc'd translation with exactly the same number of lines as `code`. */
char *rc_shim_translate(const char *code);
