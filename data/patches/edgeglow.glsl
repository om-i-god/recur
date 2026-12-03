// Edgeglow: the picture traced in neon. Every edge in the picture is found and redrawn as a
// glowing neon line whose colour follows the edge's direction (verticals one hue, horizontals
// another, every angle between a step round the colour wheel), over a dim, deeply tinted ghost of
// the picture. The lines never stay put: each frame's tracing is laid over the last, which
// streams away through a slowly turning flow and zooms outward, so every edge smears into long
// rainbow trails and anything that moves leaves a comet of outlines behind it.
// With an input selected the input is what gets traced: Input Feed (1 by default) puts it in
// fully, by its own alpha, so a camera is outlined as soon as it is picked. A still picture is
// traced in pulses: several times a second a fresh outline in the next colour leaves its edges
// and streams away, so even a still frame throws off ripples of rainbow outlines, while its
// live edges glow on top. Input Mix brings the clean input back up under the neon (on a
// square-law curve, so halfway is still mostly neon); the lines always stay on top. With no input, a built-in scene of spinning star polygons,
// rings and sweeping bars in bold colours is traced instead.
// Core controls: Zoom / Rotate pull and turn the trails, Decay sets how long they last, Hue
// Shift turns the trails' colour as they go.
// Macros: 1 edge threshold, 2 line glow, 3 smear (flow strength), 4 palette, 5 trail length,
// 6 ghost (how much of the picture shows under the lines), 7 hue by angle, 8 line width.

// @group Edges
uniform float threshold = 0.5; // @range 0 1 @macro 1 @label "Edge Threshold"
uniform float lineGlow = 1.25; // @range 0.5 2 @macro 2 @label "Line Glow"
uniform float smear = 0.5; // @range 0 1 @macro 3 @label "Smear (Flow)"
uniform float edgePalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float trail = 0.5; // @range 0 1 @macro 5 @label "Trail Length"
uniform float ghost = 0.5; // @range 0 1 @macro 6 @label "Ghost Picture"
uniform float angleHue = 0.5; // @range 0 1 @macro 7 @label "Hue By Angle"
uniform float edgeWidth = 1.5; // @range 1 2 @macro 8 @label "Line Width"
// @group Trails
uniform float flowScale = 0.5; // @range 0 1 @step 0.05 @label "Flow Scale"
uniform float rush = 1.006; // @range 1 1.02 @step 0.001 @label "Trail Rush"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float shapeSpeed = 0.5; // @range 0 1 @step 0.05 @label "Shape Speed (no input)"

// no input: spinning star polygons and rings over sweeping bars, all hard-edged
vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	float t = iTime * (0.2 + 1.6 * shapeSpeed);
	// sweeping bars of colour
	float band = floor((p.x * 0.6 - p.y * 0.9 + t * 0.08) * 5.0);
	vec3 c = hsv2rgb(vec3(fract(edgePalette + band * 0.13), 0.9, 0.5 + 0.25 * rc_mod(band, 2.0)));
	// three spinning stars
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		vec2 ctr = vec2(sin(t * (0.31 + 0.11 * fi) + fi * 2.1) * 0.55, sin(t * (0.43 + 0.09 * fi) + fi * 1.3) * 0.28);
		vec2 q = rot(p - ctr, t * (0.5 + 0.3 * fi) * (fi == 1.0 ? -1.0 : 1.0));
		float a = atan(q.y, q.x);
		float pts = 5.0 + fi;
		float r = (0.13 + 0.03 * fi) * (0.6 + 0.4 * abs(fract(a / 6.283 * pts) - 0.5) * 2.0);
		float d = length(q);
		c = mix(c, hsv2rgb(vec3(fract(edgePalette + 0.33 * fi + 0.1), 0.85, 1.0)), step(d, r));
		// a ring round each star
		c = mix(c, hsv2rgb(vec3(fract(edgePalette + 0.33 * fi + 0.55), 0.8, 0.9)), step(abs(d - r * 1.6 - 0.03 * sin(t + fi)), 0.012));
	}
	return vec4(c, 1.0);
}

vec3 eg_source(vec2 uv)
{
	vec4 inp = input(uv);
	return mix(gen(uv).rgb, inp.rgb, inp.a * inputFeed);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 1.0 / iResolution;
	// Sobel on the picture's brightness and colour
	vec2 o = px * edgeWidth;
	vec3 s00 = eg_source(uv + vec2(-o.x, -o.y));
	vec3 s10 = eg_source(uv + vec2(0.0, -o.y));
	vec3 s20 = eg_source(uv + vec2(o.x, -o.y));
	vec3 s01 = eg_source(uv + vec2(-o.x, 0.0));
	vec3 s21 = eg_source(uv + vec2(o.x, 0.0));
	vec3 s02 = eg_source(uv + vec2(-o.x, o.y));
	vec3 s12 = eg_source(uv + vec2(0.0, o.y));
	vec3 s22 = eg_source(uv + vec2(o.x, o.y));
	vec3 gx3 = (s20 + 2.0 * s21 + s22) - (s00 + 2.0 * s01 + s02);
	vec3 gy3 = (s02 + 2.0 * s12 + s22) - (s00 + 2.0 * s10 + s20);
	vec3 w = vec3(0.45, 0.4, 0.3);
	float gx = dot(gx3, w);
	float gy = dot(gy3, w);
	float mag = sqrt(gx * gx + gy * gy + 0.6 * (dot(gx3, gx3) + dot(gy3, gy3)) * 0.1);
	float lo = 0.05 + 0.6 * threshold;
	float e = smoothstep(lo, lo + 0.25, mag);
	// the neon colour: by the edge's angle (lines of one direction share a hue)
	float ang = atan(gy, gx) / 3.1416;
	// an input is traced in pulses: at each beat one outline, a step further round the colour
	// wheel, is stamped into the trails, so a still picture throws off separate rainbow outlines
	// (the live edges are drawn in output, never into the trails, so they cannot smear into a fill)
	float feedA = input(uv).a * inputFeed;
	float beat = floor(iTime * 7.0);
	float stamp = step(0.5, beat - floor((iTime - iDelta) * 7.0));
	float pulse = mix(1.0, stamp * 1.3, feedA);
	float hue = edgePalette + angleHue * ang + 0.05 * sin(iTime * 0.3) + feedA * beat * 0.09;
	vec3 neon = hsv2rgb(vec3(fract(hue), 0.9, 1.0));
	vec3 line = (neon * 1.1 + vec3(0.35) * smoothstep(lo + 0.3, lo + 0.9, mag)) * e * lineGlow * pulse;
	// the trails: stream through a slowly turning flow and rush outward
	vec2 np = uv * vec2(iResolution.x / iResolution.y, 1.0) * mix(1.0, 5.0, flowScale);
	float fa = noise(np + vec2(iTime * 0.07, -iTime * 0.05)) * 12.566;
	vec2 flow = vec2(cos(fa), sin(fa)) * smear * 2.5 * px * f60;
	vec2 p = rot(uv - 0.5, rotate) / (zoom * mix(rush, rush + 0.006, feedA)) + 0.5 - flow;
	vec3 c = prev(p).rgb * pow(sqrt(decay) * mix(mix(0.88, 0.995, trail), mix(0.95, 0.997, trail), feedA), f60);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	c = max(c, line);
	return vec4(min(c, vec3(3.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 tr = prev(uv).rgb;
	// with an input, its live edges glow white-hot over the trails (a cheap cross gradient)
	vec4 inp = input(uv);
	float feedA = inp.a * inputFeed;
	if (feedA > 0.0) {
		vec2 o = edgeWidth / iResolution;
		vec3 dx = input(uv + vec2(o.x, 0.0)).rgb - input(uv - vec2(o.x, 0.0)).rgb;
		vec3 dy = input(uv + vec2(0.0, o.y)).rgb - input(uv - vec2(0.0, o.y)).rgb;
		float mag = sqrt(dot(dx, dx) + dot(dy, dy)) * 1.6;
		float lo = 0.05 + 0.6 * threshold;
		float e = smoothstep(lo, lo + 0.25, mag) * feedA;
		vec3 neon = hsv2rgb(vec3(fract(edgePalette + floor(iTime * 7.0) * 0.09 + 0.09), 0.8, 1.0));
		tr = max(tr, (neon * 1.2 + vec3(0.25)) * e * lineGlow);
	}
	// a dim, tinted ghost of the picture under the lines
	vec3 src = eg_source(uv);
	vec3 deep = hsv2rgb(vec3(fract(edgePalette + 0.62), 0.85, 1.0));
	vec3 g = mix(src, deep * (0.3 + 0.7 * luma(src)), 0.45) * ghost * 0.9;
	g = max(g, deep * (0.1 + 0.2 * ghost));
	// Input Mix: the clean input comes up under the lines (square law: halfway is a quarter)
	float im = inputMix * inputMix * inp.a;
	g = mix(g, inp.rgb, im);
	vec3 c = g * (1.0 - min(luma(tr), 1.0) * mix(0.6, 0.85, im)) + tr;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
