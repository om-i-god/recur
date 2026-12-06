// sim_engine fixture (tools/recur_host_test): counts ticks and repeated draws in full-precision state.
// Output: r = ticks since the buffers were cleared (mod 256), g = draws of the x5 step (mod 256),
// b = 50 * the last iStep seen (4 -> 200).
// @state count 4x4 full
// @state reps 4x4 full
// @step tick -> count
// @step rep -> reps x5

vec4 tick(vec2 uv)
{
	vec4 c = count(uv); // linear sampling of a full-precision state, at a texel centre
	return vec4(c.x + 1.0, iSeed, 0.0, 1.0);
}

vec4 rep(vec2 uv)
{
	vec4 r = repsAt(uv * repsSize);
	return vec4(r.x + 1.0, iStep, 0.0, 1.0);
}

vec4 generate(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }
vec4 feedback(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }

vec4 output(vec2 uv)
{
	vec4 c = countAt(vec2(1.0, 2.0));
	vec4 r = repsAt(vec2(3.0, 0.0));
	return vec4(rc_mod(c.x, 256.0) / 255.0, rc_mod(r.x, 256.0) / 255.0, r.y * 50.0 / 255.0, 1.0);
}
