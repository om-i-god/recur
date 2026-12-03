// Topo: a living topographic map. Rolling terrain drifts and slowly reshapes under the map:
// valleys flood into blue lakes and seas, hills rise through green lowlands, gold and orange
// uplands to red ridges and white peaks, every band a bold hypsometric tint, hill-shaded from
// the north-west. Contour lines trace each level, with every fifth (index) contour drawn heavier,
// and the coastline glows. As the land shifts, the feedback leaves fading ghosts of the contour
// lines behind, like a survey redrawn over itself.
// Core controls: Zoom / Rotate drift and turn the contour ghosts, Decay sets how long they last,
// Hue Shift turns the tint ramp, Input Mix raises the input's bright areas into the terrain as
// extra height.
// Macros: 1 drift speed, 2 relief (contour count), 3 sea level, 4 palette, 5 roughness,
// 6 scale, 7 line weight, 8 contour ghosts.

// @group Terrain
uniform float driftSpeed = 0.5; // @range 0 1 @macro 1 @label "Drift Speed"
uniform float relief = 14.0; // @range 6 22 @macro 2 @label "Contours (Relief)"
uniform float seaLevel = 0.35; // @range 0.1 0.6 @macro 3 @label "Sea Level"
uniform float topoPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float roughness = 0.5; // @range 0 1 @macro 5 @label "Roughness"
uniform float mapScale = 2.5; // @range 1 4 @macro 6 @label "Map Scale"
uniform float lineWeight = 0.5; // @range 0 1 @macro 7 @label "Line Weight"
uniform float ghosts = 0.5; // @range 0 1 @macro 8 @label "Contour Ghosts"
// @group Map
uniform float morph = 0.5; // @range 0 1 @step 0.05 @label "Reshaping"
uniform float shading = 0.6; // @range 0 1 @step 0.05 @label "Hill Shading"
uniform float tintSat = 0.9; // @range 0.3 1 @step 0.05 @label "Tint Saturation"
uniform float indexEvery = 5.0; // @range 2 10 @step 1 @int @label "Index Contour Every"
uniform float coastGlow = 0.6; // @range 0 1 @step 0.05 @label "Coast Glow"

// fbm terrain in 0..1, drifting and slowly reshaping
float tp_height(vec2 p)
{
	float t = iTime * (0.01 + 0.08 * driftSpeed);
	p += vec2(t * 1.3, t * 0.6);
	float m = iTime * 0.03 * morph;
	float h = 0.0;
	float a = 0.5;
	float gain = mix(0.35, 0.6, roughness);
	for (int i = 0; i < 5; i++) {
		h += a * noise(p + vec2(m, -m * 0.7) * float(i + 1));
		p = rot(p, 0.9) * 2.03 + vec2(3.1, 1.7);
		a *= gain;
	}
	h /= 0.5 * (1.0 + gain + gain * gain + gain * gain * gain + gain * gain * gain * gain);
	return clamp((h - 0.5) * 1.7 + 0.5, 0.0, 0.995);
}

// the hypsometric ramp: deep sea, shallows, lowland, upland, ridge, peak
vec3 tp_tint(float h)
{
	float hb = topoPalette - 0.5 + iHuePhase;
	if (h < seaLevel) {
		float d = h / max(seaLevel, 0.01);
		return hsv2rgb(vec3(fract(0.6 + hb - 0.06 * d), tintSat, 0.55 + 0.4 * d));
	}
	float u = (h - seaLevel) / max(0.85 - seaLevel, 0.01);
	// green -> yellow -> orange -> red -> magenta -> violet, white only on the highest peaks
	float hue = mix(0.36, -0.2, clamp(u, 0.0, 1.0));
	float sat = tintSat * mix(1.0, 0.3, smoothstep(0.97, 1.1, u));
	return hsv2rgb(vec3(fract(hue + hb), sat, 0.8 + 0.2 * clamp(u, 0.0, 1.0)));
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0) * mapScale;
	float h = tp_height(p);
	vec4 inp = input(uv);
	h += luma(inp.rgb) * inp.a * inputMix * 0.35;
	// slope for hill shading, from the screen-space derivative
	float e = mapScale / iResolution.y;
	vec3 n = normalize(vec3(-dFdx(h) / e, -dFdy(h) / e, 0.25));
	float sh = dot(n, normalize(vec3(-0.6, -0.6, 0.55)));
	float steps = floor(relief + 0.5);
	// quantised tint: each contour band one flat colour, like a printed map
	float band = (floor(h * steps) + 0.5) / steps;
	vec3 c = tp_tint(band);
	float land = step(seaLevel, h);
	c *= mix(1.0, 0.75 + 0.5 * sh, shading * land);
	// contour lines, a constant width on screen; index contours heavier
	float v = h * steps;
	float fw = abs(dFdx(v)) + abs(dFdy(v)) + 1e-4;
	float dl = abs(fract(v + 0.5) - 0.5) / fw;
	float idx = step(rc_mod(floor(v + 0.5), floor(indexEvery + 0.5)), 0.5);
	float wid = mix(0.4, 1.6, lineWeight) * (1.0 + idx * 0.9);
	float line = 1.0 - smoothstep(wid * 0.5, wid * 0.5 + 1.0, dl);
	vec3 ink = hsv2rgb(vec3(fract(0.05 + topoPalette - 0.5 + iHuePhase), 0.9, 0.35));
	ink = mix(ink, hsv2rgb(vec3(fract(0.58 + topoPalette - 0.5 + iHuePhase), 0.8, 1.0)), 1.0 - land);
	c = mix(c, ink, line * 0.85);
	// the coast glows
	float vs = (h - seaLevel) * steps;
	float fs = abs(dFdx(vs)) + abs(dFdy(vs)) + 1e-4;
	float coast = exp(-abs(vs) / fs * 0.35) * coastGlow;
	c += vec3(0.7, 1.0, 1.0) * coast;
	return vec4(min(c, vec3(1.0)), line);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec4 g = gen(uv);
	vec3 tr = prev(p).rgb;
	if (hueShift != 0.0)
		tr = hue_rotate(tr, hueShift);
	// contour ghosts: the old map lingers under the new one, so lines that move leave fading
	// echoes; the current lines are always crisp
	float keep = pow(mix(0.5, 0.94, ghosts) * mix(0.85, 1.0, (decay - 0.8) / 0.2), f60);
	vec3 c = mix(mix(g.rgb, tr, keep), g.rgb, g.a);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
