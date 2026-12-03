// Bokeh: a city at night seen through a lens thrown wide out of focus. Street lights, neon signs,
// tail lights and windows melt into big overlapping discs of coloured light: sodium amber, hot
// pink, red, teal and white, each disc a polygon of the lens's aperture blades with a bright
// rim, a faint onion-ring texture and a rainbow fringe at its edge. Three depths of lights drift
// slowly sideways at their own speeds (near ones bigger, softer and faster), each one breathing
// brighter and dimmer on its own, while the whole lens slowly pulls focus so every disc swells
// and shrinks together.
// The feedback buffer is a long exposure: the discs leave soft smeared glows as they drift, and
// the glow builds where lights crowd together.
// Core controls: Zoom / Rotate stream the smeared glow outward and round (scaled by Smear Drift),
// Decay (with Exposure) sets how long the smear lasts, Hue Shift turns the lights' colours over
// time, Saturation / Brightness grade the result, Input Mix shows the input as the dimmed
// scene behind the lights.
// Macros: 1 drift speed, 2 disc size, 3 breathing, 4 lights, 5 palette, 6 exposure (smear),
// 7 aperture (round > hexagon), 8 focus pull.

// @group Lights
uniform float driftSpeed = 0.5; // @range 0 1 @macro 1 @label "Drift Speed"
uniform float discSize = 0.5; // @range 0 1 @macro 2 @label "Disc Size"
uniform float breathing = 0.5; // @range 0 1 @macro 3 @label "Breathing"
uniform float lightCount = 0.5; // @range 0 1 @macro 4 @label "Lights"
uniform float bkPalette = 0.5; // @range 0 1 @macro 5 @label "Palette"
uniform float exposure = 0.5; // @range 0 1 @macro 6 @label "Exposure (Smear)"
uniform float aperture = 0.5; // @range 0 1 @macro 7 @label "Aperture (Round > Hexagon)"
uniform float focusPull = 0.5; // @range 0 1 @macro 8 @label "Focus Pull"
// @group Lens
uniform float rim = 0.6; // @range 0 1 @step 0.05 @label "Bright Rim"
uniform float fringe = 0.5; // @range 0 1 @step 0.05 @label "Rainbow Fringe"
uniform float onion = 0.3; // @range 0 1 @step 0.05 @label "Onion Rings"
uniform float blades = 6.0; // @range 5 9 @step 1 @int @label "Aperture Blades"
uniform float hueSpread = 1.0; // @range 0 1 @step 0.05 @label "Colour Spread"
// @group Scene
uniform float sceneGlow = 0.5; // @range 0 1 @step 0.05 @label "Background Glow"
uniform float smearDrift = 0.5; // @range 0 1 @step 0.05 @label "Smear Drift (Zoom / Rotate Strength)"

float bk_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// one of the city's light colours: sodium amber, hot pink, tail-light red, teal, cool white,
// violet neon
vec3 bk_colour(float h)
{
	float k = floor(h * 6.0);
	float hue = 0.08;
	float s = 0.9;
	if (k < 0.5)
		hue = 0.08;
	else if (k < 1.5)
		hue = 0.92;
	else if (k < 2.5)
		hue = 0.99;
	else if (k < 3.5)
		hue = 0.5;
	else if (k < 4.5) {
		hue = 0.12;
		s = 0.35;
	} else
		hue = 0.77;
	// Colour Spread pulls every light toward sodium amber; Palette turns the whole city
	hue = 0.08 + (hue - 0.08) * hueSpread + bkPalette - 0.5 + iHuePhase;
	return hsv2rgb(vec3(fract(hue), s, 1.0));
}

// the aperture's shape: distance-like radius of p (round at 0, a polygon of `blades` at 1)
float bk_shape(vec2 p, float ang)
{
	float r = length(p);
	float n = floor(blades + 0.5);
	float a = atan(p.y, p.x) + ang;
	float seg = 6.28318 / n;
	float poly = r * cos(rc_mod(a, seg) - seg * 0.5) / cos(seg * 0.5);
	return mix(r, poly, aperture);
}

// one light: cell c of a layer seen from q (qc = q / cs)
vec3 bk_light(vec2 c, vec2 q, vec2 qc, float cs, float rad, float bright, float seed, float breath, float rmax)
{
	vec2 bx = max(max(c + 0.14 - qc, qc - c - 0.86), vec2(0.0));
	if (dot(bx, bx) > rmax * rmax)
		return vec3(0.0);
	vec2 sd = c + seed * 17.0;
	float h = bk_hash(sd);
	if (h > mix(0.35, 0.95, lightCount))
		return vec3(0.0);
	// one hash per light; its other random numbers are drawn from it
	float h2 = bk_hash(sd + 1.3);
	vec2 ctr = (c + 0.2 + 0.6 * vec2(h2, fract(h * 53.17 + h2 * 7.31))) * cs;
	float r = min(rad * (0.7 + 0.5 * fract(h2 * 41.73)) * breath, cs * 0.62);
	// the bob below moves a light at most 0.085 of a cell: skip far lights before working it out
	vec2 d0 = q - ctr;
	float rb = r + cs * 0.085;
	if (dot(d0, d0) > rb * rb)
		return vec3(0.0);
	// each light bobs a little and breathes on its own
	ctr += vec2(sin(iTime * 0.3 + h * 20.0), cos(iTime * 0.23 + h * 13.0)) * cs * 0.06;
	vec2 d = q - ctr;
	// the shape is never inside its circle (s >= r) and everything it draws is scaled by body,
	// which is 0 from s = 1 out: nothing shows outside radius r
	if (dot(d, d) > r * r)
		return vec3(0.0);
	float pul = 1.0 - breathing * 0.6 * (0.5 + 0.5 * sin(iTime * (0.6 + 1.2 * fract(h * 97.13)) + h * 40.0));
	float s = bk_shape(d / r, 0.3 + seed);
	float aa = 0.04 + 0.02 * seed;
	float body = smoothstep(1.0, 1.0 - aa, s);
	float edge = smoothstep(0.7, 0.97, s) * body;
	float ring = 0.5 + 0.5 * sin(s * 26.0 + h * 9.0);
	vec3 col = bk_colour(fract(h2 * 13.91 + h * 3.7));
	float lum = (0.8 + rim * 1.1 * edge + onion * 0.25 * (ring - 0.5)) * body;
	// rainbow fringe: warm outside, cool just inside the rim
	float fo = smoothstep(1.06, 0.99, s) * smoothstep(0.93, 1.0, s);
	float fi = smoothstep(0.86, 0.93, s) * smoothstep(1.0, 0.93, s);
	vec3 fr = vec3(1.0, 0.35, 0.1) * fo + vec3(0.1, 0.6, 1.0) * fi;
	return (col * lum + fr * fringe * 0.6 * body) * bright * pul;
}

// one depth layer of lights: cells of size `cs`, each holding a light or not
vec3 bk_layer(vec2 p, float cs, float speed, float rad, float bright, float seed)
{
	vec2 q = p + vec2(iTime * speed, sin(iTime * 0.05 + seed) * 0.1);
	vec2 cell = floor(q / cs);
	// only the 2x2 cells nearest this pixel can reach it (radii are kept under 0.62 of a cell)
	vec2 side = step(0.5, fract(q / cs)) * 2.0 - 1.0;
	float breath = 1.0 + (0.18 + 0.3 * focusPull) * sin(iTime * 0.35 + seed * 0.7);
	// a light's centre (bob included) stays in 0.14..0.86 of its cell and its radius under rmax:
	// a neighbouring cell whose centre box is further than that from this pixel can't reach it
	float rmax = min(rad * 1.2 * breath, cs * 0.62) / cs;
	vec2 qc = q / cs;
	// (unrolled: four calls, no loop)
	vec3 acc = bk_light(cell, q, qc, cs, rad, bright, seed, breath, rmax);
	acc += bk_light(cell + vec2(side.x, 0.0), q, qc, cs, rad, bright, seed, breath, rmax);
	acc += bk_light(cell + vec2(0.0, side.y), q, qc, cs, rad, bright, seed, breath, rmax);
	acc += bk_light(cell + side, q, qc, cs, rad, bright, seed, breath, rmax);
	return acc;
}

// The background's two value noises only ever touch a few lattice points, so the generate pass
// hashes those once per frame into the bottom row (pixels 0..111: the first noise's lattice in
// rows of 16 from pixel 0, the second's from pixel 48) and the output looks them up instead of
// hashing four corners per pixel per noise. The lights' own bottom row is the row above's.
vec2 bk_lat0(float which)
{
	// lowest lattice corner either noise can reach this frame
	return which < 0.5 ? vec2(floor(iTime * 0.02), 0.0) : floor(vec2(7.0 - iTime * 0.015, 7.0 - iTime * 0.01));
}

float bk_lat(float which, vec2 i)
{
	vec2 k = i - bk_lat0(which);
	float idx = which * 48.0 + k.x + 16.0 * k.y;
	return gen(vec2((idx + 0.5) / iResolution.x, 1.0 - 0.5 / iResolution.y)).r;
}

float bk_bgnoise(float which, vec2 p)
{
	// noise() from the prelude, its corner hashes looked up
	if (iResolution.x < 128.0)
		return noise(p);
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(bk_lat(which, i), bk_lat(which, i + vec2(1.0, 0.0)), u.x), mix(bk_lat(which, i + vec2(0.0, 1.0)), bk_lat(which, i + vec2(1.0, 1.0)), u.x), u.y);
}

vec4 generate(vec2 uv)
{
	if (uv.y * iResolution.y > iResolution.y - 1.0 && uv.x * iResolution.x < 112.0) {
		float idx = floor(uv.x * iResolution.x);
		float which = step(48.0, idx);
		float k = idx - which * 48.0;
		vec2 i = bk_lat0(which) + vec2(rc_mod(k, 16.0), floor(k / 16.0));
		return vec4(rc_hash(i), 0.0, 0.0, 1.0);
	}
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float sz = mix(0.55, 1.6, discSize);
	float sp = mix(0.0, 0.08, driftSpeed);
	vec3 c = vec3(0.0);
	c += bk_layer(p, 0.16, sp * 0.45, 0.045 * sz, 0.55, 0.0);
	c += bk_layer(p, 0.28, sp * 0.8, 0.085 * sz, 0.6, 1.0);
	c += bk_layer(p, 0.46, sp * 1.4, 0.15 * sz, 0.5, 2.0);
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 p = rot(uv - 0.5, rotate * smearDrift) / mix(1.0, zoom, smearDrift) + 0.5;
	vec3 c = prev(p).rgb;
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift * 0.5);
	vec3 g = gen(vec2(uv.x, min(uv.y, 1.0 - 1.5 / iResolution.y))).rgb;
	// a long exposure: each frame mixes the fresh lights into the smeared glow
	float keep = clamp(pow(decay, 0.5) * mix(0.2, 0.93, exposure), 0.0, 0.97);
	c = mix(g, c, keep);
	c = max(c, g * 0.8);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// the blurred city behind: deep washes of colour, never black
	vec2 p = uv * vec2(iResolution.x / iResolution.y, 1.0);
	float n1 = bk_bgnoise(0.0, p * 1.6 + vec2(iTime * 0.02, 0.0));
	float n2 = bk_bgnoise(1.0, p * 2.3 - vec2(iTime * 0.015, iTime * 0.01) + 7.0);
	vec3 bg = hsv2rgb(vec3(fract(bkPalette + 0.2 + iHuePhase + 0.12 * n1), 0.85, 0.26 + 0.26 * sceneGlow));
	bg += hsv2rgb(vec3(fract(bkPalette + 0.45 + iHuePhase), 0.9, 1.0)) * smoothstep(0.45, 0.9, n2) * 0.22 * sceneGlow;
	bg *= 0.75 + 0.5 * uv.y;
	vec4 inp = input(uv);
	bg = mix(bg, inp.rgb * 0.8, inputMix * inp.a);
	c = bg + c * 1.25;
	c = c / (1.0 + c * 0.22);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
