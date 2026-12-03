// Echo: stroboscopic time echoes of the picture, like a multiple-exposure photograph lit by a
// strobe. Several times a second the strobe fires and stamps a frozen copy of the picture's lit
// parts into the frame (a strobe photograph only records what the flash lights); each copy
// takes the next colour round the palette, the older copies step back and fade, and the live
// picture moves on in its own colours on top. A moving hand leaves a fan of coloured hands
// behind it, a walk becomes a row of rainbow figures.
// Each new copy can be nudged a step off the last (Spread), so even still parts of the picture
// fan into coloured outlines.
// The feedback buffer holds the stack of stamped copies; they pile up like light on film, so a
// new copy never darkens an older one.
// With an input selected the input is what gets echoed: Input Feed (1 by default) puts it in
// fully, by its own alpha. With an input the whole stack also marches a step at every flash
// along a slowly turning heading (further with Spread), and each new copy is laid over the older
// ones in its own colour, so even a still picture fans out into a trail of rainbow copies of its
// lit parts. Input Mix brings the clean input up in the ground behind the copies (on a
// square-law curve, so halfway is still mostly echoes); the copies always stay on top.
// With no input, a bouncing ball, a swinging pendulum and a twirling baton are strobed instead.
// Core controls: Zoom / Rotate step the older copies outward and round at every flash (scaled by
// Step Pull), Decay fades them between flashes, Hue Shift keeps turning their colours.
// Macros: 1 strobe rate, 2 echo length, 3 sensitivity (how dark a part still gets copied),
// 4 palette, 5 hue step, 6 spread, 7 colourise.

// @group Strobe
uniform float strobeRate = 8.0; // @range 1 15 @macro 1 @label "Strobe Rate (flashes/s)"
uniform float echoLength = 0.5; // @range 0 1 @macro 2 @label "Echo Length"
uniform float sensitivity = 0.5; // @range 0 1 @macro 3 @label "Sensitivity"
uniform float echoPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float hueStep = 0.15; // @range 0.05 0.25 @macro 5 @label "Hue Step per Copy"
uniform float spread = 0.5; // @range 0 1 @macro 6 @label "Spread"
uniform float colourise = 0.75; // @range 0.5 1 @macro 7 @label "Colourise"
// @group Copies
uniform float liveLayer = 0.8; // @range 0 1 @step 0.05 @label "Live Picture on Top"
uniform float stepPull = 0.3; // @range 0 1 @step 0.05 @label "Step Pull (Zoom / Rotate Strength)"
uniform float groundGlow = 0.5; // @range 0 1 @step 0.05 @label "Ground Glow"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float shapeSpeed = 0.5; // @range 0 1 @step 0.05 @label "Shape Speed (no input)"

float ec_seg(vec2 p, vec2 a, vec2 b)
{
	vec2 ab = b - a;
	float h = clamp(dot(p - a, ab) / dot(ab, ab), 0.0, 1.0);
	return length(p - a - ab * h);
}

// no input: a bouncing ball, a swinging pendulum and a twirling baton on a dark floor
vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = vec2(uv.x * asp, 1.0 - uv.y);
	float t = iTime * (0.4 + 1.2 * shapeSpeed);
	vec3 c = vec3(0.05, 0.04, 0.07) + vec3(0.04) * (1.0 - p.y);
	// the ball bounces left to right across the frame and wraps round
	float bx = fract(t * 0.11) * (asp + 0.4) - 0.2;
	float bt = fract(t * 0.55);
	float by = 0.1 + 0.62 * 4.0 * bt * (1.0 - bt);
	vec2 bp = vec2(bx, by);
	float db = length(p - bp);
	vec3 ball = mix(vec3(1.0, 0.85, 0.3), vec3(1.0, 0.4, 0.2), smoothstep(0.0, 0.09, length(p - bp - vec2(-0.025, 0.03))));
	c = mix(c, ball, smoothstep(0.085, 0.078, db));
	// the pendulum hangs from the top on the right
	vec2 piv = vec2(asp * 0.72, 1.02);
	float sw = sin(t * 1.3) * 0.9;
	vec2 bob = piv + vec2(sin(sw), -cos(sw)) * 0.62;
	c = mix(c, vec3(0.85, 0.9, 1.0), smoothstep(0.011, 0.006, ec_seg(p, piv, bob)));
	c = mix(c, vec3(0.4, 0.95, 1.0), smoothstep(0.075, 0.068, length(p - bob)));
	// the baton twirls as it drifts along the bottom left
	vec2 bc = vec2(asp * 0.3 + 0.25 * sin(t * 0.37), 0.42 + 0.12 * sin(t * 0.61));
	vec2 bd = vec2(cos(t * 2.1), sin(t * 2.1)) * 0.2;
	float dd = ec_seg(p, bc - bd, bc + bd);
	c = mix(c, vec3(1.0, 0.45, 0.85), smoothstep(0.03, 0.024, dd));
	c = mix(c, vec3(1.0, 1.0, 0.95), smoothstep(0.05, 0.043, min(length(p - bc - bd), length(p - bc + bd))));
	return vec4(c, 1.0);
}

vec3 ec_source(vec2 uv)
{
	vec4 inp = input(uv);
	return mix(gen(uv).rgb, inp.rgb, inp.a * inputFeed);
}

// how much of a source pixel the strobe stamps: its lit parts
float ec_key(vec3 s)
{
	float thr = mix(0.6, 0.1, sensitivity);
	return smoothstep(thr, thr + 0.2, luma(s));
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	float k = floor(iTime * strobeRate);
	float flash = step(0.5, abs(k - floor((iTime - iDelta) * strobeRate)));
	vec3 c = prev(uv).rgb;
	if (flash > 0.5) {
		// at every flash the older copies step back: fade, and move with Zoom / Rotate
		float steps = 60.0 / strobeRate * stepPull;
		vec2 p = rot(uv - 0.5, rotate * steps) / pow(zoom, steps) + 0.5;
		// with an input the whole stack also marches a step along a slowly turning heading, so
		// even a still picture fans out into a trail of strobed copies
		float feedA = input(uv).a * inputFeed;
		float hd = iTime * 0.35 + 0.6 * sin(iTime * 0.23);
		p -= vec2(cos(hd), sin(hd)) * mix(0.015, 0.07, spread) * feedA * vec2(iResolution.y / iResolution.x, 1.0);
		c = prev(p).rgb * mix(0.6, 0.97, echoLength);
		// the new copy, nudged a step round a slow circle
		float ang = k * 2.39996;
		vec2 off = vec2(cos(ang), sin(ang)) * spread * 0.025 * vec2(iResolution.y / iResolution.x, 1.0);
		vec3 s = ec_source(uv - off);
		float m = ec_key(s);
		float l = luma(s);
		// each copy in the next colour round the palette, keeping its own light and shade
		vec3 tint = hsv2rgb(vec3(fract(echoPalette + k * hueStep + iHuePhase), 1.0, min(1.0, 0.5 + 1.0 * l)));
		// (an input's copies lean harder on the palette, so they stand clear of the picture itself)
		vec3 copy = mix(s, tint, mix(colourise, 0.95, feedA * 0.7));
		// copies pile up like light on film: a stamp only ever adds brightness (an input's copies
		// are laid over the older ones instead, so overlapping copies keep their own colours)
		c = mix(max(c, copy * m), mix(c, copy, m), feedA);
	}
	// between flashes the copies fade with Decay and turn with Hue Shift
	c *= mix(1.0, decay, 0.1);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 b = prev(uv).rgb;
	vec2 q = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float pal = echoPalette + iHuePhase;
	// a deep coloured ground behind the copies
	vec3 ground = mix(hsv2rgb(vec3(fract(pal + 0.22), 0.85, 0.5)), hsv2rgb(vec3(fract(pal + 0.12), 0.9, 0.26)), smoothstep(0.0, 0.9, length(q)));
	ground *= 0.4 + 1.2 * groundGlow;
	// Input Mix: the clean input comes up in the ground behind the copies (square law: halfway is
	// a quarter), so the copies always stay on top
	vec4 inp = input(uv);
	float feedA = inp.a * inputFeed;
	ground = mix(ground, inp.rgb, inputMix * inputMix * inp.a);
	vec3 c = max(ground, b);
	// the live picture moves on in its own colours on top
	vec3 s = ec_source(uv);
	c = mix(c, s, ec_key(s) * liveLayer * mix(1.0, 0.25, feedA));
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
