// sim_engine fixture: 16x16 agents (one per texel of the table) all travel 0.6 of a texel right and 0.3
// down per tick (offsets that never sit on a texel edge), so each splat lands up to a texel beyond its own (the splat gathers the 3x3 around), and
// agentsRebin hands every agent on to the texel it has moved into (nothing collides: they move together).
// Each agent adds 0.5 to the 64x64 density it lands in. Output: r = sum of the cleared density
// (256 agents * 0.5 = 128), g = what the accumulating density gained this tick (128), b = agents alive / 2 (128).
// @state agents 16x16 full wrap
// @state dens 64x64
// @state acc 64x64
// @state total 1x1 full
// @step move -> agents
// @scatter deposit agents -> dens
// @scatter deposit agents -> acc accumulate
// @step rebin -> agents
// @step sum -> total

vec4 move(vec2 uv)
{
	vec4 a = agentsAt(uv * agentsSize);
	if (a.w <= 0.0) // first tick: one agent at the corner of each texel
		return vec4((floor(uv * agentsSize) + 0.25) * agentsTexel, 0.0, 1.0);
	return vec4(fract(a.xy + vec2(0.6, 0.3) * agentsTexel), 0.0, 1.0);
}

Splat deposit(vec2 uv)
{
	Splat s;
	vec4 a = agentsAt(uv * agentsSize);
	s.pos = a.xy;
	s.color = vec4(0.5 * a.w, 0.0, 0.0, 0.0);
	return s;
}

vec4 rebin(vec2 uv) { return agentsRebin(uv); }

vec4 sum(vec2 uv)
{
	float d = 0.0;
	float a = 0.0;
	float alive = 0.0;
	for (int y = 0; y < 64; y++) {
		for (int x = 0; x < 64; x++) {
			d += densAt(vec2(float(x), float(y))).x;
			a += accAt(vec2(float(x), float(y))).x;
		}
	}
	for (int j = 0; j < 16; j++) {
		for (int i = 0; i < 16; i++)
			alive += agentsAt(vec2(float(i), float(j))).w;
	}
	vec4 prevTotal = totalAt(vec2(0.0, 0.0));
	return vec4(d, a - prevTotal.z, a, alive);
}

vec4 generate(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }
vec4 feedback(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }

vec4 output(vec2 uv)
{
	vec4 t = totalAt(vec2(0.0, 0.0));
	return vec4(t.x / 255.0, t.y / 255.0, t.w * 0.5 / 255.0, 1.0);
}
