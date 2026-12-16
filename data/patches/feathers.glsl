// Feathers: a peacock's train in full display. Long feathers fan up from below the frame in
// overlapping tiers, the shorter inner feathers lying over the longer outer ones, each eye growing
// larger as the fan opens toward the top, every feather a little off the grid: its own angle,
// length and size. Each feather is built of fine individual barbs. Along its pale shaft loose
// golden-green barbs sweep out and thin away; at its tip the barbs carry the eye: a deep violet-blue
// heart notched where the shaft comes in, a turquoise ring, a thin bronze ring and a wide
// green-gold zone, the barbs separating at the eye's edge into fine wisps. Every feather casts a
// soft shadow on the ones behind it. The colour is iridescent: each barb's hue and gloss depend on
// the angle it meets the light, so one flank of each eye glints gold while the other runs emerald,
// and as a breeze sways the feathers the sheen slides across the train.
// The train is drawn fresh each frame; the feedback only adds a dreamy afterimage when Decay is
// raised above its rest (0.97): then Zoom / Rotate drift that afterimage. Hue Shift turns the
// plumage's colours over time, Input Mix shows the input in the eyes' hearts.
// Macros: 1 breeze, 2 eye size (how many feathers), 3 iridescence, 4 palette, 5 bloom (the fan
// slowly unfurling outward), 6 barb detail, 7 sheen, 8 fan spread.

// @group Plumage
uniform float breeze = 0.5; // @range 0 1 @macro 1 @label "Breeze"
uniform float eyeSize = 0.5; // @range 0 1 @macro 2 @label "Eye Size"
uniform float iridescence = 0.5; // @range 0 1 @macro 3 @label "Iridescence"
uniform float plumePalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float bloom = 0.5; // @range 0 1 @macro 5 @label "Bloom"
uniform float barbDetail = 0.5; // @range 0 1 @macro 6 @label "Barb Detail"
uniform float sheen = 0.5; // @range 0 1 @macro 7 @label "Sheen"
uniform float spread = 0.5; // @range 0 1 @macro 8 @label "Fan Spread"
// @group Look
uniform float fanCentre = 0.5; // @range 0 1 @step 0.01 @label "Fan Centre"
uniform float depthShade = 0.5; // @range 0 1 @step 0.05 @label "Depth Shading"
uniform float flutter = 0.5; // @range 0 1 @step 0.05 @label "Barb Flutter"


float fe_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// the train's clocks: x = the breeze, y = the bloom; they run at the knobs' speeds, so turning a
// knob (or a sound driving it) changes the pace without a jolt
// @state clock 1x1 full
// @step tick -> clock
vec4 tick(vec2 uv)
{
	return clock(vec2(0.5)) + iDelta * vec4(0.35 + 0.6 * breeze, 0.01 + 0.06 * bloom, 0.0, 0.0);
}

// a barb line across phase u: 1 on the barb, 0 in the gap; width = the share of each period the
// barb fills, pu = one pixel in u (lines fade to their average when they get finer than a pixel)
float fe_line(float u, float width, float pu)
{
	float f = 1.0 - abs(fract(u) - 0.5) * 2.0;
	float l = smoothstep(1.0 - width - pu, 1.0 - width + pu, f);
	return mix(l, width, smoothstep(0.25, 0.6, pu));
}

// one feather of tier k, column j, painted over c (with its shadow on what lies behind).
// lr, th: the point in the fan's log-polar frame; pxl: one pixel in log units here.
void fe_feather(float lr, float th, float pxl, float k, float j, float cell, float rowSp, vec4 clk,
                vec3 green, vec3 gold, vec3 turq, vec3 cobalt, vec3 navy, vec3 violet, vec3 bronze,
                vec3 shaftC, vec4 inp, inout vec3 c)
{
	float h1 = fe_hash(vec2(k, j) + 0.17);
	float h2 = fract(h1 * 37.17 + 0.31);
	float h3 = fract(h1 * 91.73 + 0.57);
	float h4 = fract(h1 * 13.37 + 0.11);
	float size = 0.82 + 0.34 * h3;
	float lrf = (k + clk.y + 0.32 * (h2 - 0.5)) * rowSp;
	float thf = (j + 0.5 * mod(k, 2.0) + 0.22 * (fe_hash(vec2(k, 3.7)) - 0.5) + 0.26 * (h1 - 0.5)) * cell;
	// the breeze sways the feathers, the outer ones more
	thf += (0.01 + 0.03 * breeze) * sin(clk.x + lrf * 2.5 + h4 * 6.283) * (1.0 + lrf);
	float sx = 0.42 * cell * size;
	float sy = 0.6 * cell * size;
	vec2 e = vec2((th - thf) / sx, (lr - lrf) / sy);
	if (e.y > 1.5 || e.y < -3.3 || abs(e.x) > 1.45)
		return;
	float v = abs(e.x);
	float de = length(vec2(e.x / (1.0 + 0.12 * clamp(e.y, -1.0, 1.0)), e.y));
	bool vaneOn = e.y < 0.25 && v < 0.95;
	bool eyeOn = de < 1.42;
	if (!vaneOn && !eyeOn)
		return;
	float pe = pxl / sx;
	float nb = mix(14.0, 26.0, barbDetail);
	// the light: where a barb points relative to it decides its gloss and its hue
	float lightA = 0.7 + 0.5 * sin(clk.x * 0.31 + 1.0);
	float irk = 0.4 + 1.4 * iridescence;
	float vane = 0.65;

	// its shadow on the feathers behind
	float shE = smoothstep(1.2, 0.8, length(vec2(e.x - 0.1, e.y + 0.16)));
	float shV = smoothstep(0.85, 0.4, v) * smoothstep(-3.0, -1.0, e.y) * smoothstep(0.3, -0.3, e.y) * 0.5;
	c *= 1.0 - depthShade * 0.6 * max(shE, shV);

	// --- the lower vane: loose barbs sweeping out and up from the shaft, thinning toward the base
	if (vaneOn) {
		float bp = (v - 0.5 * e.y) * nb * 0.55;
		float bh = fe_hash(vec2(floor(bp) + (e.x > 0.0 ? 50.0 : 0.0), h1 * 97.0));
		vane = (0.3 + 0.45 * bh) * (0.55 + 0.45 * smoothstep(-3.0, -0.6, e.y));
		float loose = fe_line(bp + flutter * 0.25 * sin(clk.x * 3.0 + bh * 20.0 + e.y), 0.45, nb * 0.55 * pe * 1.5);
		loose *= smoothstep(vane + 0.05, vane - 0.05, v) * smoothstep(-3.3, -2.6, e.y) * smoothstep(0.2, -0.4, e.y);
		loose *= 0.7 + 0.3 * bh;
		float kL = cos(2.0 * (e.x / (0.2 + v) + thf - lightA));
		vec3 looseC = mix(mix(bronze, green, 0.5 + 0.5 * kL * irk * 0.6), gold, 0.3 + 0.3 * sin(bh * 6.283));
		float gl = 0.5 + 0.5 * kL;
		gl *= gl;
		looseC *= 0.75 + 0.6 * sheen * gl * gl;
		c = mix(c, looseC, loose);
	}

	// --- the eye: the barbs leave the shaft running up its middle and sweep out toward the tip,
	// the rings painted along them
	if (eyeOn) {
		float u = (e.y - 1.15 * v + 0.3 * v * v) * nb * 0.75 + (e.x > 0.0 ? 0.5 : 0.0);
		float ub = floor(u);
		float bhe = fe_hash(vec2(ub + (e.x > 0.0 ? 77.0 : 0.0), h1 * 53.0));
		float pu = nb * 0.75 * pe * 1.6;
		// each barb ends at its own length; past the eye's edge they part into fine wisps
		float flu = flutter * 0.04 * sin(clk.x * 2.7 + ub * 1.7);
		float len = 0.95 + 0.14 * bhe + flu;
		float solid = smoothstep(len - 0.06, len - 0.16, de);
		float parted = fe_line(u, 0.55, pu) * smoothstep(len + 0.01, len - 0.02, de);
		float wisp = fe_line(u, 0.25, pu) * smoothstep(len + 0.1 + 0.22 * bhe, len, de) * smoothstep(-0.9, -0.6, e.y);
		float eyeA = max(solid, max(parted, wisp * 0.85));
		// the rings: a heart-shaped core notched at the shaft, turquoise, a thin bronze ring, green-gold
		float dc = length(vec2(e.x * 1.1, (e.y + 0.22) * 1.15)) + 0.28 * exp(-e.x * e.x * 40.0) * smoothstep(0.0, -0.3, e.y + 0.22);
		float dt = length(vec2(e.x * 1.08, (e.y + 0.2) * 1.12)) + 0.2 * exp(-e.x * e.x * 22.0) * smoothstep(0.0, -0.3, e.y + 0.2);
		float phi = 0.9 * e.x / (0.25 + v) + 0.3 * e.y + thf;
		float cph = cos(2.0 * (phi - lightA));
		float kk = cph * irk * 0.7 + 0.8 * sin(h4 * 6.283 + clk.x * 0.2);
		float aa = pe * 1.5;
		vec3 zone = mix(green, gold, 0.5 + 0.45 * sin(kk + 0.3));
		zone *= 0.6 + 0.5 * smoothstep(0.95, 0.5, de);
		vec3 fringe = mix(bronze, gold, 0.35);
		vec3 ec = mix(zone, fringe, smoothstep(0.86 - aa, 0.92 + aa, de));
		ec = mix(ec, bronze * 0.8, smoothstep(0.6 + aa, 0.57 - aa, dt));
		ec = mix(ec, mix(turq, cobalt, 0.5 + 0.5 * sin(kk)) * (0.8 + 0.3 * smoothstep(0.5, 0.38, dt)), smoothstep(0.52 + aa, 0.49 - aa, dt));
		vec3 coreC = mix(navy, violet, 0.5 + 0.5 * sin(kk + 1.5)) * (0.65 + 0.7 * smoothstep(0.32, 0.0, length(vec2(e.x + 0.07, e.y + 0.12))));
		coreC = mix(coreC, inp.rgb, inputMix * inp.a);
		ec = mix(ec, coreC, smoothstep(0.38 + aa, 0.35 - aa, dc));
		// the barbs show through the colour, and each catches the light at its own angle
		float lineSoft = fe_line(u, 0.6, pu);
		float gloss = 0.5 + 0.5 * cph;
		gloss *= gloss;
		gloss *= gloss * (0.5 + 0.5 * cph);
		ec *= 0.68 + 0.34 * lineSoft + 0.5 * sheen * gloss;
		vec3 wispC = mix(fringe, mix(bronze, green, 0.5), 0.5);
		ec = mix(wispC, ec, max(solid, parted));
		c = mix(c, ec, eyeA);
	}

	// --- the shaft, a pale quill running up into the eye's notch
	float shaft = smoothstep(0.025 + pe, 0.025 - pe, v) * smoothstep(-0.45, -0.6, e.y) * smoothstep(-3.3, -2.8, e.y);
	c = mix(c, shaftC, shaft * 0.6);
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = vec2((uv.x - 0.5) * asp, 0.5 - uv.y);
	vec4 clk = clock(vec2(0.5));
	float hp = (plumePalette - 0.5) * 0.25 + iHuePhase;
	vec3 green = hsv2rgb(vec3(fract(0.36 + hp), 0.9, 0.62));
	vec3 gold = hsv2rgb(vec3(fract(0.14 + hp), 0.8, 0.8));
	vec3 turq = hsv2rgb(vec3(fract(0.49 + hp), 0.85, 1.0));
	vec3 cobalt = hsv2rgb(vec3(fract(0.59 + hp), 0.9, 1.0));
	vec3 navy = hsv2rgb(vec3(fract(0.66 + hp), 0.95, 0.35));
	vec3 violet = hsv2rgb(vec3(fract(0.74 + hp), 0.85, 0.45));
	vec3 bronze = hsv2rgb(vec3(fract(0.07 + hp), 0.85, 0.65));
	vec3 shaftC = hsv2rgb(vec3(fract(0.11 + hp), 0.45, 0.75));
	vec4 inp = input(uv);
	// the fan's root sits below the frame
	vec2 p = q - vec2((fanCentre - 0.5) * asp, -1.4);
	float r = length(p);
	float lr = log(r);
	float th = atan(p.x, p.y) / mix(1.3, 0.75, spread);
	float cell = mix(0.24, 0.13, 1.0 - eyeSize);
	float rowSp = 0.95 * cell;
	float pxl = 1.0 / (iResolution.y * r) / mix(1.3, 0.75, spread);
	// the deepest plumage, glimpsed between the feathers
	vec3 c = hsv2rgb(vec3(fract(0.4 + hp), 0.85, 0.1 + 0.06 * noise(vec2(th * 30.0, lr * 4.0))));
	// tiers from the outermost (longest feathers, at the back) to the innermost (on top)
	float kp = floor(lr / rowSp - clk.y);
	for (int i = 0; i < 4; i++) {
		float k = kp + 2.0 - float(i);
		float a = th / cell - 0.5 * mod(k, 2.0) - 0.22 * (fe_hash(vec2(k, 3.7)) - 0.5);
		float j0 = floor(a);
		fe_feather(lr, th, pxl, k, j0, cell, rowSp, clk, green, gold, turq, cobalt, navy, violet, bronze, shaftC, inp, c);
		fe_feather(lr, th, pxl, k, j0 + 1.0, cell, rowSp, clk, green, gold, turq, cobalt, navy, violet, bronze, shaftC, inp, c);
	}
	// a broad sheen drifting over the train as it sways
	float sh = 0.5 + 0.5 * sin(th * 3.0 - lr * 2.0 + clk.x * 0.4);
	c *= 0.82 + 0.55 * sheen * sh * sh * sh;
	// and where it falls the colours slide: green toward turquoise, gold toward green
	c = hue_rotate(c, (0.02 + 0.06 * iridescence) * (sh * sh - 0.35));
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 g = gen(uv).rgb;
	float keep = smoothstep(0.97, 1.0, decay) * 0.85;
	vec3 o = prev(p).rgb;
	if (hueShift != 0.0)
		o = hue_rotate(o, hueShift);
	return vec4(mix(g, max(g, o), keep), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	vec2 q = uv - 0.5;
	c *= 1.0 - 0.3 * dot(q, q) * 1.6;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
