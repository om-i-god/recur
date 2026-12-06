// sim_engine fixture: 16x16 agents jittering up to 0.9 of a bin from their own (so splats cross into
// neighbouring bins) each add 0.5 to the 64x64 density they land in. Output: r = sum of the cleared
// density (256 agents * 0.5 = 128), g = what the accumulating density gained this tick (128), b = 0.
// @state agents 16x16 full
// @state dens 64x64
// @state acc 64x64
// @state total 1x1 full
// @step place -> agents
// @scatter deposit agents -> dens
// @scatter deposit agents -> acc accumulate
// @step sum -> total

float jitter(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }

vec4 place(vec2 uv)
{
	vec2 bin = floor(uv * agentsSize);
	float t = floor(iTime * 7.0);
	vec2 j = vec2(jitter(bin + t), jitter(bin.yx + t + 3.1)) - 0.5;
	return vec4((bin + 0.5 + j * 1.8) * agentsTexel, 0.0, 1.0);
}

Splat deposit(vec2 uv)
{
	Splat s;
	s.pos = agentsAt(uv * agentsSize).xy;
	s.color = vec4(0.5, 0.0, 0.0, 0.0);
	return s;
}

vec4 sum(vec2 uv)
{
	float d = 0.0;
	float a = 0.0;
	for (int y = 0; y < 64; y++) {
		for (int x = 0; x < 64; x++) {
			d += densAt(vec2(float(x), float(y))).x;
			a += accAt(vec2(float(x), float(y))).x;
		}
	}
	vec4 prevTotal = totalAt(vec2(0.0, 0.0));
	return vec4(d, a - prevTotal.z, a, 1.0);
}

vec4 generate(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }
vec4 feedback(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }

vec4 output(vec2 uv)
{
	vec4 t = totalAt(vec2(0.0, 0.0));
	return vec4(t.x / 255.0, t.y / 255.0, 0.0, 1.0);
}
