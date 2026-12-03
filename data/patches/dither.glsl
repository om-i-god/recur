// Dither: a low-res pixel landscape in a limited palette, shaded with an ordered (Bayer) dither
// the way old computers drew gradients. A sun hangs in a banded sunset sky, clouds drift and
// change shape across it, a far mountain range and nearer hills roll past at their own speeds,
// a lake below mirrors the sky and the peaks with a rippling sun glint, and pine trees on the
// near shore slide by fastest. Everything is drawn from two short colour ramps (a warm one for
// light, sky and water, a cool one for the land), a handful of colours each, and every gradient
// between two colours is a checker of chunky pixels.
// The feedback buffer is the sky's weather: clouds are a density field the wind carries along,
// slowly reshaping toward new cloud as they go and thinning away with Decay.
// Core controls: Zoom / Rotate pull and turn the drifting clouds about the horizon (scaled by
// Cloud Pull), Decay sets how fast clouds thin out, Hue Shift turns the whole palette over time,
// Input Mix pixelates and dithers the input into the scene's palette.
// Macros: 1 pixel size, 2 scroll speed, 3 wind, 4 palette, 5 sun height, 6 colour levels,
// 7 cloud cover, 8 ruggedness.

// @group Scene
uniform float pixelSize = 6.0; // @range 2 10 @step 1 @int @macro 1 @label "Pixel Size"
uniform float scrollSpeed = 0.5; // @range 0 1 @macro 2 @label "Scroll Speed"
uniform float wind = 0.5; // @range 0 1 @macro 3 @label "Wind"
uniform float ditherPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float sunHeight = 0.5; // @range 0 1 @macro 5 @label "Sun Height"
uniform float levels = 6.0; // @range 3 9 @step 1 @int @macro 6 @label "Colour Levels"
uniform float cloudCover = 0.5; // @range 0 1 @macro 7 @label "Cloud Cover"
uniform float rugged = 0.5; // @range 0 1 @macro 8 @label "Ruggedness"
// @group Look
uniform float horizon = 0.42; // @range 0.3 0.55 @step 0.01 @label "Horizon"
uniform float trees = 0.6; // @range 0 1 @step 0.05 @label "Trees"
uniform float ditherAmount = 1.0; // @range 0 1 @step 0.05 @label "Dither"
uniform float cloudPull = 0.3; // @range 0 1 @step 0.05 @label "Cloud Pull (Zoom / Rotate Strength)"
uniform float rampSpan = 0.4; // @range 0.1 0.7 @step 0.01 @label "Warm Ramp Span"

float dt_bayer2(vec2 a)
{
	a = floor(a);
	return fract(a.x * 0.5 + a.y * a.y * 0.75);
}

// 8 x 8 ordered-dither threshold in 0..1
float dt_bayer(vec2 a)
{
	return dt_bayer2(a * 0.25) * 0.0625 + dt_bayer2(a * 0.5) * 0.25 + dt_bayer2(a);
}

float dt_fbm(float x, float seed)
{
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * noise(vec2(x, seed));
		x *= 2.03;
		a *= 0.5;
		seed += 7.1;
	}
	return v * 1.14;
}

// the warm ramp (light, sky, water) and the cool ramp (land), t in 0..1
vec3 dt_ramp(float t, float cool)
{
	float h0 = ditherPalette + 0.25 + iHuePhase;
	vec3 warm = hsv2rgb(vec3(fract(h0 + rampSpan * t), mix(0.85, 0.45, t * t), mix(0.34, 1.0, t)));
	vec3 land = hsv2rgb(vec3(fract(h0 - 0.15 - 0.35 * t), mix(0.8, 0.6, t), mix(0.3, 0.95, t)));
	return mix(warm, land, cool);
}

// new cloud for this moment: banks of noise above the horizon, carried by the wind
// The ridge lines only change across x, so the generate pass works them out once per column, in
// the bottom two rows (below the horizon, where there are no clouds): the bottom row holds the far
// range (g) and the near hills (b), the row above it the shore (g). The output reads them back.
float dt_scroll()
{
	return iTime * (0.02 + 0.3 * scrollSpeed);
}

vec4 dt_ridges(vec2 qx)
{
	// qx.x = scene x at this column (q.x), qx.y = row from the bottom
	return gen(vec2(qx.x * iResolution.y / iResolution.x, 1.0 - (qx.y + 0.5) / iResolution.y));
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float y = 1.0 - uv.y;
	float row = y * iResolution.y;
	if (row < 2.0) {
		float x = uv.x * asp;
		float scroll = dt_scroll();
		if (row < 1.0)
			return vec4(0.0, dt_fbm(x * (1.2 + rugged) + scroll * 0.15, 1.0), dt_fbm(x * 2.4 + scroll * 0.4, 5.0), 1.0);
		return vec4(0.0, dt_fbm(x * 3.0 + scroll * 0.8, 9.0), 0.0, 1.0);
	}
	// clouds only live above horizon + 0.04 (the density is faded to nothing below it)
	if (y <= horizon + 0.04)
		return vec4(0.0, 0.0, 0.0, 1.0);
	float drift = iTime * (0.004 + 0.05 * wind);
	vec2 q = vec2(uv.x * asp - drift, y);
	float n = noise(q * vec2(3.0, 9.0)) * 0.55 + noise(q * vec2(7.0, 19.0) + 3.1) * 0.3 + noise(q * vec2(15.0, 40.0) + 7.7) * 0.15;
	float cut = 0.72 - 0.4 * cloudCover;
	float d = smoothstep(cut, cut + 0.12, n);
	// clouds sit in the sky, thickest a little above the horizon
	d *= smoothstep(horizon + 0.04, horizon + 0.14, y) * (1.0 - 0.5 * smoothstep(0.7, 1.0, y));
	return vec4(d, 0.0, 0.0, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	float asp = iResolution.x / iResolution.y;
	// the wind carries the clouds; Zoom / Rotate pull and turn them about the horizon
	vec2 hz = vec2(0.5, 1.0 - horizon);
	vec2 d = (uv - hz) * vec2(asp, 1.0);
	vec2 p = rot(d, rotate * cloudPull) / mix(1.0, zoom, cloudPull) / vec2(asp, 1.0) + hz;
	p.x -= (0.004 + 0.05 * wind) / asp * iDelta;
	vec4 pc = prev(p);
	float target = gen(uv).r;
	// G = 1 marks a buffer that has been seeded; an empty one takes the clouds at once
	float dens = pc.g > 0.5 ? mix(pc.r, target, 1.0 - pow(0.97, f60)) : target;
	dens *= mix(1.0, decay, 0.15);
	return vec4(dens, 1.0, 0.0, 1.0);
}

// the scene above the waterline at q (x across in height units, y up from the bottom, 0..1):
// x = shade 0..1, y = ramp (0 warm, 1 cool)
vec2 dt_upper(vec2 q, vec2 sun, float clouds, float scroll)
{
	float hy = clamp((q.y - horizon) / (1.0 - horizon), 0.0, 1.0);
	float shade = mix(0.92, 0.18, pow(hy, 0.75));
	float sd = length(q - sun);
	shade += exp(-sd * 7.0) * 0.35;
	// clouds, lit from below by the low sun
	float cl = smoothstep(0.15, 0.55, clouds);
	shade = mix(shade, 0.82 - 0.35 * hy + 0.1 * exp(-sd * 4.0), cl);
	shade = mix(shade, 1.0, step(sd, 0.075));
	vec2 r = vec2(shade, 0.0);
	float amp = 0.08 + 0.18 * rugged;
	// (dt_fbm stays under 1, so above horizon + 0.03 + amp there are no peaks to work out)
	if (q.y >= horizon + 0.03 + amp)
		return r;
	vec4 rg = dt_ridges(vec2(q.x, 0.0));
	// the far range: a violet silhouette with a sunlit crest, paler again in the haze at its foot
	float hf = horizon + 0.03 + amp * rg.g;
	if (q.y < hf)
		r = vec2(0.46 - 0.16 * smoothstep(hf - 0.008, hf - 0.04, q.y) + 0.12 * smoothstep(horizon + 0.05, horizon, q.y), 0.0);
	// the nearer hills, in the land colours
	if (q.y >= horizon + 0.005 + amp * 0.45)
		return r;
	float hm = horizon + 0.005 + amp * 0.45 * rg.b;
	if (q.y < hm)
		r = vec2(0.42 + 0.1 * noise(q * vec2(30.0, 60.0)), 1.0);
	return r;
}

vec4 output(vec2 uv)
{
	vec2 res = iResolution;
	float asp = res.x / res.y;
	float ps = max(floor(pixelSize + 0.5), 1.0);
	vec2 cell = floor(uv * res / ps);
	vec2 cuv = (cell + 0.5) * ps / res;
	// scene coordinates: x across in height units, y up
	vec2 q = vec2(cuv.x * asp, 1.0 - cuv.y);
	float t = iTime;
	float scroll = dt_scroll();
	vec2 sun = vec2(asp * 0.62, horizon + mix(0.06, 0.42, sunHeight));
	vec2 sh = vec2(0.0, 0.0);
	// the near shore and its trees
	// (the shore line stays under horizon * 0.42 + 0.02 and the pines under 0.4 above it: higher up
	// neither is needed, and a stand-in shore keeps every test below false)
	float shoreMax = horizon * 0.42 + 0.02;
	bool nearShore = q.y < shoreMax + 0.41;
	float shore = nearShore ? horizon * 0.42 + 0.02 * dt_ridges(vec2(q.x, 1.0)).g : shoreMax;
	if (q.y >= horizon) {
		sh = dt_upper(q, sun, prev(cuv).r, scroll);
	} else if (q.y > shore) {
		// the lake mirrors the sky and the peaks, broken into ripples, with the sun's glint
		float depth = (horizon - q.y) / (horizon - shore);
		float wob = sin(q.y * 140.0 + t * 2.0) * 0.006 * (0.3 + depth);
		vec2 m = vec2(q.x + wob, 2.0 * horizon - q.y);
		sh = dt_upper(m, sun, prev(vec2(m.x / asp, 1.0 - m.y)).r, scroll);
		sh.x = sh.x * 0.85 - 0.04 * depth;
		float glint = step(abs(q.x - sun.x + wob * 3.0), 0.05 + 0.08 * depth) * step(0.55, noise(vec2(q.x * 60.0, q.y * 300.0 - t * 3.0)));
		sh = mix(sh, vec2(0.95, 0.0), glint * (1.0 - depth * 0.5));
	} else {
		// grassy shore, a dappled cool slope
		sh = vec2(0.5 + 0.15 * noise(q * vec2(40.0, 80.0) + vec2(scroll * 30.0, 0.0)) - 0.25 * (shore - q.y) / shore, 1.0);
	}
	// pines on the near shore, scrolling past fastest; lit on the side facing the sun
	if (nearShore) {
		float tx = q.x * 5.0 + scroll * 2.2;
		float ti = floor(tx);
		float tf = fract(tx) - 0.5;
		float th = rc_hash(vec2(ti, 3.0));
		float base = shore - 0.02;
		float top = base + mix(0.18, 0.42, rc_hash(vec2(ti, 7.0)));
		float yy = (top - q.y) / (top - base);
		float tier = fract(yy * 4.0);
		float wdt = (0.06 + 0.12 * yy) * (0.6 + 0.4 * tier) * 5.0 * 0.45;
		if (th < trees && q.y > base - 0.05 && q.y < top && abs(tf) < wdt)
			sh = vec2(0.2 + 0.22 * step(0.0, tf * sign(sun.x - q.x)) * step(0.4, tier), 1.0);
		if (th < trees && q.y <= base && q.y > base - 0.05 && abs(tf) < 0.04)
			sh = vec2(0.12, 0.0);
	}
	// the input, pixelated into the same palette
	vec4 inp = input(cuv);
	sh.x = mix(sh.x, luma(inp.rgb), inputMix * inp.a);
	// quantise to the palette with the ordered dither
	float n = max(floor(levels + 0.5), 2.0) - 1.0;
	float th8 = (dt_bayer(cell) - 0.5) * ditherAmount;
	float lv = clamp(floor(clamp(sh.x, 0.0, 1.0) * n + th8 + 0.5), 0.0, n);
	vec3 c = dt_ramp(lv / n, sh.y);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
