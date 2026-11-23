// Ink: vivid dyes blooming in coloured water. The tank opens already full of ink (eight mature
// blooms are poured in the moment the buffer starts empty), then new drops keep landing: each
// blooms outward in a billowing cauliflower cloud with a dense rim and spreads and curls in the
// current. The inks are real dyes: where two clouds overlap their colours mix the way ink does
// (magenta into cyan makes violet), and over time the water clears again.
// The feedback buffer holds how much of each dye sits in the water (its corner texel keeps the
// tank's clock); the output lays the ink over the water, which runs from pale clear water to
// deep saturated colour (vivid blue-violet by default).
// Core controls: Zoom slowly spreads the ink outward from the centre and Rotate swirls it (both
// softened by Spread so the clouds stay legible), Decay (softened by Clearing) sets how fast the
// water clears, Hue Shift turns the dyes' colour, Input Mix pours the input's darker colours in
// as ink.
// Macros: 1 drop rate, 2 bloom size, 3 current, 4 palette, 5 water (clear > deep), 6 ink strength.

// @group Ink
uniform float dropRate = 0.5; // @range 0 1 @macro 1 @label "Drop Rate"
uniform float bloomSize = 0.5; // @range 0 1 @macro 2 @label "Bloom Size"
uniform float current = 0.5; // @range 0 1 @macro 3 @label "Current"
uniform float inkPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float waterTint = 0.5; // @range 0 1 @macro 5 @label "Water Tint (Clear > Deep)"
uniform float inkStrength = 0.5; // @range 0 1 @macro 6 @label "Ink Strength"
// @group Water
uniform float waterHue = 0.68; // @range 0 1 @step 0.01 @label "Water Hue"
uniform float clearing = 0.06; // @range 0 1 @step 0.01 @label "Clearing (Decay Strength)"
uniform float spread = 0.3; // @range 0 1 @step 0.05 @label "Spread (Zoom / Rotate Strength)"
uniform float diffuse = 0.5; // @range 0 1 @step 0.05 @label "Diffusion"
uniform float inkSpread = 0.0; // @range 0 0.8 @step 0.01 @label "Dyes Closer Together"
uniform float rimDark = 0.5; // @range 0 1 @step 0.05 @label "Dark Rims"

// the dye's colour (what it lets through) for one of the palette's three inks: by default
// magenta, cyan and yellow, so every overlap mixes to a clean secondary (violet, red, green)
vec3 ink_dye(float k)
{
	float hk = inkPalette + 0.33 + k * 0.3333 * (1.0 - inkSpread);
	return hsv2rgb(vec3(fract(hk), 1.0, 1.0));
}

// generate: fresh ink to add this frame, as absorbance per channel (0..1)
vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = uv * vec2(asp, 1.0);
	float period = mix(5.0, 1.2, dropRate);
	vec3 add = vec3(0.0);
	for (int i = 0; i < 6; i++) {
		float fi = float(i);
		float tt = iTime / period + fi / 6.0 + 0.13;
		float cyc = floor(tt);
		float age = fract(tt);
		vec2 seed = vec2(cyc * 1.31 + fi * 7.7, fi * 3.3 + 1.0);
		vec2 c = vec2(0.1 + 0.8 * rc_hash(seed), 0.12 + 0.76 * rc_hash(seed + 4.1)) * vec2(asp, 1.0);
		vec2 q = p - c;
		float d = length(q);
		float rmax = mix(0.1, 0.34, bloomSize) * (0.7 + 0.6 * rc_hash(seed + 2.7));
		// only the drops still pouring in, and only near them, cost anything
		if (age > 0.4 || d > rmax * 1.4)
			continue;
		float k = floor(rc_hash(seed + 9.3) * 3.0);
		vec2 dir = q / (d + 0.0001);
		// the bloom grows fast then slows, with a billowing, lobed edge
		float grow = sqrt(min(age * 2.5, 1.0));
		float lobes = noise(dir * 2.2 + seed * 3.0 + vec2(age * 1.2, 0.0)) * 0.7 + noise(dir * 6.0 + seed * 5.0 - vec2(0.0, age)) * 0.3;
		float rad = rmax * grow * (0.45 + 0.9 * lobes);
		float inside = smoothstep(rad, rad * 0.75, d);
		float rim = smoothstep(rad * 0.4, rad * 0.9, d);
		float live = smoothstep(0.0, 0.02, age) * (1.0 - smoothstep(0.2, 0.4, age));
		// streaky, uneven body: ink never lands as a flat disc
		float body = 0.35 + 0.9 * noise(q * 22.0 + seed * 11.0);
		float amt = inside * (0.2 + 0.8 * rim) * body * live;
		add += (vec3(1.0) - ink_dye(k)) * amt;
	}
	return vec4(min(add, vec3(1.0)), 1.0);
}

// a tank already full of ink: eight mature blooms on a jittered grid, poured in the first
// frames after the buffer starts empty (a new patch, a new size), so the patch never opens on
// bare water
vec3 ink_prepour(vec2 uv, float seed)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = uv * vec2(asp, 1.0);
	vec3 a = vec3(0.0);
	for (int i = 0; i < 8; i++) {
		float fi = float(i);
		vec2 s = vec2(fi * 3.7 + seed * 91.0, seed * 57.0 + fi * 1.3);
		vec2 cell = vec2(mod(fi, 4.0), floor(fi / 4.0));
		vec2 c = (cell + 0.25 + 0.5 * vec2(rc_hash(s), rc_hash(s + 2.3))) / vec2(4.0, 2.0) * vec2(asp, 1.0);
		vec2 q = p - c;
		float d = length(q);
		float rmax = mix(0.1, 0.27, bloomSize) * (0.75 + 0.5 * rc_hash(s + 5.1));
		if (d > rmax * 1.5)
			continue;
		vec2 dir = q / (d + 0.0001);
		float lobes = noise(dir * 2.2 + s * 3.0) * 0.7 + noise(dir * 6.0 + s * 5.0) * 0.3;
		float rad = rmax * (0.5 + 0.8 * lobes);
		float inside = smoothstep(rad, rad * 0.7, d);
		float rim = smoothstep(rad * 0.35, rad * 0.9, d);
		float body = 0.4 + 0.9 * noise(q * 18.0 + s * 11.0);
		float k = floor(rc_hash(s + 9.3) * 3.0);
		a += (vec3(1.0) - ink_dye(k)) * inside * (0.5 + 1.0 * rim) * body * 1.6;
	}
	return a;
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 1.0 / iResolution;
	// the corner texel is the tank's clock: seconds since the buffer was empty, a seed, and a
	// tag (0.25). Anything else in that texel (an empty buffer, or what another patch left
	// there) reads as a fresh tank, so the ink always opens full.
	vec3 clk = prev(px * 0.5).rgb;
	bool valid = abs(clk.b - 0.25) < 0.01 && clk.r >= 0.0 && clk.r <= 2.0 && clk.g >= 0.05 && clk.g <= 1.05;
	float age = valid ? clk.r : 0.0;
	float seed = valid ? clk.g : fract(iTime * 0.37) + 0.05;
	if (uv.x < px.x && uv.y < px.y)
		return vec4(min(age + iDelta, 2.0), seed, 0.25, 1.0);
	// no ink sample may reach the clock texel: keep every read off the first row and column
	vec2 lo = px * 1.5;
	vec2 d = uv - 0.5;
	// core Zoom / Rotate, softened: the whole tank turns and spreads slowly
	vec2 p = rot(d, rotate * spread) / mix(1.0, zoom, spread) + 0.5;
	// the current: curling flows (curl of slow noise) at two scales; the fine one pulls
	// the cloud edges out into tendrils
	vec2 np = uv * vec2(iResolution.x / iResolution.y, 1.0);
	float e = 0.04;
	vec2 b1 = np * 2.5 + vec2(iTime * 0.03, -iTime * 0.02);
	float n0 = noise(b1);
	vec2 curl = vec2(noise(b1 + vec2(0.0, e)) - n0, -(noise(b1 + vec2(e, 0.0)) - n0)) / e;
	// fine eddies: the curl of a drifting sine stream function, worked out analytically
	vec2 b2 = np * 9.0 + 1.3 * vec2(sin(np.y * 3.1 + iTime * 0.2), sin(np.x * 2.7 - iTime * 0.17));
	vec2 curl2 = vec2(-sin(b2.x + iTime * 0.3) * sin(b2.y - iTime * 0.25), -cos(b2.x + iTime * 0.3) * cos(b2.y - iTime * 0.25));
	p -= (curl * (0.3 + 2.6 * current) + curl2 * (0.15 + 1.2 * current)) * px * f60;
	// diffusion: a soft blur lets every cloud bleed outward into the clear water
	vec2 o = px * (0.8 + 1.6 * diffuse);
	vec3 a0 = prev(max(p, lo)).rgb;
	vec3 avg = (prev(max(p - vec2(o.x, 0.0), lo)).rgb + prev(max(p + vec2(o.x, 0.0), lo)).rgb + prev(max(p - vec2(0.0, o.y), lo)).rgb + prev(max(p + vec2(0.0, o.y), lo)).rgb) * 0.25;
	vec3 a = mix(a0, avg, clamp(0.18 * diffuse * f60, 0.0, 0.9));
	// the water clears (Decay, softened by Clearing)
	float keep = pow(mix(1.0, decay, clearing), f60);
	a *= keep;
	if (hueShift != 0.0)
		a = hue_rotate(a, hueShift);
	a += gen(uv).rgb * 0.13 * f60;
	vec4 inp = input(uv);
	a += (vec3(1.0) - inp.rgb) * inp.a * inputMix * 0.06 * f60;
	if (age < 0.12)
		a = max(a, ink_prepour(uv, seed));
	a = min(a, vec3(5.0));
	return vec4(a, 1.0);
}

vec4 output(vec2 uv)
{
	vec2 px = 1.5 / iResolution;
	// the clock texel shows its neighbour's ink
	vec2 su = max(uv, 2.0 / iResolution);
	vec3 a = prev(su).rgb;
	// cloud edges hold the densest dye: thicken the ink where the density changes fast
	vec3 gx = prev(su + vec2(px.x, 0.0)).rgb - a;
	vec3 gy = prev(su + vec2(0.0, px.y)).rgb - a;
	vec3 edge = sqrt(gx * gx + gy * gy);
	a += edge * rimDark * 5.0;
	float k = 0.8 + 2.4 * inkStrength;
	// the ink's own colour (the dyes mixed as on white paper) and how thickly it covers
	vec3 pig = exp(-a * k);
	float cover = smoothstep(0.25, 0.9, 1.0 - exp(-max(a.r, max(a.g, a.b)) * k * 1.3));
	vec3 hv = rgb2hsv(pig);
	hv.y = min(1.0, hv.y * 1.2);
	hv.z = max(hv.z, 0.4);
	pig = hsv2rgb(hv);
	// the water: Water Tint runs from pale clear water (0) through vivid colour (the middle) to
	// deep colour (1), with a slow
	// shimmer of light through it
	float sh = noise(uv * vec2(5.0, 3.0) + vec2(iTime * 0.05, iTime * 0.03));
	vec3 water = hsv2rgb(vec3(fract(waterHue + 0.04 * (sh - 0.5)), min(1.0, 0.1 + 1.8 * waterTint), mix(1.0, 0.3, waterTint) * (0.9 + 0.2 * sh)));
	vec3 c = mix(water, pig, cover);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
