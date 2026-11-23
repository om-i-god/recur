// Flame: a fractal flame grown in the feedback buffer. Every frame applies three contracting
// maps to the previous frame's light (one spiral, two branches, each bent by a swirl), so the
// light piles up into the maps' attractor: curling arms of glowing smoke that are densest where
// the orbits crowd together. Brightness is the log of that density, colour follows which map
// carried the light, and a soft bloom plus a wide halo of light diffusing over a deep coloured
// ground makes it burn. The maps drift slowly, so the flame keeps curling into new shapes.
// Core controls: Zoom (scaled by Zoom Pull) / Rotate act on the whole flame each step (Rotate
// turns it into a pinwheel), Decay sets how much density builds up (higher = denser, finer
// smoke), Hue Shift turns the palette over time, Input Mix sows the flame from the input's
// bright parts.
// Macros: 1 spiral, 2 curl (swirl variation), 3 drift speed, 4 palette, 5 branch size, 6 glow.

// @group Flame
uniform float spiral = 0.5; // @range 0 1 @macro 1 @label "Spiral"
uniform float curl = 0.5; // @range 0 1 @macro 2 @label "Curl"
uniform float driftSpeed = 0.5; // @range 0 1 @macro 3 @label "Drift Speed"
uniform float flamePalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float branch = 0.5; // @range 0 1 @macro 5 @label "Branch Size"
uniform float glow = 1.0; // @range 0.3 1.7 @macro 6 @label "Glow"
// @group Colour
uniform float hueRange = 0.55; // @range 0.1 0.9 @step 0.01 @label "Hue Range"
uniform float ground = 0.4; // @range 0 0.7 @step 0.05 @label "Ground Brightness"
uniform float bloom = 0.8; // @range 0 2 @step 0.05 @label "Bloom"
// @group Growth
uniform float seedSpread = 1.4; // @range 0.4 2.4 @step 0.05 @label "Seed Spread"
uniform float zoomPull = 0.3; // @range 0 1 @step 0.05 @label "Zoom Pull"

// buffer layout: r = density, g = density * colour coordinate (0..1), b = halo (screen space).
// The flame lives in a world space 2.4 units tall, centred on the screen.

vec2 fl_world(vec2 uv)
{
	return (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0) * 2.4;
}

vec2 fl_uv(vec2 w)
{
	return w / (vec2(iResolution.x / iResolution.y, 1.0) * 2.4) + 0.5;
}

float fl_time()
{
	return iTime * (0.02 + 0.3 * driftSpeed);
}

// seed: a faint wide glow of light (r = mass, g = mass * colour), sown every frame; the maps
// carry it into the attractor, so the seed itself never shows as a shape
vec4 generate(vec2 uv)
{
	vec2 w = fl_world(uv);
	float m = smoothstep(seedSpread, 0.0, length(w));
	return vec4(m, m * 0.5, 0.0, 1.0);
}

// pull one map: the light at w came from y = A^-1 (swirl^-1 (w) - b); the swirl keeps area, so the
// density scales by 1 / det A = 1 / (sx * sy). Returns (density, density * colour) weighted by p.
vec2 fl_pull(vec2 w, float ang, vec2 sc, vec2 b, float sw, float p, float cc)
{
	vec2 v = rot(w, -sw * dot(w, w));
	vec2 y = rot(v - b, -ang) / sc;
	vec2 suv = fl_uv(y);
	vec2 s = prev(suv).rg;
	float inside = step(0.0, suv.x) * step(suv.x, 1.0) * step(0.0, suv.y) * step(suv.y, 1.0);
	float k = p * inside / (sc.x * sc.y);
	return vec2(s.x, 0.5 * s.y + 0.5 * cc * s.x) * k;
}

float fl_tone(float dens)
{
	return log2(1.0 + dens * 24.0) * 0.17;
}

vec4 feedback(vec2 uv)
{
	vec2 d = uv - 0.5;
	vec2 w = fl_world(rot(d, rotate) / pow(zoom, zoomPull) + 0.5);
	float t = fl_time();
	float sw = curl * 0.9;
	// map 1: the spiral (a near-isometry that turns, so light winds into arms)
	float a1 = 0.25 + 0.55 * spiral + 0.12 * sin(t * 1.3);
	vec2 s1 = vec2(0.88, 0.82 + 0.06 * sin(t * 0.7));
	vec2 b1 = vec2(0.1 * sin(t * 0.9), 0.08 * cos(t * 1.1));
	// maps 2 and 3: smaller branches orbiting the centre
	float bs = 0.25 + 0.25 * branch;
	float o = t * 0.8;
	vec2 b2 = vec2(cos(o), sin(o)) * 0.85;
	vec2 b3 = vec2(cos(o * 1.3 + 2.4), sin(o * 1.3 + 2.4)) * 1.0;
	vec2 acc = fl_pull(w, a1, s1, b1, sw, 0.62, 0.25);
	acc += fl_pull(w, -1.2 + 0.4 * sin(t), vec2(bs, bs * 1.25), b2, -sw * 1.6, 0.23, 0.55);
	acc += fl_pull(w, 2.1 + 0.3 * cos(t * 0.8), vec2(bs * 1.15, bs * 0.8), b3, sw * 2.2, 0.15, 1.0);
	// sow: a little seed light every step (scaled by frame time so fps does not change the
	// density), plus the input's bright parts
	float k = clamp(iDelta * 60.0, 0.0, 1.0);
	vec2 sd = gen(uv).rg * 0.02 * k;
	vec4 inp = input(uv);
	float il = inputMix * inp.a * luma(inp.rgb) * 0.2 * k;
	sd += vec2(il, il * 0.8);
	vec2 dn = acc * decay + sd;
	// keep half floats finite
	dn = min(dn, vec2(4000.0));
	// halo (b): the flame's light diffusing out over the ground in screen space, a few taps a frame
	// at a turning angle so it spreads wide and smooth over many frames
	float ha = iTime * 2.39;
	vec2 hd = vec2(cos(ha), sin(ha)) * 26.0 / iResolution;
	vec2 hp = vec2(-sin(ha), cos(ha)) * 26.0 / iResolution;
	float hb = prev(uv + hd).b + prev(uv - hd).b + prev(uv + hp).b + prev(uv - hp).b;
	float halo = hb * 0.25 * mix(1.0, 0.99, k) + fl_tone(dn.x) * 0.05 * k;
	return vec4(dn, min(halo, 8.0), 1.0);
}

vec4 output(vec2 uv)
{
	vec2 s = prev(uv).rg;
	float v = fl_tone(s.x) * glow;
	float cc = s.x > 1e-5 ? s.y / s.x : 0.5;
	// bloom: two rings of taps on the tone-mapped density
	vec2 px = 1.0 / iResolution;
	float b = 0.0;
	for (int i = 0; i < 8; i++) {
		float an = float(i) * 0.785398 + 0.39;
		vec2 dir = vec2(cos(an), sin(an));
		b += fl_tone(prev(uv + dir * px * 7.0).r);
		b += fl_tone(prev(uv + dir.yx * vec2(1.0, -1.0) * px * 18.0).r);
	}
	b = b / 16.0 * glow;
	float h = flamePalette - 0.5 + (iDelta > 0.0 ? hueShift / iDelta : 0.0) * iTime;
	// colour: the map coordinate runs the palette, dense cores lean toward the warm end
	float hue = h + 0.95 + cc * hueRange + 0.08 * clamp(v - 0.6, 0.0, 1.0);
	vec3 flameCol = hsv2rgb(vec3(fract(hue), clamp(1.05 - 0.35 * max(v - 0.7, 0.0), 0.6, 1.0), 1.0));
	vec3 groundCol = hsv2rgb(vec3(fract(h + 0.68 + 0.05 * sin(uv.x * 2.0 + iTime * 0.05)), 0.9, ground));
	vec3 bloomCol = hsv2rgb(vec3(fract(h + 0.85), 0.95, 1.0));
	vec3 haloCol = hsv2rgb(vec3(fract(h + 0.8), 0.9, 1.0));
	vec3 c = groundCol + bloomCol * b * bloom * 0.6 + haloCol * sqrt(prev(uv).b) * bloom;
	c = mix(c, flameCol * (0.55 + 0.9 * v), clamp(v * 1.4, 0.0, 1.0));
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
