// Pixelsort: the glitch-art pixel sort, shimmering. Wherever the picture's brightness falls
// inside a band (between Threshold and Threshold + Band Width), its pixels run in streaks along
// the sort direction, brighter pixels running further over darker ones, in thin lines each with
// its own length and speed, and stop hard where the brightness leaves the band, so the picture
// melts into combed curtains of colour while the parts outside the band stay crisp. The band edges
// wobble line by line, so the curtains shimmer, and the streaks shift hue as they run.
// This is an approximation by directional streaks fed back frame to frame, not a true sort.
// With an input selected the input is what gets sorted: Input Feed (1 by default) puts it in
// fully, by its own alpha, so a camera is sorted as soon as it is picked. Input Mix lays the
// clean input back over the result. With no input, rolling bright waves of colour and glowing
// suns are sorted instead.
// Core controls: Decay darkens a streak toward its tail, Hue Shift turns the streaks' colour,
// Zoom and Rotate are not used (the streak direction is its own control).
// Macros: 1 threshold (band bottom), 2 streak length, 3 direction, 4 shimmer, 5 palette,
// 6 band width.

// @group Sort
uniform float threshold = 0.25; // @range 0 0.5 @macro 1 @label "Threshold"
uniform float streakLen = 0.5; // @range 0 1 @macro 2 @label "Streak Length"
uniform float sortAngle = 0.5; // @range 0 1 @macro 3 @label "Direction (Round The Clock, Middle = Down)"
uniform float shimmer = 0.5; // @range 0 1 @macro 4 @label "Shimmer"
uniform float sortPalette = 0.5; // @range 0 1 @macro 5 @label "Palette"
uniform float bandWidth = 0.9; // @range 0.2 1.6 @macro 6 @label "Band Width"
// @group Streaks
uniform float lineWidth = 3.0; // @range 1 8 @step 1 @int @label "Line Width (px)"
uniform float streakSpeed = 9.0; // @range 2 20 @step 0.5 @label "Streak Speed (px/frame)"
uniform float streakHue = 0.5; // @range 0 1 @step 0.05 @label "Streak Hue Drift"
uniform float tailFade = 0.15; // @range 0 1 @step 0.05 @label "Tail Fade (share of Decay)"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float shapeSpeed = 0.5; // @range 0 1 @step 0.05 @label "Shape Speed (no input)"

float ps_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// no input: rolling bands of bright colour over deep troughs, with glowing suns drifting through
vec4 generate(vec2 uv)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float t = iTime * (0.2 + 1.6 * shapeSpeed);
	float w = 0.5 + 0.5 * sin(p.y * 9.0 + 1.8 * sin(p.x * 2.3 + t * 0.6) + t * 0.8);
	w = w * w;
	vec3 c = hsv2rgb(vec3(fract(sortPalette + p.x * 0.3 + w * 0.25 + t * 0.02), 0.92, 0.38 + 0.62 * w));
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		vec2 ctr = vec2(sin(t * (0.37 + 0.15 * fi) + fi * 2.3) * 0.6, sin(t * (0.23 + 0.1 * fi) + fi * 1.3) * 0.3);
		float d = length(p - ctr);
		float r = 0.09 + 0.03 * fi;
		vec3 sc = hsv2rgb(vec3(fract(sortPalette + 0.55 + fi * 0.12), 0.75, 1.0));
		c = mix(c, sc, smoothstep(r, r * 0.6, d));
	}
	return vec4(c, 1.0);
}

// the sort key: half luma, half the brightest channel, so saturated blues and reds count as bright
float ps_key(vec3 c)
{
	return 0.5 * (luma(c) + max(c.r, max(c.g, c.b)));
}

vec3 ps_source(vec2 uv)
{
	vec4 inp = input(uv);
	return mix(gen(uv).rgb, inp.rgb, inp.a * inputFeed);
}

vec4 feedback(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	// screen direction: the middle of the range is straight down
	float a = (sortAngle - 0.5) * 6.28318;
	vec2 dir = vec2(sin(a), cos(a));
	vec2 perp = vec2(dir.y, -dir.x);
	float lw = floor(lineWidth + 0.5);
	float lineId = floor(dot(uv * iResolution, perp) / lw);
	float hl = ps_hash(vec2(lineId, 1.7));
	float hm = ps_hash(vec2(lineId, 9.1));
	vec3 s = ps_source(uv);
	float l = ps_key(s);
	// the band, wobbling line by line
	float wob = shimmer * 0.18 * sin(iTime * (0.8 + 1.7 * hm) + hl * 6.28318);
	float lo = threshold + wob - 0.06 * hm;
	float hi = lo + bandWidth;
	float inBand = step(lo, l) * step(l, hi);
	// upstream pixel along this line; each line runs at its own speed
	float stp = floor(streakSpeed * (0.3 + 1.2 * hl) * iDelta * 60.0 + 0.5);
	vec3 u = prev(uv - dir * stp * px).rgb * pow(decay, tailFade);
	u = hue_rotate(u, hueShift + streakHue * 0.01 * iDelta * 60.0 * (0.5 + hm));
	float keep = 1.0 - (1.0 - mix(0.95, 0.997, streakLen)) * (0.35 + 1.3 * hm);
	// in band the line smears along the direction, brighter pixels running further than darker
	// ones; out of band the picture stays crisp
	float drip = inBand * mix(0.8, 1.0, step(l, ps_key(u)));
	// restart points travel down every line, so the curtains keep shimmering on a still picture
	float run = dot(uv * iResolution, dir) / (180.0 + 260.0 * hm) - iTime * shimmer * (0.4 + 0.8 * hl) + hl * 7.0;
	drip *= step(0.06, fract(run));
	vec3 c = mix(s, u, drip * keep);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
