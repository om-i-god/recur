// Harmonograph: a pendulum pen drawing. Two damped pendulums swing the pen across the paper on x
// and two on y, and a third swings the paper itself, so the pen traces a looping Lissajous-like
// figure that slowly spirals inward as the swings die away, the loops precessing because the
// pendulums are tuned a hair off a clean ratio. The line is a thick glowing neon stroke whose
// colour walks through the palette as the drawing goes, over a deep, glowing coloured paper,
// with a bright pen tip riding the end of the line. When a drawing has run its length the paper
// fades and the pendulums are set swinging again with new ratios, phases and damping, so the
// figure never repeats.
// The feedback buffer is the paper: every frame the pen's path since the last frame is inked
// into it, and the ink holds for the whole drawing, so the figure builds up stroke by stroke.
// Core controls: Zoom / Rotate (scaled by Paper Drift) slowly scale and turn the paper under the
// pen, Decay (scaled by Ink Fade) fades older ink, Hue Shift turns the drawn ink's colour,
// Input Mix shows the input as the paper.
// Macros: 1 pen speed, 2 damping, 3 complexity (simple > intricate ratios), 4 palette,
// 5 line width, 6 rotary (paper swing), 7 detune (precession), 8 colour walk.

// @group Pendulums
uniform float penSpeed = 0.5; // @range 0 1 @macro 1 @label "Pen Speed"
uniform float damping = 0.5; // @range 0 1 @macro 2 @label "Damping"
uniform float complexity = 0.5; // @range 0 1 @macro 3 @label "Complexity"
uniform float harmPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float lineWidth = 0.5; // @range 0 1 @macro 5 @label "Line Width"
uniform float rotary = 0.5; // @range 0 1 @macro 6 @label "Rotary (Paper Swing)"
uniform float detune = 0.5; // @range 0 1 @macro 7 @label "Detune (Precession)"
uniform float colourWalk = 0.5; // @range 0 1 @macro 8 @label "Colour Walk"
// @group Paper
uniform float drawingLength = 16.0; // @range 6 40 @step 1 @label "Drawing Length (s)"
uniform float inkFade = 0.0; // @range 0 1 @step 0.05 @label "Ink Fade (Decay Strength)"
uniform float paperDrift = 0.0; // @range 0 1 @step 0.05 @label "Paper Drift (Zoom / Rotate Strength)"
uniform float paperHue = 0.7; // @range 0 1 @step 0.01 @label "Paper Hue"
uniform float glowAmt = 0.5; // @range 0 1 @step 0.05 @label "Line Glow"

float hg_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float hg_rate()
{
	return 2.5 + 9.0 * penSpeed;
}

// the drawing's seed (one per drawing)
float hg_seed()
{
	return floor(iTime / drawingLength) * 3.17 + 0.71;
}

// pendulum frequencies: x1, y1, x2, y2 (near-integer ratios, detuned)
vec4 hg_freqs(float sd)
{
	float spanN = 1.0 + floor(2.0 * complexity + 0.5);
	float a = 1.0 + floor(hg_hash(vec2(sd, 1.0)) * (1.0 + spanN));
	float b = a + 1.0 + floor(hg_hash(vec2(sd, 2.0)) * spanN);
	float c = 1.0 + floor(hg_hash(vec2(sd, 3.0)) * (1.0 + spanN));
	float swap = step(0.5, hg_hash(vec2(sd, 4.0)));
	float dt = 0.002 + 0.03 * detune;
	vec4 f = vec4(mix(a, b, swap), mix(b, a, swap), c, c + 1.0);
	f += (vec4(hg_hash(vec2(sd, 5.0)), hg_hash(vec2(sd, 6.0)), hg_hash(vec2(sd, 7.0)), hg_hash(vec2(sd, 8.0))) - 0.5) * dt * 2.0;
	return f;
}

// the pen's position at curve time tau (height = 1 units, centred)
vec2 hg_pen(float tau, float sd, vec4 f, float asp)
{
	float dmp = (0.4 + 2.6 * damping) / (drawingLength * hg_rate());
	float e1 = exp(-dmp * tau);
	float e2 = exp(-dmp * 1.4 * tau);
	float p1 = hg_hash(vec2(sd, 9.0)) * 6.283;
	float p2 = hg_hash(vec2(sd, 10.0)) * 6.283;
	float p3 = hg_hash(vec2(sd, 11.0)) * 6.283;
	float x = sin(f.x * tau + p1) * e1 * 0.62 + sin(f.z * tau + p3) * e2 * 0.38;
	float y = sin(f.y * tau + p2) * e1 * 0.62 + sin(f.w * tau + p1 * 0.5) * e2 * 0.38;
	vec2 q = vec2(x * min(asp, 1.6) * 0.27, y * 0.43);
	// the paper's own pendulum turns the figure
	float sw = rotary * 0.9 * sin(tau * 0.37 + p2) * e1;
	return rot(q, sw);
}

float hg_seg(vec2 p, vec2 a, vec2 b)
{
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-9), 0.0, 1.0);
	return length(pa - ba * h);
}

// generate: the stroke the pen drew since the last frame
vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	float local = iTime - floor(iTime / drawingLength) * drawingLength;
	// the pen lifts for the last moments of a drawing while the paper fades
	if (local > drawingLength - 1.2)
		return vec4(0.0, 0.0, 0.0, 1.0);
	float sd = hg_seed();
	vec4 f = hg_freqs(sd);
	float rate = hg_rate();
	float t1 = local * rate;
	float t0 = max(t1 - max(iDelta, 0.004) * rate * 1.25, 0.0);
	float w = (1.2 + 3.5 * lineWidth) / iResolution.y;
	float d = 1e5;
	vec2 a = hg_pen(t0, sd, f, asp);
	// cheap reject: skip pixels far from this frame's stroke
	vec2 b0 = hg_pen(t1, sd, f, asp);
	vec2 mid = (a + b0) * 0.5;
	float reach = length(a - b0) * 0.8 + 0.1;
	if (length(p - mid) > reach)
		return vec4(0.0, 0.0, 0.0, 1.0);
	for (int i = 1; i <= 12; i++) {
		float tt = mix(t0, t1, float(i) / 12.0);
		vec2 b = hg_pen(tt, sd, f, asp);
		d = min(d, hg_seg(p, a, b));
		a = b;
	}
	float hue = harmPalette + local / drawingLength * (0.15 + 0.85 * colourWalk) + 0.6 * colourWalk * sin(t1 * 0.05);
	vec3 col = hsv2rgb(vec3(fract(hue), 0.85, 1.0));
	float core = smoothstep(w, w * 0.4, d);
	float halo = exp(-d / (w * (1.5 + 3.0 * glowAmt))) * (0.3 + 0.5 * glowAmt);
	vec3 c = col * max(core, halo) + vec3(1.0) * core * 0.35;
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate * paperDrift) / mix(1.0, zoom, paperDrift) + 0.5;
	vec3 c = prev(p).rgb;
	float local = iTime - floor(iTime / drawingLength) * drawingLength;
	// the ink holds for the drawing; Ink Fade lets Decay wear it away, and the paper clears
	// at the end of every drawing
	float keep = mix(1.0, decay, inkFade);
	keep *= mix(1.0, 0.9, smoothstep(drawingLength - 1.2, drawingLength - 0.1, local));
	c *= pow(keep, f60);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	c = max(c, gen(uv).rgb);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	// the paper: a deep coloured sheet with a glowing heart and a faint grain
	float r = length(p);
	vec3 paperOut = hsv2rgb(vec3(paperHue, 0.85, 0.4));
	vec3 paperIn = hsv2rgb(vec3(fract(paperHue + 0.1), 0.75, 0.62));
	vec3 paper = mix(paperIn, paperOut, smoothstep(0.0, 0.85, r));
	paper *= 0.94 + 0.06 * noise(uv * iResolution * 0.5);
	vec4 inp = input(uv);
	paper = mix(paper, inp.rgb, inputMix * inp.a);
	vec3 ink = prev(uv).rgb;
	vec3 c = paper * (1.0 - min(luma(ink), 1.0) * 0.7) + ink * 1.15;
	// the pen tip riding the end of the line
	float local = iTime - floor(iTime / drawingLength) * drawingLength;
	if (local < drawingLength - 1.2) {
		float sd = hg_seed();
		vec2 tip = hg_pen(local * hg_rate(), sd, hg_freqs(sd), asp);
		float td = length(p - tip);
		c += vec3(1.0, 0.97, 0.9) * (smoothstep(0.009, 0.005, td) + exp(-td * 60.0) * 0.4);
	}
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
