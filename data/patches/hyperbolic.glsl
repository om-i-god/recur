// Hyperbolic: a turning hyperbolic tiling in the Poincare disk, like Escher's Circle Limit
// prints in hot colour. Regular polygons, q of them at every corner, tile the disk and shrink
// without end toward its rim; every ring of tiles outward from the one you are centred on takes
// the next colour of the palette, and each tile is cut into bevelled facets that catch the light
// like a cut gem. The tiling turns and wanders (a Mobius transformation glides the view
// across the hyperbolic plane, so tiles swell as they reach the middle and shrink as they slip
// toward the rim). Outside the disk the feedback streams the rim's colours outward as halos.
// Core controls: Zoom / Rotate push and twist the halos (Zoom outward = halos radiate), Decay
// sets how long a halo lasts, Hue Shift turns the halos' colour, Input Mix maps the
// input into every tile, folded with the tiling's own mirrors.
// Macros: 1 turn speed, 2 polygon sides, 3 polygons at a corner, 4 palette, 5 wander, 6 edge
// width, 7 halo, 8 disk size.

// @group Tiling
uniform float turn = 0.5; // @range 0 1 @macro 1 @label "Turn Speed"
uniform float sides = 6.0; // @range 3 9 @step 1 @int @macro 2 @label "Polygon Sides"
uniform float corner = 5.0; // @range 3 7 @step 1 @int @macro 3 @label "Polygons at a Corner"
uniform float hypPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float wander = 0.5; // @range 0 1 @macro 5 @label "Wander"
uniform float edgeWidth = 0.5; // @range 0 1 @macro 6 @label "Edge Width"
uniform float halo = 0.5; // @range 0 1 @macro 7 @label "Halo"
uniform float diskSize = 0.46; // @range 0.36 0.56 @macro 8 @label "Disk Size"
// @group Look
uniform float ringHue = 0.12; // @range 0 0.5 @step 0.01 @label "Hue Step per Ring"
uniform float facets = 0.5; // @range 0 1 @step 0.05 @label "Facet Shading"
uniform float spokes = 0.4; // @range 0 1 @step 0.05 @label "Spokes"
uniform float smear = 0.3; // @range 0 1 @step 0.05 @label "Motion Smear"

vec2 hy_mul(vec2 a, vec2 b) { return vec2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x); }
vec2 hy_div(vec2 a, vec2 b) { return vec2(a.x * b.x + a.y * b.y, a.y * b.x - a.x * b.y) / max(dot(b, b), 1e-8); }

// screen uv -> disk coordinate (unit disk), aspect corrected
vec2 hy_disk(vec2 uv)
{
	return (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0) / diskSize;
}

vec4 generate(vec2 uv)
{
	vec2 z = hy_disk(uv);
	float rr = dot(z, z);
	if (rr >= 1.0)
		return vec4(0.0, 0.0, 0.0, 1.0);
	float t = iTime;
	// {p, q} with 1/p + 1/q < 1/2; too few polygons at a corner for the sides is raised to the
	// smallest that is hyperbolic
	float p = floor(sides + 0.5);
	float q = max(floor(corner + 0.5), floor(2.0 * p / (p - 2.0)) + 1.0);
	float a = 3.14159265 / p;
	float b = 3.14159265 / q;
	float den = sqrt(max(cos(b) * cos(b) - sin(a) * sin(a), 1e-5));
	float cr = sin(a) / den;
	vec2 cc = vec2(cos(b) / den, 0.0);
	// the view: turn, then a Mobius glide z -> (z - w) / (1 - conj(w) z)
	z = rot(z, t * (0.05 + 0.5 * turn));
	vec2 w = vec2(sin(t * 0.13), sin(t * 0.171 + 1.0)) * 0.55 * wander;
	z = hy_div(z - w, vec2(1.0, 0.0) - hy_mul(vec2(w.x, -w.y), z));
	// fold into the fundamental triangle (mirrors: the x axis, the line at angle pi/p and the
	// circle orthogonal to the rim); count the reflections and the circle inversions
	vec2 nrm = vec2(-sin(a), cos(a));
	float flips = 0.0;
	float rings = 0.0;
	for (int i = 0; i < 24; i++) {
		float moved = 0.0;
		if (z.y < 0.0) {
			z.y = -z.y;
			flips += 1.0;
			moved = 1.0;
		}
		float dn = dot(z, nrm);
		if (dn > 0.0) {
			z -= 2.0 * dn * nrm;
			flips += 1.0;
			moved = 1.0;
		}
		vec2 v = z - cc;
		float l2 = dot(v, v);
		if (l2 < cr * cr) {
			z = cc + v * (cr * cr / l2);
			rings += 1.0;
			flips += 1.0;
			moved = 1.0;
		}
		if (moved < 0.5)
			break;
	}
	// distances in the folded triangle: to the tile edge (the circle) and to the spokes
	float dEdge = length(z - cc) - cr;
	float dSpoke = min(abs(z.y), abs(dot(z, nrm)));
	// the conformal scale of the disk: lines keep their hyperbolic width, so they thin toward the rim
	float scale = 1.0 - rr;
	float px = 2.0 / (iResolution.y * diskSize) / max(scale, 0.02);
	float ew = (0.006 + 0.03 * edgeWidth);
	float pal = hypPalette + iHuePhase;
	float hue = pal + rings * ringHue + 0.03 * sin(t * 0.4);
	float par = mod(flips, 2.0);
	// a cut gem: facets lit from one side, brightest toward the tile's middle
	float bevel = smoothstep(0.0, 0.25, dEdge);
	vec3 col = hsv2rgb(vec3(fract(hue), 0.9, 1.0)) * (1.0 - facets * 0.35 * par) * (0.7 + 0.3 * bevel);
	col = mix(col, hsv2rgb(vec3(fract(hue + 0.08), 0.75, 1.0)), (1.0 - par) * facets * 0.25 * bevel);
	// the input, folded into every tile by the tiling's own mirrors
	vec4 inp = input(clamp(z * 1.2 + vec2(0.2, 0.3), 0.0, 1.0));
	col = mix(col, inp.rgb, inputMix * inp.a);
	// spokes: thin bright lines from each tile's centre
	float sp = 1.0 - smoothstep(ew * 0.25, ew * 0.25 + px * 1.5, dSpoke);
	col = mix(col, hsv2rgb(vec3(fract(hue + 0.5), 0.35, 1.0)), sp * spokes * 0.6);
	// the tile edges: a bright line in the complementary colour, a dark seam either side
	float seam = 1.0 - smoothstep(ew * 1.6, ew * 1.6 + px * 2.0, abs(dEdge));
	float edgeLine = 1.0 - smoothstep(ew * 0.55, ew * 0.55 + px * 1.5, abs(dEdge));
	col *= 1.0 - seam * 0.55;
	col = mix(col, hsv2rgb(vec3(fract(pal + 0.5 + rings * ringHue * 0.5), 0.6, 1.0)), edgeLine);
	// the rim of the disk: the tiles there are below a pixel, so let them settle into a bright ring
	float rim = smoothstep(0.9, 1.0, sqrt(rr));
	col = mix(col, hsv2rgb(vec3(fract(pal + 0.62), 0.8, 1.0)), rim * 0.7);
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float rr = dot(hy_disk(uv), hy_disk(uv));
	vec3 g = gen(uv).rgb;
	vec2 d = uv - 0.5;
	if (rr < 1.0) {
		// inside the disk: the tiling, with a little smear of its own motion
		vec3 pc = prev(uv).rgb;
		return vec4(mix(g, pc, smear * 0.6), 1.0);
	}
	// outside: halos radiate from the rim
	float push = 1.0 + 0.004 + 0.02 * halo;
	vec2 p = rot(d, rotate) / (zoom * push) + 0.5;
	vec3 c = prev(p).rgb * decay * mix(0.88, 0.995, halo);
	c = hue_rotate(c, hueShift + 0.004 * iDelta * 60.0);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec2 z = hy_disk(uv);
	float r = length(z);
	vec3 c = prev(uv).rgb;
	float pal = hypPalette + iHuePhase;
	// behind the halos: a deep coloured ground, so the frame is never bare
	vec3 ground = hsv2rgb(vec3(fract(pal + 0.35), 0.85, 0.34 + 0.12 * sin(r * 6.0 - iTime)));
	float outside = smoothstep(1.0, 1.01, r);
	c = mix(c, max(c, ground), outside);
	// a thin glowing lip where the disk ends
	c += hsv2rgb(vec3(fract(pal + 0.55), 0.6, 1.0)) * exp(-abs(r - 1.0) * 120.0) * 0.6;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
