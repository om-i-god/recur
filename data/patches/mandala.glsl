// Mandala: a breathing radial ornament. Rings of solid petals, each ring with its own petal
// count and colour, stack from a jewelled centre out to a scalloped rim, outlined in deep
// colour with a bright jewel at every petal tip. The rings breathe in a wave that runs from the
// centre outward and turn against each other, all on a sunburst ground. The feedback throws
// each breath outward as coloured halo rings around the ornament.
// Core controls: Zoom (times Halo Pull) pulls the halo outward, Rotate turns it, Decay (times
// Halo Length) sets how long it lasts, Hue Shift turns its colour, Input Mix shows the input
// over the whole picture.
// Macros: 1 petals, 2 breathing, 3 rings, 4 palette, 5 counter-spin, 6 petal shape
// (round > pointed), 7 halo length.

// @group Mandala
uniform float petals = 10.0; // @range 4 16 @macro 1 @label "Petals"
uniform float breathing = 0.5; // @range 0 1 @macro 2 @label "Breathing"
uniform float rings = 5.5; // @range 3 8 @macro 3 @label "Rings"
uniform float mandalaPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float spin = 0.5; // @range 0 1 @macro 5 @label "Counter-Spin"
uniform float petalShape = 0.5; // @range 0 1 @macro 6 @label "Petal Shape (Round > Pointed)"
uniform float haloKeep = 0.9; // @range 0.8 1 @macro 7 @label "Halo Length"
// @group Ornament
uniform float size = 1.0; // @range 0.5 1.6 @step 0.05 @label "Size"
uniform float outline = 0.5; // @range 0 1 @step 0.05 @label "Outline Weight"
uniform float jewels = 1.0; // @range 0 1 @step 0.05 @label "Tip Jewels"
uniform float hueStep = 0.17; // @range 0 0.5 @step 0.01 @label "Ring Hue Step"
// @group Ground
uniform float rays = 1.0; // @range 0 1 @step 0.05 @label "Sunburst"
uniform float haloPull = 1.012; // @range 1 1.04 @step 0.001 @label "Halo Pull"

// dark yellows read as olive: lift the value of a deep colour as its hue nears yellow
vec3 md_deep(float hue, float s, float v)
{
	float d = abs(fract(hue - 0.16 + 0.5) - 0.5);
	float y = exp(-d * d / 0.012);
	return hsv2rgb(vec3(fract(hue), s, mix(v, 1.0, 0.65 * y)));
}

float md_breath(float i)
{
	return 1.0 + 0.09 * breathing * sin(iTime * 1.1 + i * 0.7);
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	float r = length(p) / (0.46 * size);
	float a = atan(p.y, p.x);
	float h = mandalaPalette;
	float sym = floor(petals + 0.5);
	float nr = floor(rings + 0.5);
	// ground: a sunburst in deep saturated colour
	float ray = 0.5 + 0.5 * cos(a * sym * 2.0 + iTime * 0.1);
	vec3 col = md_deep(h + 0.25 + 0.04 * ray, 0.92, 0.55 + 0.35 * ray * rays);
	col = mix(col, md_deep(h + 0.33, 0.95, 0.45), smoothstep(1.2, 2.4, r) * 0.6);
	float stepR = 0.9 / nr;
	for (int i = 0; i < 8; i++) {
		float fi = float(i);
		if (fi >= nr)
			break;
		float b = md_breath(fi);
		float ro = (1.0 - fi * stepR) * b;
		float ri = ro - stepR * 1.7;
		float k = sym * (1.0 + mod(fi, 2.0));
		float dir = mod(fi, 2.0) * 2.0 - 1.0;
		float ang = a + dir * iTime * (0.02 + 0.25 * spin) / (1.0 + fi * 0.3);
		float q = fract(ang / 6.28318 * k + 0.5 * mod(fi, 2.0)) - 0.5;
		float x = abs(q) * 2.0;
		// petal profile: 1 at the tip, 0 at the seam; round to pointed
		float rnd = sqrt(max(1.0 - x * x, 0.0));
		float pointed = pow(max(1.0 - x, 0.0), 1.3);
		float prof = mix(rnd, pointed, petalShape);
		float pr = max(ri, 0.0) + (ro - max(ri, 0.0)) * prof;
		float ringHue = h + fi * hueStep;
		float edgeW = 0.012 + 0.04 * outline;
		if (r < pr + edgeW) {
			vec3 petal = hsv2rgb(vec3(fract(ringHue), 0.9 - 0.35 * (1.0 - x) * smoothstep(ri, ro, r), 1.0));
			// a lighter vein down each petal
			petal = mix(petal, hsv2rgb(vec3(fract(ringHue + 0.08), 0.45, 1.0)), (1.0 - smoothstep(0.0, 0.18, x)) * smoothstep(ri, pr, r) * 0.6);
			vec3 lineC = md_deep(ringHue + 0.5, 0.95, 0.35);
			col = mix(lineC, petal, smoothstep(pr, pr - edgeW * 0.6, r));
		}
		// a jewel at each tip
		float jr = stepR * 0.16;
		float arc = q / k * 6.28318 * r;
		float jd = length(vec2(arc, r - (pr - jr * 1.6)));
		float jm = smoothstep(jr, jr * 0.7, jd) * step(x, 0.3) * jewels;
		vec3 jewel = hsv2rgb(vec3(fract(ringHue + 0.45), 0.75, 1.0));
		col = mix(col, jewel + 0.35 * smoothstep(jr * 0.6, 0.0, jd), jm);
	}
	// centre: concentric jewelled disc
	float cb = md_breath(nr);
	float cr = stepR * 1.1 * cb;
	if (r < cr) {
		float cc = r / cr;
		float rr = 0.5 + 0.5 * cos(cc * 18.0 - iTime * 2.0);
		vec3 cen = hsv2rgb(vec3(fract(h + 0.1 + 0.25 * step(0.5, rr)), 0.85, 1.0));
		cen = mix(md_deep(h + 0.6, 0.9, 0.4), cen, smoothstep(cr, cr * 0.9, r));
		col = mix(cen, vec3(1.0, 0.97, 0.9), smoothstep(0.25, 0.1, cc));
	}
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 d = uv - 0.5;
	vec2 sp = rot(d, rotate) / (zoom * haloPull) + 0.5;
	vec3 c = prev(sp).rgb * (decay * haloKeep);
	c = hue_rotate(c, hueShift);
	vec3 g = gen(uv).rgb;
	// inside the ornament the solid shapes stay crisp; outside, the halo of past breaths
	// shows wherever it outshines the sunburst
	float r = length(d * vec2(asp, 1.0)) / (0.46 * size);
	float inside = smoothstep(1.02 * md_breath(0.0), 0.97 * md_breath(0.0), r);
	c = mix(max(c, g), g, inside);
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	return vec4(c, 1.0);
}
