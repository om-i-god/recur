// Vector: rotating wireframe solids on a glowing vector display. A big icosahedron tumbles in
// the middle of the tube while a cube and an octahedron circle it on a tilted orbit, passing in
// front of it and behind it in perspective. Every edge is drawn as a beam: a white-hot core in a
// halo of its solid's own colour, with brighter dots where the beam dwells on a corner. The
// phosphor holds each beam after it has moved on, so the spinning edges sweep out glowing
// ribbons that fade and drift in colour the way real afterglow does, and the whole tube blooms
// over a tinted glass with a faint graticule.
// The feedback buffer is the phosphor: each frame it keeps the brighter of the fading glow and
// the freshly drawn beams.
// Core controls: Zoom / Rotate pull and turn the afterglow (scaled by Echo Pull), Decay sets how
// fast the phosphor fades (with Persistence), Hue Shift turns the afterglow's colour as it
// fades, Input Mix writes the input's bright parts onto the phosphor in the beam colours.
// Macros: 1 spin speed, 2 size, 3 persistence, 4 palette, 5 beam glow, 6 tumble (one axis >
// every axis), 7 orbit (how far the small solids swing out).

// @group Solids
uniform float spin = 0.5; // @range 0 1 @macro 1 @label "Spin Speed"
uniform float solidSize = 0.5; // @range 0 1 @macro 2 @label "Size"
uniform float persistence = 0.5; // @range 0 1 @macro 3 @label "Persistence"
uniform float vecPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float beamGlow = 0.5; // @range 0 1 @macro 5 @label "Beam Glow"
uniform float tumble = 0.5; // @range 0 1 @macro 6 @label "Tumble (One Axis > All)"
uniform float orbit = 0.5; // @range 0 1 @macro 7 @label "Orbit"
// @group Tube
uniform float beamWidth = 1.6; // @range 0.8 4 @step 0.1 @label "Beam Width (px)"
uniform float afterglow = 0.5; // @range 0 1 @step 0.05 @label "Afterglow Colour Drift"
uniform float glass = 0.5; // @range 0 1 @step 0.05 @label "Glass Glow"
uniform float graticule = 0.4; // @range 0 1 @step 0.05 @label "Graticule"
uniform float echoPull = 0.4; // @range 0 1 @step 0.05 @label "Echo Pull (Zoom / Rotate Strength)"
uniform float hueSpread = 0.33; // @range 0 0.5 @step 0.01 @label "Solid Hue Spread"

// a direction turned by the three angles (used once per solid, on its three axes)
vec3 vx_turn(vec3 v, vec3 ang)
{
	vec3 q = v;
	q.xz = rot(q.xz, ang.y);
	q.yz = rot(q.yz, ang.x);
	q.xy = rot(q.xy, ang.z);
	return q;
}

// a corner of a solid, placed from the solid's turned, scaled axes and projected by a
// perspective camera at z = 0: xy = screen position (height units, centred), z = depth
vec3 vx_corner(vec3 v, vec3 ex, vec3 ey, vec3 ez, vec3 c)
{
	vec3 w = c + v.x * ex + v.y * ey + v.z * ez;
	return vec3(w.xy * (1.6 / max(w.z, 0.2)), w.z);
}

// screen position of a point in front of the camera
vec2 vx_proj(vec3 p)
{
	return p.xy * (1.6 / max(p.z, 0.2));
}

// one beam between two projected corners: x = core, y = halo, for a pixel p and pixel size px
vec2 vx_beam(vec2 p, vec3 a, vec3 b, float px)
{
	vec2 ab = b.xy - a.xy;
	float h = clamp(dot(p - a.xy, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0);
	float d = length(p - a.xy - ab * h) / px;
	// the far end of a beam is dimmer (depth cue)
	float depth = clamp(2.2 - 0.45 * mix(a.z, b.z, h), 0.35, 1.2);
	float w = beamWidth;
	float core = exp(-d * d / (w * w));
	float halo = exp(-d / (3.0 + 7.0 * beamGlow)) * 0.45;
	// corners: the beam dwells there, so they burn brighter (each edge lights its first
	// corner; every corner starts several edges)
	vec2 qa = (p - a.xy) / px;
	float dot1 = exp(-dot(qa, qa) / (w * w * 5.0));
	return vec2(core + dot1 * 0.4, halo) * depth;
}

// 1 when the pixel is near enough a solid (centre c, corner radius r) for its beams to show
float vx_near(vec2 p, vec3 c, float r, float px)
{
	vec2 pc = vx_proj(c);
	float pr = r * 1.6 / max(c.z - r, 0.2);
	return step(length(p - pc), pr + px * (12.0 + 30.0 * beamGlow));
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	float px = 1.0 / iResolution.y;
	float t = iTime * (0.15 + 1.4 * spin);
	float sz = mix(0.75, 1.55, solidSize);
	vec3 ax = vec3(t * 0.7, t, t * 0.43) * vec3(tumble, 1.0, tumble * 0.8);

	// the icosahedron in the middle: the twelve corners are the cyclic orderings of
	// (0, +-1, +-phi); an edge joins two corners at distance 2
	vec3 ic = vec3(0.0, 0.0, 3.2);
	float isz = 0.34 * sz;
	vec3 icAng = ax + vec3(0.3, 0.0, 0.2);
	vec3 ix = vx_turn(vec3(1.0, 0.0, 0.0), icAng) * isz;
	vec3 iy = vx_turn(vec3(0.0, 1.0, 0.0), icAng) * isz;
	vec3 iz = vx_turn(vec3(0.0, 0.0, 1.0), icAng) * isz;
	vec2 bi = vec2(0.0);
	if (vx_near(p, ic, isz * 1.902, px) > 0.5) {
		// the twelve corners, projected once: xy = screen position, z = depth
		float ph = 1.618034;
		vec3 v0mm = vx_corner(vec3(0.0, -1.0, -1.0 * ph), ix, iy, iz, ic);
		vec3 v0mp = vx_corner(vec3(0.0, -1.0, 1.0 * ph), ix, iy, iz, ic);
		vec3 v0pm = vx_corner(vec3(0.0, 1.0, -1.0 * ph), ix, iy, iz, ic);
		vec3 v0pp = vx_corner(vec3(0.0, 1.0, 1.0 * ph), ix, iy, iz, ic);
		vec3 v1mm = vx_corner(vec3(-1.0 * ph, 0.0, -1.0), ix, iy, iz, ic);
		vec3 v1mp = vx_corner(vec3(1.0 * ph, 0.0, -1.0), ix, iy, iz, ic);
		vec3 v1pm = vx_corner(vec3(-1.0 * ph, 0.0, 1.0), ix, iy, iz, ic);
		vec3 v1pp = vx_corner(vec3(1.0 * ph, 0.0, 1.0), ix, iy, iz, ic);
		vec3 v2mm = vx_corner(vec3(-1.0, -1.0 * ph, 0.0), ix, iy, iz, ic);
		vec3 v2mp = vx_corner(vec3(-1.0, 1.0 * ph, 0.0), ix, iy, iz, ic);
		vec3 v2pm = vx_corner(vec3(1.0, -1.0 * ph, 0.0), ix, iy, iz, ic);
		vec3 v2pp = vx_corner(vec3(1.0, 1.0 * ph, 0.0), ix, iy, iz, ic);
		bi += vx_beam(p, v0mm, v0pm, px);
		bi += vx_beam(p, v0mp, v0pp, px);
		bi += vx_beam(p, v1mm, v1pm, px);
		bi += vx_beam(p, v1mp, v1pp, px);
		bi += vx_beam(p, v2mm, v2pm, px);
		bi += vx_beam(p, v2mp, v2pp, px);
		bi += vx_beam(p, v0mm, v1mm, px);
		bi += vx_beam(p, v0mm, v1mp, px);
		bi += vx_beam(p, v0mp, v1pm, px);
		bi += vx_beam(p, v0mp, v1pp, px);
		bi += vx_beam(p, v0pm, v1mm, px);
		bi += vx_beam(p, v0pm, v1mp, px);
		bi += vx_beam(p, v0pp, v1pm, px);
		bi += vx_beam(p, v0pp, v1pp, px);
		bi += vx_beam(p, v1mm, v2mm, px);
		bi += vx_beam(p, v1mm, v2mp, px);
		bi += vx_beam(p, v1mp, v2pm, px);
		bi += vx_beam(p, v1mp, v2pp, px);
		bi += vx_beam(p, v1pm, v2mm, px);
		bi += vx_beam(p, v1pm, v2mp, px);
		bi += vx_beam(p, v1pp, v2pm, px);
		bi += vx_beam(p, v1pp, v2pp, px);
		bi += vx_beam(p, v2mm, v0mm, px);
		bi += vx_beam(p, v2mm, v0mp, px);
		bi += vx_beam(p, v2mp, v0pm, px);
		bi += vx_beam(p, v2mp, v0pp, px);
		bi += vx_beam(p, v2pm, v0mm, px);
		bi += vx_beam(p, v2pm, v0mp, px);
		bi += vx_beam(p, v2pp, v0pm, px);
		bi += vx_beam(p, v2pp, v0pp, px);
	}

	// the orbit: a tilted circle round the icosahedron, the two small solids opposite each other
	float oa = iTime * (0.2 + 0.7 * spin);
	float orad = mix(0.55, 1.25, orbit);
	vec3 o1 = vec3(cos(oa) * orad * 1.25, sin(oa) * orad * 0.32, 3.2 + sin(oa) * orad);
	vec3 o2 = vec3(-cos(oa) * orad * 1.25, -sin(oa) * orad * 0.32, 3.2 - sin(oa) * orad);

	// the cube: corners (+-1, +-1, +-1); four edges along each axis
	float csz = 0.22 * sz;
	vec3 cAng = vec3(t * 1.3, -t * 0.9, t * 0.5) * vec3(1.0, 1.0, tumble);
	vec3 cx = vx_turn(vec3(1.0, 0.0, 0.0), cAng) * csz;
	vec3 cy = vx_turn(vec3(0.0, 1.0, 0.0), cAng) * csz;
	vec3 cz = vx_turn(vec3(0.0, 0.0, 1.0), cAng) * csz;
	vec2 bc = vec2(0.0);
	if (vx_near(p, o1, csz * 1.733, px) > 0.5) {
	for (int k = 0; k < 12; k++) {
		float fk = float(k);
		float axis = floor(fk / 4.0);
		float u = mod(fk, 2.0) * 2.0 - 1.0;
		float v = mod(floor(fk / 2.0), 2.0) * 2.0 - 1.0;
		vec3 a = vec3(-1.0, u, v);
		vec3 b = vec3(1.0, u, v);
		if (axis > 0.5) {
			a = a.zxy;
			b = b.zxy;
		}
		if (axis > 1.5) {
			a = a.zxy;
			b = b.zxy;
		}
		bc += vx_beam(p, vx_corner(a, cx, cy, cz, o1), vx_corner(b, cx, cy, cz, o1), px);
	}
	}

	// the octahedron: corners on the axes; every corner joins the four that are not opposite
	float osz = 0.3 * sz;
	vec3 oAng = vec3(-t * 0.8, t * 1.1, t * 0.6) * vec3(tumble, 1.0, 1.0);
	vec3 ox = vx_turn(vec3(1.0, 0.0, 0.0), oAng) * osz;
	vec3 oy = vx_turn(vec3(0.0, 1.0, 0.0), oAng) * osz;
	vec3 oz = vx_turn(vec3(0.0, 0.0, 1.0), oAng) * osz;
	vec2 bo = vec2(0.0);
	if (vx_near(p, o2, osz, px) > 0.5) {
	for (int k = 0; k < 12; k++) {
		float fk = float(k);
		float sx = mod(fk, 2.0) * 2.0 - 1.0;
		float sy = mod(floor(fk / 2.0), 2.0) * 2.0 - 1.0;
		float perm = floor(fk / 4.0);
		vec3 a = vec3(sx, 0.0, 0.0);
		vec3 b = vec3(0.0, sy, 0.0);
		if (perm > 0.5) {
			a = a.zxy;
			b = b.zxy;
		}
		if (perm > 1.5) {
			a = a.zxy;
			b = b.zxy;
		}
		bo += vx_beam(p, vx_corner(a, ox, oy, oz, o2), vx_corner(b, ox, oy, oz, o2), px);
	}
	}

	float hb = vecPalette + 0.05 * sin(iTime * 0.2) + iHuePhase;
	vec3 ci = hsv2rgb(vec3(fract(hb + 0.45), 0.85, 1.0));
	vec3 cc = hsv2rgb(vec3(fract(hb + 0.45 + hueSpread), 0.9, 1.0));
	vec3 co = hsv2rgb(vec3(fract(hb + 0.45 - hueSpread), 0.9, 1.0));
	vec3 col = ci * (bi.y + bi.x) + cc * (bc.y + bc.x) + co * (bo.y + bo.x);
	// the white-hot cores
	float core = min(bi.x + bc.x + bo.x, 1.5);
	col = col + vec3(core * core * 0.18);
	return vec4(min(col, vec3(1.0)), 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate * echoPull) / mix(1.0, zoom, echoPull) + 0.5;
	vec3 c = prev(p).rgb;
	float keep = pow(mix(0.9, 0.995, persistence), f60) * decay;
	c *= keep;
	// the phosphor's afterglow drifts in colour as it fades
	float drift = hueShift + afterglow * 0.006 * f60;
	if (drift != 0.0)
		c = hue_rotate(c, drift);
	vec3 g = gen(uv).rgb;
	c = max(c, g) + g * 0.04 * f60;
	vec4 inp = input(uv);
	float li = luma(inp.rgb) * inp.a * inputMix;
	vec3 tint = hsv2rgb(vec3(fract(vecPalette + 0.45 + iHuePhase + uv.x * 0.3), 0.85, 1.0));
	c = max(c, tint * smoothstep(0.35, 0.9, li) * 0.9);
	return vec4(min(c, vec3(4.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	vec3 c = prev(uv).rgb;
	// bloom: the phosphor glows through the glass
	vec3 b = vec3(0.0);
	for (int i = 0; i < 8; i++) {
		float a = float(i) * 0.785398 + 0.39;
		vec2 o = vec2(cos(a), sin(a)) * (7.0 + 9.0 * mod(float(i), 2.0));
		b += prev(uv + o * px).rgb;
	}
	c += b * (0.048 + 0.08 * beamGlow);
	// the glass: a tinted glow, brighter in the middle, and a faint graticule
	vec2 q = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float r = length(q);
	float hb = vecPalette + iHuePhase;
	vec3 tube = mix(hsv2rgb(vec3(fract(hb + 0.22), 0.85, 0.5)), hsv2rgb(vec3(fract(hb + 0.14), 0.95, 0.22)), smoothstep(0.0, 0.9, r));
	vec2 gp = abs(fract(q * 6.0 + 0.5) - 0.5) / (6.0 * px.y);
	float grid = max(exp(-gp.x * gp.x * 0.5), exp(-gp.y * gp.y * 0.5)) * (0.6 + 0.4 * step(abs(q.x), 0.004) + 0.4 * step(abs(q.y), 0.004));
	tube += hsv2rgb(vec3(fract(hb + 0.45), 0.7, 0.5)) * grid * graticule * 0.35;
	c = tube * glass * 1.6 + c;
	// soft-clip the hot cores so they stay white-hot instead of flattening
	c = c / (1.0 + max(max(c.r, c.g), c.b) * 0.25);
	c *= 1.2;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
