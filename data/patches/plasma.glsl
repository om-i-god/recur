// Plasma: old-school plasma laced with moiré. A sum of drifting sine waves sets a smooth colour
// field, painted in hard saturated bands, and two (or three) sets of concentric rings sliding over
// one another beat into big swimming moiré fringes that light and darken the bands. The
// feedback lays a short ghost of the previous frames under the fresh plasma, so the fringes
// leave glowing wakes as they swim.
// Core controls: Zoom / Rotate pull the ghost outward and turn it, Decay sets how long the
// ghost lasts, Hue Shift turns the ghost's colour, Input Mix shows the input through the fringes.
// Macros: 1 ring density (moiré grain), 2 plasma scale, 3 speed, 4 palette, 5 colour bands,
// 6 fringe depth.

// @group Plasma
uniform float ringDensity = 60.0; // @range 25 95 @macro 1 @label "Ring Density (Moiré)"
uniform float plasmaScale = 3.0; // @range 1 5 @macro 2 @label "Plasma Scale"
uniform float plasmaSpeed = 0.5; // @range 0 1 @macro 3 @label "Speed"
uniform float plasmaPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float colourBands = 4.0; // @range 1 7 @macro 5 @label "Colour Bands"
uniform float fringeDepth = 0.6; // @range 0.2 1 @macro 6 @label "Fringe Depth"
// @group Moiré
uniform float thirdRing = 1.0; // @range 0 1 @toggle @label "Third Ring Set"
uniform float orbit = 0.5; // @range 0 1 @step 0.05 @label "Ring Orbit Size"
// @group Ghost
uniform float ghost = 0.55; // @range 0 0.9 @step 0.01 @label "Ghost Amount"

float pl_time()
{
	return iTime * (0.05 + 0.9 * plasmaSpeed);
}

vec2 pl_space(vec2 uv)
{
	return (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
}

vec4 generate(vec2 uv)
{
	vec2 p = pl_space(uv);
	float t = pl_time();
	// the plasma: four travelling sines, one of them radial from a wandering centre
	vec2 q = p * plasmaScale;
	float v = sin(q.x * 1.3 + t * 1.1);
	v += sin(q.y * 1.7 - t * 0.9);
	v += sin((q.x + q.y) * 0.9 + t * 0.7);
	vec2 cw = vec2(sin(t * 0.37), cos(t * 0.29)) * 0.9;
	v += sin(length(q - cw * plasmaScale * 0.4) * 1.9 - t * 1.3);
	v *= 0.25;
	// moiré: concentric ring gratings around orbiting centres, multiplied so they beat
	float om = 0.15 + 0.5 * orbit;
	vec2 c1 = vec2(sin(t * 0.31), cos(t * 0.23)) * om;
	vec2 c2 = vec2(cos(t * 0.27 + 2.0), sin(t * 0.35 + 1.0)) * om;
	vec2 c3 = vec2(sin(t * 0.19 + 4.0), cos(t * 0.41 + 3.0)) * om * 1.3;
	float d1 = length(p - c1) * ringDensity;
	float d2 = length(p - c2) * ringDensity;
	float d3 = length(p - c3) * ringDensity;
	// two gratings multiply into a wide beat (difference) and a fine ripple (sum): weight the
	// beat so big hyperbolic fringes carry the light and the ripple only textures their edges
	float g = 0.65 * cos(d1 - d2) + 0.35 * cos(d1 + d2);
	g = mix(g, 0.5 * g + 0.5 * cos(d1 - d3 + t), thirdRing);
	float fr = smoothstep(-0.3, 0.3, g);
	// hard colour bands across the plasma value, softened just enough to stay clean
	float s = (v * 0.5 + 0.5) * colourBands + 0.15 * t;
	float band = floor(s);
	float f = fract(s);
	float hue = plasmaPalette + band * (0.61803 / max(colourBands, 1.0)) * 1.7 + 0.08 * f;
	vec3 c = hsv2rgb(vec3(fract(hue), 0.9, 1.0));
	vec3 c2b = hsv2rgb(vec3(fract(hue + 0.5), 0.95, 1.0));
	// fringes swap a band toward its complement and darken it, so the moiré reads in colour
	vec3 lit = c * (0.9 + 0.25 * smoothstep(0.0, 0.5, f));
	vec3 dark = mix(c, c2b, 0.6) * (1.0 - 0.75 * fringeDepth);
	vec3 col = mix(dark, lit, mix(1.0, fr, fringeDepth));
	// a thin bright seam at each band edge
	col += vec3(1.0, 0.95, 0.85) * smoothstep(0.06, 0.0, min(f, 1.0 - f)) * 0.5;
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 d = uv - 0.5;
	vec2 sp = rot(d, rotate) / zoom + 0.5;
	vec3 c = prev(sp).rgb;
	c = hue_rotate(c, hueShift);
	vec3 g = gen(uv).rgb;
	// the ghost shows only where it is brighter than the fresh plasma, so the bands stay crisp
	float keep = ghost * decay * step(luma(g), luma(c));
	c = mix(g, c, keep);
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	return vec4(c, 1.0);
}

