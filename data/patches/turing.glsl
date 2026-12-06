// Turing: Jonathan McCabe's multi-scale Turing patterns. One field of values is pushed, cell by
// cell, by five activator / inhibitor pairs at once, from fine grain to great slow continents:
// every tick each scale compares its blurred neighbourhood (the activator) with a blurrier, wider
// one (the inhibitor), and at each cell the scale that varies least there wins and nudges the
// value toward its activator. The result is self-organising cells within cells within cells,
// each scale tinting the places it shapes in its own bold colour, so the colour map records
// which scale won where. A blur pyramid (three half / quarter size buffers, each filtered
// horizontally then vertically) gives all six radii every tick.
// The field state holds the value (r) and the colour (gba); pyr0..pyr2 hold the six blur radii
// (two per buffer).
// Core controls: Zoom and Rotate gently drift the whole pattern (scaled by Drift; a slight zoom
// in is the classic endless dive), Hue Shift turns the palette over time, Saturation and
// Brightness grade it, Input Mix pushes the field up where the input is bright.
// Audio: kicks nudge the boldest scale, snares the middle ones, hats the finest grain, and the
// overall flow speeds the growth; a kick also lights the cell walls.
// Macros: 1 cell size, 2 scale balance (fine > bold), 3 growth speed, 4 palette, 5 colour memory,
// 6 relief.

// @group Turing
uniform float cellSize = 1.5; // @range 1 2.2 @macro 1 @label "Cell Size"
uniform float balance = 0.5; // @range 0 1 @macro 2 @label "Scale Balance (Fine > Bold)"
uniform float speed = 0.5; // @range 0 1 @macro 3 @label "Growth Speed"
uniform float tuPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float colourMemory = 0.5; // @range 0 1 @macro 5 @label "Colour Memory"
uniform float relief = 0.6; // @range 0 1.5 @macro 6 @label "Relief"
// @group Look
uniform float drift = 0.08; // @range 0 1 @step 0.05 @label "Drift (Zoom / Rotate Strength)"
uniform float hueSpread = 0.17; // @range 0.05 0.35 @step 0.01 @label "Hue Step Between Scales"
uniform float walls = 0.5; // @range 0 1 @step 0.05 @label "Cell Walls"
uniform float breathe = 0.5; // @range 0 1 @step 0.05 @label "Scale Breathing"
uniform float leak = 1.2; // @range 0.3 3 @step 0.05 @label "Renormalise"

// @state field 0.5 wrap
// @state pyr0 0.5 wrap
// @state pyr1 0.25 wrap
// @state pyr2 0.25 wrap
// @step update -> field
// @step blur0h -> pyr0
// @step blur0v -> pyr0
// @step blur1h -> pyr1
// @step blur1v -> pyr1
// @step blur2h -> pyr2
// @step blur2v -> pyr2

float tu_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// base radius in field texels, independent of the render size (tuned at 360 rows)
float tu_s0()
{
	return cellSize * fieldSize.y / 360.0;
}

float tu_g(float x, float s)
{
	return exp(-0.5 * x * x / (s * s));
}

// the colour a scale paints (0 finest .. 4 boldest)
vec3 tu_col(float i)
{
	float h = tuPalette + iHuePhase + i * hueSpread;
	float v = 1.0 - 0.06 * i;
	return hsv2rgb(vec3(fract(h), 0.88 - 0.05 * i, v));
}

// --- the blur pyramid: L0..L5, radius s0 * 2^k (in field texels) -------------------------------
// pyr0 (field size): x = L0, y = L1, straight from the field's value
vec4 blur0h(vec2 uv)
{
	float s0 = tu_s0();
	float a = 0.0;
	float b = 0.0;
	float wa = 0.0;
	float wb = 0.0;
	for (int i = -11; i <= 11; i++) {
		float x = float(i);
		float v = field(uv + vec2(x * fieldTexel.x, 0.0)).r;
		float ga = tu_g(x, s0);
		float gb = tu_g(x, 2.0 * s0);
		a += v * ga;
		b += v * gb;
		wa += ga;
		wb += gb;
	}
	// McCabe averages each scale's variation over a small area before comparing: last tick's levels,
	// smoothed here (z = scale 0, w = scale 1)
	vec2 vr = vec2(0.0, 0.0);
	float wv = 0.0;
	for (int j = -3; j <= 3; j++) {
		float y = float(j);
		vec2 o = vec2(y * 0.8 * s0 * pyr0Texel.x, 0.0);
		vec4 q = pyr0(uv + o);
		float g = tu_g(y, 1.5);
		vr += vec2(abs(q.x - q.y), abs(q.y - pyr1(uv + o).x)) * g;
		wv += g;
	}
	return vec4(a / wa, b / wb, vr / wv);
}

vec4 blur0v(vec2 uv)
{
	float s0 = tu_s0();
	float a = 0.0;
	float b = 0.0;
	float wa = 0.0;
	float wb = 0.0;
	for (int i = -11; i <= 11; i++) {
		float x = float(i);
		vec4 p = pyr0(uv + vec2(0.0, x * pyr0Texel.y));
		float ga = tu_g(x, s0);
		float gb = tu_g(x, 2.0 * s0);
		a += p.x * ga;
		b += p.y * gb;
		wa += ga;
		wb += gb;
	}
	vec2 vr = vec2(0.0, 0.0);
	float wv = 0.0;
	for (int j = -3; j <= 3; j++) {
		float y = float(j);
		float g = tu_g(y, 1.5);
		vr += pyr0(uv + vec2(0.0, y * 0.8 * s0 * pyr0Texel.y)).zw * g;
		wv += g;
	}
	return vec4(a / wa, b / wb, vr / wv);
}

// pyr1 (quarter size, a texel = 2 field texels): from L1, adding blur up to L2 and L3
vec4 blur1h(vec2 uv)
{
	float s0 = tu_s0();
	float sa = 1.732 * s0; // L2 = 4 s0 = 2 s0 here; L1 is s0 here
	float sb = 3.873 * s0; // L3 = 8 s0 = 4 s0 here
	float a = 0.0;
	float b = 0.0;
	float wa = 0.0;
	float wb = 0.0;
	for (int i = -10; i <= 10; i++) {
		float x = float(i) * 2.0; // every other texel: L1 is already smooth at this scale
		float v = pyr0(uv + vec2(x * pyr1Texel.x, 0.0)).y;
		float ga = tu_g(x, sa);
		float gb = tu_g(x, sb);
		a += v * ga;
		b += v * gb;
		wa += ga;
		wb += gb;
	}
	// variation of scales 2 and 3, smoothed
	vec2 vr = vec2(0.0, 0.0);
	float wv = 0.0;
	for (int j = -3; j <= 3; j++) {
		float y = float(j);
		vec2 o = vec2(y * 0.8 * s0 * pyr1Texel.x, 0.0);
		vec4 q = pyr1(uv + o);
		float g = tu_g(y, 1.5);
		vr += vec2(abs(q.x - q.y), abs(q.y - pyr2(uv + o).x)) * g;
		wv += g;
	}
	return vec4(a / wa, b / wb, vr / wv);
}

vec4 blur1v(vec2 uv)
{
	float s0 = tu_s0();
	float sa = 1.732 * s0;
	float sb = 3.873 * s0;
	float a = 0.0;
	float b = 0.0;
	float wa = 0.0;
	float wb = 0.0;
	for (int i = -10; i <= 10; i++) {
		float x = float(i) * 2.0;
		vec4 p = pyr1(uv + vec2(0.0, x * pyr1Texel.y));
		float ga = tu_g(x, sa);
		float gb = tu_g(x, sb);
		a += p.x * ga;
		b += p.y * gb;
		wa += ga;
		wb += gb;
	}
	vec2 vr = vec2(0.0, 0.0);
	float wv = 0.0;
	for (int j = -3; j <= 3; j++) {
		float y = float(j);
		float g = tu_g(y, 1.5);
		vr += pyr1(uv + vec2(0.0, y * 0.8 * s0 * pyr1Texel.y)).zw * g;
		wv += g;
	}
	return vec4(a / wa, b / wb, vr / wv);
}

// pyr2 (quarter size): from L3, taps every 6 texels (L3 is already 4 s0 wide here), up to L4, L5
vec4 blur2h(vec2 uv)
{
	float s0 = tu_s0();
	float sa = 6.93 * s0 / 6.0; // L4 = 16 s0 = 8 s0 here, in steps of 6 texels
	float sb = 15.5 * s0 / 6.0; // L5 = 32 s0 = 16 s0 here
	float a = 0.0;
	float b = 0.0;
	float wa = 0.0;
	float wb = 0.0;
	for (int i = -14; i <= 14; i++) {
		float x = float(i);
		float v = pyr1(uv + vec2(x * 6.0 * pyr2Texel.x, 0.0)).y;
		float ga = tu_g(x, sa);
		float gb = tu_g(x, sb);
		a += v * ga;
		b += v * gb;
		wa += ga;
		wb += gb;
	}
	// variation of scale 4, smoothed
	float vr = 0.0;
	float wv = 0.0;
	for (int j = -3; j <= 3; j++) {
		float y = float(j);
		vec4 q = pyr2(uv + vec2(y * 1.6 * s0 * pyr2Texel.x, 0.0));
		float g = tu_g(y, 1.5);
		vr += abs(q.x - q.y) * g;
		wv += g;
	}
	return vec4(a / wa, b / wb, vr / wv, 0.0);
}

vec4 blur2v(vec2 uv)
{
	float s0 = tu_s0();
	float sa = 6.93 * s0 / 6.0;
	float sb = 15.5 * s0 / 6.0;
	float a = 0.0;
	float b = 0.0;
	float wa = 0.0;
	float wb = 0.0;
	for (int i = -14; i <= 14; i++) {
		float x = float(i);
		vec4 p = pyr2(uv + vec2(0.0, x * 6.0 * pyr2Texel.y));
		float ga = tu_g(x, sa);
		float gb = tu_g(x, sb);
		a += p.x * ga;
		b += p.y * gb;
		wa += ga;
		wb += gb;
	}
	float vr = 0.0;
	float wv = 0.0;
	for (int j = -3; j <= 3; j++) {
		float y = float(j);
		float g = tu_g(y, 1.5);
		vr += pyr2(uv + vec2(0.0, y * 1.6 * s0 * pyr2Texel.y)).z * g;
		wv += g;
	}
	return vec4(a / wa, b / wb, vr / wv, 0.0);
}

// --- the update: the least-varying scale wins each cell -------------------------------------------
vec4 update(vec2 uv)
{
	// gentle drift of the whole pattern (pixel-space rotation, so circles stay round)
	vec2 asp = vec2(fieldSize.x / fieldSize.y, 1.0);
	vec2 p = (uv - 0.5) * asp;
	// (scaled by Growth Speed too: a slow pattern cannot re-sharpen what a fast drift smears)
	float dr = drift * mix(0.35, 1.0, speed);
	p = rot(p, -rotate * dr) / pow(max(zoom, 0.5), dr);
	vec2 c0 = p / asp + 0.5;
	vec4 s = field(c0);
	if (s.g + s.b + s.a < 0.001) {
		// fresh start: multi-scale noise, so every scale has something to sort from the first tick
		vec2 q = uv * fieldSize / tu_s0();
		float n = noise(q * 0.5 + iSeed * 91.0) * 0.45 + noise(q * 0.13 + iSeed * 37.0) * 0.35
			+ noise(q * 0.035 + iSeed * 13.0) * 0.6 + tu_hash(uv * fieldSize + iSeed * 300.0) * 0.3;
		float v0 = clamp((n - 0.85) * 2.2, -1.0, 1.0);
		float k = floor(noise(q * 0.04 + iSeed * 7.0) * 5.0);
		return vec4(v0, tu_col(clamp(k, 0.0, 4.0)) * 0.6);
	}
	float l0 = pyr0(c0).x;
	float l1 = pyr0(c0).y;
	float l2 = pyr1(c0).x;
	float l3 = pyr1(c0).y;
	float l4 = pyr2(c0).x;
	float l5 = pyr2(c0).y;

	// step sizes: bolder scales take bigger steps (McCabe), tilted by Balance, breathing slowly at
	// unrelated rates so the pattern keeps re-sorting, nudged by the drums
	float t = iTime;
	float br = breathe * 0.45;
	float bal = balance * 2.0 - 1.0;
	float flowK = 1.0 + 0.8 * iFlow;
	float base = mix(0.016, 0.055, speed) * flowK;
	float a0 = base * 0.55 * (1.0 - 0.6 * bal) * (1.0 + br * sin(t * 0.31)) * (1.0 + 1.5 * iHat);
	float a1 = base * 0.7 * (1.0 - 0.3 * bal) * (1.0 + br * sin(t * 0.23 + 1.3)) * (1.0 + 0.8 * iSnare);
	float a2 = base * 0.85 * (1.0 + br * sin(t * 0.17 + 2.1)) * (1.0 + 1.2 * iSnare);
	float a3 = base * 1.0 * (1.0 + 0.3 * bal) * (1.0 + br * sin(t * 0.13 + 3.7)) * (1.0 + 0.8 * iKick);
	float a4 = base * 1.15 * (1.0 + 0.6 * bal) * (1.0 + br * sin(t * 0.11 + 5.3)) * (1.0 + 1.6 * iKick);

	// each scale's push: activator minus inhibitor; its smoothed variation (from the pyramid) decides
	// which scale wins, biased by Balance
	float d0 = l0 - l1;
	float d1 = l1 - l2;
	float d2 = l2 - l3;
	float d3 = l3 - l4;
	float d4 = l4 - l5;
	vec4 q0 = pyr0(c0);
	vec4 q1 = pyr1(c0);
	float v0 = q0.z * (1.0 + 0.5 * bal);
	float v1 = q0.w * (1.0 + 0.25 * bal);
	float v2 = q1.z;
	float v3 = q1.w * (1.0 - 0.2 * bal);
	float v4 = pyr2(c0).z * (1.0 - 0.4 * bal);

	float best = v0;
	float d = d0;
	float amt = a0;
	float k = 0.0;
	if (v1 < best) {
		best = v1;
		d = d1;
		amt = a1;
		k = 1.0;
	}
	if (v2 < best) {
		best = v2;
		d = d2;
		amt = a2;
		k = 2.0;
	}
	if (v3 < best) {
		best = v3;
		d = d3;
		amt = a3;
		k = 3.0;
	}
	if (v4 < best) {
		best = v4;
		d = d4;
		amt = a4;
		k = 4.0;
	}
	// a soft sign keeps the edges smooth instead of aliased
	float push = clamp(d * 60.0, -1.0, 1.0) * amt;
	float v = s.r + push;
	// the input lifts the field where it is bright
	vec4 inp = input(uv);
	v += inputMix * inp.a * (luma(inp.rgb) - 0.4) * 0.08;
	// a gentle leak toward zero stands in for McCabe's renormalisation: old structure fades as new
	// pushes arrive, so every scale keeps working in every cell instead of pinning at the limits
	v = clamp(v * (1.0 - leak * base), -1.0, 1.0);
	// the winning scale tints the cell
	float rate = mix(0.08, 0.006, colourMemory) * flowK;
	vec3 c = mix(s.gba, tu_col(k), rate);
	return vec4(v, max(c, vec3(0.002, 0.002, 0.002)));
}

vec4 output(vec2 uv)
{
	vec2 px = fieldTexel;
	vec4 s = field(uv);
	float v = s.r;
	float gx = field(uv + vec2(px.x, 0.0)).r - field(uv - vec2(px.x, 0.0)).r;
	float gy = field(uv + vec2(0.0, px.y)).r - field(uv - vec2(0.0, px.y)).r;
	vec3 nrm = normalize(vec3(-gx * 4.0 * relief, -gy * 4.0 * relief, 1.0));
	float lit = clamp(dot(nrm, normalize(vec3(-0.45, 0.6, 0.66))), 0.0, 1.0);
	float spec = pow(lit, 28.0);
	// the winning scales' colours, mixed; mixes of far-apart hues turn grey, so the saturation is lifted
	// back up and the value set to full (the relief and the troughs shade it)
	vec3 hsv = rgb2hsv(max(s.gba, vec3(0.0, 0.0, 0.0)));
	vec3 col = hsv2rgb(vec3(hsv.x, mix(hsv.y, 1.0, 0.55), 1.0));
	float h = 0.5 + 0.5 * v;
	// ridges carry the colour bright, troughs sink into a deep shade of the opposite hue
	vec3 deep = hsv2rgb(vec3(fract(tuPalette + iHuePhase + 0.2), 0.9, 0.2));
	vec3 c = mix(deep, col, smoothstep(0.08, 0.75, h));
	c *= 0.55 + 0.6 * lit;
	float wall = (1.0 - smoothstep(0.0, 0.12, abs(v))) * walls;
	c = mix(c, c * 0.35, wall * 0.7) + col * wall * iKick * 0.8;
	c += vec3(1.0, 0.96, 0.9) * spec * relief * 0.4 * smoothstep(0.3, 0.8, h);
	float l = luma(c);
	c = mix(vec3(l, l, l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
