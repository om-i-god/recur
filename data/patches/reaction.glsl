// Reaction: Gray-Scott reaction-diffusion grown live in the feedback buffer. Two chemicals feed
// and eat each other into coral, fingerprints, mazes or dividing spots; the output stage lights
// the chemistry as a glossy relief in hot saturated colour over a deep coloured ground, with a
// glowing wake wherever the pattern has been. Drifting seed brushes (from generate) keep
// sowing new growth, so the field never settles into one still picture.
// Core controls: Zoom and Rotate slowly drag the whole culture (scaled down so the chemistry
// keeps up), Decay sets how long the glowing wake lasts, Hue Shift turns the palette over time,
// Input Mix sows growth where the input is bright.
// Macros: 1 pattern (spots > fingerprint > coral > maze), 2 grain size, 3 seeding, 4 palette.

// @group Reaction
uniform float pattern = 0.5; // @range 0 1 @macro 1 @label "Pattern (Spots > Coral > Maze)"
uniform float grain = 1.8; // @range 1 2.6 @macro 2 @label "Grain Size"
uniform float seeding = 0.5; // @range 0 1 @macro 3 @label "Seeding"
uniform float paletteTurn = 0.5; // @range 0 1 @macro 4 @label "Palette"
// @group Chemistry
uniform float rate = 1.0; // @range 0.1 1 @step 0.05 @label "Growth Rate"
uniform float drift = 0.25; // @range 0 1 @step 0.05 @label "Core Drift Amount"
// @group Colour
uniform float relief = 1.0; // @range 0 2 @step 0.05 @label "Relief"
uniform float wakeGlow = 0.8; // @range 0 1.5 @step 0.05 @label "Wake Glow"
uniform float ground = 0.6; // @range 0.2 1 @step 0.05 @label "Ground Brightness"

// buffer layout: r = 1 - U (so an empty buffer is the resting state U = 1), g = V,
// b = 0.5 + half the glowing wake of V (an empty buffer has b = 0, which marks it unseeded;
// the engine keeps only rgb between frames)

// feed / kill along a path of known-good Gray-Scott regimes: spots 0, fingerprint 0.25, coral 0.5,
// maze 1
vec2 rd_params()
{
	float t = clamp(pattern, 0.0, 1.0);
	vec2 spots = vec2(0.0367, 0.0649);
	vec2 finger = vec2(0.0370, 0.0600);
	vec2 coral = vec2(0.0545, 0.0620);
	vec2 maze = vec2(0.0290, 0.0570);
	vec2 a = mix(spots, finger, clamp(t * 4.0, 0.0, 1.0));
	vec2 b = mix(a, coral, clamp(t * 4.0 - 1.0, 0.0, 1.0));
	return mix(b, maze, clamp(t * 2.0 - 1.0, 0.0, 1.0));
}

float rd_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// seeds: a web of lines and dots at start-up and a few drifting brushes afterwards (g = V to sow)
vec4 generate(vec2 uv)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 p = (uv - 0.5) * asp;
	// start-up seed: a web of wandering lines (value-noise isolines) at about the pattern's own
	// wavelength, so a connected culture is there from the first second and only has to refine
	vec2 q = uv * iResolution / (34.0 * grain);
	float nz = noise(q) * 0.65 + noise(q * 2.1 + 5.0) * 0.35;
	float web = step(abs(fract(nz * 3.0) - 0.5), 0.09);
	vec2 cq = uv * iResolution / (10.0 * grain);
	vec2 cell = floor(cq);
	float dot1 = step(length(fract(cq) - 0.5), 0.45);
	float speck = max(web, step(0.85, rd_hash(cell)) * dot1);
	float brush = 0.0;
	for (int i = 0; i < 4; i++) {
		float fi = float(i);
		float t = iTime * (0.21 + 0.07 * fi) + fi * 1.7;
		vec2 c = vec2(0.75 * sin(t * 0.9 + fi), 0.38 * sin(t * 1.3 + fi * 2.3));
		brush += smoothstep(0.012, 0.0, length(p - c));
	}
	// sparse random sparks so far corners keep sprouting
	float spark = step(0.9993 - 0.0015 * seeding, rd_hash(cell + floor(iTime * 4.0) * 17.0)) * dot1;
	return vec4(speck, clamp(brush * seeding + spark * seeding, 0.0, 1.0), 0.0, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 px = grain / iResolution;
	// the culture is dragged by Zoom / Rotate, slowed so the reaction can keep its shape
	float z = pow(zoom, drift);
	vec2 c0 = rot(uv - 0.5, rotate * drift) / z + 0.5;
	vec4 s = prev(c0);
	if (s.b < 0.25) {
		// fresh buffer: seed from generate's web
		vec4 g0 = gen(uv);
		return vec4(0.5 * g0.r, 0.25 * g0.r, 0.5, 1.0);
	}
	// 3x3 Laplacian (Karl Sims weights); offsets at a fractional grain blend neighbours bilinearly
	vec2 n = prev(c0 + vec2(0.0, px.y)).rg;
	vec2 so = prev(c0 - vec2(0.0, px.y)).rg;
	vec2 e = prev(c0 + vec2(px.x, 0.0)).rg;
	vec2 w = prev(c0 - vec2(px.x, 0.0)).rg;
	vec2 ne = prev(c0 + px).rg;
	vec2 nw = prev(c0 + vec2(-px.x, px.y)).rg;
	vec2 se = prev(c0 + vec2(px.x, -px.y)).rg;
	vec2 sw = prev(c0 - px).rg;
	vec2 lap = 0.2 * (n + so + e + w) + 0.05 * (ne + nw + se + sw) - s.rg;
	float u = 1.0 - s.r;
	float v = s.g;
	vec2 fk = rd_params();
	// one step per frame; the step follows frame time but never passes the stable limit
	float dt = rate * clamp(iDelta * 60.0, 0.0, 1.0);
	float uvv = u * v * v;
	float du = -lap.x * 1.0 - uvv + fk.x * (1.0 - u); // lap.x is the Laplacian of (1 - U)
	float dv = lap.y * 0.5 + uvv - (fk.x + fk.y) * v;
	u = clamp(u + du * dt, 0.0, 1.0);
	v = clamp(v + dv * dt, 0.0, 1.0);
	// sow: generate's brushes, and the input where it is bright
	float sow = gen(uv).g;
	vec4 inp = input(uv);
	sow = max(sow, inputMix * inp.a * smoothstep(0.4, 0.9, luma(inp.rgb)));
	v = mix(v, 0.5, sow * 0.5);
	u = mix(u, 0.4, sow * 0.5);
	float wake = max(v * 3.0, (s.b - 0.5) * 2.0 * decay);
	return vec4(1.0 - u, v, 0.5 + 0.5 * min(wake, 1.5), 1.0);
}

vec4 output(vec2 uv)
{
	vec2 px = 1.5 / iResolution;
	vec4 s = prev(uv);
	float v = s.g;
	float gx = prev(uv + vec2(px.x, 0.0)).g - prev(uv - vec2(px.x, 0.0)).g;
	float gy = prev(uv + vec2(0.0, px.y)).g - prev(uv - vec2(0.0, px.y)).g;
	vec3 nrm = normalize(vec3(-gx * 14.0 * relief, -gy * 14.0 * relief, 1.0));
	float lit = clamp(dot(nrm, normalize(vec3(-0.5, 0.6, 0.65))), 0.0, 1.0);
	float spec = pow(lit, 24.0);
	float body = smoothstep(0.08, 0.3, v);
	// hue wanders across the screen and over time so the culture is never one flat colour
	// hueShift arrives pre-scaled to this frame (base * iDelta * 60, same clamped iDelta), so
	// hueShift / iDelta is exactly 60 * the knob (turns per second), with no
	// frame-time jitter; only the very first draw has iDelta = 0 (and hueShift = 0 with it)
	float h = paletteTurn - 0.5 + (iDelta > 0.0 ? hueShift / iDelta : 0.0) * iTime + 0.06 * sin(uv.x * 2.3 + iTime * 0.05) + 0.05 * sin(uv.y * 3.1 - iTime * 0.04);
	vec3 groundCol = hsv2rgb(vec3(fract(h + 0.62), 0.92, ground));
	vec3 wakeCol = hsv2rgb(vec3(fract(h + 0.82), 0.95, 1.0));
	float bodyHue = h + 0.96 + 0.08 * body + 0.08 * sin(uv.x * 5.1 - uv.y * 3.7 + iTime * 0.11);
	vec3 bodyCol = hsv2rgb(vec3(fract(bodyHue), 0.9, 1.0));
	vec3 rimCol = hsv2rgb(vec3(fract(h + 0.13), 0.8, 1.0));
	float wake = clamp((s.b - 0.5) * 2.0 - v * 3.0, 0.0, 1.0);
	vec3 c = groundCol + wakeCol * wake * wakeGlow * 0.7;
	c = mix(c, bodyCol * (0.55 + 0.6 * lit), body);
	float rim = smoothstep(0.02, 0.09, v) * (1.0 - body);
	c = mix(c, rimCol, rim * 0.85);
	c += vec3(1.0, 0.95, 0.85) * spec * body * 0.6 * relief;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
