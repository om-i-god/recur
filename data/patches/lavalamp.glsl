// Lava Lamp: the inside of a glowing lava lamp. Glossy blobs of hot wax bud off the pool at the
// bottom, stretch into teardrops as they rise, merge with each other on the way, and pinch back
// apart; at the top they gather in a second pool and sink again. The wax glows from inside
// (brightest near the bulb at the bottom), has a glossy rim and a hot specular highlight, and the
// lamp's glass throws two soft vertical reflections over everything. The liquid is a vivid
// contrasting colour lit from below. The feedback keeps a soft afterglow of the wax rising through
// the liquid, warped by the heat shimmer.
// Core controls: Zoom / Rotate drift and turn the afterglow, Decay sets how long it lingers,
// Hue Shift turns the wax and liquid colours together, Input Mix shows the input through the
// liquid as if the lamp stood in front of it.
// Macros: 1 heat (blob speed), 2 wax amount, 3 blob size, 4 palette, 5 stretch (round > teardrop),
// 6 gloss, 7 afterglow, 8 shimmer.

// @group Lamp
uniform float heat = 0.5; // @range 0 1 @macro 1 @label "Heat (Speed)"
uniform float waxAmount = 0.5; // @range 0 1 @macro 2 @label "Wax Amount"
uniform float blobSize = 0.5; // @range 0 1 @macro 3 @label "Blob Size"
uniform float lampPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float stretch = 0.5; // @range 0 1 @macro 5 @label "Stretch (Round > Teardrop)"
uniform float gloss = 0.5; // @range 0 1 @macro 6 @label "Gloss"
uniform float afterglow = 0.5; // @range 0 1 @macro 7 @label "Afterglow"
uniform float shimmer = 0.5; // @range 0 1 @macro 8 @label "Heat Shimmer"
// @group Glass
uniform float liquidHue = 0.78; // @range 0 1 @step 0.01 @label "Liquid Hue (from Wax)"
uniform float liquidLevel = 0.7; // @range 0.3 1 @step 0.05 @label "Liquid Brightness"
uniform float bulbGlow = 0.6; // @range 0 1 @step 0.05 @label "Bulb Glow"
uniform float reflections = 0.5; // @range 0 1 @step 0.05 @label "Glass Reflections"
uniform float pools = 0.5; // @range 0 1 @step 0.05 @label "Pool Depth"

// the wax field (x, above 1 is wax) and its slope (yz). Nine blobs ride slow up-and-down
// cycles between the two pools, stretched along their motion, plus the wavy pools at the bottom
// and top of the lamp
vec3 ll_field(vec2 p, float asp)
{
	float t = iTime * (0.08 + 0.5 * heat);
	vec3 f = vec3(0.0);
	float rs = mix(0.05, 0.13, blobSize);
	for (int i = 0; i < 9; i++) {
		float fi = float(i);
		// cheap per-blob randoms (low-discrepancy sequences, no per-pixel hashing)
		float h1 = fract(fi * 0.381966 + 0.31);
		float h2 = fract(fi * 0.5698403 + 0.17);
		float h3 = fract(fi * 0.6180340 + 0.05);
		float w = 0.35 + 0.5 * h2;
		float ph = t * w + h1 * 6.2832;
		// height runs pool to pool; the speed of that cycle stretches the blob into a teardrop
		// a slow climb and fall between the pools, easing only at the turns
		float tri = abs(fract(ph * 0.1591549) * 2.0 - 1.0);
		float y = mix(-0.04, 1.04, mix(tri, tri * tri * (3.0 - 2.0 * tri), 0.5));
		float vy = 1.0 - pow(abs(2.0 * tri - 1.0), 4.0);
		float x = (h3 - 0.5) * asp * 0.85 + 0.08 * asp * sin(t * 0.7 * w + fi * 2.3);
		float r = rs * (0.7 + 0.6 * fract(fi * 0.4142136 + 0.6)) * (0.85 + 0.15 * sin(t * 1.3 + fi));
		float sy = 1.0 + stretch * 1.4 * vy;
		vec2 d = p - vec2(x, y);
		d.y /= sy;
		// a teardrop: the trailing side of a moving blob narrows
		d.x *= 1.0 + stretch * 0.6 * vy * clamp(-d.y * sign(0.5 - fract(ph * 0.1591549)) / r, 0.0, 1.5);
		float dd = dot(d, d) + r * r * 0.25;
		float v = r * r / dd;
		f += vec3(v, -2.0 * v / dd * d.x, -2.0 * v / dd * d.y / sy);
	}
	f *= mix(0.6, 1.5, waxAmount);
	// pools: a wavy layer of wax resting at the bottom (on the bulb) and gathering at the top
	float pd = mix(0.02, 0.09, pools);
	float wb = 0.02 * sin(p.x * 9.0 + t * 2.0) + 0.012 * sin(p.x * 23.0 - t * 3.1);
	float wbx = 0.18 * cos(p.x * 9.0 + t * 2.0) + 0.276 * cos(p.x * 23.0 - t * 3.1);
	float wt = 0.015 * sin(p.x * 7.0 - t * 1.6);
	float wtx = 0.105 * cos(p.x * 7.0 - t * 1.6);
	float eb = exp(-(p.y + wb - pd) / 0.035);
	float et = 0.8 * exp(-((1.0 - p.y) + wt - pd * 0.7) / 0.03);
	f += vec3(eb + et, -eb * wbx / 0.035 - et * wtx / 0.03, -eb / 0.035 + et / 0.03);
	return f;
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	// up is +y in lamp space
	vec2 p = vec2((uv.x - 0.5) * asp, 1.0 - uv.y);
	vec3 fg = ll_field(p, asp);
	float f = fg.x;
	vec2 g = fg.yz;
	float hueW = lampPalette - 0.47 + iHuePhase;
	float hueL = hueW + liquidHue;
	// the liquid: vivid, lit from the bulb below, a little brighter down the lamp's middle
	float lit = 1.0 - p.y;
	float mid = 1.0 - 0.35 * abs(uv.x - 0.5) * 2.0;
	vec3 liquid = hsv2rgb(vec3(fract(hueL + 0.06 * lit), 0.85, liquidLevel * (0.55 + 0.45 * lit) * mid));
	liquid += hsv2rgb(vec3(fract(hueW + 0.08), 0.7, 1.0)) * bulbGlow * 0.5 * exp(-p.y * 5.0);
	// the wax: inside the threshold, shaded as a glossy bulge
	float edge = smoothstep(0.96, 1.04, f);
	float bulge = clamp((f - 1.0) * 0.8, 0.0, 1.0);
	vec3 n = normalize(vec3(-g * 0.03 / max(f, 0.6), 0.35 + bulge));
	vec3 l = normalize(vec3(-0.5, 0.6, 0.65));
	float diff = clamp(dot(n, l), 0.0, 1.0);
	float rim = 1.0 - n.z;
	vec3 hv = normalize(l + vec3(0.0, 0.0, 1.0));
	float spec = pow(clamp(dot(n, hv), 0.0, 1.0), mix(12.0, 70.0, gloss)) * (0.3 + 1.4 * gloss);
	// wax glows from inside: hottest near the bulb, deeper colour at the rim
	vec3 waxCore = hsv2rgb(vec3(fract(hueW + 0.07 * bulge), 0.8 + 0.15 * rim, 1.0));
	vec3 waxRim = hsv2rgb(vec3(fract(hueW - 0.06), 1.0, 0.75));
	vec3 wax = mix(waxCore, waxRim, clamp(rim * 1.4, 0.0, 1.0)) * (0.65 + 0.45 * diff + 0.35 * lit);
	wax += vec3(1.0, 0.95, 0.85) * spec;
	vec3 c = mix(liquid, wax, edge);
	// the glass: two soft vertical reflections
	float x1 = (uv.x - 0.2) * 14.0;
	float x2 = (uv.x - 0.83) * 30.0;
	float r1 = exp(-x1 * x1);
	float r2 = exp(-x2 * x2);
	c += vec3(1.0) * (0.22 * r1 + 0.15 * r2) * reflections;
	return vec4(c, edge);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 1.0 / iResolution;
	// the afterglow drifts upward with the heat and wavers in the shimmer
	float sh = noise(vec2(uv.x * 9.0, uv.y * 6.0 + iTime * 0.9)) - 0.5;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	p += vec2(sh * 3.0 * shimmer, 1.2 + 0.6 * heat) * px * f60;
	vec3 tr = prev(p).rgb;
	if (hueShift != 0.0)
		tr = hue_rotate(tr, hueShift * 0.5);
	float keep = pow(mix(0.5, 0.96, afterglow) * mix(0.7, 1.0, (decay - 0.8) / 0.2), f60);
	vec4 g = gen(uv);
	// wax glow lingers over the liquid only: the blobs themselves are always crisp
	vec3 c = max(g.rgb, tr * keep);
	c = mix(c, g.rgb, g.a);
	// the input seen through the liquid
	vec4 inp = input(uv);
	c = mix(c, inp.rgb * (0.6 + 0.6 * liquidLevel), inp.a * inputMix * (1.0 - g.a));
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
