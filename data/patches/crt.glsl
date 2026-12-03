// CRT: the picture on an old tube television. The screen bulges, the image is drawn in glowing
// scanlines through an RGB aperture grille, colour bleeds sideways off every edge with the
// red and blue guns slightly out of convergence, bright parts bloom across the lines, and
// phosphor persistence leaves warm trails behind anything that moves. The vertical hold slips,
// so the picture rolls with a hum bar running through it and the lines tear sideways.
// With an input selected the input is what the tube shows: Input Feed (1 by default) puts it in
// fully, by its own alpha, so a camera is on the tube as soon as it is picked. Input Mix lays the
// clean input over the tube. With no input the tube shows a broadcast test card: a white grid on
// grey with a border of colour blocks, and a big circle holding full colour bars, a clock whose
// hand sweeps round a colour trail between bursts of fine stripes, a ticker of blocky marks
// scrolling past, grey and spectrum ramps and a row of reversed bars, while a bright square
// bounces about the screen. Palette turns the card's colours; Scene Speed sets how fast it moves.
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

// the seven colour bars, white first; h0 turns their hues
vec3 crt_bar(float i, float h0)
{
	if (i < 0.5)
		return vec3(1.0);
	float hue = i < 1.5 ? 0.1667 : (i < 2.5 ? 0.5 : (i < 3.5 ? 0.3333 : (i < 4.5 ? 0.8333 : (i < 5.5 ? 0.0 : 0.6667))));
	return hsv2rgb(vec3(fract(hue + h0), 1.0, 1.0));
}

// no input: a broadcast test card
vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0); // y runs down the screen
	float t = iTime * (0.2 + 1.6 * shapeSpeed);
	float h0 = crtPalette - 0.5;
	float aa = 1.5 / iResolution.y;
	const float R = 0.42;
	// background: a white grid on grey, the outer cells a border of colour blocks
	vec2 g = p * 14.0;
	vec2 cell = floor(g);
	vec2 gd = abs(fract(g) - 0.5);
	float gl = smoothstep(0.5 - 0.035 - aa * 14.0, 0.5 - 0.035, max(gd.x, gd.y));
	vec3 c = vec3(0.16) + gl * 0.6;
	vec2 cells = vec2(floor(asp * 7.0), 7.0);
	if (cell.x < -cells.x + 0.5 || cell.x > cells.x - 1.5 || cell.y < -6.5 || cell.y > 5.5) {
		float k = fract((cell.x + cell.y) * 0.5) * 2.0; // alternate colour and black
		vec3 blk = crt_bar(1.0 + mod(floor((cell.x - cell.y) * 0.5) + 70.0, 6.0), h0);
		c = mix(blk, vec3(0.03), k) * (0.9 + 0.1 * gl);
	}
	float r = length(p);
	if (r < R) {
		if (p.y < -0.17) {
			// colour bars
			c = crt_bar(floor((p.x + R) / (2.0 * R) * 7.0), h0);
		} else if (p.y < 0.11) {
			// the middle: bursts of fine stripes either side of a clock
			c = vec3(0.02);
			float ax = abs(p.x);
			if (ax > 0.14) {
				float seg = floor((ax - 0.14) / 0.07);
				float f = 28.0 + 18.0 * seg;
				float on = step(0.5, fract(ax * f));
				c = mix(crt_bar(2.0 + seg + step(0.0, p.x) * 2.0, h0), vec3(0.03), on);
			}
			vec2 q = p - vec2(0.0, -0.03);
			float rq = length(q);
			if (rq < 0.125) {
				float ang = atan(q.x, -q.y); // 0 at the top, clockwise
				float a = fract(t * 0.25) * 6.28318;
				float behind = fract((a - ang) / 6.28318);
				vec3 sw = hsv2rgb(vec3(fract(h0 + 0.5 + 0.25 * behind), 1.0, 1.0));
				c = mix(vec3(0.02, 0.02, 0.08), sw, exp(-behind * 4.0) * step(rq, 0.11));
				vec2 dv = vec2(sin(a), -cos(a));
				float along = dot(q, dv);
				float perp = abs(q.x * dv.y - q.y * dv.x);
				float hand = (1.0 - smoothstep(0.004, 0.004 + aa, perp)) * step(0.0, along) * step(along, 0.1);
				float tk = abs(fract(ang / 6.28318 * 12.0 + 0.5) - 0.5) * rq * 0.5236;
				float tick = (1.0 - smoothstep(0.004, 0.004 + aa, tk)) * step(0.088, rq) * step(rq, 0.104);
				float ring = 1.0 - smoothstep(0.005, 0.005 + aa, abs(rq - 0.115));
				c = mix(c, vec3(1.0), max(max(hand, tick), ring));
				c = mix(c, vec3(1.0), 1.0 - smoothstep(0.008, 0.008 + aa, rq));
			}
		} else if (p.y < 0.19) {
			// a ticker of blocky marks scrolling past on blue
			c = hsv2rgb(vec3(fract(h0 + 0.65), 1.0, 0.6));
			float xs = (p.x + t * 0.12) * 24.0;
			float ch = floor(xs);
			float gx = floor(fract(xs) * 4.0);
			float gy = floor((p.y - 0.11) / 0.08 * 7.0);
			float lit = step(0.5, crt_hash(vec2(ch * 4.0 + gx, gy + 11.0))) * step(gx, 2.5) *
				    step(0.5, gy) * step(gy, 5.5) * step(0.2, crt_hash(vec2(ch, 3.0)));
			c = mix(c, hsv2rgb(vec3(fract(h0 + 0.15), 0.9, 1.0)), lit);
		} else if (p.y < 0.29) {
			// a grey ramp in steps, then the spectrum
			c = p.x < 0.0 ? vec3(floor((p.x + R) / R * 6.0) / 5.0) : hsv2rgb(vec3(fract(p.x / R + h0), 1.0, 1.0));
		} else {
			// the bars reversed
			c = crt_bar(6.0 - floor((p.x + R) / (2.0 * R) * 7.0), h0);
		}
	}
	c = mix(c, vec3(1.0), 1.0 - smoothstep(0.004, 0.004 + aa, abs(r - R)));
	// a bright square bouncing about the screen
	vec2 bp = vec2((asp * 0.5 - 0.06) * (abs(fract(t * 0.07) * 2.0 - 1.0) * 2.0 - 1.0),
		       0.44 * (abs(fract(t * 0.11 + 0.3) * 2.0 - 1.0) * 2.0 - 1.0));
	vec2 bd = abs(p - bp);
	float bm = max(bd.x, bd.y);
	c = mix(c, vec3(0.0), 1.0 - smoothstep(0.05, 0.05 + aa, bm));
	c = mix(c, hsv2rgb(vec3(fract(t * 0.05 + h0), 1.0, 1.0)), 1.0 - smoothstep(0.04, 0.04 + aa, bm));
	return vec4(c * 0.85, 1.0);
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
