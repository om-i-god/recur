// Lattice: a raymarched flight through an infinite lattice of beams. Square girders run along
// all three axes and cross at every node, filling space as far as you can see; you fly forward
// through the gaps between them, weaving and slowly rolling. Each direction of girder has its own
// colour, bands of light race along the girders, the edges glow neon, and the far lattice melts
// into a bright coloured haze instead of black. The feedback streams the brightest lights out
// from the centre, so the flight leaves speed streaks.
// Core controls: Zoom / Rotate push and twist the speed streaks (Zoom outward = streaks rush past
// you), Decay sets how long a streak lasts (with Trails), Hue Shift turns the streaks' colour,
// Input Mix shows the input on the girder faces.
// Macros: 1 flight speed, 2 beam thickness, 3 spacing, 4 palette, 5 roll, 6 light pulses,
// 7 haze, 8 trails.

// @group Flight
uniform float flight = 0.5; // @range 0 1 @macro 1 @label "Flight Speed"
uniform float thickness = 0.5; // @range 0 1 @macro 2 @label "Beam Thickness"
uniform float spacing = 0.5; // @range 0 1 @macro 3 @label "Spacing"
uniform float latPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float roll = 0.5; // @range 0 1 @macro 5 @label "Roll"
uniform float pulses = 0.5; // @range 0 1 @macro 6 @label "Light Pulses"
uniform float haze = 0.5; // @range 0 1 @macro 7 @label "Haze"
uniform float trails = 0.5; // @range 0 1 @macro 8 @label "Trails"
// @group Look
uniform float weave = 0.5; // @range 0 1 @step 0.05 @label "Weave"
uniform float neonEdges = 0.6; // @range 0 1 @step 0.05 @label "Neon Edges"
uniform float hueSpread = 0.3; // @range 0 0.5 @step 0.01 @label "Axis Hue Spread"
uniform float steps = 56.0; // @range 24 96 @step 1 @int @label "March Steps"

float lt_box(vec2 q, float r)
{
	vec2 d = abs(q) - r;
	return length(max(d, vec2(0.0))) + min(max(d.x, d.y), 0.0);
}

// distance to the lattice; w = beam half-width. Beams run along x, y and z through every
// integer lattice point
float lt_map(vec3 p, float w)
{
	vec3 q = fract(p + 0.5) - 0.5;
	return min(lt_box(q.yz, w), min(lt_box(q.xz, w), lt_box(q.xy, w)));
}

// which axis the nearest beam runs along: 0 x, 1 y, 2 z
float lt_axis(vec3 p, float w)
{
	vec3 q = fract(p + 0.5) - 0.5;
	float dx = lt_box(q.yz, w);
	float dy = lt_box(q.xz, w);
	float dz = lt_box(q.xy, w);
	if (dx < dy && dx < dz)
		return 0.0;
	return dy < dz ? 1.0 : 2.0;
}

vec4 generate(vec2 uv)
{
	vec2 sp = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float t = iTime;
	float cell = mix(0.7, 1.6, spacing);
	// beam half-width in lattice cells: wider spacing = thinner beams relative to the gaps
	float w = mix(0.05, 0.18, thickness) / cell;
	// the camera: forward along z through the gaps (half a cell off the beams), weaving
	float travel = t * (0.3 + 2.6 * flight);
	vec3 o = vec3(0.5 + 0.18 * weave * sin(t * 0.37), 0.5 + 0.18 * weave * sin(t * 0.29 + 1.3), travel / cell);
	vec3 rd = normalize(vec3(sp, 1.1));
	float ra = t * (roll - 0.35) * 0.6 + 0.25 * weave * sin(t * 0.21);
	rd.xy = rot(rd.xy, ra);
	rd.xz = rot(rd.xz, 0.12 * weave * sin(t * 0.23));
	rd.yz = rot(rd.yz, 0.1 * weave * sin(t * 0.31));
	// march in lattice units
	float d = 0.0;
	float glow = 0.0;
	float hit = 0.0;
	float maxD = 16.0;
	for (int i = 0; i < 96; i++) {
		if (float(i) >= steps)
			break;
		vec3 p = o + rd * d;
		float h = lt_map(p, w);
		glow += exp(-h * 18.0) * 0.012;
		if (h < 0.002) {
			hit = 1.0;
			break;
		}
		d += h * 0.9;
		if (d > maxD)
			break;
	}
	float pal = latPalette + iHuePhase;
	vec3 fogCol = mix(hsv2rgb(vec3(fract(pal + 0.08), 0.75, 1.0)), hsv2rgb(vec3(fract(pal + 0.9), 0.8, 0.95)), smoothstep(-0.5, 0.5, rd.y));
	vec3 col = fogCol;
	if (hit > 0.5) {
		vec3 p = o + rd * d;
		vec2 e = vec2(0.003, -0.003);
		vec3 n = normalize(e.xyy * lt_map(p + e.xyy, w) + e.yyx * lt_map(p + e.yyx, w) + e.yxy * lt_map(p + e.yxy, w) + e.xxx * lt_map(p + e.xxx, w));
		float ax = lt_axis(p, w);
		vec3 base = hsv2rgb(vec3(fract(pal + ax * hueSpread), 0.95, 1.0));
		// headlight + a coloured key from above
		float diff = max(dot(n, -rd), 0.0);
		float key = max(dot(n, normalize(vec3(0.3, 0.8, -0.4))), 0.0);
		vec3 lit = base * (0.32 + 0.55 * diff) + hsv2rgb(vec3(fract(pal + 0.5), 0.6, 1.0)) * key * 0.35;
		// bands of light racing along each girder (coordinate along its own axis)
		float along = ax < 0.5 ? p.x : (ax < 1.5 ? p.y : p.z);
		vec3 cid = floor(p + 0.5);
		float ph = fract(along * 1.5 - t * (0.3 + 2.0 * pulses) + fract(sin(dot(cid, vec3(12.9, 78.2, 37.7))) * 43.7));
		float band = smoothstep(0.15, 0.0, abs(ph - 0.5) - 0.08);
		lit += mix(base, vec3(1.0), 0.25) * band * (0.3 + 0.9 * pulses);
		// neon edges: where the face coordinates of the beam reach its corners
		vec3 q = abs(fract(p + 0.5) - 0.5);
		vec2 fq = ax < 0.5 ? q.yz : (ax < 1.5 ? q.xz : q.xy);
		float edge = smoothstep(w * 0.75, w * 0.98, min(fq.x, fq.y));
		lit += hsv2rgb(vec3(fract(pal + ax * hueSpread + 0.5), 0.85, 1.0)) * edge * neonEdges;
		// the input on the faces
		vec4 inp = input(fract(vec2(along * 0.5, max(fq.x, fq.y) / w * 0.5 + 0.5)));
		lit = mix(lit, inp.rgb, inputMix * inp.a * 0.8);
		float fog = 1.0 - exp(-d * d * mix(0.002, 0.03, haze));
		col = mix(lit, fogCol, fog);
	}
	col += fogCol * glow * (0.6 + haze);
	return vec4(min(col, vec3(1.0)), 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 d = uv - 0.5;
	vec2 p = rot(d, rotate) / (zoom * 1.008) + 0.5;
	vec3 c = prev(p).rgb * decay * mix(0.6, 0.96, trails);
	c = hue_rotate(c, hueShift);
	vec3 g = gen(uv).rgb;
	// only the bright lights stream: a trail shows where it outshines the lattice
	c = max(g, c * smoothstep(0.55, 1.0, luma(c)));
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
