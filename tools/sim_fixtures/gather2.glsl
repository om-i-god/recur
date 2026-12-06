// sim_engine fixture: a different set of declarations (count, sizes and precision) than gather.glsl, to
// rebuild the buffers when the code changes under a running source. Output: r = ticks since clear
// (mod 256), g = 77 (marks this fixture), b = 0.
// @state field 0.5
// @state count 8x2 full wrap
// @state spare 0.25 full
// @step tick -> count
// @step blur -> field x2
// @step keep -> spare

vec4 tick(vec2 uv) { return vec4(count(uv).x + 1.0, 0.0, 0.0, 1.0); }
vec4 blur(vec2 uv) { return (field(uv + fieldTexel) + field(uv - fieldTexel)) * 0.5 + vec4(0.01, 0.0, 0.0, 0.0); }
vec4 keep(vec2 uv) { return spare(uv) * 0.5 + field(uv); }

vec4 output(vec2 uv)
{
	vec4 c = countAt(vec2(9.0, -1.0)); // wraps to (1, 1)
	return vec4(rc_mod(c.x, 256.0) / 255.0, 77.0 / 255.0, 0.0, 1.0);
}
