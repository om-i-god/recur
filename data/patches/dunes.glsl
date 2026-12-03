// Dunes: a sea of wind-carved sand dunes under a low sun. Six ranks of dunes roll away to a hazy
// horizon, each with a long sun-lit windward slope in hot gold and a knife-edge crest dropping
// into a steep slip face in deep rose shadow; the near dunes carry fine wind ripples. Over the
// dunes a vivid evening sky runs from cobalt overhead through magenta to a blazing horizon with
// the sun sitting low. The wind is always blowing: sand lifts off every crest in gusts and
// streams downwind in long glowing plumes that curl and thin as they go, and the dunes creep
// slowly across the desert.
// The feedback buffer holds only the blowing sand: each frame it is carried downwind, lifted and
// stirred, and fades, while the gusts tear fresh sand off the crests. The landscape is drawn
// under it in the output.
// Core controls: Zoom / Rotate pull and turn the plumes, Decay sets how far the sand carries,
// Hue Shift turns the drifting sand's colour, Input Mix shows the input as the sky.
// Macros: 1 wind, 2 gusts (sand lifted), 3 dune height, 4 palette (time of day), 5 dune size,
// 6 crest sharpness, 7 haze, 8 drift (how fast the dunes creep).

// @group Desert
uniform float wind = 0.5; // @range 0 1 @macro 1 @label "Wind"
uniform float gusts = 0.5; // @range 0 1 @macro 2 @label "Gusts (Sand Lifted)"
uniform float duneHeight = 0.5; // @range 0 1 @macro 3 @label "Dune Height"
uniform float dunePalette = 0.5; // @range 0 1 @macro 4 @label "Palette (Time of Day)"
uniform float duneSize = 0.5; // @range 0 1 @macro 5 @label "Dune Size"
uniform float crest = 0.5; // @range 0 1 @macro 6 @label "Crest Sharpness"
uniform float haze = 0.5; // @range 0 1 @macro 7 @label "Haze"
uniform float creep = 0.5; // @range 0 1 @macro 8 @label "Drift"
// @group Light
uniform float sunX = 0.22; // @range 0 1 @step 0.01 @label "Sun Position"
uniform float sunHeight = 0.3; // @range 0 1 @step 0.01 @label "Sun Height"
uniform float ripples = 0.6; // @range 0 1 @step 0.05 @label "Wind Ripples"
uniform float shadowDepth = 0.5; // @range 0 1 @step 0.05 @label "Shadow Depth"

float du_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float du_horizon()
{
	return 0.5 - 0.08 * sunHeight;
}

// rank i's crest line at x: x = top edge (screen y), y = position along the dune (0..1, crest
// at the slip line), z = the rank's base line, w = the dune's height there
vec4 du_rank(float fi, float x)
{
	float near = fi / 5.0;
	float hz = du_horizon();
	float base = hz + 0.035 + pow(near, 1.35) * 0.62;
	float freq = mix(2.4, 0.8, near) * mix(1.6, 0.7, duneSize);
	float drift = iTime * (0.004 + 0.05 * creep) * (0.3 + near);
	float u = x * freq + drift + fi * 3.7;
	u += 0.35 * noise(vec2(u * 0.6, fi * 7.0));
	float cell = floor(u);
	float s = fract(u);
	float a = 0.7;
	float k = 1.0 + 2.0 * crest;
	float h = s < a ? pow(sin(s / a * 1.5708), k) : pow(cos((s - a) / (1.0 - a) * 1.5708), 1.0 + 0.5 * crest);
	float amp = (0.025 + 0.12 * near) * (0.6 + 0.6 * du_hash(vec2(cell, fi))) * (0.4 + 1.2 * duneHeight);
	return vec4(base - amp * h, s, base, amp);
}

// the sky colours: overhead, middle, horizon (Palette walks the time of day)
vec3 du_skycol(float y)
{
	float ph = dunePalette - 0.5;
	vec3 top = hsv2rgb(vec3(fract(0.62 + ph * 0.3), 0.85, 0.72));
	vec3 mid = hsv2rgb(vec3(fract(0.88 + ph * 0.3), 0.7, 0.92));
	vec3 low = hsv2rgb(vec3(fract(0.08 + ph * 0.2), 0.85, 1.0));
	vec3 c = mix(top, mid, smoothstep(0.0, 0.7, y));
	return mix(c, low, smoothstep(0.6, 1.0, y));
}

// fresh sand torn off the crests this frame
vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float x = uv.x * asp;
	float t = iTime;
	vec3 add = vec3(0.0);
	// nothing is torn off above the highest crest a dune can reach
	if (uv.y < du_horizon() - 0.06)
		return vec4(0.0, 0.0, 0.0, 1.0);
	for (int i = 0; i < 6; i++) {
		float fi = float(i);
		vec4 r = du_rank(fi, x);
		float above = r.x - uv.y;
		float th = 0.012 + 0.03 * fi / 5.0;
		if (above < -0.002 || above > th * 2.0)
			continue;
		// only near the crest, in gusts that sweep downwind
		float nearCrest = smoothstep(0.3, 0.64, r.y) * smoothstep(0.85, 0.72, r.y);
		float gust = noise(vec2(x * 6.0 - t * (0.5 + 1.5 * wind), fi * 5.0 + t * 0.2));
		gust = smoothstep(0.6 - 0.45 * gusts, 0.95, gust);
		float streak = 0.5 + 0.5 * noise(vec2(x * 120.0 - t * 8.0, uv.y * 300.0));
		float m = nearCrest * gust * streak * smoothstep(th * 2.0, 0.0, above);
		vec3 sandLit = hsv2rgb(vec3(fract(0.09 + (dunePalette - 0.5) * 0.2), 0.45, 1.0));
		add = max(add, sandLit * m);
	}
	return vec4(add, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 1.0 / iResolution;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	// the wind: carried downwind, lifted, and stirred into curls
	float t = iTime;
	vec2 q = uv * vec2(iResolution.x / iResolution.y, 1.0) * 5.0;
	float a = noise(q + vec2(-t * 0.6, t * 0.1)) * 6.283;
	vec2 stir = vec2(cos(a), sin(a)) * (0.4 + 0.8 * wind);
	vec2 move = vec2(1.0 + 4.5 * wind, -0.35 - 0.6 * wind) + stir;
	p -= move * px * f60;
	vec3 c = prev(p).rgb;
	// thinning: the plume spreads and fades as it goes
	vec3 side = prev(p + vec2(0.0, px.y * 1.5)).rgb;
	c = mix(c, side, 0.2);
	c *= pow(sqrt(decay) * 0.99, f60);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	c = max(c, gen(uv).rgb);
	return vec4(min(c, vec3(2.0)), 1.0);
}

vec4 output(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float x = uv.x * asp;
	float hz = du_horizon();
	float ph = dunePalette - 0.5;
	// the sky, the sun and its glow
	vec3 c = du_skycol(clamp(uv.y / hz, 0.0, 1.0));
	vec2 sp = vec2(sunX * asp, hz - 0.06 - 0.3 * sunHeight);
	float sd = length(vec2(x, uv.y) - sp);
	vec3 sunCol = hsv2rgb(vec3(fract(0.1 + ph * 0.15), 0.5, 1.0));
	c += sunCol * (smoothstep(0.055, 0.045, sd) * 1.2 + exp(-sd * 6.0) * 0.6);
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a * step(uv.y, hz + 0.1));
	vec3 hazeCol = du_skycol(1.0);
	// the ranks of dunes, near to far: the nearest rank covering the pixel wins
	for (int i = 0; i < 6; i++) {
		float fi = 5.0 - float(i);
		if (uv.y < hz - 0.05)
			break;
		vec4 r = du_rank(fi, x);
		float below = uv.y - r.x;
		if (below < 0.0)
			continue;
		float near = fi / 5.0;
		// the slip face: the shadow drops from the crest and leans back as it goes down
		float depth = below / max(r.w, 0.01);
		float shadow = smoothstep(-0.02, 0.02, r.y - 0.7 + depth * 0.28);
		// and it reaches into the foot of the next dune's slope
		shadow = max(shadow, smoothstep(-0.02, 0.02, depth * 0.16 - r.y));
		vec3 lit = hsv2rgb(vec3(fract(0.075 + ph * 0.15 + 0.02 * near), 0.8 - 0.1 * near, 1.0));
		vec3 dark = hsv2rgb(vec3(fract(0.93 + ph * 0.2), 0.75, mix(0.62, 0.35, shadowDepth)));
		// sun-facing slopes brighten toward the crest
		lit *= 0.8 + 0.25 * smoothstep(0.0, 0.7, r.y) - 0.15 * clamp(depth * 0.3, 0.0, 1.0);
		vec3 col = mix(lit, dark, shadow);
		// further down the face the light evens out into the sand between dunes
		vec3 floorCol = mix(lit, dark, 0.45) * 0.95;
		col = mix(col, floorCol, smoothstep(0.6, 2.2, depth));
		// a bright rim along the sunny crest
		col += sunCol * 0.35 * smoothstep(0.004, 0.0, below) * (1.0 - shadow);
		// wind ripples on the near dunes' sunny slopes
		float rp = sin(x * (90.0 + 40.0 * near) + below * 900.0 * (0.3 + near) + noise(vec2(x * 8.0, below * 40.0)) * 4.0);
		col *= 1.0 - ripples * 0.12 * near * smoothstep(0.4, 1.0, rp) * (1.0 - shadow * 0.5);
		// aerial perspective: far ranks fade into the horizon glow
		col = mix(col, hazeCol, (1.0 - near) * (0.25 + 0.6 * haze) * 0.8);
		c = col;
		break;
	}
	// the blowing sand, glowing in the low sun
	vec3 sand = prev(uv).rgb;
	c = c * (1.0 - min(luma(sand), 1.0) * 0.5) + sand * 1.4;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
