// Moire: interfering ring and line gratings beating into moire. Two sets of fine concentric
// rings (from two drifting centres) and a set of fine straight lines (turning slowly) are
// drawn as bright coloured stripes on a deep coloured ground. Where they cross, their stripes beat
// against each other into big slow moire fringes: hyperbolic bands between the two ring centres
// and swinging fans where the lines cut the rings, the stripes crowding the ground out where they
// fall between each other and leaving it dark where they coincide. The colour is a slow rainbow
// wheel turning round the middle, so the fans fan out in rainbow, and the beats swing the hue
// within it, so as the centres drift the whole frame ripples with colour waves.
// The feedback buffer holds the glow; it follows the fringes with a little lag, so fast-moving
// beats leave soft trails of colour.
// Core controls: Zoom / Rotate drift and turn the glow (scaled by Glow Drift), Decay sets how
// long the old glow lingers, Hue Shift turns the glow's colour, Input Mix lays the input on the
// ground, seen through the gratings.
// Macros: 1 ring spacing, 2 line spacing, 3 drift speed, 4 palette, 5 fringe glow, 6 stripe
// weight, 7 line turn, 8 ring separation.

// @group Gratings
uniform float ringPeriod = 9.0; // @range 5 13 @macro 1 @label "Ring Spacing (px)"
uniform float lineRatio = 1.0; // @range 0.8 1.2 @macro 2 @label "Line Spacing (x Rings)"
uniform float driftSpeed = 0.5; // @range 0 1 @macro 3 @label "Drift Speed"
uniform float moirePalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float fringeGlow = 0.5; // @range 0 1 @macro 5 @label "Fringe Glow"
uniform float stripeWeight = 0.4; // @range 0.2 0.6 @macro 6 @label "Stripe Weight"
uniform float lineTurn = 0.5; // @range 0 1 @macro 7 @label "Line Turn"
uniform float separation = 0.5; // @range 0 1 @macro 8 @label "Ring Separation"
// @group Inks
uniform float inkStrength = 0.75; // @range 0.3 1 @step 0.05 @label "Ink Strength"
uniform float lineInk = 1.0; // @range 0 1 @step 0.05 @label "Line Grating"
uniform float hueRange = 0.45; // @range 0.1 1 @step 0.05 @label "Fringe Hue Range"
uniform float glowDrift = 0.3; // @range 0 1 @step 0.05 @label "Glow Drift (Zoom / Rotate Strength)"

// the three grating phases at uv (in stripes): x, y = the two ring sets, z = the lines
vec3 mo_phase(vec2 uv)
{
	float res = iResolution.y;
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0) * res;
	float t = iTime * (0.05 + 0.6 * driftSpeed);
	float sep = (0.04 + 0.3 * separation) * res;
	vec2 c1 = vec2(-sep + 0.14 * res * sin(t * 1.3), 0.18 * res * sin(t * 0.9 + 1.0));
	vec2 c2 = vec2(sep + 0.14 * res * sin(t * 1.1 + 2.0), 0.18 * res * cos(t * 0.8));
	float la = iTime * (0.01 + 0.12 * lineTurn) + 0.4;
	vec2 ld = vec2(cos(la), sin(la));
	return vec3(length(p - c1) / ringPeriod, length(p - c2) / ringPeriod, dot(p, ld) / (ringPeriod * lineRatio) + t * 2.0);
}

float mo_stripe(float x, float per)
{
	float dpx = abs(fract(x) - 0.5) * per;
	float w = stripeWeight * per * 0.5;
	return 1.0 - smoothstep(w - 0.7, w + 0.7, dpx);
}

// the printed stripes: r, g, b = how much of each grating's ink covers the pixel
vec4 generate(vec2 uv)
{
	vec3 ph = mo_phase(uv);
	float lp = ringPeriod * lineRatio;
	return vec4(mo_stripe(ph.x, ringPeriod), mo_stripe(ph.y, ringPeriod), mo_stripe(ph.z, lp) * lineInk, 1.0);
}

// the fringes: the beats between the gratings, worked out from their phase differences
vec3 mo_fringe(vec2 uv)
{
	vec3 ph = mo_phase(uv);
	float b12 = cos(6.28318 * (ph.x - ph.y));
	float b13 = cos(6.28318 * (ph.x - ph.z)) * lineInk;
	float b23 = cos(6.28318 * (ph.y - ph.z)) * lineInk;
	// a slow rainbow wheel round the middle colours the fans; the beats swing the hue within it
	vec2 pc = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float wheel = atan(pc.y, pc.x) / 6.28318 + iTime * 0.02;
	float h = moirePalette + 0.4 + iHuePhase + wheel + hueRange * (0.3 * b12 + 0.1 * b13 + 0.1 * b23);
	float v = 0.85 + 0.15 * b12;
	return hsv2rgb(vec3(fract(h), 1.0, v));
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec3 fr = mo_fringe(uv);
	vec2 p = rot(uv - 0.5, rotate * glowDrift) / mix(1.0, zoom, glowDrift) + 0.5;
	vec3 pc = prev(p).rgb;
	if (hueShift != 0.0)
		pc = hue_rotate(pc, hueShift);
	// the glow follows the fringes; Decay sets how long the old ones linger
	float k = clamp((1.0 - decay) * 6.0 + 0.08, 0.02, 1.0);
	k = 1.0 - pow(1.0 - k, f60);
	// an empty buffer takes the fringes at once
	if (dot(pc, vec3(1.0)) < 0.001)
		k = 1.0;
	return vec4(mix(pc, fr, k), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 s = gen(uv).rgb;
	vec3 glow = prev(uv).rgb;
	// the ground: a deep shade of the glow turned a little round the wheel
	vec3 ground = hue_rotate(glow, 0.1);
	ground = ground * ground * (0.1 + 0.45 * fringeGlow);
	vec4 inp = input(uv);
	ground = mix(ground, inp.rgb, inputMix * inp.a);
	// the gratings: lit in the full glow colour wherever their stripes fall
	float cov = 1.0 - (1.0 - s.r * inkStrength) * (1.0 - s.g * inkStrength) * (1.0 - s.b * inkStrength * 0.8);
	vec3 c = mix(ground, glow * 1.1, cov);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
