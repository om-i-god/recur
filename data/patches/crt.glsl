// CRT: the picture on an old tube television. The screen bulges, the image is drawn in glowing
// scanlines through an RGB aperture grille, colour bleeds sideways off every edge with the
// red and blue guns slightly out of convergence, bright parts bloom across the lines, and
// phosphor persistence leaves warm trails behind anything that moves. The vertical hold slips,
// so the picture rolls with a hum bar running through it and the lines tear sideways.
// With an input selected the input is what the tube shows: Input Feed (1 by default) puts it in
// fully, by its own alpha, so a camera is on the tube as soon as it is picked. Input Mix lays the
// clean input over the tube. With no input the tube plays a neon sunset: a striped sun over a
// scrolling perspective grid.
// Core controls: Decay (scaled by Persistence) sets how long the phosphor trails glow, Hue Shift
// turns their colour, Zoom and Rotate are not used.
// Macros: 1 scanlines, 2 curvature, 3 colour bleed, 4 roll and tracking, 5 phosphor glow,
// 6 palette (no input).

// @group Tube
uniform float scanlines = 0.5; // @range 0 1 @macro 1 @label "Scanlines"
uniform float curvature = 0.5; // @range 0 1 @macro 2 @label "Curvature"
uniform float bleed = 0.5; // @range 0 1 @macro 3 @label "Colour Bleed"
uniform float roll = 0.35; // @range 0 0.7 @macro 4 @label "Roll / Tracking"
uniform float glow = 0.5; // @range 0 1 @macro 5 @label "Phosphor Glow"
uniform float crtPalette = 0.5; // @range 0 1 @macro 6 @label "Palette"
// @group Screen
uniform float lineCount = 240.0; // @range 120 480 @step 1 @int @label "Line Count"
uniform float grille = 0.5; // @range 0 1 @step 0.05 @label "Aperture Grille"
uniform float vignette = 0.5; // @range 0 1 @step 0.05 @label "Vignette"
uniform float persistence = 0.6; // @range 0 1 @step 0.05 @label "Persistence"
// @group Signal
uniform float ghost = 0.3; // @range 0 1 @step 0.05 @label "Ghost Echo"
uniform float snow = 0.15; // @range 0 1 @step 0.05 @label "Snow"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float shapeSpeed = 0.5; // @range 0 1 @step 0.05 @label "Scene Speed (no input)"

float crt_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// no input: neon sunset, a striped sun over a scrolling perspective grid
vec4 generate(vec2 uv)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float y = -p.y;
	float t = iTime * (0.2 + 1.6 * shapeSpeed);
	float hz = -0.06;
	float h0 = crtPalette - 0.5;
	vec3 c;
	if (y > hz) {
		float k = clamp((y - hz) / 0.56, 0.0, 1.0);
		c = mix(hsv2rgb(vec3(fract(h0 + 0.93), 0.85, 1.0)), hsv2rgb(vec3(fract(h0 + 0.75), 0.9, 0.55)), k);
		// the sun: yellow to pink, cut by stripes that widen toward its foot
		vec2 sc = vec2(0.0, 0.1);
		float r = length(vec2(p.x, y) - sc);
		float sy = (y - sc.y) / 0.24;
		vec3 sunTop = hsv2rgb(vec3(fract(h0 + 0.12), 0.85, 1.0));
		vec3 sunFoot = hsv2rgb(vec3(fract(h0 + 0.95), 0.8, 1.0));
		vec3 sunCol = mix(sunTop, sunFoot, clamp(0.5 - sy * 0.6, 0.0, 1.0));
		float cut = step(0.5 + 0.45 * clamp(-sy, 0.0, 1.0), fract(sy * 6.0 - t * 0.4));
		float inSun = smoothstep(0.245, 0.235, r) * (sy > 0.0 ? 1.0 : 1.0 - cut);
		c = mix(c, sunCol, inSun);
		c += hsv2rgb(vec3(fract(h0 + 0.98), 0.7, 1.0)) * 0.35 * exp(-max(r - 0.24, 0.0) * 9.0) * (1.0 - inSun);
	} else {
		// the grid, lines thickening toward the viewer
		float dz = max(hz - y, 1e-3);
		float z = 0.12 / dz;
		float gx = abs(fract(p.x * z * 7.0) - 0.5);
		float gz = abs(fract(z * 2.5 + t * 0.8) - 0.5);
		float lw = 0.07;
		float ln = max(smoothstep(lw, lw * 0.3, 0.5 - gx), smoothstep(lw, lw * 0.3, 0.5 - gz));
		vec3 ground = hsv2rgb(vec3(fract(h0 + 0.72), 0.9, 0.28));
		vec3 neon = hsv2rgb(vec3(fract(h0 + 0.88 + 0.08 * clamp(dz * 2.0, 0.0, 1.0)), 0.8, 1.0));
		c = mix(ground, neon, ln * clamp(dz * 14.0, 0.0, 1.0));
		c += neon * 0.5 * exp(-dz * 20.0);
	}
	return vec4(c, 1.0);
}

vec3 crt_source(vec2 uv)
{
	vec4 inp = input(uv);
	return mix(gen(uv).rgb, inp.rgb, inp.a * inputFeed);
}

// the feedback is the phosphor: the signal is written in with bleed, roll and tearing, and the
// old picture lingers (green longest) where the new one is darker
vec4 feedback(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	// vertical hold: the frame rolls, with a hum bar running through it
	float rollPos = fract(iTime * (0.03 + 0.25 * roll * roll));
	vec2 sp = vec2(uv.x, fract(uv.y + roll * rollPos));
	// tracking: lines tear sideways in a band that wanders down the screen
	float lineNo = floor(uv.y * lineCount);
	float tearAt = fract(iTime * 0.17);
	float tear = exp(-abs(uv.y - tearAt) * 18.0) * roll;
	sp.x += (crt_hash(vec2(lineNo, floor(iTime * 30.0))) - 0.5) * 0.004 * roll;
	sp.x += tear * 0.03 * sin(lineNo * 0.7 + iTime * 9.0);
	// bleed: sharp brightness, smeared colour, guns out of convergence
	float bw = (1.0 + 5.0 * bleed) * px.x;
	vec3 s0 = crt_source(sp);
	vec3 sm = (crt_source(sp + vec2(bw, 0.0)) + crt_source(sp - vec2(bw, 0.0)) +
		   crt_source(sp + vec2(2.0 * bw, 0.0)) + s0) * 0.25;
	float conv = bleed * 2.5 * px.x;
	vec3 sig = vec3(crt_source(sp + vec2(conv, 0.0)).r, s0.g, crt_source(sp - vec2(conv, 0.0)).b);
	sig = mix(sig, sm + (luma(sig) - luma(sm)), bleed * 0.8);
	// ghost: a faint echo to the right
	sig += crt_source(sp - vec2(14.0 * px.x, 0.0)) * ghost * 0.25;
	// hum bar
	float bar = 0.5 + 0.5 * sin((uv.y - iTime * 0.11) * 6.28318);
	sig *= 1.0 + 0.18 * roll * bar * bar;
	// snow
	sig += (crt_hash(uv * iResolution + floor(iTime * 60.0) * 3.1) - 0.5) * snow * 0.25;
	sig = max(sig, vec3(0.0));
	// phosphor persistence
	float keep = pow(decay, 4.0 - 3.5 * persistence);
	vec3 ph = prev(uv).rgb * keep * vec3(0.9, 1.0, 0.82);
	ph = hue_rotate(ph, hueShift);
	return vec4(max(sig, ph), 1.0);
}

vec2 crt_curve(vec2 uv)
{
	vec2 q = uv * 2.0 - 1.0;
	float k = curvature * 0.25;
	q *= 1.0 + k * vec2(q.y * q.y, q.x * q.x) * vec2(0.6, 1.0);
	q *= 1.0 - k * 0.35;
	return q * 0.5 + 0.5;
}

vec4 output(vec2 uv)
{
	vec2 cu = crt_curve(uv);
	vec2 px = 1.0 / iResolution;
	vec3 c = prev(cu).rgb;
	// bloom: two rings of taps
	vec3 b = vec3(0.0);
	for (int i = 0; i < 6; i++) {
		float an = float(i) * 1.0472 + 0.3;
		vec2 dir = vec2(cos(an), sin(an));
		b += prev(cu + dir * px * 5.0).rgb;
		b += prev(cu + dir.yx * vec2(1.0, -1.0) * px * 13.0).rgb;
	}
	b = max(b / 12.0 - 0.35, vec3(0.0)) * 1.6;
	// scanlines: bright lines swell into the gaps
	float ly = cu.y * lineCount;
	float sl = 0.5 + 0.5 * cos(6.28318 * ly);
	float lum = luma(c);
	float beam = mix(1.0, pow(sl, 1.6 / (0.4 + 1.4 * lum)), scanlines);
	c *= beam * (1.0 + 0.7 * scanlines);
	// aperture grille: thin vertical RGB stripes
	float col = mod(floor(uv.x * iResolution.x), 3.0);
	vec3 mask = vec3(step(col, 0.5), step(0.5, col) * step(col, 1.5), step(1.5, col));
	c *= mix(vec3(1.0), mask * 2.2 + 0.25, grille * 0.45);
	c += b * glow * 0.9;
	// screen edge: rounded corners, vignette
	vec2 e = abs(cu * 2.0 - 1.0);
	vec2 cr = max(e - 0.9, vec2(0.0)) / 0.1;
	float edge = smoothstep(1.0, 0.85, length(cr)) * step(max(e.x, e.y), 1.0);
	c *= edge * (1.0 - vignette * 0.45 * dot(e, e) * 0.5);
	c *= 1.15;
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
